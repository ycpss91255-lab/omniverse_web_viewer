#!/usr/bin/env bash
#
# Tier-1 browser config-dial e2e -- in-image gate runner.
#
# Runs inside the Dockerfile `e2e-test` stage (FROM runtime), so it exercises
# the REAL served dists at /app/<mode>/dist via the production entrypoint. For
# each viewer mode it:
#   1. renders the sentinel templates + serves the dist (the entrypoint does the
#      sed render, then exec's `serve`), using DISTINCTIVE test values so a stale
#      bundle would fail the dial assertion;
#   2. waits for the static server port to answer;
#   3. runs Playwright (Chromium, headless) with OWV_* env telling the spec what
#      to expect;
#   4. tears the server down.
# The two per-PR projects are named EXPLICITLY: the Tier B visual acceptance
# (#48, project chromium-tier-b) lives in the same directory but needs a real
# GPU producer, so it must never be picked up by this gate. See run-tier-b.sh.
# They are also run ONE PER INVOCATION rather than in a single multi-project
# selection, so Playwright's "No tests found" guard applies to each suite
# individually -- see the note above the loop in run_mode.
# A non-zero Playwright exit fails the build (RUN propagates the exit code).
#
# The entrypoint itself backgrounds nothing; it exec's the CMD. We therefore run
# `<entrypoint> serve ...` in the background here and capture its PID to stop it.
set -euo pipefail

# The image's ENTRYPOINT: base's orchestrator, which sources the repo bringup
# at /entrypoint.sh and then exec's its arguments (#77). Running /entrypoint.sh
# directly would render the bundle and return WITHOUT starting serve.
ENTRYPOINT="/usr/local/lib/base/entrypoint.sh"

E2E_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FLOOR_REPORT_DIR="/tmp/owv-floor-reports"

# Distinctive injected values -- chosen so they cannot collide with any baked
# default (127.0.0.1 / 49100), proving the rendered bundle, not a default, wins.
#
# TEST_SIGNALING_PORT USED TO BE 49100, i.e. exactly the default this comment
# claims it cannot collide with (Dockerfile ENV and entrypoint fallback
# both say 49100). The port assertion in
# config-dial.spec.ts therefore passed identically whether SIGNALING_PORT was
# honoured or the entrypoint had fallen back to its own default -- and no other
# per-PR test rendered a non-default port either, so a regression that dropped
# SIGNALING_PORT would have shipped on a green PR and been caught only by the
# nightly GPU job. 49177 cannot be a default of anything here.
TEST_SERVER="203.0.113.7"
TEST_SIGNALING_PORT="49177"
TEST_MEDIA_PORT="47998"

# The per-PR projects, named EXPLICITLY so the Tier B visual acceptance (#48,
# project chromium-tier-b) can share this directory without ever being picked
# up here. Run ONE AT A TIME -- see run_mode below for why that matters.
E2E_PROJECTS=(chromium chromium-loopback)

server_pid=""
signaling_pids=()
signaling_dir=""

wait_for_port() {
  local url="$1"
  local _
  for _ in $(seq 1 60); do
    if curl -fsS "${url}" >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.5
  done
  echo "e2e: server at ${url} never came up" >&2
  return 1
}

stop_server() {
  if [ -n "${server_pid}" ] && kill -0 "${server_pid}" 2>/dev/null; then
    kill "${server_pid}" 2>/dev/null || true
    wait "${server_pid}" 2>/dev/null || true
  fi
  server_pid=""
}

# run_mode <mode> <serve_port> [media_port]
# Renders + serves the given mode, then runs Playwright against it.
run_mode() {
  local mode="$1"
  local serve_port="$2"
  local media_port="${3:-}"
  local base_url="http://127.0.0.1:${serve_port}"

  echo "=== e2e: mode=${mode} port=${serve_port} media=${media_port:-<unset>} ==="

  # The entrypoint reads these env vars, renders /app/stream-only/dist/assets/*.js.tmpl,
  # then exec's the serve command we pass as args.
  local -a env_kv=(
    "SIGNALING_SERVER=${TEST_SERVER}"
    "SIGNALING_PORT=${TEST_SIGNALING_PORT}"
    "SERVE_PORT=${serve_port}"
  )
  if [ -n "${media_port}" ]; then
    env_kv+=("MEDIA_PORT=${media_port}")
  fi

  env "${env_kv[@]}" "${ENTRYPOINT}" \
    serve -s "/app/${mode}/dist" -l "${serve_port}" >/tmp/serve-"${mode}".log 2>&1 &
  server_pid="$!"

  if ! wait_for_port "${base_url}"; then
    cat /tmp/serve-"${mode}".log >&2 || true
    stop_server
    return 1
  fi

  # ONE PROJECT PER INVOCATION, deliberately. Playwright's "No tests found"
  # guard is evaluated over the WHOLE selection, so
  # `--project=chromium --project=chromium-loopback` in a single run is silent
  # about a project that matched zero spec files: verified against the pinned
  # @playwright/test 1.62.1, selecting the loopback project ALONE with its spec
  # absent gives `Error: No tests found` and exit 1, while selecting both gives
  # `1 skipped` and exit 0. Renaming or losing a spec file would therefore drop
  # it from the per-PR gate while this script still printed
  # `=== e2e: all modes passed ===`. Selecting one project at a time puts each
  # suite back under that guard individually.
  local rc=0
  local project
  for project in "${E2E_PROJECTS[@]}"; do
    (
      cd "${E2E_DIR}"
      OWV_BASE_URL="${base_url}" \
      OWV_EXPECT_SERVER="${TEST_SERVER}" \
      OWV_EXPECT_PORT="${TEST_SIGNALING_PORT}" \
      OWV_EXPECT_MEDIA="${media_port}" \
      PLAYWRIGHT_JSON_OUTPUT_FILE="${FLOOR_REPORT_DIR}/playwright-${project}.json" \
        npx playwright test --project="${project}" --reporter=list,json
    ) || rc=$?
    if [ "${rc}" -ne 0 ]; then
      break
    fi
  done

  stop_server
  return "${rc}"
}

