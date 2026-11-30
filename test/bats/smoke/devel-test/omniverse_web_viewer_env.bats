#!/usr/bin/env bats
#
# Repo-specific runtime smoke tests. Exercise the `devel` image built
# from this repo's Dockerfile, via the `devel-test` stage. Use the shared
# helpers in test_helper.bash (assert_cmd_installed, assert_file_exists,
# assert_dir_exists, assert_file_owned_by, ...) to keep assertions terse.
#
# Config-pipeline model (S5): the entrypoint renders /app/stream-only/dist's
# *.js.tmpl on every boot (owv#154: the app selector is gone), after validating every operator value. Each app's
# build preserves its sentinel-bearing chunks as pristine *.js.tmpl:
#   - usd-viewer    carries __OWV_SERVER__ + "__OWV_PORT__"        (server/port)
#   - stream-only   carries those PLUS "__OWV_MEDIA_PORT__"        (+media, D1)
# The render path is proven with DISTINCTIVE server IPs / ports that cannot
# appear except via sentinel substitution. The render is idempotent: it always
# re-renders from the pristine *.js.tmpl, never from a previously-rendered *.js.
#
# devel-test is FROM devel, so BOTH /app/usd-viewer/dist and
# /app/stream-only/dist exist here for the bats to exercise.

USD_ASSETS="/app/usd-viewer/dist/assets"
STREAM_ASSETS="/app/stream-only/dist/assets"

# The process the image actually starts, read out of the Dockerfile this image
# was built from (/lint/Dockerfile, the same copy hadolint lints) rather than
# written here. devel-test is FROM devel, so it is the `devel` stage's
# ENTRYPOINT. Every boot-path case below runs THIS, so the suite exercises the
# entry point a container gets -- under base's orchestrator (#77) that is
# /usr/local/lib/base/entrypoint.sh SOURCING /entrypoint.sh, and running the
# bringup on its own would skip the exec that hands control to the CMD.
ENTRYPOINT_CMD="$(awk '
  /^FROM / { in_devel = ($NF == "devel") }
  in_devel && /^ENTRYPOINT / { print; exit }
' /lint/Dockerfile | sed -E 's/^ENTRYPOINT \["([^"]+)".*/\1/')"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

teardown() {
  # Several tests mount config via /etc/host.yaml; always clear it so a
  # later test sees a clean (env/default-only) state regardless of order.
  sudo rm -f /etc/host.yaml 2>/dev/null || true
}

# why: Two-app config-injection model (S5): the build preserves
# sentinel-bearing chunks as `*.js.tmpl` per app dir
# (`/app/usd-viewer/dist`, `/app/stream-only/dist`); the entrypoint validates every value, and re-renders
# ONLY the active app's templates on every boot with 3 seds
# (`__OWV_SERVER__` / `"__OWV_PORT__"` / `"__OWV_MEDIA_PORT__"`).


# why: Entrypoint check
@test "entrypoint.sh is installed and executable" {
  assert_file_exists /entrypoint.sh
  assert [ -x /entrypoint.sh ]
}

# why: Shell availability
@test "bash is available on PATH" {
  assert_cmd_installed bash
}

# why: Runtime env default
@test "SIGNALING_SERVER env defaults to 127.0.0.1" {
  assert [ "${SIGNALING_SERVER}" = "127.0.0.1" ]
}

# why: Runtime env default
@test "SIGNALING_PORT env defaults to 49100" {
  assert [ "${SIGNALING_PORT}" = "49100" ]
}

# why: Runtime env default
@test "SERVE_PORT env defaults to 5173" {
  assert [ "${SERVE_PORT}" = "5173" ]
}

# why: `/app/usd-viewer/dist` + `/app/stream-only/dist` both present
@test "both app dist dirs exist (devel has both modes)" {
  assert_dir_exists "${USD_ASSETS}"
  assert_dir_exists "${STREAM_ASSETS}"
}

# why: Per-app sentinel shape: usd-viewer carries server/port ONLY
@test "usd-viewer build preserves server/port templates, no media sentinel" {
  run grep -rF "__OWV_SERVER__" "${USD_ASSETS}/" --include="*.js.tmpl"
  assert_success
  run grep -rF "__OWV_PORT__" "${USD_ASSETS}/" --include="*.js.tmpl"
  assert_success
  # usd-viewer keeps upstream native SDP media negotiation -- no media sentinel.
  run grep -rF "__OWV_MEDIA_PORT__" "${USD_ASSETS}/" --include="*.js.tmpl"
  assert_failure
}

