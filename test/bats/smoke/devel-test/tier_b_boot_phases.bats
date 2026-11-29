#!/usr/bin/env bats
#
# Tier B boot phases (#147): script/ci/tier_b_boot_phases.sh, the parser the
# Tier B driver uses to split the producer's boot into phases.
#
# The driver used to measure ONE span, producer start -> scene ready, under one
# 900 s budget. That span mixes the container starting, Kit loading, the GPU
# driver compiling the RTX pipeline on a cold cache (106-119 s measured by
# isaac, isaac#529), the stream server coming up and the scene being built, so
# a slow run could not say where the time went and a slow container start ate
# the budget meant for Kit. The driver now reads timestamps out of the
# producer's `docker logs --timestamps` capture and the acceptance spec's
# output; these cases check that reading.
#
# Nothing here is a GPU, Kit or docker daemon. Where a case needs a line the
# real producer prints, it takes the line from the code that prints it (the
# scene's own `_ready_line()`, a real `toISOString()`), not from a copy typed
# into the test. Expected epoch values are computed with python's calendar
# module from the date's components, i.e. not by the `date` parse under test.
#
# The library is copied into the image at /ci/ by the `devel-test` stage, the
# scene at /e2e-producer/ and the acceptance spec at /tier-b-spec/.

LIB="/ci/tier_b_boot_phases.sh"
SCENE="/e2e-producer/tier_b_producer.py"
SPEC="/tier-b-spec/tier-b-visual.spec.ts"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
  TMP="${BATS_TEST_TMPDIR:-$(mktemp -d)}"
  # shellcheck source=/dev/null
  source "${LIB}"
}

# _epoch_ms Y M D h m s ms -- epoch milliseconds of that UTC instant, by
# calendar.timegm, so the expectation never comes from the parser it checks.
_epoch_ms() {
  python3 -c 'import calendar, sys
y, mo, d, h, mi, s, ms = (int(v) for v in sys.argv[1:])
print(calendar.timegm((y, mo, d, h, mi, s)) * 1000 + ms)' "$@"
}

# _ready_line PORT PUBLIC_IP -- the scene-ready line exactly as the scene
# builds it, from the scene's own function.
_ready_line() {
  python3 -c "import importlib.util, sys
spec = importlib.util.spec_from_file_location('p', sys.argv[1])
p = importlib.util.module_from_spec(spec)
spec.loader.exec_module(p)
print(p._ready_line(int(sys.argv[2]), sys.argv[3]))" "${SCENE}" "$1" "$2"
}

# _scene_const NAME -- one of the scene's own module constants (the boot
# lines it prints), read from the scene rather than typed in here.
_scene_const() {
  python3 -c "import importlib.util, sys
spec = importlib.util.spec_from_file_location('p', sys.argv[1])
p = importlib.util.module_from_spec(spec)
spec.loader.exec_module(p)
print(getattr(p, sys.argv[2]))" "${SCENE}" "$1"
}

# why: `docker logs --timestamps` prints Go's RFC3339Nano, which keeps nine
# fraction digits but TRIMS trailing zeros -- so the same log carries
# `.123456789Z`, `.5Z` and, on a whole second, no fraction at all. All three
# are one instant format and must read as such
@test "tier_b_boot_phases: docker's timestamp spellings all parse to the right instant" {
  run tbp_to_ms "2026-11-29T02:57:38.123456789Z"
  assert_success
  assert_output "$(_epoch_ms 2026 11 29 2 57 38 123)"

  run tbp_to_ms "2026-11-29T02:57:38.5Z"
  assert_success
  assert_output "$(_epoch_ms 2026 11 29 2 57 38 500)"

  run tbp_to_ms "2026-11-29T02:57:38Z"
  assert_success
  assert_output "$(_epoch_ms 2026 11 29 2 57 38 0)"
}

# why: The browser's first-frame time comes from the acceptance spec's
# `new Date().toISOString()`, a different writer with its own spelling (three
# fraction digits); it is produced here by a real JS engine, not typed in
@test "tier_b_boot_phases: a JavaScript toISOString() parses" {
  local iso
  iso="$(node -e 'console.log(new Date(Date.UTC(2026, 10, 29, 2, 59, 54, 991)).toISOString())')"
  run tbp_to_ms "${iso}"
  assert_success
  assert_output "$(_epoch_ms 2026 11 29 2 59 54 991)"
}