stop_all() {
  stop_server
  local pid
  for pid in "${signaling_pids[@]}"; do
    kill "${pid}" 2>/dev/null || true
  done
  for pid in "${signaling_pids[@]}"; do
    wait "${pid}" 2>/dev/null || true
  done
  signaling_pids=()
  if [ -n "${signaling_dir}" ]; then
    rm -rf -- "${signaling_dir}"
    signaling_dir=""
  fi
}

start_signaling_cases() {
  signaling_dir="$(mktemp -d /tmp/owv-signaling.XXXXXX)"
  local name host protocol port copy base_url log_file
  local cases_json="{"
  while read -r name host protocol port; do
    copy="${signaling_dir}/${name}"
    base_url="http://127.0.0.1:${port}"
    log_file="/tmp/serve-signaling-${port}.log"

    env SIGNALING_SERVER="${host}" SIGNALING_PROTOCOL="${protocol}" \
      SIGNALING_PORT="${TEST_SIGNALING_PORT}" MEDIA_PORT="${TEST_MEDIA_PORT}" \
      SERVE_PORT="${port}" "${ENTRYPOINT}" true
    cp -a /app/stream-only/dist "${copy}"
    serve -s "${copy}" -l "${port}" >"${log_file}" 2>&1 &
    signaling_pids+=("$!")

    if ! wait_for_port "${base_url}"; then
      cat "${log_file}" >&2 || true
      return 1
    fi
    cases_json+="\"${name}\":\"${base_url}\","
  done <<EOF
localhost-ws localhost ws 5175
localhost-wss localhost wss 5176
ipv4-ws ${TEST_SERVER} ws 5177
ipv4-wss ${TEST_SERVER} wss 5178
hostname-wss kit.example.test wss 5179
EOF
  export OWV_SIGNALING_CASES="${cases_json%,}}"
}

trap stop_all EXIT
mkdir -p "${FLOOR_REPORT_DIR}"

# Tier B 的 spec 只在 GPU host 上執行，但它能不能被「載入」不需要 GPU。
# #88 把門檻值抽到 script/ci/visual_thresholds.json 之後，spec 在 e2e-test
# image 裡根本載入不了（檔案沒複製進來、import 也少了 JSON 的 import
# attribute），而 per-PR 這裡刻意不選 chromium-tier-b，所以沒有任何 PR 看到
# 錯誤；它只在每晚的 GPU job 裡紅了兩個多月。`--list` 會載入每一個 spec 檔、
# 不執行任何測試、也不開瀏覽器，所以載入錯誤在這裡就會讓 build 失敗。
echo "=== e2e: load check for the GPU-only Tier B spec (no run) ==="
(
  cd "${E2E_DIR}"
  PLAYWRIGHT_JSON_OUTPUT_FILE="${FLOOR_REPORT_DIR}/playwright-chromium-tier-b.json" \
    npx playwright test --list --project=chromium-tier-b --reporter=json
  npx playwright test --list --project=chromium-tier-b-headed
)

echo "=== e2e: Playwright Tier B project settings check ==="
(
  cd "${E2E_DIR}"
  node --test playwright-projects.check.mjs
)

echo "=== e2e: Tier B window capture check ==="
(
  cd "${E2E_DIR}"
  node --test tier-b-window-capture.check.mjs
)

start_signaling_cases

# stream-only, with MEDIA_PORT pinned (D1: asserts the media knob round-trips).
run_mode "stream-only" 5174 "${TEST_MEDIA_PORT}"
stop_all

echo "=== e2e: all modes passed ==="
