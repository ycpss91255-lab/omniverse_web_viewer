#!/usr/bin/env bats
#
# script/ci/runtime_boot_smoke.sh 的判斷（#136，ycpss91255-lab/.github#56 第 3
# 層「系統測試」）。
#
# 那支腳本照部署方式把 runtime 跑起來：repo 出貨的 setup.toml -> setup.sh ->
# build.sh -t runtime -> run.sh -t runtime -d（compose 的 `runtime` service，
# 帶 env_file、init、network_mode、restart: unless-stopped），然後判斷容器
# 有沒有真的在跑、頁面對不對、環境變數是不是 setup.toml 寫的、收到 SIGTERM
# 會不會結束。真的跑一次在 CI 的 `runtime-boot` job；這裡沒有 docker daemon，
# 用假的 docker / curl 與假的 base wrapper 只測「判斷」本身：每一種壞掉的
# 樣子都要讓腳本失敗，而且失敗時一樣要收掉容器。
#
# 假的 docker 不讀 setup.toml。容器「有」哪些環境變數、serve 的是哪一個 app
# 的 index.html，都由各個 case 另外指定，所以腳本要自己從 setup.toml 讀出
# 預期值再去比，不能從同一個來源抄答案。
#
# 腳本由 `devel-test` stage 複製到 /ci/；出貨的 setup.toml 在 /doc/setup.toml。

SCRIPT="/ci/runtime_boot_smoke.sh"
SHIPPED_SETUP_TOML="/doc/setup.toml"
PROJECT="owv-runtime-boot-bats"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"

  TMP="${BATS_TEST_TMPDIR:-$(mktemp -d)}"
  STUB_BIN="${TMP}/bin"
  STUB_STATE="${TMP}/state"
  STUB_APP_ROOT="${TMP}/container"
  FAKE_ROOT="${TMP}/repo"
  STUB_ENV_FILE="${TMP}/container.env"
  mkdir -p "${STUB_BIN}" "${STUB_STATE}" "${FAKE_ROOT}/script" \
    "${STUB_APP_ROOT}/app/stream-only/dist/assets" \
    "${STUB_APP_ROOT}/app/other-app/dist"

  # stream-only 的頁面，加一個腳本必須拒絕的 decoy 頁面。內容不同，才分得出 serve 的是哪一個。
  printf '<!doctype html><title>stream-only</title>\n' \
    > "${STUB_APP_ROOT}/app/stream-only/dist/index.html"
  printf '<!doctype html><title>other-app</title>\n' \
    > "${STUB_APP_ROOT}/app/other-app/dist/index.html"
  printf '%s\n' 'var a=1,mediaPort="__OWV_MEDIA_PORT__",b=2;' \
    > "${STUB_APP_ROOT}/app/stream-only/dist/assets/index-abc.js.tmpl"
  printf '%s\n' 'var a=1,mediaPort=null,b=2;' \
    > "${STUB_APP_ROOT}/app/stream-only/dist/assets/index-abc.js"
  printf '%s\n' 'var a=1,mediaPort=47998,b=2;' \
    > "${STUB_APP_ROOT}/app/stream-only/dist/assets/index-abc.js.boot2"

  cp "${SHIPPED_SETUP_TOML}" "${FAKE_ROOT}/setup.toml"
  _container_env \
    SIGNALING_SERVER=203.0.113.7 \
    SIGNALING_PORT=49123 \
    SIGNALING_PROTOCOL=wss \
    SERVE_PORT=5199 \
    MEDIA_PORT=

  _write_wrappers
  _write_docker_stub
  _write_curl_stub
}

# _container_env KEY=VALUE... -- 容器裡 printenv 看得到的值。
_container_env() {
  printf '%s\n' "$@" > "${STUB_ENV_FILE}"
  local entry has_empty_media_port=0
  local -a boot2_env=()
  for entry in "$@"; do
    case "${entry}" in
      MEDIA_PORT=)
        has_empty_media_port=1
        boot2_env+=(MEDIA_PORT=47998)
        ;;
      *) boot2_env+=("${entry}") ;;
    esac
  done
  if [ "${has_empty_media_port}" -eq 1 ]; then
    printf '%s\n' "${boot2_env[@]}" > "${STUB_ENV_FILE}.2"
  else
    rm -f "${STUB_ENV_FILE}.2"
  fi
}