# why: Only a UTC timestamp is a timestamp. A log line with no timestamp in
# front (what `docker logs` without --timestamps gives) or a zone-less time
# must be reported as unreadable, never read as some other instant
@test "tier_b_boot_phases: what is not a UTC timestamp is refused" {
  run tbp_to_ms "[PRODUCER]"
  assert_failure
  run tbp_to_ms "2026-11-29 02:57:38"
  assert_failure
  run tbp_to_ms "2026-11-29T02:57:38+08:00"
  assert_failure
  run tbp_to_ms ""
  assert_failure
}

# why: Kit's start is the scene's own first line (START_MARKER), printed
# before Kit is imported -- not merely the first line of the capture, which
# can be a launcher's noise or, when the capture itself failed, docker's own
# error text. A line before it does not move the boundary
@test "tier_b_boot_phases: Kit's start is the scene's start line, not the first line" {
  local start
  start="$(_scene_const START_MARKER)"
  [ -n "${start}" ]
  printf '%s\n' \
    "2026-11-29T02:57:40.9Z some launcher line" \
    "2026-11-29T02:57:41.250000001Z ${start}" \
    "2026-11-29T02:58:20Z something later" \
    >"${TMP}/producer.log"

  run tbp_line_ms "${TMP}/producer.log" "${start}"
  assert_success
  assert_output "$(_epoch_ms 2026 11 29 2 57 41 250)"
}

# why: An empty capture, a missing one, or one without the scene's start
# line has no Kit start, which is what keeps the driver in the container phase
@test "tier_b_boot_phases: no start line means no Kit start" {
  local start
  start="$(_scene_const START_MARKER)"
  : >"${TMP}/producer.log"
  run tbp_line_ms "${TMP}/producer.log" "${start}"
  assert_failure
  run tbp_line_ms "${TMP}/no-such.log" "${start}"
  assert_failure
  printf '%s\n' "Error response from daemon: dial unix /var/run/docker.sock" \
    >"${TMP}/daemon-error.log"
  run tbp_line_ms "${TMP}/daemon-error.log" "${start}"
  assert_failure
}

# why: SimulationApp returning is the end of Kit's own boot (extensions,
# renderer, the cold-cache RTX compile); the scene prints APP_READY_MARKER
# right then, and that is the point that splits Kit's boot from the scene
@test "tier_b_boot_phases: the app-ready point is the scene's app line" {
  local app
  app="$(_scene_const APP_READY_MARKER)"
  [ -n "${app}" ]
  printf '%s\n' \
    "2026-11-29T02:57:41Z $(_scene_const START_MARKER)" \
    "2026-11-29T02:59:38.75Z ${app}" \
    >"${TMP}/producer.log"

  run tbp_line_ms "${TMP}/producer.log" "${app}"
  assert_success
  assert_output "$(_epoch_ms 2026 11 29 2 59 38 750)"
}

# why: Kit's stream server line changed between Kit generations: Kit 110
# (Isaac Sim 6.x) logs `Started primary stream server on signal port N`
# (isaac script/ci/stream_smoke.sh, isaac#291), Kit 107 logged `Streaming
# server started.` (this repo's own measurement, the driver's READY_MARKER
# note). Either is the stream server point
@test "tier_b_boot_phases: the stream server point is either Kit generation's line" {
  printf '%s\n' \
    "2026-11-29T02:57:41Z booting" \
    "2026-11-29T02:58:12.4Z [Info] [omni.kit.livestream.app] Started primary stream server on signal port 49399" \
    >"${TMP}/kit110.log"
  printf '%s\n' \
    "2026-11-29T02:57:41Z booting" \
    "2026-11-29T02:57:55Z Streaming server started." \
    >"${TMP}/kit107.log"

  run tbp_stream_server_ms "${TMP}/kit110.log"
  assert_success
  assert_output "$(_epoch_ms 2026 11 29 2 58 12 400)"

  run tbp_stream_server_ms "${TMP}/kit107.log"
  assert_success
  assert_output "$(_epoch_ms 2026 11 29 2 57 55 0)"
}

