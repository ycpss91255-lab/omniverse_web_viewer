#!/usr/bin/env bats
#
# owv#154: the serve-layer app selector (VIEWER_UI_MODE / host.yaml
# viewer.ui_mode) is gone; stream-only is the only app. A leftover setting
# from an old .env, compose file or host.yaml must not break boot and must not
# change what is served: it is silently ignored.
#
# Runs the real entrypoint (the one the image starts) as a child process and
# observes the exit code plus the rendered /app/stream-only/dist/assets/*.js.

STREAM_ASSETS="/app/stream-only/dist/assets"

ENTRYPOINT_CMD="$(awk '
  /^FROM / { in_devel = ($NF == "devel") }
  in_devel && /^ENTRYPOINT / { print; exit }
' /lint/Dockerfile | sed -E 's/^ENTRYPOINT \["([^"]+)".*/\1/')"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

teardown() {
  sudo rm -f /etc/host.yaml 2>/dev/null || true
}

# why: A retired knob must not fail a boot that is otherwise valid, whatever
# value or host.yaml spelling it carries, and stream-only is still rendered
@test "legacy VIEWER_UI_MODE and host.yaml viewer.ui_mode are ignored (owv#154)" {
  local n=0 mode
  # Environment variable: supported value, formerly-supported value, garbage, empty.
  for mode in "stream-only" "usd-viewer" "bogus-mode" ""; do
    n=$((n + 1))
    VIEWER_UI_MODE="${mode}" SIGNALING_SERVER="10.9.8.${n}" \
      run "${ENTRYPOINT_CMD}" true
    assert_success
    run grep -rF "10.9.8.${n}" "${STREAM_ASSETS}/" --include="*.js"
    assert_success
  done

  # host.yaml: quoted, bare value with trailing comment, garbage.
  local yaml
  for yaml in \
    'viewer:\n  ui_mode: "usd-viewer"\n' \
    'viewer:\n  ui_mode: usd-viewer  # old default\n' \
    'viewer:\n  ui_mode: "bogus-mode"\n'; do
    n=$((n + 1))
    printf "${yaml}" | sudo tee /etc/host.yaml >/dev/null
    VIEWER_UI_MODE="" SIGNALING_SERVER="10.9.8.${n}" \
      run "${ENTRYPOINT_CMD}" true
    assert_success
    run grep -rF "10.9.8.${n}" "${STREAM_ASSETS}/" --include="*.js"
    assert_success
  done
}