# 假的 base wrapper。setup.sh 寫出開發者自己的 .env.generated（project 名稱
# 是 dev-project），run.sh 記下它啟動時讀到的 project，並讓假 docker 開始回報
# 有一個容器。
_write_wrappers() {
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'root="$(cd "$(dirname "$0")/.." && pwd)"' \
    'applies="$(grep -Fxc "setup.sh apply" "${STUB_STATE}/wrappers.argv" 2>/dev/null || true)"' \
    'echo "setup.sh $*" >> "${STUB_STATE}/wrappers.argv"' \
    'printf "%s\n" "DOCKER_HUB_USER=dev" "IMAGE_NAME=omniverse_web_viewer" \' \
    '  "PROJECT_NAME=dev-project" "WS_PATH=/home/dev/ws" > "${root}/.env.generated"' \
    'if [ "${STUB_PENDING_PROJECT:-0}" = 1 ] && [ "${1:-}" = apply ] && [ "${applies:-0}" -ge 1 ]; then' \
    '  echo "PROJECT_NAME_PENDING=pending-project" >> "${root}/.env.generated"' \
    'fi' \
    ': > "${root}/compose.yaml"' \
    'exit "${STUB_SETUP_RC:-0}"' \
    > "${FAKE_ROOT}/script/setup.sh"
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'echo "build.sh $*" >> "${STUB_STATE}/wrappers.argv"' \
    'exit "${STUB_BUILD_RC:-0}"' \
    > "${FAKE_ROOT}/script/build.sh"
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'root="$(cd "$(dirname "$0")/.." && pwd)"' \
    'echo "run.sh $*" >> "${STUB_STATE}/wrappers.argv"' \
    'boot=$(( $(cat "${STUB_STATE}/boots" 2>/dev/null || echo 0) + 1 ))' \
    'echo "${boot}" > "${STUB_STATE}/boots"' \
    'cp "${root}/setup.toml" "${STUB_STATE}/setup-at-run.toml"' \
    'cp "${root}/setup.toml" "${STUB_STATE}/setup-at-run.${boot}.toml"' \
    'if [ "${boot}" -ge 2 ]; then' \
    '  cp "${STUB_STATE}/docker.argv" "${STUB_STATE}/docker-before-boot.${boot}.argv"' \
    '  rm -f "${STUB_STATE}/removed" "${STUB_STATE}/killed"' \
    '  bundle="${STUB_APP_ROOT}/app/stream-only/dist/assets/index-abc.js"' \
    '  if [ -f "${bundle}.boot${boot}" ]; then' \
    '    cp "${bundle}.boot${boot}" "${bundle}"' \
    '  fi' \
    'fi' \
    'grep -E "^(PROJECT_NAME|DOCKER_HUB_USER)=" "${root}/.env.generated" \' \
    '  > "${STUB_STATE}/run-saw"' \
    'if pending="$(grep -m1 "^PROJECT_NAME_PENDING=" "${root}/.env.generated")"; then' \
    '  sed -i "s/^PROJECT_NAME=.*/PROJECT_NAME=${pending#*=}/" "${STUB_STATE}/run-saw"' \
    'fi' \
    'cp "${STUB_STATE}/run-saw" "${STUB_STATE}/run-saw.${boot}"' \
    'if [ -z "${STUB_NO_CONTAINER:-}" ]; then : > "${STUB_STATE}/started"; fi' \
    'exit "${STUB_RUN_RC:-0}"' \
    > "${FAKE_ROOT}/script/run.sh"
  chmod 0755 "${FAKE_ROOT}/script/"*.sh
}

