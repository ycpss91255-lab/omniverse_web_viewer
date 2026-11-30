#!/usr/bin/env bats
#
# script/ci/serve_parentage.sh (owv#136).
#
# runtime-boot 要證明「serve 是 init（docker-init / tini）的直接子行程」：
# 基底啟動腳本最後的 `exec "${@}"` 或 CMD 的 `sh -c "exec serve ..."` 一旦
# 掉了 exec，PID 1 與 serve 之間會多一層 shell，HTTP 照樣回 200，只看頁面
# 的檢查完全看不出來。
#
# init 是 bash 的複本改名成 tini，透過映像的 ENTRYPOINT
# /usr/local/lib/base/entrypoint.sh 啟動 serve。基底啟動腳本會 source
# /entrypoint.sh 和輔助腳本，最後執行傳入的命令。預期的父行程 PID 由
# 核心獨立回報（ps -o ppid=）。

SCRIPT="/ci/serve_parentage.sh"
ENTRYPOINT="/usr/local/lib/base/entrypoint.sh"
DIST="/app/stream-only/dist"
PORT=5213

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"

  TMP="${BATS_TEST_TMPDIR:-$(mktemp -d)}"
  INIT_BIN="${TMP}/tini"
  cp "$(command -v bash)" "${INIT_BIN}"
  INIT_PID=""
}

# init 自成一個 process group（setsid），teardown 殺整個 group：只殺 init 的
# 直接子行程會讓「夾在中間的 bash」被殺、serve 變孤兒而活下來，並一直握著
# bats 的 fd，docker build 的 RUN 永遠不結束（owv#136）。殺完要斷言 group
# 裡沒有任何行程倖存。
teardown() {
  if [[ -n "${INIT_PID}" ]]; then
    kill -TERM -- "-${INIT_PID}" 2>/dev/null || true
    local i
    for i in $(seq 1 25); do
      pgrep -g "${INIT_PID}" >/dev/null 2>&1 || break
      sleep 0.2
    done
    kill -KILL -- "-${INIT_PID}" 2>/dev/null || true
    sleep 0.2
    if pgrep -g "${INIT_PID}" >/dev/null 2>&1; then
      ps -o pid,ppid,pgid,cmd -g "${INIT_PID}" >&2
      return 1
    fi
  fi
}

# 等 serve 真的在 ${PORT} 上聽，最多 20 秒。
wait_listening() {
  local i
  for i in $(seq 1 100); do
    if (exec 3<>"/dev/tcp/127.0.0.1/${PORT}") 2>/dev/null; then
      return 0
    fi
    sleep 0.2
  done
  return 1
}

@test "基底啟動腳本有 exec：serve 的父行程就是 init" {
  [ -x "${ENTRYPOINT}" ]

  setsid "${INIT_BIN}" -c "${ENTRYPOINT} serve -s ${DIST} -l ${PORT} & wait" \
    >"${TMP}/init.log" 2>&1 </dev/null 3>&- &
  INIT_PID=$!
  wait_listening

  # 預期值來自 kernel：init 底下恰好一個子行程，它的 ppid 就是 init。
  local child
  child="$(pgrep -P "${INIT_PID}")"
  [ "$(printf '%s\n' "${child}" | wc -l)" -eq 1 ]
  [ "$(ps -o ppid= -p "${child}" | tr -d ' ')" = "${INIT_PID}" ]
  [ "$(cat "/proc/${INIT_PID}/comm")" = "tini" ]

  run bash "${SCRIPT}" "${PORT}" "${INIT_PID}"
  [ "${status}" -eq 0 ]
}

@test "基底啟動腳本的 exec 被拿掉：失敗，並指出夾在中間的 bash 父行程" {
  # 只移除縮排兩格的 exec，複本仍以傳入的參數呼叫 main 並載入原有腳本。
  local noexec="${TMP}/entrypoint-noexec.sh"
  sed 's/^  exec "\${@}"$/  "${@}"/' "${ENTRYPOINT}" >"${noexec}"
  chmod +x "${noexec}"
  ! cmp -s "${ENTRYPOINT}" "${noexec}"

  setsid "${INIT_BIN}" -c "${noexec} serve -s ${DIST} -l ${PORT} & wait" \
    >"${TMP}/init.log" 2>&1 </dev/null 3>&- &
  INIT_PID=$!
  wait_listening

  # 預期值來自 kernel：serve 的父行程是 init 底下那層 bash，不是 init。
  local mid serve
  mid="$(pgrep -P "${INIT_PID}")"
  [ "$(printf '%s\n' "${mid}" | wc -l)" -eq 1 ]
  serve="$(pgrep -P "${mid}" -x serve || pgrep -P "${mid}" -f 'serve')"
  [ -n "${serve}" ]

  run bash "${SCRIPT}" "${PORT}" "${INIT_PID}"
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"PPid=${mid}"* ]]
  [[ "${output}" == *"parent comm=entrypoint-noexec"* || "${output}" == *"parent comm=bash"* ]]
}
