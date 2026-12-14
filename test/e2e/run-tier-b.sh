#!/usr/bin/env bash
#
# Tier B visual acceptance (#48) -- in-container runner.
#
# Runs INSIDE the Dockerfile `e2e-test` stage, but at container RUNTIME (not as a build RUN like
# run-in-image.sh): the assertion needs a live Kit producer in the producer's network namespace
# (joined via `--network container:<producer>`), which no `docker build` can reach. `e2e-test` is
# FROM runtime, so this container already carries BOTH the real served dist and Playwright +
# Chromium -- one container is the viewer AND the browser, which
# is also why nothing here has to cross a container boundary to reach the page.
#
# It:
#   1. renders the sentinel templates + serves /app/stream-only/dist through the
#      PRODUCTION entrypoint, pointed at the REAL producer (SIGNALING_SERVER /
#      SIGNALING_PORT) instead of the tier-1 dead host;
#   2. waits for the static server to answer;
#   3. runs ONLY the chromium-tier-b Playwright project;
#   4. tears the server down on every exit path.
#
# stream-only is the only app -- see the scope note in tier-b-visual.spec.ts.
#
# Required env (supplied by script/ci/tier_b_visual_e2e.sh):
#   SIGNALING_SERVER   producer host the viewer dials
#   SIGNALING_PORT     producer signaling port
# Optional env:
#   SERVE_PORT         static server port (default 5174)
#   OWV_ARTIFACT_DIR   writable dir for evidence (frame PNG, stats, traces)
#
# A non-zero Playwright exit is the acceptance failing, and propagates.
set -euo pipefail

E2E_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

MODE="stream-only"
SERVE_PORT="${SERVE_PORT:-5174}"
BASE_URL="http://127.0.0.1:${SERVE_PORT}"
SERVE_LOG="/tmp/serve-tier-b.log"

: "${SIGNALING_SERVER:?SIGNALING_SERVER is required (the producer host)}"
: "${SIGNALING_PORT:?SIGNALING_PORT is required (the producer signaling port)}"

server_pid=""
xvfb_pid=""
playwright_pid=""
settle_pid=""
XVFB_FD_FILE=""

stop_xvfb() {
  if [ -n "${xvfb_pid}" ]; then
    kill "${xvfb_pid}" 2>/dev/null || true
    wait "${xvfb_pid}" 2>/dev/null || true
    xvfb_pid=""
  fi
}

stop_server() {
  if [ -n "${settle_pid}" ]; then
    kill "${settle_pid}" 2>/dev/null || true
    wait "${settle_pid}" 2>/dev/null || true
  fi
  if [ -n "${playwright_pid}" ]; then
    kill -TERM -- "-${playwright_pid}" 2>/dev/null || true
    wait "${playwright_pid}" 2>/dev/null || true
  fi
  stop_xvfb
  if [ -n "${XVFB_FD_FILE}" ]; then
    rm -f -- "${XVFB_FD_FILE}" || true
    XVFB_FD_FILE=""
  fi
  if [ -n "${server_pid}" ] && kill -0 "${server_pid}" 2>/dev/null; then
    kill "${server_pid}" 2>/dev/null || true
    wait "${server_pid}" 2>/dev/null || true
  fi
  server_pid=""
}
trap stop_server EXIT
trap 'exit 143' TERM
trap 'exit 130' INT

wait_for_port() {
  local url="$1"
  local _
  for _ in $(seq 1 60); do
    if curl -fsS "${url}" >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.5
  done
  echo "tier-b: server at ${url} never came up" >&2
  return 1
}

echo "=== tier-b: mode=${MODE} serve=${SERVE_PORT} producer=${SIGNALING_SERVER}:${SIGNALING_PORT} ==="

# MEDIA_PORT deliberately UNSET: it renders to the literal null, so the library
# negotiates media via SDP (D1). Pinning it here would assert a knob rather than
# a picture, and would have to agree with whatever the producer's Kit chose.
# The command is base's orchestrator, the image ENTRYPOINT (#77): it sources
# the bringup at /entrypoint.sh (which renders the bundle), then exec's serve.
env \
  SIGNALING_SERVER="${SIGNALING_SERVER}" \
  SIGNALING_PORT="${SIGNALING_PORT}" \
  SERVE_PORT="${SERVE_PORT}" \
  "${OWV_ENTRYPOINT:-/usr/local/lib/base/entrypoint.sh}" \
  serve -s "/app/${MODE}/dist" -l "${SERVE_PORT}" >"${SERVE_LOG}" 2>&1 &
server_pid="$!"

if ! wait_for_port "${BASE_URL}"; then
  cat "${SERVE_LOG}" >&2 || true
  exit 1
fi

XVFB_FD_FILE="$(mktemp)"
xvfb_screen="${OWV_XVFB_SCREEN:-1280x720}"
Xvfb -displayfd 3 -nolisten tcp -screen 0 "${xvfb_screen}x24" 3>"${XVFB_FD_FILE}" &
xvfb_pid="$!"

display_number=""
for ((attempt = 0; attempt <= 100; attempt++)); do
  if ! kill -0 "${xvfb_pid}" 2>/dev/null; then
    echo "tier-b: Xvfb exited before it was ready" >&2
    exit 1
  fi
  if IFS= read -r display_number <"${XVFB_FD_FILE}" && [ -n "${display_number}" ]; then
    break
  fi
  if [ "${attempt}" -eq 100 ]; then
    echo "tier-b: timed out waiting for Xvfb to report a display" >&2
    exit 1
  fi
  sleep 0.1
done

set -m
headed_rc=0
(
  cd "${E2E_DIR}"
  DISPLAY=":${display_number}" \
  OWV_XVFB_SCREEN="${xvfb_screen}" \
  OWV_BASE_URL="${BASE_URL}" \
  OWV_ARTIFACT_DIR="${OWV_ARTIFACT_DIR:-}" \
    exec npx playwright test --project=chromium-tier-b-headed
) &
playwright_pid="$!"
while kill -0 "${playwright_pid}" 2>/dev/null; do
  if ! kill -0 "${xvfb_pid}" 2>/dev/null; then
    headed_rc=1
    kill -TERM -- "-${playwright_pid}" 2>/dev/null || true
    break
  fi
  sleep 0.1
done
wait "${playwright_pid}" || headed_rc=$?
playwright_pid=""
stop_xvfb
if [ "${headed_rc}" -ne 0 ]; then
  echo "=== tier-b: headed run FAILED (playwright exit ${headed_rc}); continuing to the headless gate ===" >&2
fi

sleep "${OWV_HEADED_SETTLE_SECONDS:-5}" &
settle_pid="$!"
wait "${settle_pid}"
settle_pid=""

rc=0
(
  cd "${E2E_DIR}"
  unset DISPLAY
  OWV_BASE_URL="${BASE_URL}" \
  OWV_ARTIFACT_DIR="${OWV_ARTIFACT_DIR:-}" \
    exec npx playwright test --project=chromium-tier-b
) &
playwright_pid="$!"
wait "${playwright_pid}" || rc=$?
playwright_pid=""

if [ "${rc}" -ne 0 ]; then
  echo "=== tier-b: FAILED (playwright exit ${rc}); serve log follows ===" >&2
  tail -n 40 "${SERVE_LOG}" >&2 || true
  exit "${rc}"
fi

echo "=== tier-b: PASS -- a real browser rendered a real, non-black frame ==="
