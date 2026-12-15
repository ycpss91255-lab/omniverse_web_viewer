#!/usr/bin/env bash
# runtime_boot_smoke.sh -- 照部署方式啟動 runtime 的系統測試（#136，
# ycpss91255-lab/.github#56 第 3 層，做法對齊 isaac#461 的 headless_smoke.sh）。
#
# build 階段的 smoke（runtime-test 的 RUNTIME_SMOKE_CMD、e2e-test）都不是照
# 部署的方式啟動。部署是 compose 的 `runtime` service：`extends: devel`，所以
# 另外帶上 env_file（setup.toml 的 [environment] 經 setup.sh 寫進 .env，會覆寫
# image 的 ENV）、init、network_mode、ipc、volume 與 restart: unless-stopped。
# 那些東西寫錯時，容器不是「起不來」，而是一直重啟，其他檢查全部是綠的。
#
# RestartCount 是刻意檢查的：一直重啟的容器在兩次重啟之間也會是 running，只看
# 狀態會偶爾放過。
#
# 出貨的 setup.toml 值與 image ENV 預設值相同（127.0.0.1 / 49100 / 5173 /
# stream-only），直接比對無法驗證 env_file 是否生效（owv#136），所以啟動前
# 暫時改寫 [environment] 的 env_N，收尾時還原 setup.toml。
#
# 隔離：compose project 與 image 的 DOCKER_HUB_USER 都換成這次專屬的名稱，所以
# 收尾的 `down` 與 `image rm` 碰不到開發者或其他工作的 stack；結束後
# .env.generated 還原成 setup.sh 寫出來的內容。runtime 用 host network，所以
# 啟動前若 SERVE_PORT 已經有別的服務在回應就拒絕，否則量到的是別人的服務。
#
# setup.toml 的值照字面比對。值裡的 `${...}` 不展開（base#2168 是這一類問題；
# 出貨的 setup.toml 沒有這種值）。
#
# 用法：
#   bash script/ci/runtime_boot_smoke.sh
#   bash script/ci/runtime_boot_smoke.sh --print-expected-env
# `--print-expected-env` 印的是出貨值（出貨 setup.toml 的值），不是覆寫值；CI 實際比對的是下方暫時覆寫後的值。
#
# 環境變數：
#   RUNTIME_BOOT_PROJECT       compose project 名稱（預設
#                              owv-runtime-boot-<run id>-<attempt>）
#   RUNTIME_BOOT_SETTLE        容器至少要撐住的秒數（預設 20）
#   RUNTIME_BOOT_POLL          檢查間隔秒數（預設 2）
#   RUNTIME_BOOT_HTTP_WAIT     等 SERVE_PORT 回應的秒數（預設 30）
#   RUNTIME_BOOT_STOP_TIMEOUT  SIGTERM 後等容器結束的秒數（預設 10）
#   RUNTIME_BOOT_KEEP_IMAGE=1  收尾時保留這次 build 的 image
#   RUNTIME_BOOT_REPO_ROOT     repo 根目錄（預設由本檔位置推得）
#
# Exit 0 = runtime 照部署方式起來、撐住、回對的頁面、值正確、收到 SIGTERM 會
# 結束。1 = 其中一項不成立，或輸入讀不懂。
set -euo pipefail

readonly TAG="[runtime-boot]"
readonly SERVICE="runtime"

repo_root="${RUNTIME_BOOT_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
settle_s="${RUNTIME_BOOT_SETTLE:-20}"
poll_s="${RUNTIME_BOOT_POLL:-2}"
http_wait_s="${RUNTIME_BOOT_HTTP_WAIT:-30}"
stop_timeout_s="${RUNTIME_BOOT_STOP_TIMEOUT:-10}"
busy_port=5199
project="${RUNTIME_BOOT_PROJECT:-owv-runtime-boot-${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-$$}}"

setup_toml="${repo_root}/setup.toml"
env_generated="${repo_root}/.env.generated"
backup_dir=""
started=false
image_ref=""
cid=""
busy_squatter=""
busy_target=""

declare -A expected=()

log() {
  echo "${TAG} $*"
}

fail() {
  echo "${TAG} FAIL: $*" >&2
  exit 1
}

fail_busy_port() {
  if [[ -n "${busy_target}" ]]; then
    docker logs "${busy_target}" >&2 || true
  fi
  fail "busy port ${busy_port}: $*"
}