# 假的 docker：記下每一次呼叫，依 case 給的狀態回答。
#   STUB_STATUS / STUB_RESTARTS  inspect 回報的狀態與 RestartCount
#   STUB_RESTART_AFTER=<n>       第 n 次 inspect 之後 RestartCount 變成 1
#   STUB_IGNORE_TERM=1           收到 SIGTERM 也不結束
_write_docker_stub() {
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'state="${STUB_STATE:?}"' \
    'printf "%s\n" "$*" >> "${state}/docker.argv"' \
    'sub="${1:-}"' \
    'shift || true' \
    'case "${sub}" in' \
    '  ps)' \
    '    if [ -n "${STUB_NO_CONTAINER:-}" ]; then exit 0; fi' \
    '    if [ -f "${state}/started" ] && [ ! -f "${state}/removed" ]; then' \
    '      echo stubcid' \
    '    fi' \
    '    for cid in busycid squattercid; do' \
    '      if [ -f "${state}/${cid}" ]; then echo "${cid}"; fi' \
    '    done' \
    '    ;;' \
    '  inspect)' \
    '    [ -f "${state}/removed" ] && exit 1' \
    '    n=$(( $(cat "${state}/inspects" 2>/dev/null || echo 0) + 1 ))' \
    '    echo "${n}" > "${state}/inspects"' \
    '    status="${STUB_STATUS:-running}"' \
    '    restarts="${STUB_RESTARTS:-0}"' \
    '    if [ -n "${STUB_RESTART_AFTER:-}" ] && [ "${n}" -gt "${STUB_RESTART_AFTER}" ]; then' \
    '      restarts=1' \
    '    fi' \
    '    if [ -f "${state}/killed" ] && [ -z "${STUB_IGNORE_TERM:-}" ]; then' \
    '      status=exited' \
    '    fi' \
    '    echo "${status} ${restarts}"' \
    '    ;;' \
    '  exec)' \
    '    case " $* " in' \
    '      *" bash -s "*)' \
    '        # serve_parentage 探針：記下 stdin 收到的內容與參數，狀態碼由 case 指定。' \
    '        cat > "${state}/probe.stdin"' \
    '        printf "%s\n" "$*" > "${state}/probe.argv"' \
    '        echo "${STUB_PROBE_MSG:-}" >&2' \
    '        exit "${STUB_PROBE_RC:-0}"' \
    '        ;;' \
    '    esac' \
    '    shift' \
    '    case "${1:-}" in' \
    '      printenv)' \
    '        boot="$(cat "${state}/boots" 2>/dev/null || echo 0)"' \
    '        env_file="${STUB_ENV_FILE}"' \
    '        if [ -f "${env_file}.${boot}" ]; then env_file+=".${boot}"; fi' \
    '        line="$(grep -m1 "^$2=" "${env_file}")" || exit 1' \
    '        printf "%s\n" "${line#*=}"' \
    '        ;;' \
    '      cat) cat "${STUB_APP_ROOT}$2" ;;' \
    '      *)' \
    '        args=()' \
    '        for a in "$@"; do args+=("${a/#\/app/${STUB_APP_ROOT}/app}"); done' \
    '        exec "${args[@]}"' \
    '        ;;' \
    '    esac' \
    '    ;;' \
    '  image)' \
    '    # docker image inspect：image 的 Config.Env 由 STUB_IMAGE_ENV（空白分隔）給，' \
    '    # 指定 json 格式就回 JSON 陣列，其餘一行一個 KEY=VALUE。' \
    '    if [ "$*" != "${*#*json}" ]; then' \
    '      printf "["; sep=""' \
    '      for kv in ${STUB_IMAGE_ENV:-}; do printf "%s\"%s\"" "${sep}" "${kv}"; sep=","; done' \
    '      printf "]\n"' \
    '    else' \
    '      for kv in ${STUB_IMAGE_ENV:-}; do printf "%s\n" "${kv}"; done' \
    '    fi' \
    '    ;;' \
    '  kill) : > "${state}/killed" ;;' \
    '  compose) : > "${state}/removed" ;;' \
    '  rm)' \
    '    for cid in "$@"; do' \
    '      case "${cid}" in' \
    '        busycid | squattercid) rm -f "${state}/${cid}" ;;' \
    '        stubcid) : > "${state}/removed" ;;' \
    '      esac' \
    '    done' \
    '    ;;' \
    '  run)' \
    '    case " $* " in' \
    '      *" -d --entrypoint node "*)' \
    '        : > "${state}/squattercid"' \
    '        echo squattercid' \
    '        ;;' \
    '      *" -d "*)' \
    '        : > "${state}/busycid"' \
    '        echo busycid' \
    '        ;;' \
    '    esac' \
    '    ;;' \
    '  wait) echo "${STUB_BUSY_EXIT:-1}" ;;' \
    '  logs) echo "Error: listen EADDRINUSE: address already in use 127.0.0.1:5199"; [ -z "${STUB_BUSY_EXTRA_LOG:-}" ] || echo "${STUB_BUSY_EXTRA_LOG}" ;;' \
    '  *) : ;;' \
    'esac' \
    > "${STUB_BIN}/docker"
  chmod 0755 "${STUB_BIN}/docker"
}