# The manifests are asserted in the node specs, and they are declarations. This
# is the only check that looks at what actually SHIPS -- and the streaming
# library is the one dependency in this repo whose behaviour has repeatedly had
# to be read out of the built bundle rather than trusted from its docs (the
# `onTerminate` and `maxReconnects` findings behind #58 / #60 / #98 all came
# from grepping this file). `connectStream` imports it dynamically, so Vite
# emits it as its own chunk named after the package: 5.x shipped as
# `omniverse-webrtc-streaming-library-<hash>.js`, 6.x as `ov-web-rtc-<hash>.js`.
# Both halves matter: the new chunk present, and the renamed old one absent, so
# a stale layer or a half-finished swap that leaves two copies is caught.
# why: The shipped bundle carries the 6.x library chunk and not the renamed 5.x
# one -- manifests are declarations, this is the artifact (#98)
@test "stream-only bundle ships the ov-web-rtc chunk, not the renamed 5.x one" {
  run bash -c "ls '${STREAM_ASSETS}'/ | grep -q 'ov-web-rtc'"
  assert_success
  run bash -c "ls '${STREAM_ASSETS}'/ | grep -q 'omniverse-webrtc-streaming-library'"
  assert_failure
}

# why: stream-only carries server/port/media (from `streamTarget.json`)
@test "stream-only build preserves all three sentinels in templates" {
  run grep -rF "__OWV_SERVER__" "${STREAM_ASSETS}/" --include="*.js.tmpl"
  assert_success
  run grep -rF "__OWV_PORT__" "${STREAM_ASSETS}/" --include="*.js.tmpl"
  assert_success
  run grep -rF "__OWV_MEDIA_PORT__" "${STREAM_ASSETS}/" --include="*.js.tmpl"
  assert_success
}

# The default is stream-only since #97, and that is the mode carrying the
# media sentinel (D1) -- so unlike the usd-viewer default it replaced, the
# default render has all THREE sentinels to clear, not two.
# why: Render path: sentinels gone from `*.js`, kept in `*.js.tmpl`
@test "default mode (stream-only) renders defaults + clears sentinels" {
  run "${ENTRYPOINT_CMD}" true
  assert_success
  # Sentinels gone from rendered *.js (the *.js.tmpl keep them).
  run grep -rF "__OWV_SERVER__" "${STREAM_ASSETS}/" --include="*.js"
  assert_failure
  run grep -rF "__OWV_PORT__" "${STREAM_ASSETS}/" --include="*.js"
  assert_failure
  run grep -rF "__OWV_MEDIA_PORT__" "${STREAM_ASSETS}/" --include="*.js"
  assert_failure
  # Defaults applied: server 127.0.0.1, port 49100.
  run grep -rF "127.0.0.1" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "49100" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
}

# Same proof as before #97, in the opposite direction: the default render
# must land in stream-only and leave usd-viewer pristine.
# why: Mode isolation -- inactive app untouched
@test "default mode renders ONLY the stream-only dir, not usd-viewer" {
  # Distinctive server that must only appear in the active (stream-only) dir.
  SIGNALING_SERVER="10.1.1.1" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.1.1.1" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "10.1.1.1" "${USD_ASSETS}/" --include="*.js"
  assert_failure
}

