#!/usr/bin/env bats
#
# Repo-specific runtime smoke tests. Exercise the `devel` image built
# from this repo's Dockerfile, via the `devel-test` stage. Use the shared
# helpers in test_helper.bash (assert_cmd_installed, assert_file_exists,
# assert_dir_exists, assert_file_owned_by, ...) to keep assertions terse.
#
# Config-pipeline model (S5): VIEWER_UI_MODE is an APP SELECTOR (D7). The
# entrypoint serves /app/${VIEWER_UI_MODE}/dist and renders ONLY that dir's
# *.js.tmpl on every boot, after validating every operator value. Each app's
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
# (`/app/usd-viewer/dist`, `/app/stream-only/dist`); the entrypoint resolves
# `VIEWER_UI_MODE` (app selector), validates every value, and re-renders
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

# stream-only is the default since #97. usd-viewer is the upstream
# web-viewer-sample built unmodified, and that repo is archived: its
# blank-screen failure against any non-USD-Viewer Kit app was closed
# NOT_PLANNED, so it is a poor place to land an operator who set nothing.
# why: App-selector default (D7)
@test "VIEWER_UI_MODE env defaults to stream-only" {
  assert [ "${VIEWER_UI_MODE}" = "stream-only" ]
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

# The mode is named explicitly: this asserts usd-viewer's render path, and
# since #97 made stream-only the default it can no longer get there by
# omission. Keeping it pinned is what keeps that path covered at all.
# why: Distinctive-IP render proof
@test "usd-viewer applies SIGNALING_SERVER env override" {
  VIEWER_UI_MODE="usd-viewer" SIGNALING_SERVER="10.11.12.13" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.11.12.13" "${USD_ASSETS}/" --include="*.js"
  assert_success
}

# The server override above had a port-shaped sibling missing: every render
# assertion in this file, and the tier-1 e2e, used 49100 -- which is the baked
# default (Dockerfile ENV, entrypoint fallback, overlay/stream.config.json), so
# none of them could tell a rendered port from a fallback. 49277 can only get
# into the bundle through the sed.
# why: Distinctive-PORT render proof -- every other port assertion used
# 49100, which is the baked default
@test "usd-viewer applies SIGNALING_PORT env override" {
  VIEWER_UI_MODE="usd-viewer" SIGNALING_PORT="49277" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "49277" "${USD_ASSETS}/" --include="*.js"
  assert_success
}

# why: App selector switches the render target
@test "VIEWER_UI_MODE=stream-only renders the stream-only dir" {
  VIEWER_UI_MODE="stream-only" SIGNALING_SERVER="10.2.2.2" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.2.2.2" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
  # The active dir's sentinels are cleared.
  run grep -rF "__OWV_SERVER__" "${STREAM_ASSETS}/" --include="*.js"
  assert_failure
}

# why: Media default = null = SDP negotiation
@test "stream-only unset MEDIA_PORT renders literal null (negotiate, D1)" {
  VIEWER_UI_MODE="stream-only" run "${ENTRYPOINT_CMD}" true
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
  VIEWER_UI_MODE="stream-only" MEDIA_PORT="47998" run "${ENTRYPOINT_CMD}" true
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
  VIEWER_UI_MODE="usd-viewer" SIGNALING_SERVER="10.20.20.20" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.20.20.20" "${USD_ASSETS}/" --include="*.js"
  assert_success
  VIEWER_UI_MODE="usd-viewer" SIGNALING_SERVER="10.30.30.30" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.30.30.30" "${USD_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "10.20.20.20" "${USD_ASSETS}/" --include="*.js"
  assert_failure
}

# why: `host.yaml` > env > default
@test "host.yaml public_ip takes precedence over env" {
  printf 'network:\n  public_ip: "10.99.99.99"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  VIEWER_UI_MODE="usd-viewer" SIGNALING_SERVER="10.11.12.13" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.99.99.99" "${USD_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "10.11.12.13" "${USD_ASSETS}/" --include="*.js"
  assert_failure
}

# why: `yaml_value` comment handling (#104-class)
@test "host.yaml inline comment is stripped from the value" {
  printf 'network:\n  public_ip: "10.88.88.88"  # LEAKCOMMENT\n' \
    | sudo tee /etc/host.yaml >/dev/null
  VIEWER_UI_MODE="usd-viewer" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.88.88.88" "${USD_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "LEAKCOMMENT" "${USD_ASSETS}/" --include="*.js"
  assert_failure
}

# why: App selector via host.yaml
@test "host.yaml viewer.ui_mode selects the served app" {
  # The selected mode must be the NON-default one, or this proves nothing:
  # selecting the default renders to the same dir whether the host.yaml key was
  # honoured or ignored, and the case passes either way. #97 moved the default
  # to stream-only, so the value that demonstrates selection is usd-viewer.
  printf 'viewer:\n  ui_mode: "usd-viewer"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  SIGNALING_SERVER="10.3.3.3" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.3.3.3" "${USD_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "10.3.3.3" "${STREAM_ASSETS}/" --include="*.js"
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
  VIEWER_UI_MODE="usd-viewer" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.66.66.66" "${USD_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "10.77.77.77" "${USD_ASSETS}/" --include="*.js"
  assert_failure
}

# why: The same unscoped lookup made a foreign `ui_mode` fail our enum and
# refuse to boot
@test "host.yaml ui_mode in a FOREIGN section is ignored, not enum-checked" {
  # Unscoped, this failed the usd-viewer|stream-only enum and the container
  # refused to boot on a key that was never addressed to it.
  printf 'livestream:\n  ui_mode: "bogus"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  VIEWER_UI_MODE="usd-viewer" SIGNALING_SERVER="10.55.55.55" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.55.55.55" "${USD_ASSETS}/" --include="*.js"
  assert_success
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
  run grep -rF "10.9.9.9" "${USD_ASSETS}/" --include="*.js"
  assert_failure
  run grep -rF "10.9.9.9" "${STREAM_ASSETS}/" --include="*.js"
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
  VIEWER_UI_MODE="usd-viewer" run "${ENTRYPOINT_CMD}" true
  assert_success
  run grep -rF "10.22.22.22" "${USD_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "10.9.9.9" "${USD_ASSETS}/" --include="*.js"
  assert_failure
}

# The ui_mode half of the case above, which nothing covered -- and that gap is
# exactly why the refusal shipped over-firing. For public_ip the refusal
# precondition ("our own section supplied nothing") is anomalous; for ui_mode a
# missing `viewer:` section is the NORMAL documented state, because the mode is
# routinely supplied by env. So the refusal fired on ordinary correct files and
# the container would not boot -- a narrower restatement of the foreign-key bug
# two cases up. This is the reviewer's exact reproduction.
# why: Only the `public_ip` half of the case above was covered, and the
# `ui_mode` half was where the refusal over-fired: a missing `viewer:`
# section is the NORMAL documented state (the mode usually comes from env),
# so the refusal precondition was met on ordinary correct files and the
# container would not boot over a key another container owns
@test "a top-level ui_mode does not block a viewer the env configures" {
  printf 'network:\n  public_ip: "10.50.50.1"\nui_mode: "stream-only"\nlivestream:\n  enabled: true\n' \
    | sudo tee /etc/host.yaml >/dev/null
  VIEWER_UI_MODE="stream-only" run "${ENTRYPOINT_CMD}" true
  assert_success
  # Not silent either: the key is named, with the mode actually in effect.
  assert_output --partial "top-level 'ui_mode:'"
  assert_output --partial "In effect: 'stream-only'"
  assert_output --partial "the VIEWER_UI_MODE env"
  # This file has no `viewer:` at all, so the absent-section clause and the
  # add-the-section remedy are the pair that belongs here.
  assert_output --partial "there is no 'viewer:' section in it"
  assert_output --partial "add a 'viewer:' section"
  # And the env-chosen app is the one that got rendered.
  run grep -rF "10.50.50.1" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
}

# The other half of the same decision: when NOTHING else supplies a mode, the
# operator who wrote `ui_mode:` at column 0 meaning it for us is the likeliest
# reader of this line, so it still gets said -- but it is said, not enforced.
# The built-in default is itself a supported configuration (the entrypoint's
# own back-compat note), so refusing here would block a valid boot too.
# why: The genuine case -- an operator who meant that key for us -- is still
# TOLD, on stderr, naming the mode actually in effect; it is not enforced,
# because the built-in default is itself a supported configuration and
# refusing would block a valid boot too
@test "a top-level ui_mode is named when nothing else supplies a mode" {
  # The misplaced value must be the NON-default mode. Written as the default
  # it proves nothing: "ignored" and "honoured" would render to the same dir,
  # and the case would pass whichever the entrypoint did. #97 moved the default
  # to stream-only, so the witness is now usd-viewer.
  printf 'network:\n  public_ip: "10.51.51.1"\nui_mode: "usd-viewer"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  VIEWER_UI_MODE="" run "${ENTRYPOINT_CMD}" true
  assert_success
  assert_output --partial "top-level 'ui_mode:'"
  assert_output --partial "nothing else supplied one"
  # The misplaced key did NOT select the app: the built-in default is served.
  run grep -rF "10.51.51.1" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
  run grep -rF "10.51.51.1" "${USD_ASSETS}/" --include="*.js"
  assert_failure
}

# And when our own section DOES supply the value there is nothing to report:
# the note must not become background noise on a correctly written file.
# why: The note must not become background noise on a correctly written file
@test "a top-level ui_mode is not reported when the viewer section supplies it" {
  printf 'viewer:\n  ui_mode: "stream-only"\nui_mode: "usd-viewer"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  SIGNALING_SERVER="10.52.52.1" run "${ENTRYPOINT_CMD}" true
  assert_success
  refute_output --partial "top-level 'ui_mode:'"
  run grep -rF "10.52.52.1" "${STREAM_ASSETS}/" --include="*.js"
  assert_success
}

# Both flat-key messages used to say "but no '<section>:' section supplying
# it", which is only one of the two cases the scoped lookup can come back
# empty for -- and it is FALSE in the other. An operator reading "no 'viewer:'
# section" against a file whose second line is `viewer:` learns the message is
# guesswork, and discounts the next true thing it says. The two cases also
# want different fixes: add the section, or add the key to the one already
# there.
# why: Both flat-key messages said "but no `<section>:` section supplying
# it", which is false when the section exists and simply lacks the key
# (`viewer:` / `theme: "dark"` / `ui_mode: "x"`). An operator reading "no
# `viewer:` section" against a file whose first line is `viewer:` learns the
# message is guesswork; the two cases also want different fixes
@test "a present-but-incomplete section is described as present, not missing" {
  printf 'viewer:\n  theme: "dark"\nui_mode: "stream-only"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  VIEWER_UI_MODE="usd-viewer" run "${ENTRYPOINT_CMD}" true
  assert_success
  assert_output --partial "there IS a 'viewer:' section in it"
  assert_output --partial "does not supply 'ui_mode'"
  refute_output --partial "no 'viewer:' section"
  # The remedy for THIS state is the indent one, and it must stay attached to
  # this state alone -- the four states below each want a different fix, so a
  # single blanket sentence would be wrong in three of them.
  assert_output --partial "indent it under 'viewer:'"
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

# The reason clause had exactly two branches -- section present, section absent
# -- and the file has more states than that. A section that DOES carry our key
# with an empty value hits the flat-key path (the scoped lookup returns
# nothing), and was then told that the section "does not supply 'ui_mode'"
# about a `ui_mode:` sitting plainly inside it, and told to indent a key that
# is already indented. Both halves of that are false, and a diagnostic that is
# provably false about the file in front of the operator is not worth the line
# it costs.
# why: `flat_key_reason()` had two branches -- section present, section
# absent -- for four states. A section that DOES carry our key with an EMPTY
# value takes the flat-key path (the scoped lookup returns nothing) and was
# then told the section "does not supply `ui_mode`" about a `ui_mode:`
# sitting plainly inside it, and told to indent a key that is already
# indented. Both halves are provably false about the file in front of the
# operator; the remedy now names the empty key and asks for a value
@test "an empty key inside the section is not reported as a missing key" {
  printf 'network:\n  public_ip: "10.53.53.1"\nviewer:\n  ui_mode:\nui_mode: "stream-only"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  VIEWER_UI_MODE="usd-viewer" run "${ENTRYPOINT_CMD}" true
  assert_success
  assert_output --partial "top-level 'ui_mode:'"
  assert_output --partial "it does carry a 'ui_mode:', but that key has no value"
  refute_output --partial "does not supply 'ui_mode'"
  refute_output --partial "no 'viewer:' section"
  # The fix is to fill that key in, NOT to indent something already indented.
  refute_output --partial "indent it under 'viewer:'"
  assert_output --partial "give the empty 'ui_mode:' already inside 'viewer:' a value"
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
  run grep -rF "10.9.9.9" "${USD_ASSETS}/" --include="*.js"
  assert_failure
  run grep -rF "10.9.9.9" "${STREAM_ASSETS}/" --include="*.js"
  assert_failure
}

# `viewer: "not-a-section"` is a top-level SCALAR, but the presence probe only
# matches `^viewer:` and so reported it as a section that exists -- and the
# remedy that follows from that ("indent it under 'viewer:'") produces invalid
# YAML, a mapping key indented under a scalar value. An operator who does what
# the message says ends up with a file that is worse than the one they had.
# why: `viewer: "not-a-section"` is a top-level SCALAR, but the presence
# probe only matched `^viewer:` and so reported it as a section that exists
# -- and the remedy that follows ("indent it under `viewer:`") produces
# invalid YAML, a mapping key indented under a scalar value. An operator who
# does what the message says ends up with a file worse than the one they had
@test "a section key that is really a scalar is not called a section" {
  printf 'network:\n  public_ip: "10.54.54.1"\nviewer: "not-a-section"\nui_mode: "stream-only"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  VIEWER_UI_MODE="usd-viewer" run "${ENTRYPOINT_CMD}" true
  assert_success
  assert_output --partial "top-level 'ui_mode:'"
  assert_output --partial "'viewer:' is set to a value rather than opening a section"
  refute_output --partial "there IS a 'viewer:' section in it"
  refute_output --partial "indent it under 'viewer:'"
  assert_output --partial "make 'viewer:' open a section rather than carry a value"
  # The scalar did not select an app either: the env-chosen mode is served.
  run grep -rF "10.54.54.1" "${USD_ASSETS}/" --include="*.js"
  assert_success
}

# THREE VALID FILES THE SCALAR PROBE ABOVE USED TO CALL SCALARS. Deciding
# "scalar" from "there is text after the colon on the header line" is wrong
# for a one-line FLOW MAPPING (which is a real mapping) and for a YAML node
# PROPERTY -- an anchor or a tag -- which is not the value at all. In each of
# the three the operator was told to fix something already correct, which is
# the exact class of provably-false diagnostic this group of helpers exists
# to end: a message caught being wrong about the file on the screen gets the
# next true thing it says discounted too.
# why: `viewer: {ui_mode: "stream-only"}` is a real mapping written on one
# line. Deciding "scalar" from "there is text after the colon" reported it
# as a section set to a value, which is provably false about the file on the
# operator's screen -- the exact class of diagnostic these helpers exist to
# end. It now gets its own true reason and its own true remedy
@test "a flow mapping is not called a scalar" {
  printf 'network:\n  public_ip: "10.54.54.1"\nviewer: {ui_mode: "stream-only"}\nui_mode: "stream-only"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  VIEWER_UI_MODE="usd-viewer" run "${ENTRYPOINT_CMD}" true
  assert_success
  assert_output --partial "top-level 'ui_mode:'"
  refute_output --partial "is set to a value rather than opening a section"
  assert_output --partial "'viewer:' is written as a one-line flow collection"
  assert_output --partial "rewrite 'viewer:' as an indented block mapping"
}

# why: `viewer: &anchor` with an indented body: a YAML ANCHOR is a node
# property, not the value, and the section below it is an ordinary block
# mapping
@test "an anchored section header is not called a scalar" {
  printf 'network:\n  public_ip: "10.54.54.1"\nviewer: &v\n  something_else: "x"\nui_mode: "stream-only"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  VIEWER_UI_MODE="usd-viewer" run "${ENTRYPOINT_CMD}" true
  assert_success
  assert_output --partial "top-level 'ui_mode:'"
  refute_output --partial "is set to a value rather than opening a section"
  refute_output --partial "flow collection"
  assert_output --partial "there IS a 'viewer:' section in it"
}

# why: `viewer: !!map` with an indented body: same, for a TAG
@test "a tagged section header is not called a scalar" {
  printf 'network:\n  public_ip: "10.54.54.1"\nviewer: !!map\n  something_else: "x"\nui_mode: "stream-only"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  VIEWER_UI_MODE="usd-viewer" run "${ENTRYPOINT_CMD}" true
  assert_success
  assert_output --partial "top-level 'ui_mode:'"
  refute_output --partial "is set to a value rather than opening a section"
  refute_output --partial "flow collection"
  assert_output --partial "there IS a 'viewer:' section in it"
}

# THE ANCHOR'S DIRECT COMPANION, which the round that added anchor handling
# did not cover. `viewer: *v` is an ALIAS: a reference to a node defined
# somewhere else in the same document, which PyYAML (and every other parser)
# resolves to that node -- so the file is VALID and `viewer:` really does
# supply a mapping. Calling it "set to a value rather than opening a section"
# is provably false about the file on the screen, and the remedy that follows
# ("make it open a section") describes work already done. What is TRUE is
# that this line-based reader does not follow the reference: the keys are not
# below the header, they are wherever the anchor is.
# why: The anchor's direct companion, missed by the round that added anchor
# handling. `viewer: *v` is an ALIAS: every parser resolves it to the
# anchored node, so the file is valid and `viewer:` really does supply a
# mapping. "Set to a value rather than opening a section" is provably false
# about it, and the remedy that follows describes work already done. What is
# true is that this line-based reader does not FOLLOW the reference
@test "an aliased section header is not called a scalar" {
  printf 'defaults: &v\n  ui_mode: "stream-only"\nnetwork:\n  public_ip: "10.54.54.1"\nviewer: *v\nui_mode: "stream-only"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  VIEWER_UI_MODE="usd-viewer" run "${ENTRYPOINT_CMD}" true
  assert_success
  assert_output --partial "top-level 'ui_mode:'"
  refute_output --partial "is set to a value rather than opening a section"
  refute_output --partial "make 'viewer:' open a section rather than carry a value"
  refute_output --partial "flow collection"
  assert_output --partial "'viewer:' is an alias"
  assert_output --partial "replace the alias"
}

# The supplier variable was never initialised, and it is read in a script that
# is the container ENTRYPOINT -- so its environment is operator- and
# compose-controlled, and an unset shell variable read out of the environment
# is an operator-supplied value. With no /etc/host.yaml mounted AT ALL, the
# deferred warning fired anyway and the boot log described a key in a file
# that does not exist, with the operator's own text spliced in as the source.
# Behaviour was unaffected -- so not a bypass, but a log saying something that
# is not true, which is the class every other fix in this file is about.
# why: The supplier variable was never initialised and was read as
# `${flat_ui_mode_supplier:-}` in a script that is the container ENTRYPOINT,
# so `docker run -e flat_ui_mode_supplier=...` with NO `/etc/host.yaml`
# mounted printed a fabricated diagnostic about a file that does not exist,
# with operator text spliced into the boot log. Behaviour was unaffected --
# not a bypass, but a log saying something untrue
@test "a flat_ui_mode_supplier in the environment invents no host.yaml note" {
  run test -f /etc/host.yaml
  assert_failure
  flat_ui_mode_supplier="ghost-supplier-text" run "${ENTRYPOINT_CMD}" true
  assert_success
  refute_output --partial "top-level 'ui_mode:'"
  refute_output --partial "ghost-supplier-text"
}

# Initialising the variable stopped the fabricated note, but under the OBVIOUS
# name, and the commit that did it claimed "nothing behaves differently". That
# is untrue for the process this script execs. The assignment does not create a
# fresh shell-local: an inherited variable keeps its export attribute, so
# `docker run -e flat_ui_mode_supplier=x` handed the CMD an EMPTIED variable it
# had set itself. The entrypoint is the last thing between compose and the
# workload; quietly rewriting part of the environment it passes on is the one
# thing it must not do. The name it works with is internal now, so neither read
# nor write touches the operator's.
# why: Initialising the variable stopped the fabricated note, but under the
# OBVIOUS name. A bare assignment does not create a fresh shell-local: an
# inherited variable keeps its export attribute, so `docker run -e
# flat_ui_mode_supplier=x` handed the CMD an EMPTIED variable it had set
# itself. The entrypoint is the last thing between compose and the workload
# and must not quietly rewrite the environment it passes on, so the name it
# works with is now the internal `_flat_ui_mode_supplier`
@test "an inherited flat_ui_mode_supplier reaches the exec'd command intact" {
  run test -f /etc/host.yaml
  assert_failure
  flat_ui_mode_supplier="operator-owned-value" \
    run "${ENTRYPOINT_CMD}" sh -c 'printf "%s" "${flat_ui_mode_supplier-UNSET}"'
  assert_success
  assert [ "${output}" = "operator-owned-value" ]
}

# ... including on the path that actually uses the supplier, which is where an
# assignment to the obvious name would definitely have fired: the warning is
# still emitted, from the internal name, and the operator's variable passes
# through untouched.
# why: The same on the path that actually USES the supplier, which is where
# an assignment to the obvious name would certainly have fired: the warning
# is still emitted, still names the real supplier, and the operator's
# variable reaches the `exec`'d command untouched
@test "the flat-ui_mode warning does not rewrite the operator's variable" {
  printf 'network:\n  public_ip: "10.57.57.1"\nui_mode: "stream-only"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  flat_ui_mode_supplier="operator-owned-value" VIEWER_UI_MODE="stream-only" \
    run "${ENTRYPOINT_CMD}" sh -c 'printf "%s" "${flat_ui_mode_supplier-UNSET}"'
  assert_success
  # The warning still fires, and still names the real supplier.
  assert_output --partial "top-level 'ui_mode:'"
  assert_output --partial "the VIEWER_UI_MODE env"
  # And the exec'd command still sees what the operator set.
  assert_output --partial "operator-owned-value"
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

# why: Export-before-exec so the CMD serves the resolved dir
@test "entrypoint exports the resolved VIEWER_UI_MODE for the CMD" {
  # The CMD reads ${VIEWER_UI_MODE}; the entrypoint must export the
  # host.yaml/env-resolved value before exec, so a child sees it.
  printf 'viewer:\n  ui_mode: "stream-only"\n' \
    | sudo tee /etc/host.yaml >/dev/null
  run "${ENTRYPOINT_CMD}" sh -c 'printf "%s" "${VIEWER_UI_MODE}"'
  assert_success
  assert [ "${output}" = "stream-only" ]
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
  VIEWER_UI_MODE="stream-only" MEDIA_PORT="047998" run "${ENTRYPOINT_CMD}" true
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

# why: Enum validation (exit 1)
@test "invalid VIEWER_UI_MODE is rejected" {
  VIEWER_UI_MODE="bogus" run "${ENTRYPOINT_CMD}" true
  assert_failure
}

# why: Optional-knob validation (exit 1)
@test "non-numeric MEDIA_PORT is rejected" {
  VIEWER_UI_MODE="stream-only" MEDIA_PORT="80x" run "${ENTRYPOINT_CMD}" true
  assert_failure
}

# why: 1..65535 (exit 1)
@test "out-of-range MEDIA_PORT is rejected" {
  VIEWER_UI_MODE="stream-only" MEDIA_PORT="70000" run "${ENTRYPOINT_CMD}" true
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