# 假的 curl：容器跑起來之後才有東西在 STUB_LISTEN_PORT（預設 5199）上回應，
# 回的是 STUB_SERVED_APP（預設 stream-only）的 index.html。
#   STUB_PORT_BUSY=1   容器還沒起來，那個 port 上就已經有別的服務
_write_curl_stub() {
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'state="${STUB_STATE:?}"' \
    'url="${*: -1}"' \
    'printf "%s\n" "${url}" >> "${state}/curl.argv"' \
    'hostport="${url#http://}"' \
    'hostport="${hostport%%/*}"' \
    'if [ -n "${STUB_PORT_BUSY:-}" ]; then echo "someone else"; exit 0; fi' \
    '[ -f "${state}/started" ] && [ ! -f "${state}/killed" ] || exit 7' \
    '[ "${hostport}" = "127.0.0.1:${STUB_LISTEN_PORT:-5199}" ] || exit 7' \
    'cat "${STUB_APP_ROOT}/app/${STUB_SERVED_APP:-stream-only}/dist/index.html"' \
    > "${STUB_BIN}/curl"
  chmod 0755 "${STUB_BIN}/curl"
}

# _smoke [VAR=VALUE...] -- 以假的環境跑腳本。
_smoke() {
  run env \
    PATH="${STUB_BIN}:${PATH}" \
    STUB_STATE="${STUB_STATE}" \
    STUB_APP_ROOT="${STUB_APP_ROOT}" \
    STUB_ENV_FILE="${STUB_ENV_FILE}" \
    RUNTIME_BOOT_REPO_ROOT="${FAKE_ROOT}" \
    RUNTIME_BOOT_PROJECT="${PROJECT}" \
    RUNTIME_BOOT_SETTLE=2 \
    RUNTIME_BOOT_POLL=1 \
    RUNTIME_BOOT_HTTP_WAIT=2 \
    RUNTIME_BOOT_STOP_TIMEOUT=2 \
    "$@" \
    bash "${SCRIPT}"
}

# _assert_torn_down -- 容器收掉了、開發者的 .env.generated 還原了。
_assert_torn_down() {
  run grep -E "^compose -p ${PROJECT} .* down " "${STUB_STATE}/docker.argv"
  assert_success
  run grep -qx "PROJECT_NAME=dev-project" "${FAKE_ROOT}/.env.generated"
  assert_success
  run grep -qx "DOCKER_HUB_USER=dev" "${FAKE_ROOT}/.env.generated"
  assert_success
}

# ------------------------------------------------------------- 正常的部署 --

# why: 出貨的 setup.toml、容器在跑、沒有重啟、SERVE_PORT 回 stream-only 的
# index.html、環境變數一致、SIGTERM 後結束：全部通過
@test "runtime-boot: the shipped setup.toml booting as deployed passes" {
  _smoke
  assert_success
  assert_output --partial "[runtime-boot] OK"
  run cat "${STUB_STATE}/wrappers.argv"
  assert_line "setup.sh apply"
  assert_line "build.sh -t runtime"
  assert_line "run.sh -t runtime -d"
  _assert_torn_down
}

@test "runtime-boot: minified media slot ignores earlier matches in both boots" {
  local bundle="${STUB_APP_ROOT}/app/stream-only/dist/assets/index-abc.js"
  local prefix='typeof x.stats.frameLoss=="number";function f(){var s=5}var a=$x.y,p='
  printf '%s\n' "${prefix}\"__OWV_PORT__\",s=\"__OWV_MEDIA_PORT__\",b=2;" > "${bundle}.tmpl"
  printf '%s\n' "${prefix}49123,s=null,b=2;" > "${bundle}"
  printf '%s\n' "${prefix}49123,s=47998,b=2;" > "${bundle}.boot2"

  _smoke
  assert_success
  assert_output --partial "[runtime-boot] OK"
  run cat "${STUB_STATE}/boots"
  assert_success
  assert_output "2"
}

