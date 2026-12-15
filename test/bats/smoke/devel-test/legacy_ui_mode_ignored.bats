#!/usr/bin/env bats

STREAM_ASSETS="/app/stream-only/dist/assets"

ENTRYPOINT_CMD="$(awk '
  /^FROM / { in_devel = ($NF == "devel") }
  in_devel && /^ENTRYPOINT / { print; exit }
' /lint/Dockerfile | sed -E 's/^ENTRYPOINT \["([^"]+)".*/\1/')"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

@test "legacy VIEWER_UI_MODE environment variable is ignored (owv#154)" {
  local n=0 mode
  for mode in "stream-only" "usd-viewer" "bogus-mode" ""; do
    n=$((n + 1))
    VIEWER_UI_MODE="${mode}" SIGNALING_SERVER="10.9.8.${n}" \
      run "${ENTRYPOINT_CMD}" true
    assert_success
    run grep -rF "10.9.8.${n}" "${STREAM_ASSETS}/" --include="*.js"
    assert_success
  done
}