# parse_environment <setup.toml> [override] -- 把 [environment] 的 env_N
# 讀進 expected。指定 override 時，輸出改寫的 TOML 並記下改寫後的值。
#
# 只收 `env_` 開頭的鍵，和 base 的 setup.sh 一樣（其他鍵 setup.sh 也是丟掉）。
# 值必須是 TOML 的單行字串（"..." 或 '...'），內容是 KEY=VALUE。讀不懂就拒絕，
# 不猜：一個猜錯的預期值會讓錯的部署通過。
parse_environment() {
  local file="$1" override="${2:-}" media_port="${3:-}"
  local line newline section="" key raw value rest pair name
  local -i lineno=0 found=0
  local re_section='^[[:space:]]*\[\[?([^]]*)\]\]?[[:space:]]*(#.*)?$'
  local re_literal="^'([^']*)'(.*)\$"

  [[ -r "${file}" ]] || fail "cannot read ${file}"
  while
    newline=$'\n'
    IFS= read -r line || { newline=""; [[ -n "${line}" ]]; }
  do
    lineno+=1
    if [[ "${line}" =~ ${re_section} ]]; then
      section="${BASH_REMATCH[1]}"
    fi
    if [[ "${section}" != "environment" ]] \
      || [[ ! "${line}" =~ ^[[:space:]]*(env_[A-Za-z0-9_-]*)[[:space:]]*=[[:space:]]*(.*)$ ]]; then
      if [[ -n "${override}" ]]; then
        printf '%s%s' "${line}" "${newline}"
      fi
      continue
    fi
    key="${BASH_REMATCH[1]}"
    raw="${BASH_REMATCH[2]}"
    value=""
    rest=""
    if [[ "${raw}" == \'* ]]; then
      # literal string：到下一個 ' 為止，沒有跳脫。
      if [[ "${raw}" =~ ${re_literal} ]]; then
        value="${BASH_REMATCH[1]}"
        rest="${BASH_REMATCH[2]}"
      else
        fail "setup.toml:${lineno}: ${key} is not a closed TOML string: ${raw}"
      fi
    elif [[ "${raw}" == \"* ]]; then
      # basic string：只接受 \" 與 \\ 兩種跳脫，其他的拒絕。
      local -i i=1 closed=0
      local char
      while (( i < ${#raw} )); do
        char="${raw:i:1}"
        if [[ "${char}" == "\\" ]]; then
          case "${raw:i+1:1}" in
            '"' | '\') value+="${raw:i+1:1}" ;;
            *) fail "setup.toml:${lineno}: ${key} uses an escape this check does not read: ${raw}" ;;
          esac
          i+=2
          continue
        fi
        if [[ "${char}" == '"' ]]; then
          closed=1
          rest="${raw:i+1}"
          break
        fi
        value+="${char}"
        i+=1
      done
      (( closed )) \
        || fail "setup.toml:${lineno}: ${key} is not a closed TOML string: ${raw}"
    else
      fail "setup.toml:${lineno}: ${key} is not a TOML string (write it as ${key} = \"KEY=VALUE\"): ${raw}"
    fi
    [[ "${rest}" =~ ^[[:space:]]*(#.*)?$ ]] \
      || fail "setup.toml:${lineno}: unexpected text after ${key}'s value: ${rest}"
    pair="${value}"
    [[ "${pair}" == *=* ]] \
      || fail "setup.toml:${lineno}: ${key} = \"${pair}\" is not KEY=VALUE"
    name="${pair%%=*}"
    [[ "${name}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] \
      || fail "setup.toml:${lineno}: ${key} names '${name}', which is not an environment variable name"
    value="${pair#*=}"
    if [[ -n "${override}" ]]; then
      case "${name}" in
        SIGNALING_SERVER) value="203.0.113.7" ;;
        SIGNALING_PORT) value="49123" ;;
        SIGNALING_PROTOCOL) value="wss" ;;
        MEDIA_PORT) value="${media_port}" ;;
        SERVE_PORT)
          case "${value}" in
            tcp://*) value="${value%:*}:5199" ;;
            *) value="5199" ;;
          esac
          ;;
        *) value+="-runtime-boot" ;;
      esac
      pair="${name}=${value}"
      pair=${pair//\\/'\\'}
      pair=${pair//\"/'\"'}
      printf '%s = "%s"%s%s' "${key}" "${pair}" "${rest}" "${newline}"
    fi
    expected["${name}"]="${value}"
    found+=1
  done < "${file}"

  (( found > 0 )) \
    || fail "${file} has no env_N entries under [environment]; there is nothing to compare the container against"
}

print_expected() {
  local name
  for name in $(printf '%s\n' "${!expected[@]}" | sort); do
    printf '%s=%s\n' "${name}" "${expected[${name}]}"
  done
}

require_seconds() {
  local name="$1" value="$2"
  [[ "${value}" =~ ^[0-9]+$ ]] || fail "${name} must be a whole number of seconds, got '${value}'"
}

compose_smoke() {
  COMPOSE_PROFILES='*' docker compose -p "${project}" \
    --env-file "${env_generated}" \
    -f "${repo_root}/compose.yaml" "$@"
}

project_containers() {
  docker ps -aq \
    --filter "label=com.docker.compose.project=${project}" \
    --filter "label=com.docker.compose.service=${SERVICE}" 2>/dev/null || true
}

remove_busy_port_containers() {
  local busy_container
  for busy_container in "${busy_target}" "${busy_squatter}"; do
    if [[ -n "${busy_container}" ]]; then
      docker rm -f "${busy_container}" >/dev/null 2>&1 || true
    fi
  done
  busy_target=""
  busy_squatter=""
}

cleanup() {
  local rc=$?
  local leftover
  trap - EXIT
  if [[ "${started}" == true ]]; then
    remove_busy_port_containers
    log "teardown: down project ${project}"
    compose_smoke down -t 0 --remove-orphans >/dev/null 2>&1 || true
    leftover="$(project_containers)"
    if [[ -n "${leftover}" ]]; then
      # shellcheck disable=SC2086  # one id per word
      docker rm -f ${leftover} >/dev/null 2>&1 || true
      leftover="$(project_containers)"
    fi
    if [[ -n "${leftover}" ]]; then
      echo "${TAG} FAIL: containers of project ${project} are still there after teardown: ${leftover}" >&2
      rc=1
    fi
    if [[ -n "${image_ref}" && "${RUNTIME_BOOT_KEEP_IMAGE:-}" != "1" ]]; then
      docker image rm -f "${image_ref}" >/dev/null 2>&1 || true
    fi
  fi
  if [[ -n "${backup_dir}" ]]; then
    if [[ -f "${backup_dir}/setup.toml" ]]; then
      cp "${backup_dir}/setup.toml" "${setup_toml}"
    fi
    if [[ -f "${backup_dir}/env.generated" ]]; then
      cp "${backup_dir}/env.generated" "${env_generated}"
    fi
    rm -rf "${backup_dir}"
  fi
  exit "${rc}"
}

check_busy_port() {
  local state status="unknown" remaining busy_exit busy_logs
  local deadline

  busy_squatter="$(docker run -d --entrypoint node "${image_ref}" \
    -e "require('node:net').createServer().listen(${busy_port}, '127.0.0.1')")" \
    && [[ -n "${busy_squatter}" ]] \
    || fail_busy_port "could not start the squatter"

  deadline=$(( SECONDS + http_wait_s ))
  while (( (remaining = deadline - SECONDS) > 0 )); do
    if state="$(timeout "${remaining}" docker inspect -f '{{.State.Status}}' "${busy_squatter}" 2>/dev/null)"; then
      status="${state%% *}"
      [[ "${status}" == "running" ]] && break
    fi
    if (( deadline - SECONDS < poll_s )); then
      break
    fi
    sleep "${poll_s}"
  done
  [[ "${status}" == "running" ]] \
    || fail_busy_port "squatter is ${status} (expected running within ${http_wait_s}s)"
  sleep "${poll_s}"

  busy_target="$(docker run -d --restart=no --network "container:${busy_squatter}" \
    -e "SERVE_PORT=tcp://127.0.0.1:${busy_port}" "${image_ref}")" \
    && [[ -n "${busy_target}" ]] \
    || fail_busy_port "could not start the runtime"
  if (( stop_timeout_s == 0 )) \
    || ! busy_exit="$(timeout "${stop_timeout_s}" docker wait "${busy_target}")"; then
    fail_busy_port "could not confirm the runtime exited within ${stop_timeout_s}s"
  fi
  [[ "${busy_exit}" =~ ^[0-9]+$ && ! "${busy_exit}" =~ ^0*(0|143)$ ]] \
    || fail_busy_port "unexpected runtime exit code '${busy_exit}'"

  busy_logs="$(docker logs "${busy_target}" 2>&1)" \
    || fail_busy_port "could not read runtime logs"
  awk -v port="${busy_port}" 'index($0, "EADDRINUSE") && index($0, port) { found=1 } END { exit !found }' \
    <<< "${busy_logs}" \
    || fail_busy_port "runtime logs have no EADDRINUSE line containing port ${busy_port}"
  awk 'index($0, "Accepting connections") { exit 1 }' <<< "${busy_logs}" \
    || fail_busy_port "runtime logs contain a successful startup message"
  state="$(docker inspect -f '{{.RestartCount}}' "${busy_target}")" \
    || fail_busy_port "could not inspect the runtime restart count"
  [[ "${state##* }" == "0" ]] \
    || fail_busy_port "runtime RestartCount=${state##* } (expected 0)"

  log "busy port: ${busy_port}, runtime exit code ${busy_exit}"
}

# set_generated <KEY> <VALUE> -- 改 .env.generated 裡的一個鍵（run.sh 從這裡
# 讀 PROJECT_NAME，compose 從這裡讀 DOCKER_HUB_USER 組 image 名稱）。
set_generated() {
  local key="$1" value="$2"
  if grep -q "^${key}=" "${env_generated}"; then
    sed -i "s|^${key}=.*|${key}=${value}|" "${env_generated}"
  else
    printf '%s=%s\n' "${key}" "${value}" >> "${env_generated}"
  fi
}

generated_value() {
  sed -n "s/^$1=//p" "${env_generated}" | tail -n 1
}

# check_up -- 一次檢查：State.Status 必須是 running，RestartCount 必須是 0。
check_up() {
  local state status restarts
  state="$(docker inspect -f '{{.State.Status}} {{.RestartCount}}' "${cid}" 2>/dev/null)" \
    || fail "cannot inspect container ${cid}"
  status="${state%% *}"
  restarts="${state##* }"
  [[ "${status}" == "running" ]] \
    || fail "runtime container is ${status} (expected running), RestartCount=${restarts}"
  [[ "${restarts}" == "0" ]] \
    || fail "runtime container restarted: RestartCount=${restarts} (expected 0)"
}

# serve_address <SERVE_PORT value> -- curl 要連的 host:port。entrypoint 接受
# 純 port 與 tcp://<host>:<port> 兩種寫法；0.0.0.0 從 host 看是 127.0.0.1。
serve_address() {
  local value="$1" host port
  case "${value}" in
    tcp://*)
      value="${value#tcp://}"
      host="${value%:*}"
      port="${value##*:}"
      [[ "${host}" == "0.0.0.0" || -z "${host}" ]] && host="127.0.0.1"
      ;;
    *)
      host="127.0.0.1"
      port="${value}"
      ;;
  esac
  [[ "${port}" =~ ^[0-9]+$ ]] || return 1
  printf '%s:%s\n' "${host}" "${port}"
}

apply_setup() {
  parse_environment "${backup_dir}/setup.toml" override "$1" > "${backup_dir}/setup.override.toml"
  cat "${backup_dir}/setup.override.toml" > "${setup_toml}"

  log "expected environment (from setup.toml [environment]):"
  print_expected | sed "s/^/${TAG}   /"

  log "setup: ./script/setup.sh apply"
  ( cd "${repo_root}" && ./script/setup.sh apply ) \
    || fail "./script/setup.sh apply exited $?"
  [[ -f "${env_generated}" ]] || fail "setup.sh did not write ${env_generated}"
  if [[ ! -f "${backup_dir}/env.generated" ]]; then
    cp "${env_generated}" "${backup_dir}/env.generated"
  fi

  set_generated PROJECT_NAME "${project}"
  sed -i '/^PROJECT_NAME_PENDING=/d' "${env_generated}"
  set_generated DOCKER_HUB_USER "${project}"
  if [[ -n "${GITHUB_WORKSPACE:-}" ]]; then
    set_generated WS_PATH "${GITHUB_WORKSPACE}"
  fi
}

boot_and_check() {
  local serve_port="${expected[SERVE_PORT]-}"
  local image_env kv name address rc elapsed index want body waited actual
  local assets slot anchor anchor_regex probe_out status
  local -a mismatch
  image_env="$(docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "${image_ref}" 2>/dev/null)" \
    || fail "cannot read Config.Env of image ${image_ref}"
  while IFS= read -r kv; do
    [[ "${kv}" == *=* ]] || continue
    name="${kv%%=*}"
    [[ -n "${expected[${name}]+x}" ]] || continue
    if [[ "${kv#*=}" == "${expected[${name}]}" ]]; then
      fail "${name}: the override '${expected[${name}]}' equals the image default; the comparison could not tell setup.toml from the image"
    fi
  done <<< "${image_env}"

  if [[ -n "${serve_port}" ]]; then
    address="$(serve_address "${serve_port}")" \
      || fail "SERVE_PORT='${serve_port}' in setup.toml is not a port or tcp://<host>:<port>"
    if curl -s -o /dev/null --max-time 2 "http://${address}/" >/dev/null 2>&1; then
      fail "something is already answering on ${address} before the runtime started; refusing to measure another service"
    fi
  fi

  log "run: ./script/run.sh -t ${SERVICE} -d (project ${project})"
  rc=0
  ( cd "${repo_root}" && QUIET=1 ./script/run.sh -t "${SERVICE}" -d ) || rc=$?
  (( rc == 0 )) || fail "run.sh -t ${SERVICE} -d exited ${rc}"

  cid="$(project_containers | head -n 1)"
  [[ -n "${cid}" ]] || fail "no runtime container found in project ${project}"

  log "settle window ${settle_s}s (poll ${poll_s}s)"
  elapsed=0
  check_up
  while (( elapsed < settle_s )); do
    sleep "${poll_s}"
    elapsed=$(( elapsed + poll_s ))
    check_up
  done

  [[ -n "${serve_port}" ]] \
    || serve_port="$(docker exec "${cid}" printenv SERVE_PORT 2>/dev/null)" \
    || fail "SERVE_PORT is set neither in setup.toml nor in the container"
  [[ -n "${serve_port}" ]] \
    || fail "SERVE_PORT is empty; the runtime has no port to serve on"
  address="$(serve_address "${serve_port}")" \
    || fail "SERVE_PORT='${serve_port}' is not a port or tcp://<host>:<port>"
  index="/app/stream-only/dist/index.html"
  want="$(docker exec "${cid}" cat "${index}" 2>/dev/null)" \
    || fail "cannot read ${index} inside the container"
  [[ -n "${want}" ]] || fail "${index} is empty"

  log "http: GET http://${address}/ (up to ${http_wait_s}s)"
  body=""
  waited=0
  until body="$(curl -fsS --max-time 5 "http://${address}/" 2>/dev/null)"; do
    if (( waited >= http_wait_s )); then
      fail "nothing answered HTTP 200 on ${address} within ${http_wait_s}s"
    fi
    sleep 1
    waited=$(( waited + 1 ))
  done
  if [[ "${body}" != "${want}" ]]; then
    fail "${address} answered 200 but the body is not ${index}"
  fi
  check_up

  log "environment: compare the container with setup.toml [environment]"
  mismatch=()
  for name in $(printf '%s\n' "${!expected[@]}" | sort); do
    if ! actual="$(docker exec "${cid}" printenv "${name}" 2>/dev/null)"; then
      mismatch+=("${name}: setup.toml has '${expected[${name}]}', the container does not have it at all")
      continue
    fi
    if [[ "${actual}" != "${expected[${name}]}" ]]; then
      mismatch+=("${name}: setup.toml has '${expected[${name}]}', the container has '${actual}'")
    fi
  done
  if (( ${#mismatch[@]} > 0 )); then
    printf '%s   %s\n' "${TAG}" "${mismatch[@]}" >&2
    fail "the container's environment differs from setup.toml [environment] (a .env.local override on this machine also shows up here)"
  fi

  assets="/app/stream-only/dist/assets"
  want="${expected[MEDIA_PORT]:-null}"
  log "bundle: media slot must render as ${want}"
  slot="$(docker exec "${cid}" grep -rhoE '.{0,48}[A-Za-z_$][A-Za-z0-9_$]*="__OWV_MEDIA_PORT__"' \
    "${assets}" --include='*.js.tmpl' | head -n 1 || true)"
  [[ -n "${slot}" ]] \
    || fail "media slot: cannot locate the __OWV_MEDIA_PORT__ slot in the *.js.tmpl templates"
  anchor="${slot%\"__OWV_MEDIA_PORT__\"}"
  anchor="${anchor//__OWV_SERVER__/${expected[SIGNALING_SERVER]:-127.0.0.1}}"
  anchor="${anchor//\"__OWV_PORT__\"/${expected[SIGNALING_PORT]:-49100}}"
  anchor="${anchor//__OWV_SIGNALING_PROTOCOL__/${expected[SIGNALING_PROTOCOL]}}"
  if (( ${#anchor} > 16 )); then
    anchor="${anchor: -16}"
  fi
  anchor_regex="$(sed 's/[][\\.^$*+?(){}|]/\\&/g' <<< "${anchor}")"
  slot="$(docker exec "${cid}" grep -rhoE --include='*.js' -- "${anchor_regex}[^,;)}]*" \
    "${assets}" | head -n 1 || true)"
  actual="${slot#"${anchor}"}"
  [[ -n "${slot}" && "${actual}" == "${want}" ]] \
    || fail "media slot: the rendered bundle has '${actual}', expected '${want}'"
  if docker exec "${cid}" grep -rqF "__OWV_MEDIA_PORT__" "${assets}" --include='*.js'; then
    fail "media slot: __OWV_MEDIA_PORT__ is still in the rendered *.js"
  fi

  log "parentage: serve must be a direct child of the init on port ${address##*:}"
  probe_out="$(docker exec -i "${cid}" bash -s -- "${address##*:}" \
    < "$(dirname "${BASH_SOURCE[0]}")/serve_parentage.sh" 2>&1)" \
    || fail "serve is not a direct child of the init: ${probe_out}"

  log "SIGTERM: container must exit within ${stop_timeout_s}s"
  docker kill --signal TERM "${cid}" >/dev/null \
    || fail "docker kill --signal TERM ${cid} failed"
  waited=0
  while :; do
    status="$(docker inspect -f '{{.State.Status}} {{.RestartCount}}' "${cid}" 2>/dev/null)" \
      || fail "cannot inspect container ${cid} after SIGTERM"
    status="${status%% *}"
    [[ "${status}" == "exited" ]] && break
    if (( waited >= stop_timeout_s )); then
      fail "runtime container is still ${status} ${stop_timeout_s}s after SIGTERM"
    fi
    sleep 1
    waited=$(( waited + 1 ))
  done

  log "runtime stayed running with RestartCount=0 for ${settle_s}s, served ${index} on ${address}, matched setup.toml [environment], and exited on SIGTERM"
}

# ---------------------------------------------------------------- 輸入 --
parse_environment "${setup_toml}"
for name in SIGNALING_SERVER SIGNALING_PORT SIGNALING_PROTOCOL; do
  [[ -n "${expected[${name}]+x}" ]] \
    || fail "${setup_toml} has no ${name} entry under [environment]"
done
if [[ "${1:-}" == "--print-expected-env" ]]; then
  print_expected
  exit 0
fi
[[ $# -eq 0 ]] || fail "unknown argument: $1"
[[ -n "${expected[MEDIA_PORT]+x}" ]] \
  || fail "${setup_toml} has no MEDIA_PORT entry under [environment]"

require_seconds RUNTIME_BOOT_SETTLE "${settle_s}"
require_seconds RUNTIME_BOOT_POLL "${poll_s}"
require_seconds RUNTIME_BOOT_HTTP_WAIT "${http_wait_s}"
require_seconds RUNTIME_BOOT_STOP_TIMEOUT "${stop_timeout_s}"
(( poll_s > 0 )) || fail "RUNTIME_BOOT_POLL must be at least 1"
# compose 的 project 名稱規則（小寫英數、-、_，英數開頭）。這個名稱同時是
# image 的 DOCKER_HUB_USER，也是收尾 down 的對象，所以不合法就不往下走。
[[ "${project}" =~ ^[a-z0-9][a-z0-9_-]*$ ]] \
  || fail "compose project name '${project}' is not valid (lowercase letters, digits, '-', '_')"

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
backup_dir="$(mktemp -d)"
cp "${setup_toml}" "${backup_dir}/setup.toml"
apply_setup ""
image_ref="${project}/$(generated_value IMAGE_NAME):${SERVICE}"

log "build: ./script/build.sh -t ${SERVICE} (image ${image_ref})"
started=true
( cd "${repo_root}" && ./script/build.sh -t "${SERVICE}" ) \
  || fail "./script/build.sh -t ${SERVICE} exited $?"

check_busy_port
boot_and_check

log "teardown: down project ${project} before the second boot"
remove_busy_port_containers
compose_smoke down -t 0 --remove-orphans \
  || fail "compose down failed for project ${project} before the second boot"
leftover="$(project_containers)"
[[ -z "${leftover}" ]] \
  || fail "containers of project ${project} are still there after teardown: ${leftover}"

apply_setup 47998
boot_and_check

log "OK: both runtime boots passed (project ${project})"