@test "runtime-boot: removes both busy-port containers before the second boot" {
  _smoke
  assert_success
  assert_output --partial "[runtime-boot] OK: both runtime boots passed"
  run cat "${STUB_STATE}/docker-before-boot.2.argv"
  assert_success
  assert_line "rm -f busycid"
  assert_line "rm -f squattercid"
}

@test "runtime-boot: both boots keep the smoke project when setup queues a rename" {
  _smoke STUB_PENDING_PROJECT=1
  assert_success
  run cat "${STUB_STATE}/run-saw.1"
  assert_success
  assert_line "PROJECT_NAME=${PROJECT}"
  run cat "${STUB_STATE}/run-saw.2"
  assert_success
  assert_line "PROJECT_NAME=${PROJECT}"
}

@test "runtime-boot: a second boot pins MEDIA_PORT from setup.toml and the container and bundle follow" {
  printf '%s\n' \
    SIGNALING_SERVER=203.0.113.7 \
    SIGNALING_PORT=49123 \
    SIGNALING_PROTOCOL=wss \
    SERVE_PORT=5199 \
    MEDIA_PORT=47998 \
    > "${STUB_ENV_FILE}.2"
  printf '%s\n' 'var a=1,mediaPort=47998,b=2;' \
    > "${STUB_APP_ROOT}/app/stream-only/dist/assets/index-abc.js.boot2"

  _smoke
  assert_success
  assert_output --partial "[runtime-boot] OK"
  run cat "${STUB_STATE}/boots"
  assert_success
  assert_output "2"
  run grep -Fxc 'run.sh -t runtime -d' "${STUB_STATE}/wrappers.argv"
  assert_output "2"
  run grep -Fxc 'setup.sh apply' "${STUB_STATE}/wrappers.argv"
  assert_output "2"
  run grep -Fxc 'build.sh -t runtime' "${STUB_STATE}/wrappers.argv"
  assert_output "1"
  run grep -Eq '"MEDIA_PORT="' "${STUB_STATE}/setup-at-run.1.toml"
  assert_success
  run grep -q '"MEDIA_PORT=47998"' "${STUB_STATE}/setup-at-run.2.toml"
  assert_success
  _assert_torn_down
}

# why: 第二種人類寫法的 setup.toml（literal 字串、等號兩側沒有空白、行尾註
# 解、`env_` 以外的鍵被忽略，和 setup.sh 一樣）也要讀得出同一組預期值
@test "runtime-boot: another way of writing the same [environment] passes" {
  printf '%s\n' \
    '[environment]  # deploy values' \
    "env_1 =  'SIGNALING_SERVER=127.0.0.1'   # the Kit host" \
    'env_2="SIGNALING_PORT=49100"' \
    "env_3 = 'SERVE_PORT=5173'" \
    "env_4 =  'MEDIA_PORT='" \
    "env_5 =  'SIGNALING_PROTOCOL=ws'" \
    'note = "ignored by setup.sh, so ignored here"' \
    '' \
    '[logging]' \
    'env_9 = "NOT_IN_ENVIRONMENT=1"' \
    > "${FAKE_ROOT}/setup.toml"
  _smoke
  assert_success
  assert_output --partial "[runtime-boot] OK"
}

# why: entrypoint 接受的 `tcp://<host>:<port>` 寫法，要對那個 port 檢查
@test "runtime-boot: a tcp:// SERVE_PORT is probed on its own port" {
  sed -i 's|SERVE_PORT=5173|SERVE_PORT=tcp://0.0.0.0:5180|' \
    "${FAKE_ROOT}/setup.toml"
  _container_env SIGNALING_SERVER=203.0.113.7 SIGNALING_PORT=49123 \
    SIGNALING_PROTOCOL=wss SERVE_PORT=tcp://0.0.0.0:5199 MEDIA_PORT=
  _smoke STUB_LISTEN_PORT=5199
  assert_success
  run grep -q "127.0.0.1:5199" "${STUB_STATE}/curl.argv"
  assert_success
}