# why: The scene-ready time is the line the scene prints, located by the
# driver's READY_MARKER -- with the port and address the scene appends, in
# both forms it appends them (an explicit address and the container's own)
@test "tier_b_boot_phases: the scene's ready line is found by its marker, both forms" {
  local marker='[PRODUCER] empty lit stage streaming'
  printf '%s\n' \
    "2026-11-29T02:57:41Z booting" \
    "2026-11-29T02:59:50.330000000Z $(_ready_line 49399 127.0.0.1)" \
    >"${TMP}/a.log"
  printf '%s\n' \
    "2026-11-29T03:00:01.5Z booting" \
    "2026-11-29T03:02:12.25Z $(_ready_line 49100 '')" \
    >"${TMP}/b.log"

  run tbp_line_ms "${TMP}/a.log" "${marker}"
  assert_success
  assert_output "$(_epoch_ms 2026 11 29 2 59 50 330)"

  run tbp_line_ms "${TMP}/b.log" "${marker}"
  assert_success
  assert_output "$(_epoch_ms 2026 11 29 3 2 12 250)"
}

# why: A marker that never appeared is not found -- the driver must not read
# "absent" as some time, or a phase would be reported that never happened
@test "tier_b_boot_phases: a marker that is not in the capture is not found" {
  printf '%s\n' "2026-11-29T02:57:41Z booting" >"${TMP}/producer.log"
  run tbp_stream_server_ms "${TMP}/producer.log"
  assert_failure
  run tbp_line_ms "${TMP}/producer.log" "$(_scene_const APP_READY_MARKER)"
  assert_failure
}

# why: The browser's first picture is a line the acceptance spec prints; the
# driver reads it back out of the viewer's output, where Playwright's
# reporter may carry it with a trailing carriage return
@test "tier_b_boot_phases: the spec's first-frame line is read back from the viewer output" {
  printf '%s\n' \
    "[tier-b] sample: {}" \
    "${TBP_FIRST_FRAME_PREFIX}2026-11-29T02:59:54.991Z" \
    >"${TMP}/viewer.log"
  printf '%s\r\n' "${TBP_FIRST_FRAME_PREFIX}2026-11-29T03:15:52.8Z" >"${TMP}/viewer-crlf.log"

  run tbp_first_frame_ms "${TMP}/viewer.log"
  assert_success
  assert_output "$(_epoch_ms 2026 11 29 2 59 54 991)"

  run tbp_first_frame_ms "${TMP}/viewer-crlf.log"
  assert_success
  assert_output "$(_epoch_ms 2026 11 29 3 15 52 800)"
}

# why: The parser and the line it parses live in two files; the spec must
# print exactly the prefix the driver looks for, followed by toISOString(),
# or the first-frame phase is silently `n/a` on every real run
@test "tier_b_boot_phases: the spec prints the first-frame line the driver reads" {
  run grep -cF "console.log(\`${TBP_FIRST_FRAME_PREFIX}\${new Date().toISOString()}\`)" "${SPEC}"
  assert_success
  assert_output "1"
}

# why: The summary is the one line a reader of the CI log needs: every phase
# as the time since the phase before it, and the total from the driver
# starting the producer
@test "tier_b_boot_phases: the summary gives each phase's own duration and the total" {
  local launch=1000000
  run tbp_summary "${launch}" \
    $((launch + 600)) $((launch + 1800)) $((launch + 33800)) \
    $((launch + 120000)) $((launch + 132400)) $((launch + 136500))
  assert_success
  assert_output "boot phases: container=0.6s kit_start=1.2s stream_server=32.0s app_ready=86.2s scene_ready=12.4s first_frame=4.1s total=136.5s"
}

# why: A point the log never showed (here the stream server line) is `n/a`,
# and the next phase is measured from the last point that WAS seen, so the
# durations still add up to the total
@test "tier_b_boot_phases: a phase that was not seen is n/a and the next one spans it" {
  local launch=1000000
  run tbp_summary "${launch}" \
    $((launch + 600)) $((launch + 1800)) "" \
    $((launch + 120000)) $((launch + 132400)) ""
  assert_success
  assert_output "boot phases: container=0.6s kit_start=1.2s stream_server=n/a app_ready=118.2s scene_ready=12.4s first_frame=n/a total=132.4s"
}

# why: The phase budgets are whole seconds measured from the phase's own
# start, and the boundary itself is overdue (the budget is used up)
@test "tier_b_boot_phases: a phase is overdue once its budget has elapsed since its start" {
  run tbp_overdue 1000000 1179999 180
  assert_failure
  run tbp_overdue 1000000 1180000 180
  assert_success
  run tbp_overdue 1000000 1500000 180
  assert_success
}