# why: Media default = null = SDP negotiation
@test "stream-only unset MEDIA_PORT renders literal null (negotiate, D1)" {
  run "${ENTRYPOINT_CMD}" true
  assert_success
  # Sentinel is gone; the omitted media port becomes the literal null.
  run grep -rF "__OWV_MEDIA_PORT__" "${STREAM_ASSETS}/" --include="*.js"
  assert_failure
  # The rendered value is the literal null -- not a quoted string, not a dropped
  # key -- so the library negotiates media via SDP (D1).
  #
  # The slot is read out of the TEMPLATE rather than assumed to sit next to the
  # `mediaPort` key. The previous form, `grep -E 'mediaPort"?: *null'`, was
  # really asserting minifier LAYOUT: it passed only while esbuild inlined the
  # value at the use site. #98's dependency swap changed the chunk graph enough
  # that it began hoisting the three injected values into variables instead
  # (`se="127.0.0.1",ce=49100,ae=null`), and the assertion went red over a
  # render that was entirely correct.
  #
  # Deriving the identifier from the template keeps this independent of both the
  # mangled name and the hoisting decision. If a future build inlines the
  # sentinel instead of assigning it, the identifier match finds nothing and the
  # `assert [ -n ... ]` below fails loudly -- which is the right outcome: the
  # shape changed and someone should look, rather than the case silently
  # passing on a weaker claim.
  local media_var
  media_var="$(grep -rhoE '[A-Za-z_$][A-Za-z0-9_$]*="__OWV_MEDIA_PORT__"' \
    "${STREAM_ASSETS}"/*.js.tmpl | head -1 | cut -d= -f1)"
  assert [ -n "${media_var}" ]
  run grep -rhoF "${media_var}=null" "${STREAM_ASSETS}"/*.js
  assert_success
}

# why: Media knob pinned when set (D1)
@test "stream-only MEDIA_PORT=47998 pins the media port" {
  MEDIA_PORT="47998" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "47998" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
}

# why: Second render wins, first value gone
@test "re-render is idempotent with changed values (de-one-shot, #17)" {
  # First render with one server, then a different one. The second value
  # must win AND the first must be gone -- proves it re-renders from the
  # pristine template, not the previously-rendered *.js.
  # Mode pinned explicitly: idempotency is mode-independent, but since #97
  # moved the default this must name the dir it asserts on.
  SIGNALING_SERVER="10.20.20.20" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.20.20.20" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
  SIGNALING_SERVER="10.30.30.30" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.30.30.30" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "10.20.20.20" "${STREAM_ASSETS}/" --include="*.js"
  assert_failure
}

# why: `host.yaml` > env > default
@test "host.yaml public_ip takes precedence over env" {
  printf 'network:\n  public_ip: "10.99.99.99"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  SIGNALING_SERVER="10.11.12.13" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.99.99.99" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "10.11.12.13" "${STREAM_ASSETS}/" --include="*.js"
  assert_failure
}

# why: `yaml_value` comment handling (#104-class)
@test "host.yaml inline comment is stripped from the value" {
  printf 'network:\n  public_ip: "10.88.88.88"  # LEAKCOMMENT\n' \
    | sudo tee /etc/host.yaml >/dev/null
  run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.88.88.88" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "LEAKCOMMENT" "${STREAM_ASSETS}/" --include="*.js"
  assert_failure
}

# /etc/host.yaml is SHARED with other containers on the host by design (the
# entrypoint's own comment cites isaac#65, and the live isaac host.yaml already
# carries a second top-level `livestream:` block). The lookup used to match
# `^[[:space:]]*<key>:` -- any indentation, any section, first hit wins -- so a
# foreign section's key steered this viewer. The public_ip case is the bad one:
# it does not fail the container, it silently dials the wrong host with exit 0
# and HTTP 200.
# why: `/etc/host.yaml` is shared with other containers by design
# (isaac#65); an unscoped lookup let a foreign section's `public_ip`
# silently repoint the viewer, exit 0 and HTTP 200
@test "host.yaml public_ip in a FOREIGN section does not win" {
  printf 'livestream:\n  public_ip: "10.77.77.77"\nnetwork:\n  public_ip: "10.66.66.66"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.66.66.66" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "10.77.77.77" "${STREAM_ASSETS}/" --include="*.js"
  assert_failure
}

# Scoping the lookup to `network:` / `viewer:` also stopped matching column 0,
# which the old `^[[:space:]]*<key>:` did match -- so a FLAT host.yaml went from
# working to being silently ignored: exit 0, HTTP 200, dialling whatever the env
# default is instead of the address in the file the operator just wrote. That is
# the same silent-wrong-address failure the unreadable-file case refuses, so a
# misplaced key is refused too, not guessed at and not ignored.
# why: Scoping the lookup to `network:` / `viewer:` stopped matching column
# 0, so a flat `public_ip:` went from working to being ignored -- exit 0,
# HTTP 200, dialling the env default instead of the address in the file.
# Refused with the section named, not guessed at (exit 1)
@test "a FLAT host.yaml key is refused, not silently ignored" {
  printf 'public_ip: "10.9.9.9"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  run "${ENTRYPOINT_CMD}" true
  assert_failure
  assert_output --partial "top-level 'public_ip:'"
  # And it must not have quietly dialled the default instead. Checked in BOTH
  # app dirs: the entrypoint refused, so the value belongs in neither, and
  # naming only the inactive dir would make this assertion vacuous whenever
  # the default moves (as it did in #97).
  run grep -rF "10.9.9.9" "${STREAM_ASSETS}/" --include="*.js"
  assert_failure
  run grep -rF "10.9.9.9" "${USD_ASSETS}/" --include="*.js"
  assert_failure
}

# The refusal must not fire on a file that configures the viewer properly: a
# top-level key someone else's container reads is exactly what /etc/host.yaml
# being SHARED means, and our own section is the answer to it.
# why: The refusal must not fire on a properly configured file:
# `/etc/host.yaml` is SHARED (isaac#65), so a stray top-level key someone
# else's container reads is ordinary, and our own section still wins
@test "a top-level key does not refuse when the section supplies the value" {
  printf 'network:\n  public_ip: "10.22.22.22"\npublic_ip: "10.9.9.9"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.22.22.22" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "10.9.9.9" "${STREAM_ASSETS}/" --include="*.js"
  assert_failure
}

# refuse_flat_key shares the phrasing and predates the warning, so it is fixed
# in the same change rather than left as the odd one out.
# why: `refuse_flat_key` shares the phrasing and predates the warning, so it
# is corrected in the same change rather than left as the odd one out
@test "the refusal describes a present-but-incomplete section correctly" {
  printf 'network:\n  gateway: "10.0.0.1"\npublic_ip: "10.9.9.9"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  run "${ENTRYPOINT_CMD}" true
  assert_failure
  assert_output --partial "there IS a 'network:' section in it"
  assert_output --partial "does not supply 'public_ip'"
  refute_output --partial "no 'network:' section"
  assert_output --partial "indent it under 'network:'"
}

# ... and the genuinely-absent case still says so, so the fix above did not
# just swap one wrong sentence for another.
# why: The fix must not have swapped one wrong sentence for another
@test "a genuinely absent section is still described as absent" {
  printf 'public_ip: "10.9.9.9"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  run "${ENTRYPOINT_CMD}" true
  assert_failure
  assert_output --partial "there is no 'network:' section in it"
  # Nothing to indent under yet, so the remedy for this state is the section
  # itself -- not the indent sentence the present-but-incomplete state gets.
  assert_output --partial "add a 'network:' section"
  refute_output --partial "indent it under 'network:'"
}

# The same shape on the public_ip side reaches the REFUSAL, so the container
# does not boot and the stated reason is the only thing the operator has. It
# must stay a refusal -- an empty `public_ip:` plus a column-0 one is still a
# file that would otherwise dial an address nobody chose -- but the reason it
# gives has to be the true one.
# why: The same shape on the `public_ip` side reaches the `exit 1` REFUSAL,
# where the stated reason is the only thing the operator has. It stays a
# refusal -- an empty `public_ip:` plus a column-0 one is still a file that
# would otherwise dial an address nobody chose -- but with the true reason,
# and nothing is rendered from the column-0 key
@test "the refusal names an empty key rather than a missing one" {
  printf 'network:\n  public_ip:\npublic_ip: "10.9.9.9"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  run "${ENTRYPOINT_CMD}" true
  assert_failure
  assert_output --partial "it does carry a 'public_ip:', but that key has no value"
  refute_output --partial "does not supply 'public_ip'"
  refute_output --partial "no 'network:' section"
  refute_output --partial "indent it under 'network:'"
  assert_output --partial "give the empty 'public_ip:' already inside 'network:' a value"
  # And it must not have quietly dialled anything from the column-0 key.
  # Both dirs, for the same reason as the FLAT-key test above.
  run grep -rF "10.9.9.9" "${STREAM_ASSETS}/" --include="*.js"
  assert_failure
  run grep -rF "10.9.9.9" "${USD_ASSETS}/" --include="*.js"
  assert_failure
}

# An unreadable host.yaml is an operator mistake, not an absent file. awk's
# failure was swallowed, so the container booted on env/defaults and dialled
# whatever address the operator had just moved OUT of the env and INTO that
# file -- exit 0, HTTP 200, nothing said. This stage runs as the non-root image
# USER, which is what makes mode 000 mean anything here.
# why: awk's failure was swallowed, so a mode-000 / wrong-owner file booted
# silently on env/defaults and dialled an address nobody chose (exit 1)
@test "an unreadable host.yaml fails the container, not falls back" {
  printf 'network:\n  public_ip: "10.44.44.44"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  sudo chmod 000 /etc/host.yaml
  run "${ENTRYPOINT_CMD}" true
  assert_failure
  assert_output --partial 'not readable'
}

# why: Validation (exit 1)
@test "non-numeric SIGNALING_PORT is rejected" {
  SIGNALING_PORT="80x" run "${ENTRYPOINT_CMD}" true
  assert_failure
}

# The port sed replaces the QUOTED sentinel, so the value reaches the bundle as
# a bare numeric token: `049100` renders `signalingPort:049100`, which is a
# SyntaxError in an ES module (strict mode). The chunk then fails to parse and
# the viewer is a black page -- from a container that started successfully and
# answers HTTP 200, which is all the runtime smoke ever asked.
# why: `049100` renders as the bare token `049100`, a strict-mode
# SyntaxError -> black page from a container that started fine (exit 1)
@test "SIGNALING_PORT with a leading zero is rejected" {
  SIGNALING_PORT="049100" run "${ENTRYPOINT_CMD}" true
  assert_failure
}

# why: 1..65535, same rule MEDIA_PORT always had (exit 1)
@test "out-of-range SIGNALING_PORT is rejected" {
  SIGNALING_PORT="99999" run "${ENTRYPOINT_CMD}" true
  assert_failure
}

# why: Same bare-token substitution, same SyntaxError (exit 1)
@test "MEDIA_PORT with a leading zero is rejected" {
  MEDIA_PORT="047998" run "${ENTRYPOINT_CMD}" true
  assert_failure
}

# why: `SERVE_PORT=0` would serve the viewer on a port nobody chose (exit 1)
@test "out-of-range SERVE_PORT is rejected" {
  SERVE_PORT="0" run "${ENTRYPOINT_CMD}" true
  assert_failure
}

# `serve -l` takes an ENDPOINT, not only a port, and that is the only way to
# scope the listen ADDRESS. Requiring a bare integer removed the ability to
# bind loopback only, leaving the published image able to listen on every
# interface and nothing else.
# why: `serve -l` takes an endpoint, and that is the only way to scope the
# listen ADDRESS (`tcp://127.0.0.1:5173` binds loopback only)
@test "SERVE_PORT accepts a tcp:// listen endpoint" {
  SERVE_PORT="tcp://127.0.0.1:5173" run "${ENTRYPOINT_CMD}" true
  assert_success
}

# why: Host with no port, and a host with a bad port, both fail fast (exit
# 1)
@test "a malformed tcp:// serve endpoint is rejected" {
  # Host but no port.
  SERVE_PORT="tcp://127.0.0.1" run "${ENTRYPOINT_CMD}" true
  assert_failure
  # Port present but not a port.
  SERVE_PORT="tcp://127.0.0.1:0" run "${ENTRYPOINT_CMD}" true
  assert_failure
}

# `serve --help` documents four endpoint forms. Only the two NETWORK ones are
# supported, and the refusal of the other two is a decision, not an oversight:
# a UNIX socket is unreachable by the browser and by every HTTP gate in this
# repo (and would widen a charset the CMD's `sh -c` expands), and a Windows
# named pipe cannot exist in the linux/amd64 image that gets published. The
# message must say so rather than report a bad integer.
# why: `serve --help` documents four endpoint forms; only the two NETWORK
# ones are supported. A UNIX socket is unreachable by the browser and by
# every HTTP gate here, a Windows named pipe cannot exist in the published
# linux/amd64 image, and the message says that instead of reporting a bad
# integer (exit 1)
@test "a unix:/pipe: serve endpoint is refused by name" {
  SERVE_PORT="unix:/tmp/owv.sock" run "${ENTRYPOINT_CMD}" true
  assert_failure
  assert_output --partial "unsupported serve endpoint"
  assert_output --partial "tcp://<host>:<port>"
  SERVE_PORT='pipe:\\.\pipe\owv' run "${ENTRYPOINT_CMD}" true
  assert_failure
  assert_output --partial "unsupported serve endpoint"
}

# why: Optional-knob validation (exit 1)
@test "non-numeric MEDIA_PORT is rejected" {
  MEDIA_PORT="80x" run "${ENTRYPOINT_CMD}" true
  assert_failure
}

# why: 1..65535 (exit 1)
@test "out-of-range MEDIA_PORT is rejected" {
  MEDIA_PORT="70000" run "${ENTRYPOINT_CMD}" true
  assert_failure
}

# why: Validation IS the escaping (security)
@test "SIGNALING_SERVER with shell/sed metacharacters is rejected" {
  SIGNALING_SERVER="a;rm -rf /|b" run "${ENTRYPOINT_CMD}" true
  assert_failure
}

# SIGTERM REACHES `serve`, OR STOPPING THE VIEWER TAKES TEN SECONDS.
#
# MEASURED on the published ghcr.io/.../omniverse_web_viewer:0.3.0 image
# before this case existed: `docker top` showed `sh -c serve ...` as PID 1
# with `node /usr/bin/serve` as its child; `docker kill -s TERM` left the
# container running; `docker stop` took 10.2 s -- the whole default grace
# period, ending in SIGKILL. `sh` does not forward signals to a child it
# forked. The same image with `exec` in front of `serve` stops in 0.24 s with
# exit code 0. Every `just stop`, every `docker stop` and isaac's teardown
# paid the ten seconds, and serve was killed uncleanly each time.
#
# This asserts the MECHANISM, in the Dockerfile that /lint already carries for
# hadolint, because the behaviour itself needs a container lifecycle and
# nothing in this repo runs one: bats runs INSIDE an image, and `runtime-test`
# smoke-tests with `RUN`, which is build time. The trade is stated rather than
# skipped -- a spec that starts and stops a real container belongs with the
# host-side runners (script/ci/), and there is no home for it there today.
# why: MEASURED on the published `0.3.0` image: `docker top` shows `sh -c
# serve ...` as PID 1, `docker kill -s TERM` leaves the container running,
# and `docker stop` takes 10.2 s ending in SIGKILL. With `exec` the same
# image stops in 0.24 s, exit 0. Asserts the MECHANISM in `/lint/Dockerfile`
# (counted both ways, so a fourth CMD without `exec` is red) because the
# behaviour needs a container lifecycle and nothing in this repo runs one --
# bats runs inside an image, `runtime-test` smoke-tests at build time
@test "env: every CMD that serves the bundle execs it (PID 1 gets SIGTERM)" {
  run grep -cE '^CMD \["sh", "-c", "exec serve ' /lint/Dockerfile
  assert_success
  assert_output "3"

  # ...and none of them forgot it. Counting both ways is what makes a fourth
  # CMD added without `exec` a red test rather than a silent pass.
  run grep -E '^CMD \["sh", "-c", "serve ' /lint/Dockerfile
  assert_failure
}

# The container's entry point is base's orchestrator, not this repo's file
# (#77, base#945). The orchestrator ships from .base/ and updates with every
# subtree pull; /entrypoint.sh is the repo-owned BRINGUP it sources between
# opening the host log tee and arming the watchdog. Counted both ways like the
# CMD case above: every stage that boots the viewer (runtime, devel, example)
# names the orchestrator, and none still names the bringup -- which, sourced
# by nothing, would run with no watchdog and with base plumbing frozen at the
# day it was copied in.
# why: The entry point is base's orchestrator in all three booting stages, so
# base's logging / watchdog / exec plumbing updates with the subtree instead of
# being frozen in a repo-owned copy (#77)
@test "env: every ENTRYPOINT is base's orchestrator, not the bringup" {
  run grep -cE '^ENTRYPOINT \["/usr/local/lib/base/entrypoint\.sh"\]$' /lint/Dockerfile
  assert_success
  assert_output "3"

  run grep -E '^ENTRYPOINT \["/entrypoint\.sh"\]' /lint/Dockerfile
  assert_failure
}

# A sourced bringup that still execs replaces the orchestrator's shell
# mid-source: the watchdog never arms and the orchestrator's own exec never
# runs. One that still sources base's helpers runs them TWICE (a second
# per-start log tee, or a second watchdog). Rather than copy base's patterns
# here (they would drift silently on the next subtree pull), this case runs
# base's OWN migration detectors -- the ones `just base upgrade` uses to
# decide whether to warn (/lint/lib/dockerfile_migrate.sh, shipped from
# .base/) -- against this image's real Dockerfile and bringup, laid out the
# way the detectors expect (<root>/Dockerfile + <root>/script/entrypoint.sh).
# Each detector is also fed a copy of the real file with the residue put
# back, so a detector that silently stopped matching (renamed, sourced
# wrong) is red here instead of a vacuous pass.
# why: The bringup is SOURCED by the orchestrator, so an `exec` in it
# pre-empts the watchdog and a base helper source in it runs that helper twice;
# base's own upgrade detectors (entrypoint_orchestrator / bringup_residue) must
# find nothing to warn about (#77)
@test "env: base's upgrade detectors find no entrypoint or bringup residue" {
  local root="${BATS_TEST_TMPDIR}/repo"
  mkdir -p "${root}/script"
  cp /lint/Dockerfile "${root}/Dockerfile"
  cp /entrypoint.sh "${root}/script/entrypoint.sh"
  # shellcheck disable=SC2016
  local detect='source /lint/lib/dockerfile_migrate.sh && "_migrate_${1}_detect" "$2"'

  # The real tree: neither notice fires on upgrade.
  run bash -c "${detect}" _ entrypoint_orchestrator "${root}/Dockerfile"
  assert_failure 1
  run bash -c "${detect}" _ bringup_residue "${root}/Dockerfile"
  assert_failure 1

  # Live controls, derived from the real files: the pre-#77 ENTRYPOINT...
  local old_root="${BATS_TEST_TMPDIR}/old"
  mkdir -p "${old_root}/script"
  sed -E 's#^ENTRYPOINT \["/usr/local/lib/base/entrypoint\.sh"\]#ENTRYPOINT ["/entrypoint.sh"]#' \
    /lint/Dockerfile >"${old_root}/Dockerfile"
  cp /entrypoint.sh "${old_root}/script/entrypoint.sh"
  run bash -c "${detect}" _ entrypoint_orchestrator "${old_root}/Dockerfile"
  assert_success

  # ...a trailing exec, and a second helper source, each on its own.
  printf '%s\n' 'exec "${@}"' >>"${root}/script/entrypoint.sh"
  run bash -c "${detect}" _ bringup_residue "${root}/Dockerfile"
  assert_success
  cp /entrypoint.sh "${root}/script/entrypoint.sh"
  printf '%s\n' '. /usr/local/lib/base/logging.sh' >>"${root}/script/entrypoint.sh"
  run bash -c "${detect}" _ bringup_residue "${root}/Dockerfile"
  assert_success
}

# The CMD case above proves `sh` execs `serve`; this proves the link before
# it. If the entry point FORKED the CMD instead of exec'ing it, the entry
# point would stay PID 1 and SIGTERM would stop there exactly as it did at
# `sh` on 0.3.0. Exec keeps the PID, so the PID the background job was given
# must be the PID the CMD reports for itself.
# why: The entry point exec's the CMD (same PID), so `docker stop`'s SIGTERM
# reaches the workload instead of stopping at a forking parent
@test "env: the entry point replaces itself with the CMD (same PID)" {
  local pid_file="${BATS_TEST_TMPDIR}/cmd.pid"
  run bash -c '"$1" sh -c "printf %s \$\$ >\"\$0\"" "$2" & job=$!; wait "${job}" || exit 1; printf "%s %s" "${job}" "$(cat "$2")"' \
    _ "${ENTRYPOINT_CMD}" "${pid_file}"
  assert_success
  local job_pid cmd_pid
  read -r job_pid cmd_pid <<<"${output}"
  assert [ -n "${cmd_pid}" ]
  assert [ "${job_pid}" = "${cmd_pid}" ]
}