# why: 用這次專屬的 compose project 與 image 名稱啟動，不碰開發者或其他工作
# 的 stack；結束後還原 .env.generated
@test "runtime-boot: the stack runs under its own project and image name" {
  _smoke
  assert_success
  run cat "${STUB_STATE}/run-saw"
  assert_line "PROJECT_NAME=${PROJECT}"
  assert_line "DOCKER_HUB_USER=${PROJECT}"
  _assert_torn_down
}

# why: setup.toml 是暫時改寫的，成功或 setup.sh 失敗後都要逐位元組還原
@test "runtime-boot: setup.toml is restored byte-for-byte on success and failure" {
  cp "${FAKE_ROOT}/setup.toml" "${TMP}/original-setup.toml"
  _smoke
  assert_success
  cmp "${TMP}/original-setup.toml" "${FAKE_ROOT}/setup.toml"

  _smoke STUB_SETUP_RC=3
  assert_failure 1
  assert_output --partial "setup.sh apply exited 3"
  cmp "${TMP}/original-setup.toml" "${FAKE_ROOT}/setup.toml"
}

# ------------------------------------------------------------ 重啟、沒在跑 --

# why: 一啟動就在重啟（RestartCount 不是 0）要失敗：重啟中的容器在兩次重啟
# 之間也會是 running，只看狀態會偶爾放過
@test "runtime-boot: a container that has restarted fails" {
  _smoke STUB_RESTARTS=1
  assert_failure 1
  assert_output --partial "RestartCount=1"
  _assert_torn_down
}

# why: 等待期間才開始重啟也要抓到，所以整段等待都要檢查
@test "runtime-boot: a restart during the settle window fails" {
  _smoke STUB_RESTART_AFTER=2
  assert_failure 1
  assert_output --partial "RestartCount=1"
  _assert_torn_down
}

# why: 狀態不是 running（restarting、exited）要失敗
@test "runtime-boot: a container that is not running fails" {
  _smoke STUB_STATUS=restarting
  assert_failure 1
  assert_output --partial "is restarting"
  _assert_torn_down
}

# why: run.sh 回 0 但 project 裡找不到容器，不能當成通過
@test "runtime-boot: no container in the project fails" {
  _smoke STUB_NO_CONTAINER=1
  assert_failure 1
  assert_output --partial "no runtime container"
}

# why: run.sh 失敗就是失敗，而且一樣要收掉
@test "runtime-boot: run.sh failing fails and still tears down" {
  _smoke STUB_RUN_RC=3
  assert_failure 1
  assert_output --partial "run.sh -t runtime -d exited 3"
  _assert_torn_down
}

# ---------------------------------------------------------------- 錯的頁面 --

# why: SERVE_PORT 回的是另一個 app 的 index.html 要失敗
@test "runtime-boot: serving the other app's page fails" {
  _smoke STUB_SERVED_APP=other-app
  assert_failure 1
  assert_output --partial "not /app/stream-only/dist/index.html"
  _assert_torn_down
}

# why: SERVE_PORT 上沒有東西回應要失敗
@test "runtime-boot: nothing answering on SERVE_PORT fails" {
  _smoke STUB_LISTEN_PORT=5999
  assert_failure 1
  assert_output --partial "127.0.0.1:5199"
  _assert_torn_down
}

# why: 容器起來之前 SERVE_PORT 就有別的服務在回應時拒絕啟動，否則量到的是
# 別人的服務
@test "runtime-boot: a SERVE_PORT already in use is refused before starting" {
  _smoke STUB_PORT_BUSY=1
  assert_failure 1
  assert_output --partial "already answering"
  run grep -q "run.sh" "${STUB_STATE}/wrappers.argv"
  assert_failure
}

# ------------------------------------------------------- 環境變數不一致 --

# why: 容器內的值和 setup.toml 的 [environment] 不一樣要失敗，並說出是哪個鍵
@test "runtime-boot: a container value differing from setup.toml fails" {
  _container_env SIGNALING_SERVER=203.0.113.7 SIGNALING_PORT=49200 \
    SIGNALING_PROTOCOL=wss SERVE_PORT=5199 MEDIA_PORT=
  _smoke
  assert_failure 1
  assert_output --partial "SIGNALING_PORT"
  assert_output --partial "49200"
  _assert_torn_down
}

# why: setup.toml 有、容器裡沒有的鍵要失敗
@test "runtime-boot: a key missing from the container fails" {
  _container_env SIGNALING_PORT=49123 SIGNALING_PROTOCOL=wss SERVE_PORT=5199 MEDIA_PORT=
  _smoke
  assert_failure 1
  assert_output --partial "SIGNALING_SERVER"
  _assert_torn_down
}

@test "runtime-boot: an empty MEDIA_PORT boot whose rendered bundle slot is not bare null fails" {
  printf '%s\n' 'var a=1,mediaPort="null",b=2;' \
    > "${STUB_APP_ROOT}/app/stream-only/dist/assets/index-abc.js"
  _smoke
  assert_failure 1
  assert_output --partial "media slot"
  _assert_torn_down
}

# why: 比對要用「不是 image 預設值」的值才有意義（owv#136）。容器拿到的是
# Dockerfile 的預設（127.0.0.1 / 49100 / 5173 / stream-only，env_file 沒有
# 生效的樣子）時，腳本寫進 setup.toml 的非預設值（49123 / 5199）
# 對不上，必須失敗並說出是哪些鍵；拿出貨的 setup.toml 當預期值會和預設值
# 相同，這一種壞掉的樣子就看不出來。
@test "runtime-boot: a container left on the image defaults fails against the non-default values" {
  _container_env SIGNALING_SERVER=127.0.0.1 SIGNALING_PORT=49100 \
    SIGNALING_PROTOCOL=ws SERVE_PORT=5173 MEDIA_PORT=
  _smoke STUB_LISTEN_PORT=5199
  assert_failure 1
  assert_output --partial "SIGNALING_PORT: setup.toml has '49123', the container has '49100'"
  assert_output --partial "SERVE_PORT: setup.toml has '5199', the container has '5173'"
  _assert_torn_down
}

# why: 覆寫值若剛好等於 image 的預設值，比對就分不出 env_file 有沒有生效
# （owv#136）。腳本要讀 built image 的 Config.Env，發現某個覆寫值和預設相同就
# 拒絕執行，並說出是哪個鍵；預設值用字面值給，不從腳本抄。
@test "runtime-boot: an override equal to an image default is refused" {
  _smoke STUB_IMAGE_ENV="SERVE_PORT=5199 LANG=en_US.UTF-8"
  assert_failure 1
  assert_output --partial "SERVE_PORT"
  assert_output --partial "image default"
  _assert_torn_down
}

# ------------------------------------------------------- serve 的父行程 --

# why: serve 必須是 init 的直接子行程（owv#136）。腳本要把 serve_parentage.sh
# 原樣從 stdin 餵進容器（docker exec -i ... bash -s -- <SERVE_PORT>），探針
# 回非 0 時整個 smoke 要失敗並帶出探針的訊息；預期的 stdin 內容與 port 用
# repo 的檔案與 setup 覆寫的字面值 5199，不從腳本抄。
@test "runtime-boot: a failing serve_parentage probe fails the run and gets the repo script on stdin" {
  _smoke STUB_PROBE_RC=1 STUB_PROBE_MSG="listener pid=42 PPid=7 parent comm=sh"
  assert_failure 1
  assert_output --partial "PPid=7"
  run cmp "${STUB_STATE}/probe.stdin" /ci/serve_parentage.sh
  assert_success
  run grep -F -- "bash -s -- 5199" "${STUB_STATE}/probe.argv"
  assert_success
  _assert_torn_down
}

# ------------------------------------------------------------------ SIGTERM --

# why: 送 SIGTERM 後在時限內沒有結束要失敗
@test "runtime-boot: a container that ignores SIGTERM fails" {
  _smoke STUB_IGNORE_TERM=1
  assert_failure 1
  assert_output --partial "SIGTERM"
  run grep -q "^kill --signal TERM stubcid$" "${STUB_STATE}/docker.argv"
  assert_success
  _assert_torn_down
}

# ------------------------------------------------------------ 讀不懂的輸入 --

# why: [environment] 裡讀不懂的值（沒有引號，不是 TOML 字串）要拒絕，不猜
@test "runtime-boot: an [environment] value that is not a TOML string is refused" {
  printf '%s\n' '[environment]' 'env_1 = SERVE_PORT=5173' \
    > "${FAKE_ROOT}/setup.toml"
  _smoke
  assert_failure 1
  assert_output --partial "env_1"
  run grep -q "run.sh" "${STUB_STATE}/wrappers.argv"
  assert_failure
}

# why: 沒有任何 env_N 時沒有東西可以比，不能當成一致
@test "runtime-boot: a setup.toml with no env_N entries is refused" {
  printf '%s\n' '[environment]' '' '[logging]' 'driver = "json-file"' \
    > "${FAKE_ROOT}/setup.toml"
  _smoke
  assert_failure 1
  assert_output --partial "no env_N"
}

# why: compose project 名稱不合法時拒絕，不帶著它去 down
@test "runtime-boot: an invalid project name is refused" {
  _smoke RUNTIME_BOOT_PROJECT="Bad Name"
  assert_failure 1
  assert_output --partial "project name"
  run grep -q "^compose" "${STUB_STATE}/docker.argv"
  assert_failure
}

@test "runtime-boot: a runtime that exits 0 on an occupied SERVE_PORT fails the run (#318)" {
  _smoke STUB_BUSY_EXIT=0
  assert_failure
  run grep -E '^run .*--network container:[^[:space:]]+' "${STUB_STATE}/docker.argv"
  assert_success
  run grep -E -- ' --restart=no( |$)' <<< "${output}"
  assert_success
  run grep -E ' SERVE_PORT=tcp://127\.0\.0\.1:5199( |$)' <<< "${output}"
  assert_success
  run grep -E " ${PROJECT}/omniverse_web_viewer:runtime( |$)" <<< "${output}"
  assert_success
  _assert_torn_down
}

@test "runtime-boot: a busy-port runtime that logs a startup message fails the run (#318)" {
  _smoke STUB_BUSY_EXTRA_LOG="INFO: Accepting connections at http://localhost:5199"
  assert_failure
  assert_output --partial "runtime logs contain a successful startup message"
  _assert_torn_down
}

@test "runtime-boot: --print-expected-env reads the shipped setup.toml" {
  run env RUNTIME_BOOT_REPO_ROOT="${FAKE_ROOT}" bash "${SCRIPT}" \
    --print-expected-env
  assert_success
  assert_line --regexp '^SIGNALING_SERVER='
  assert_line --regexp '^SIGNALING_PORT='
  assert_line --regexp '^SERVE_PORT='
  assert_line 'MEDIA_PORT='
}

# why: owv#155 移除 usd-viewer dist、owv#153 讓 entrypoint 不再 serve 它，
# 假容器裡不該再留它的目錄（owv#188）。用目錄集合斷言，不管殘留的 stub 用
# 什麼名字或拼法建出來都會失敗；期望值是寫死的兩個名字，不從 setup() 推導。
@test "runtime-boot: the fixture holds exactly the stream-only and decoy app dirs (owv#188)" {
  run find "${STUB_APP_ROOT}/app" -mindepth 1 -maxdepth 1 -printf '%f\n'
  assert_success
  [ "$(printf '%s\n' "${output}" | sort)" = "$(printf 'other-app\nstream-only\n')" ]
  [ -f "${STUB_APP_ROOT}/app/stream-only/dist/index.html" ]
}

@test "runtime-boot: the script header carries no non-directive busy-port comment (#318)" {
  run grep -F -- '驗證連接埠被占用時會失敗' "${SCRIPT}"
  assert_failure
}

@test "print-expected-env lists SIGNALING_PROTOCOL=ws for the shipped setup.toml" {
  run env RUNTIME_BOOT_REPO_ROOT="${FAKE_ROOT}" bash "${SCRIPT}" \
    --print-expected-env
  assert_success
  assert_line 'SIGNALING_PROTOCOL=ws'
}

@test "a setup.toml without SIGNALING_PROTOCOL is rejected" {
  sed '/^env_5[[:space:]]*=/d' "${SHIPPED_SETUP_TOML}" > "${FAKE_ROOT}/setup.toml"
  _smoke
  assert_failure 1
  assert_output --partial "SIGNALING_PROTOCOL"
}
