#!/usr/bin/env bats
#
# Regression lock for script/ci/tier_b_visual_e2e.sh's EXIT STATUS on a signal.
#
# That script's own header says `Exit 0 = a real browser saw a real, non-black
# frame`, and .github/workflows/main.yaml hangs the picture gate off exactly
# that: call-release and publish-image require the Tier B job to have
# succeeded. So the one thing the driver may never do is exit 0 without having
# asserted a picture.
#
# It used to. `cleanup()` opened with `local rc=$?` and closed with
# `exit "${rc}"` while trapped on EXIT INT TERM. On a signal path `$?` is the
# last COMPLETED command's status -- the boot-wait loop's `sleep 5`, i.e. 0 --
# so signalling the script's pid alone (a GitHub step timeout, a job
# cancellation, a `kill` by hand) made it exit 0 and report the picture
# verified having asserted nothing. The same function being both the signal
# handler and the EXIT handler also re-entered it through its own `exit`, so
# teardown ran twice and producer.log was written twice.
#
# There is no GPU, no Kit and no docker daemon here, and there does not need to
# be: the question is what the driver's exit status is when it is signalled
# mid-run, which a stub `docker` on PATH is enough to ask. The stub answers
# just enough for the driver to reach its boot-wait loop and stay there.
#
# The script is copied into the image at /ci/ by the `devel-test` stage.

DRIVER="/ci/tier_b_visual_e2e.sh"

# Instance scope for the stubbed run. The driver derives every container name
# from it, and its teardown refuses any name outside the owv-tierb-* prefix.
STUB_INSTANCE="batsstub"
STUB_PRODUCER="owv-tierb-${STUB_INSTANCE}-producer"
STUB_VIEWER="owv-tierb-${STUB_INSTANCE}-viewer"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"

  TMP="${BATS_TEST_TMPDIR:-$(mktemp -d)}"
  STUB_BIN="${TMP}/bin"
  ARTIFACTS="${TMP}/artifacts"
  DRIVER_LOG="${TMP}/driver.log"
  STARTED="${TMP}/producer-started"
  ARGV_LOG="${TMP}/docker-argv.log"
  EVENTS_LOG="${TMP}/events.log"
  ATT_SRC="${TMP}/staged-attestation.json"
  # The driver refuses to start without a scene file (#103). Its content is
  # irrelevant here -- no Kit runs it -- only that it exists and where the
  # driver mounts it.
  SCENE_FIXTURE="${TMP}/scene.py"
  VERIFIER_IMAGES="${TMP}/verifier-images.log"
  # Recorded while python3 is still on PATH: the verifier emulator uses it in
  # place of the verifier image's interpreter, after a test removes python3.
  STUB_PYTHON="$(command -v python3 || true)"

  mkdir -p "${STUB_BIN}" "${ARTIFACTS}"
  : >"${SCENE_FIXTURE}"
  _write_docker_stub
}

# A `docker` that never talks to a daemon. It answers the handful of
# subcommands the driver reaches before it starts waiting for the producer's
# scene-ready marker, and deliberately never emits that marker -- so the driver
# sits in its boot-wait loop until it is signalled, which is the state under
# test.
_write_docker_stub() {
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'sub="${1:-}"' \
    'shift || true' \
    'case "${sub}" in' \
    '  image | pull | rm | inspect) exit 0 ;;' \
    '  run)' \
    '    : >"${OWV_STUB_STARTED}"' \
    '    echo stub-container-id' \
    '    exit 0' \
    '    ;;' \
    '  ps)' \
    '    # The orphan reaper passes --filter; answer it with an empty list so' \
    '    # nothing is reaped. Every other ps is an existence/liveness check.' \
    '    for a in "$@"; do' \
    '      if [ "${a}" = "--filter" ]; then exit 0; fi' \
    '    done' \
    '    printf "%s\n" "${OWV_STUB_NAME}"' \
    '    exit 0' \
    '    ;;' \
    '  logs)' \
    '    # Anything BUT the ready marker, so the driver keeps waiting.' \
    '    printf "stub producer: still booting\n"' \
    '    exit 0' \
    '    ;;' \
    '  *) exit 0 ;;' \
    'esac' \
    > "${STUB_BIN}/docker"
  chmod 0755 "${STUB_BIN}/docker"
}

# _signal_driver <signal> -- run the driver against the stub, wait until it is
# inside the boot-wait loop, send <signal>, and return the driver's own exit
# status. Combined output lands in "${DRIVER_LOG}".
_signal_driver() {
  local signal="$1" rc=0 pid waited=0

  # JOB CONTROL ON for the launch, and it is not optional. POSIX says a command
  # started asynchronously (`&`) from a shell WITHOUT job control has SIGINT
  # and SIGQUIT set to IGNORE, so under bats the SIGINT case would measure
  # bash's inherited disposition rather than the driver's trap -- observed
  # here: the driver ignored the signal outright and ran to its boot timeout.
  # `set -m` gives the child its own process group and the default
  # dispositions. The kill below still targets the PID, not the group, which is
  # the case that matters: a process-group signal was never the broken one.
  set -m
  env \
    PATH="${STUB_BIN}:${PATH}" \
    OWV_STUB_NAME="${STUB_PRODUCER}" \
    OWV_STUB_STARTED="${STARTED}" \
    TIER_B_INSTANCE="${STUB_INSTANCE}" \
    TIER_B_PRODUCER_IMAGE="stub/producer:0.0.0" \
    TIER_B_SCENE="${SCENE_FIXTURE}" \
    TIER_B_VIEWER_IMAGE="stub/viewer:e2e-test" \
    TIER_B_SERVE_PORT="5399" \
    TIER_B_SIGNAL_PORT="49399" \
    TIER_B_ARTIFACT_DIR="${ARTIFACTS}" \
    TIER_B_BOOT_TIMEOUT="120" \
    bash "${DRIVER}" >"${DRIVER_LOG}" 2>&1 &
  pid="$!"
  set +m

  # The stub touches this the moment the driver starts the producer, which is
  # immediately before the boot-wait loop.
  while [ ! -f "${STARTED}" ] && [ "${waited}" -lt 100 ]; do
    sleep 0.1
    waited=$((waited + 1))
  done

  kill "-${signal}" "${pid}" 2>/dev/null || true
  wait "${pid}" || rc=$?
  return "${rc}"
}

# The producer runs as root with --ipc=host --gpus all on a
# PERSISTENT self-hosted GPU runner, and GHCR tags are mutable -- the workflow
# says so itself, and pins its busybox by digest for the weaker case. isaac#244
# is an open defect in this image, so a re-push under the same tag is likely.
# The workflow's pull step asks this script for the reference, so this one
# assertion covers both the run and the pull.

# why: Guards the EXIT STATUS of `script/ci/tier_b_visual_e2e.sh`, the Tier
# B driver. Its header says `Exit 0 = a real browser saw a real, non-black
# frame`, and the workflow's picture gate believes exactly that -- so
# exiting 0 without having asserted a picture is the one failure this script
# may never have. It could: `cleanup()` took `local rc=$?` and ended `exit
# "${rc}"` while trapped on `EXIT INT TERM`, and on a signal path `$?` is
# the last COMPLETED command (the boot-wait `sleep 5`, i.e. 0). No GPU, Kit
# or docker daemon is involved -- a stub `docker` on `PATH` answers just
# enough for the driver to reach its boot-wait loop and stay there, which is
# the state under test. The script is copied into the image at `/ci/`.

# why: The producer runs as root with `--ipc=host --gpus all`
# on the persistent GPU runner, and GHCR tags are mutable; the workflow's
# pull step asks the driver for the reference, so this covers the pull too
@test "tier_b: the producer image is pinned by digest, not by a mutable tag" {
  run bash "${DRIVER}" --print-producer-image
  assert_success
  assert_output --regexp '^[a-z0-9.-]+/.+@sha256:[0-9a-f]{64}$'
}

# why: The viewer's contract is with NVIDIA's Kit, so Tier B runs NVIDIA's
# official image rather than one the isaac repo assembles (#103). isaac
# removes `isaac-stream-source` once nothing pulls it (isaac#432), so neither
# the run nor the workflow's pull may name it
@test "tier_b: the producer is NVIDIA's official Isaac Sim image, not an isaac-built one" {
  run bash "${DRIVER}" --print-producer-image
  assert_success
  assert_output --regexp '^nvcr\.io/nvidia/isaac-sim@sha256:[0-9a-f]{64}$'

  run grep -rn "ghcr\.io/[^ ]*isaac-stream-source" /workflows/ "${DRIVER}"
  assert_failure
}

# why: A GitHub step timeout / job cancellation must not be readable as a
# verified picture (143)
@test "tier_b: SIGTERM exits non-zero, so a killed run cannot claim a picture" {
  run _signal_driver TERM
  assert [ "${status}" -ne 0 ]
  # 128 + SIGTERM, the shell convention the driver's trap sets explicitly.
  assert [ "${status}" -eq 143 ]
}

# why: Same for an interrupt (130)
@test "tier_b: SIGINT exits non-zero, so a killed run cannot claim a picture" {
  run _signal_driver INT
  assert [ "${status}" -ne 0 ]
  # 128 + SIGINT.
  assert [ "${status}" -eq 130 ]
}

# why: The signal handler and the EXIT handler used to be the same function,
# so its own `exit` re-entered it and `producer.log` was written twice
@test "tier_b: teardown runs exactly once on a signal path" {
  # The signal handler and the EXIT handler used to be the SAME function, so
  # its own `exit` re-entered it and teardown (including the producer.log
  # write) happened twice.
  run _signal_driver TERM
  run grep -c 'teardown: dropping' "${DRIVER_LOG}"
  assert_output "1"
}

# ---------------------------------------------------------------------------
# ATTESTATION: exit 0 must mean "a frame was seen", not "the browser step
# returned 0".
#
# Review round 8 produced five single-step, checker-green ways to make the
# tier-b job report success without a picture: truncating this driver to zero
# bytes (`: > script/ci/tier_b_visual_e2e.sh --print-x`), shadowing `bash` via
# $GITHUB_PATH, `sed -i '1a exit 0' script/ci/*.sh`, a job-level `container:`
# whose bash is a stub, and $GITHUB_ENV pointing TIER_B_PRODUCER_IMAGE at
# busybox. Every one of them ends the same way -- the acceptance spec never
# runs, so no frame is ever sampled -- and no amount of reading main.yaml can
# tell them apart from a real run.
#
# So the driver stops trusting the browser step's exit status alone and
# requires the EVIDENCE the spec writes when it actually sampled a non-black
# frame. A run that produced no attestation, or one bound to a different
# commit, is not a verified picture and must not exit 0.
#
# The stub below drives the whole happy path with no GPU, no Kit and no daemon:
# the producer "boots" (logs emit the ready marker) and the viewer "passes"
# (docker run exits 0) -- while writing nothing. That is exactly the shape of
# all five bypasses.

ATTESTATION_NAME="tier-b-attestation.json"

# A docker stub that reaches the END of the run: producer logs emit the ready
# marker, so the driver leaves its boot-wait loop and starts the viewer, whose
# `docker run` exits 0 having written no evidence.
_write_passing_docker_stub() {
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'sub="${1:-}"' \
    'shift || true' \
    'case "${sub}" in' \
    '  image | pull)' \
    '    # OWV_STUB_MISSING_IMAGE: an image reference containing this text is' \
    '    # neither present locally nor pullable.' \
    '    if [ -n "${OWV_STUB_MISSING_IMAGE:-}" ]; then' \
    '      for a in "$@"; do' \
    '        case "${a}" in' \
    '          *"${OWV_STUB_MISSING_IMAGE}"*) exit 1 ;;' \
    '        esac' \
    '      done' \
    '    fi' \
    '    exit 0' \
    '    ;;' \
    '  inspect)' \
    '    # The producer container start time (#147): docker answers it in' \
    '    # RFC3339Nano, UTC. Anything else inspected answers nothing.' \
    '    for a in "$@"; do' \
    '      case "${a}" in' \
    '        *.State.StartedAt*)' \
    '          if [ -s "${OWV_STUB_T0:-/nonexistent}" ]; then' \
    '            t0="$(cat "${OWV_STUB_T0}")"' \
    '            date -u -d "@$((t0 / 1000)).$(printf %03d $((t0 % 1000)))" +%Y-%m-%dT%H:%M:%S.%NZ' \
    '          fi' \
    '          ;;' \
    '      esac' \
    '    done' \
    '    exit 0' \
    '    ;;' \
    '  stop)' \
    '    # The order of events, written by the stub itself (owv#198): the' \
    '    # last argument of `docker stop` is the container name.' \
    '    if [ -n "${OWV_STUB_EVENTS:-}" ]; then' \
    '      printf "STOP %s\\n" "${!#}" >>"${OWV_STUB_EVENTS}"' \
    '    fi' \
    '    # OWV_STUB_STOP_FAIL=1: the daemon refuses to stop the container.' \
    '    if [ "${OWV_STUB_STOP_FAIL:-}" = 1 ]; then exit 1; fi' \
    '    exit 0' \
    '    ;;' \
    '  rm | kill) exit 0 ;;' \
    '  run)' \
    '    printf "%s\\n" "$*" >>"${OWV_STUB_ARGV}"' \
    '    # The producer starts: remember when, so its log can unfold in time.' \
    '    for a in "$@"; do' \
    '      case "${a}" in' \
    '        */producer:*)' \
    '          if [ -n "${OWV_STUB_T0:-}" ]; then date -u +%s%3N >"${OWV_STUB_T0}"; fi' \
    '          ;;' \
    '      esac' \
    '    done' \
    '    # The attestation verifier runs in a container too. A stub that' \
    '    # answered it with exit 0 would wave every forged attestation' \
    '    # through, so it is handed to an emulator that really runs it.' \
    '    for a in "$@"; do' \
    '      case "${a}" in' \
    '        */verify_tier_b_attestation.py)' \
    '          exec "$(dirname "$0")/docker-run-verifier" "$@"' \
    '          ;;' \
    '      esac' \
    '    done' \
    '    : >"${OWV_STUB_STARTED}"' \
    '    # Standing in for the acceptance container: the evidence appears' \
    '    # DURING the run, written by the thing that saw the frame -- which' \
    '    # is the only way it appears for real. A test that pre-plants it is' \
    '    # testing the verifier against its own wishful fixture.' \
    '    for a in "$@"; do' \
    '      case "${a}" in' \
    '        */viewer:*)' \
    '          # What the spec does once its picture gate has passed: it' \
    '          # announces the stable stream and waits for the producer to' \
    '          # be stopped (owv#198).' \
    '          if [ -n "${OWV_STUB_EVENTS:-}" ]; then' \
    '            printf "VIEWER_READY\\n" >>"${OWV_STUB_EVENTS}"' \
    '          fi' \
    '          # OWV_STUB_LOSS_MODE=none: a spec that never reached the' \
    '          # producer-loss phase and so never wrote the ready file.' \
    '          # OWV_STUB_LOSS_READY_DELAY=N: the picture is only stable N' \
    '          # seconds in; a driver that stops the producer earlier (fixed' \
    '          # delay, viewer start) is caught by STOP_BEFORE_READY below.' \
    '          if [ -n "${OWV_STUB_LOSS_READY_DELAY:-}" ]; then' \
    '            sleep "${OWV_STUB_LOSS_READY_DELAY}"' \
    '          fi' \
    '          if [ "${OWV_STUB_LOSS_MODE:-}" != none ]; then' \
    '            if [ -f "${OWV_STUB_EVENTS:-/nonexistent}" ] \' \
    '              && grep -q "^STOP " "${OWV_STUB_EVENTS}"; then' \
    '              printf "STOP_BEFORE_READY\\n" >>"${OWV_STUB_EVENTS}.ready"' \
    '            fi' \
    '            : >"$(dirname "${OWV_STUB_ATT_DST}")/producer-loss-ready"' \
    '            printf "READY_WRITTEN\\n" >>"${OWV_STUB_EVENTS}.ready"' \
    '          fi' \
    '          # OWV_STUB_LOSS_MODE=ready_only: ready announced, but no' \
    '          # producer-loss.json written. Otherwise the spec reports its' \
    '          # judged result: a hand-written literal, or the content of the' \
    '          # file OWV_STUB_LOSS_MODE names.' \
    '          case "${OWV_STUB_LOSS_MODE:-}" in' \
    '            none|ready_only) ;;' \
    '            /*)' \
    '              cp "${OWV_STUB_LOSS_MODE}" \' \
    '                "$(dirname "${OWV_STUB_ATT_DST}")/producer-loss.json"' \
    '              ;;' \
    '            *)' \
    '              printf "%s\n" "{\"sequence\":[\"reconnecting\",\"terminal\"],\"elapsedMs\":41800,\"ok\":true}" \' \
    '                >"$(dirname "${OWV_STUB_ATT_DST}")/producer-loss.json"' \
    '              ;;' \
    '          esac' \
    '          # OWV_STUB_WAIT_STOPPED=1: like the spec, wait (bounded, 10 s)' \
    '          # for the driver to say the producer was stopped, and record' \
    '          # that it did (owv#198).' \
    '          if [ "${OWV_STUB_WAIT_STOPPED:-}" = 1 ]; then' \
    '            stopped_file="$(dirname "${OWV_STUB_ATT_DST}")/producer-stopped"' \
    '            for _ in $(seq 1 100); do' \
    '              [ -f "${stopped_file}" ] && break' \
    '              sleep 0.1' \
    '            done' \
    '            if [ -f "${stopped_file}" ]; then' \
    '              printf "SAW_PRODUCER_STOPPED\\n" >>"${OWV_STUB_EVENTS}"' \
    '            fi' \
    '          fi' \
    '          if [ -n "${OWV_STUB_ATT_SRC:-}" ] && [ -f "${OWV_STUB_ATT_SRC}" ]; then' \
    '            cp "${OWV_STUB_ATT_SRC}" "${OWV_STUB_ATT_DST}"' \
    '            # What the spec prints when it has its first picture (#147).' \
    '            printf "[tier-b] first frame at %s\\n" "$(date -u +%Y-%m-%dT%H:%M:%S.%3NZ)"' \
    '          fi' \
    '          ;;' \
    '      esac' \
    '    done' \
    '    echo stub-container-id' \
    '    exit 0' \
    '    ;;' \
    '  ps)' \
    '    for a in "$@"; do' \
    '      if [ "${a}" = "--filter" ]; then exit 0; fi' \
    '    done' \
    '    printf "%s\n" "${OWV_STUB_NAME}"' \
    '    exit 0' \
    '    ;;' \
    '  logs)' \
    '    ts=0' \
    '    for a in "$@"; do' \
    '      if [ "${a}" = "--timestamps" ]; then ts=1; fi' \
    '    done' \
    '    # OWV_STUB_LOGS_FAIL: the daemon cannot answer `docker logs` -- its' \
    '    # own error on stderr, exit 1, the way the CLI reports one (#147).' \
    '    if [ -n "${OWV_STUB_LOGS_FAIL:-}" ]; then' \
    '      printf "%s\\n" "Error response from daemon: the daemon is busy" >&2' \
    '      exit 1' \
    '    fi' \
    '    # OWV_STUB_LOG_SCRIPT: a producer whose log unfolds in time (#147).' \
    '    if [ -n "${OWV_STUB_LOG_SCRIPT:-}" ]; then' \
    '      exec "$(dirname "$0")/docker-logs-script" "${ts}"' \
    '    fi' \
    '    if [ "${ts}" = 1 ]; then printf "%s " "$(date -u +%Y-%m-%dT%H:%M:%S.%NZ)"; fi' \
    '    printf "%s\n" "[PRODUCER] empty lit stage streaming"' \
    '    exit 0' \
    '    ;;' \
    '  *) exit 0 ;;' \
    'esac' \
    > "${STUB_BIN}/docker"
  chmod 0755 "${STUB_BIN}/docker"
  _write_verifier_run_emulator
  _write_logs_script_emulator
}

# `docker logs` for a producer whose log unfolds in time (#147).
#
# OWV_STUB_LOG_SCRIPT holds `<ms after start>\t<line>` rows. A row is in the
# log once that many milliseconds have passed since the producer's `docker
# run` (recorded in OWV_STUB_T0), and `--timestamps` prefixes it the way
# docker does: the instant it was written, RFC3339Nano, UTC. So the driver's
# phase budgets run against a clock, not against a log handed over complete.
_write_logs_script_emulator() {
  cat > "${STUB_BIN}/docker-logs-script" <<'EMU'
#!/usr/bin/env bash
set -euo pipefail
ts="$1"
[ -s "${OWV_STUB_T0:-/nonexistent}" ] || exit 0
t0="$(cat "${OWV_STUB_T0}")"
now="$(date -u +%s%3N)"
while IFS=$'\t' read -r off text; do
  [ -n "${off}" ] || continue
  [ $((now - t0)) -ge "${off}" ] || continue
  if [ "${ts}" = 1 ]; then
    at=$((t0 + off))
    printf '%s %s\n' \
      "$(date -u -d "@$((at / 1000)).$(printf '%03d' $((at % 1000)))" +%Y-%m-%dT%H:%M:%S.%NZ)" \
      "${text}"
  else
    printf '%s\n' "${text}"
  fi
done <"${OWV_STUB_LOG_SCRIPT}"
EMU
  chmod 0755 "${STUB_BIN}/docker-logs-script"
}

# `docker run` for the attestation verifier, emulated without a daemon.
#
# The verifier must be run, not stubbed: the wrong-commit, wrong-run and
# black-frame cases below only mean something if a real verifier reads the
# real attestation. So this parses the `docker run` command line the driver
# emits and runs the command it names, the way a container would see it:
#   - ONLY the `-e` values on that command line reach it (`env -i`), so a
#     driver that forgets `-e GITHUB_SHA` disables nothing here silently --
#     the wrong-commit case would pass and go red;
#   - container paths are translated through the `-v` mounts, so a file the
#     driver did not mount is a file the verifier cannot find;
#   - `python3` resolves to the interpreter recorded BEFORE the test strips
#     python3 from PATH (OWV_STUB_PYTHON), standing in for the image's own.
# An option it does not know fails the run (125, docker's own code for "the
# run did not start") rather than being skipped over.
_write_verifier_run_emulator() {
  cat > "${STUB_BIN}/docker-run-verifier" <<'EMU'
#!/usr/bin/env bash
set -euo pipefail
[ "${1:-}" = "run" ] && shift
mounts=()
envs=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --rm | --read-only) shift ;;
    --network=* | --name=* | --user=* | --pull=*) shift ;;
    --network | --name | --user | --pull) shift 2 ;;
    -v | --volume) mounts+=("$2"); shift 2 ;;
    -e | --env) envs+=("$2"); shift 2 ;;
    -*) printf 'docker-run-verifier: unsupported option %s\n' "$1" >&2; exit 125 ;;
    *) break ;;
  esac
done
[ "$#" -ge 2 ] || { printf 'docker-run-verifier: no image/command\n' >&2; exit 125; }
printf '%s\n' "$1" >>"${OWV_STUB_VERIFIER_IMAGES}"
shift

to_host() {
  local p="$1" m src rest dst
  for m in "${mounts[@]}"; do
    src="${m%%:*}"
    rest="${m#*:}"
    dst="${rest%%:*}"
    case "${p}" in
      "${dst}") printf '%s' "${src}"; return 0 ;;
      "${dst}"/*) printf '%s' "${src}${p#"${dst}"}"; return 0 ;;
    esac
  done
  # Not under any mount: inside a container it would not exist either.
  printf '/nonexistent-in-container%s' "${p}"
}

cenv=()
for kv in "${envs[@]}"; do
  case "${kv}" in
    *=*)
      key="${kv%%=*}"
      value="${kv#*=}"
      case "${value}" in /*) value="$(to_host "${value}")" ;; esac
      cenv+=("${key}=${value}")
      ;;
    *) cenv+=("${kv}=${!kv:-}") ;;
  esac
done

cmd=()
for a in "$@"; do
  case "${a}" in
    python3) cmd+=("${OWV_STUB_PYTHON}") ;;
    /*) cmd+=("$(to_host "${a}")") ;;
    *) cmd+=("${a}") ;;
  esac
done

# A verifier that exits 0 but prints something other than the one summary
# line, for the driver's output-shape check: OWV_STUB_VERIFIER_REPLACE_STDOUT
# replaces its stdout, OWV_STUB_VERIFIER_EXTRA_LINE appends a line to it.
if [ -n "${OWV_STUB_VERIFIER_REPLACE_STDOUT:-}" ]; then
  env -i PATH=/nonexistent "${cenv[@]}" "${cmd[@]}" >/dev/null
  printf '%s\n' "${OWV_STUB_VERIFIER_REPLACE_STDOUT}"
  exit 0
fi
if [ -n "${OWV_STUB_VERIFIER_EXTRA_LINE:-}" ]; then
  env -i PATH=/nonexistent "${cenv[@]}" "${cmd[@]}"
  printf '%s\n' "${OWV_STUB_VERIFIER_EXTRA_LINE}"
  exit 0
fi

exec env -i PATH=/nonexistent "${cenv[@]}" "${cmd[@]}"
EMU
  chmod 0755 "${STUB_BIN}/docker-run-verifier"
}

# A PATH carrying every command the test PATH does EXCEPT python*, i.e. the
# GPU runner host: docker, git and just are installed there and python3 is not.
# Symlinks to the real tools, so nothing else about the environment changes.
_path_without_python() {
  local nopy="${TMP}/nopy" dir tool name
  local -a dirs
  mkdir -p "${nopy}"
  IFS=: read -r -a dirs <<<"${PATH}"
  for dir in "${dirs[@]}"; do
    [ -d "${dir}" ] || continue
    [ "${dir}" = "${STUB_BIN}" ] && continue
    for tool in "${dir}"/*; do
      name="${tool##*/}"
      case "${name}" in python*) continue ;; esac
      [ -x "${tool}" ] || continue
      [ -e "${nopy}/${name}" ] || ln -s "${tool}" "${nopy}/${name}"
    done
  done
  printf '%s' "${STUB_BIN}:${nopy}"
}

# Run the driver to completion against the passing stub. Extra env assignments
# may be passed as KEY=VALUE arguments. Returns the driver's exit status;
# combined output lands in "${DRIVER_LOG}".
_run_driver_to_completion() {
  local rc=0
  env \
    PATH="${STUB_BIN}:${PATH}" \
    OWV_STUB_NAME="${STUB_PRODUCER}" \
    OWV_STUB_STARTED="${STARTED}" \
    OWV_STUB_ARGV="${ARGV_LOG}" \
    OWV_STUB_ATT_SRC="${ATT_SRC}" \
    OWV_STUB_PYTHON="${STUB_PYTHON}" \
    OWV_STUB_VERIFIER_IMAGES="${VERIFIER_IMAGES}" \
    OWV_STUB_ATT_DST="${ARTIFACTS}/${ATTESTATION_NAME}" \
    OWV_STUB_T0="${TMP}/producer-t0" \
    OWV_STUB_EVENTS="${EVENTS_LOG}" \
    GITHUB_ACTIONS= \
    TIER_B_INSTANCE="${STUB_INSTANCE}" \
    TIER_B_PRODUCER_IMAGE="stub/producer:0.0.0" \
    TIER_B_SCENE="${SCENE_FIXTURE}" \
    TIER_B_VIEWER_IMAGE="stub/viewer:e2e-test" \
    TIER_B_SERVE_PORT="5399" \
    TIER_B_SIGNAL_PORT="49399" \
    TIER_B_ARTIFACT_DIR="${ARTIFACTS}" \
    TIER_B_BOOT_TIMEOUT="30" \
    TIER_B_LOSS_POLL_SECONDS="0.1" \
    "$@" \
    bash "${DRIVER}" >"${DRIVER_LOG}" 2>&1 || rc=$?
  return "${rc}"
}

# Write an attestation of the shape the spec produces on a real pass.
# _write_attestation [KEY=VALUE ...] overrides individual JSON fields.
_write_attestation() {
  local commit="deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"
  local run_id="12345"
  local mean_luma="151.99"
  local max_luma="255"
  local bright="0.99988"
  local patch="0.05"
  local width="1920"
  local height="1080"
  local kv key value

  for kv in "$@"; do
    key="${kv%%=*}"
    value="${kv#*=}"
    case "${key}" in
      commit) commit="${value}" ;;
      run_id) run_id="${value}" ;;
      meanLuma) mean_luma="${value}" ;;
      maxLuma) max_luma="${value}" ;;
      brightFraction) bright="${value}" ;;
      patchFraction) patch="${value}" ;;
      width) width="${value}" ;;
      height) height="${value}" ;;
    esac
  done

  mkdir -p "${ARTIFACTS}"
  printf '%s\n' \
    '{' \
    "  \"commit\": \"${commit}\"," \
    "  \"run_id\": \"${run_id}\"," \
    "  \"width\": ${width}," \
    "  \"height\": ${height}," \
    "  \"meanLuma\": ${mean_luma}," \
    "  \"maxLuma\": ${max_luma}," \
    "  \"brightFraction\": ${bright}," \
    "  \"patchFraction\": ${patch}" \
    '}' \
    > "${ATT_SRC}"
}

@test "tier_b: a browser step that exits 0 without evidence is not a picture" {
  _write_passing_docker_stub

  run _run_driver_to_completion
  [ "${status}" -ne 0 ]
  grep -qiE 'attestation|evidence' "${DRIVER_LOG}"
}

# why: Stopping the producer at a fixed delay, or when the viewer merely starts,
# would cut the stream before there is a stable picture, so "reconnecting" would
# prove nothing about a stream that was running (owv#198). The expected order
# comes from the stub's own event log, not from the driver.
@test "tier_b: the producer is stopped only after the viewer reports a stable stream" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion
  [ -f "${EVENTS_LOG}" ]
  run grep -n -E '^(VIEWER_READY|STOP )' "${EVENTS_LOG}"
  [ "${lines[0]}" = "1:VIEWER_READY" ]
  [ "${lines[1]}" = "2:STOP ${STUB_PRODUCER}" ]
}

# why: The spec samples #stream-status only once the driver says the producer
# is really stopped (producer-stopped); a driver that stops the producer but
# never says so leaves the spec waiting until its bounded wait times out
# (owv#198). Expected order comes from the stub's own event log.
@test "tier_b: the driver tells the spec the producer was stopped, after the stop" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion OWV_STUB_WAIT_STOPPED=1
  [ "${status}" -eq 0 ]
  run grep -n -E '^(VIEWER_READY|STOP |SAW_PRODUCER_STOPPED)' "${EVENTS_LOG}"
  [ "${lines[0]}" = "1:VIEWER_READY" ]
  [ "${lines[1]}" = "2:STOP ${STUB_PRODUCER}" ]
  [ "${lines[2]}" = "3:SAW_PRODUCER_STOPPED" ]
}

# why: A spec that exits 0 and writes the attestation, but skips the
# producer-loss phase (skip, early return), must not leave Tier B green: the
# driver treats the absence of producer-loss evidence as a failure (owv#198).
@test "tier_b: a spec that never reached the producer-loss phase fails the run" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion OWV_STUB_LOSS_MODE=none
  [ "${status}" -ne 0 ]
  grep -q 'never reached the producer-loss phase' "${DRIVER_LOG}"
  ! grep -q 'PASS' "${DRIVER_LOG}"
  # And the producer was never stopped: no stable picture was ever announced
  # (owv#198 review round 1).
  [ -f "${EVENTS_LOG}" ]
  ! grep -q '^STOP ' "${EVENTS_LOG}"
}

# why: in the test above the ready file and VIEWER_READY appear at the same
# instant, so a driver that stops the producer after a fixed delay would still
# pass. Here the picture is only stable 2 s into the viewer run: the stub
# records STOP_BEFORE_READY (in ${EVENTS_LOG}.ready) if a STOP line already
# exists when it writes the ready file, so a stop at a fixed delay or at viewer start is caught
# (owv#198 review round 1).
@test "tier_b: the producer is not stopped before the spec writes producer-loss-ready" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion OWV_STUB_LOSS_READY_DELAY=2
  [ "${status}" -eq 0 ]
  # The stub's ready markers go to their own file so the main event log keeps
  # the shape the order tests above read.
  [ "$(cat "${EVENTS_LOG}.ready")" = "READY_WRITTEN" ]
  run grep -c "^STOP ${STUB_PRODUCER}\$" "${EVENTS_LOG}"
  assert_output "1"
}

# why: producer-loss-ready only proves the spec reached the producer-loss phase.
# The verdict is producer-loss.json; a spec that announced readiness but left no
# result (threw while sampling, was killed) must not leave Tier B green
# (owv#198).
@test "tier_b: a producer-loss phase that left no result fails the run" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion OWV_STUB_LOSS_MODE=ready_only
  [ "${status}" -ne 0 ]
  grep -q 'producer-loss.json' "${DRIVER_LOG}"
  ! grep -q 'PASS' "${DRIVER_LOG}"
}

# why: A producer that `docker stop` could not stop is still streaming, so a
# passing producer-loss.json from the spec cannot be about a real loss. The
# driver must not report a producer it failed to stop as stopped (owv#198).
@test "tier_b: a producer that could not be stopped fails the run" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion OWV_STUB_STOP_FAIL=1
  [ "${status}" -ne 0 ]
  grep -q 'producer was never stopped' "${DRIVER_LOG}"
  ! grep -q 'PASS' "${DRIVER_LOG}"
}

# why: the driver does not trust the spec's own "ok" alone. A result that is
# not a reconnecting -> terminal sequence inside 120000 ms must fail the run
# even when it claims ok:true, and ok:false must fail it too. Each row is a
# hand-written literal, in a different human spelling (spaced / compact)
# (owv#198).
@test "tier_b: a producer-loss result that is not a passing sequence fails the run" {
  local bad
  local -a rows=(
    '{"sequence":["reconnecting","terminal"],"elapsedMs":41800,"ok":false}'
    '{ "ok": true, "sequence": ["terminal"], "elapsedMs": 41800 }'
    '{"sequence":["reconnecting","terminal"],"elapsedMs":120001,"ok":true}'
  )
  for bad in "${rows[@]}"; do
    _write_passing_docker_stub
    _write_attestation
    printf '%s\n' "${bad}" >"${TMP}/loss-bad.json"

    run _run_driver_to_completion "OWV_STUB_LOSS_MODE=${TMP}/loss-bad.json"
    [ "${status}" -ne 0 ]
    grep -q 'producer-loss' "${DRIVER_LOG}"
    ! grep -q 'PASS' "${DRIVER_LOG}"
  done
}

# why: the app arms its 120000 ms terminal timer at the loss verdict, which
# needs 5 frozen samples x 1000 ms, while the spec measures from the stop. A
# result that carries the shared detection tolerance (5 x 1000 + 2000 = 7000 ms,
# script/ci/producer-loss-limits.json) must pass the driver at exactly
# 120000 + 7000 = 127000 ms and fail at 127001 ms. The expected bounds are the
# worked literals, in two spellings (compact / spaced) (owv#237).
@test "tier_b: the driver allows the detection tolerance past 120000 ms and no further" {
  local row want
  local -a rows=(
    '{"sequence":["reconnecting","terminal"],"elapsedMs":127000,"toleranceMs":7000,"ok":true}'
    '{ "ok": true, "toleranceMs": 7000, "elapsedMs": 127000, "sequence": ["reconnecting", "terminal"] }'
    '{"sequence":["reconnecting","terminal"],"elapsedMs":127001,"toleranceMs":7000,"ok":true}'
  )
  local -a wants=(pass pass fail)
  local i
  for i in "${!rows[@]}"; do
    row="${rows[${i}]}"
    want="${wants[${i}]}"
    _write_passing_docker_stub
    _write_attestation
    printf '%s\n' "${row}" >"${TMP}/loss-tol.json"

    run _run_driver_to_completion "OWV_STUB_LOSS_MODE=${TMP}/loss-tol.json"
    if [ "${want}" = pass ]; then
      [ "${status}" -eq 0 ]
      grep -q 'PASS' "${DRIVER_LOG}"
    else
      [ "${status}" -ne 0 ]
      ! grep -q 'PASS' "${DRIVER_LOG}"
    fi
  done
}

# why: the result is written by the spec, so the driver must not trust a
# tolerance the shared limits file (script/ci/producer-loss-limits.json, 7000 ms
# = 5 x 1000 + 2000) does not back; otherwise the spec could launder any
# lateness. 130000 ms with a claimed 99999 ms tolerance would pass a driver that
# only subtracts the claim, and must fail with a mismatch (owv#237).
@test "tier_b: the driver rejects a producer-loss tolerance the limits file does not back" {
  _write_passing_docker_stub
  _write_attestation
  printf '%s\n' \
    '{"sequence":["reconnecting","terminal"],"elapsedMs":130000,"toleranceMs":99999,"ok":true}' \
    >"${TMP}/loss-forged.json"

  run _run_driver_to_completion "OWV_STUB_LOSS_MODE=${TMP}/loss-forged.json"
  [ "${status}" -ne 0 ]
  ! grep -q 'PASS' "${DRIVER_LOG}"
  grep -q 'tolerance mismatch' "${DRIVER_LOG}"
}

# why: a toleranceMs that is present but not a non-negative integer (a string,
# a negative number) matches no number pattern; reading that as "absent" (0)
# would pass a result the spec wrote in an unknown shape. elapsedMs is a plain
# 41800 ms, inside the 120000 ms limit, so only a driver that fails closed on
# the malformed field rejects these rows (owv#237).
@test "tier_b: the driver fails closed on a malformed toleranceMs in the producer-loss result" {
  local row
  local -a rows=(
    '{"sequence":["reconnecting","terminal"],"elapsedMs":41800,"toleranceMs":"7000","ok":true}'
    '{ "ok": true, "toleranceMs": -5, "elapsedMs": 41800, "sequence": ["reconnecting", "terminal"] }'
  )
  for row in "${rows[@]}"; do
    _write_passing_docker_stub
    _write_attestation
    printf '%s\n' "${row}" >"${TMP}/loss-malformed.json"

    run _run_driver_to_completion "OWV_STUB_LOSS_MODE=${TMP}/loss-malformed.json"
    [ "${status}" -ne 0 ]
    ! grep -q 'PASS' "${DRIVER_LOG}"
  done
}

# why: the driver must take the tolerance from the limits file it is pointed at
# (TIER_B_LOSS_LIMITS, for tests only), not from a constant of its own. A file
# with poll 500 ms x 4 samples + 1000 ms grace backs 3000 ms, so a result
# claiming 3000 ms passes at 120000 + 3000 = 123000 ms and fails at 123001 ms
# (a driver hard-wiring 7000 ms would reject the claim as a mismatch). A
# pointed-at file that does not exist must fail with a message naming it as
# missing, not with an arithmetic error (owv#237).
@test "tier_b: the driver reads the tolerance from the limits file it is pointed at" {
  local row want
  local -a rows=(
    '{"sequence":["reconnecting","terminal"],"elapsedMs":123000,"toleranceMs":3000,"ok":true}'
    '{"sequence":["reconnecting","terminal"],"elapsedMs":123001,"toleranceMs":3000,"ok":true}'
  )
  local -a wants=(pass fail)
  local i
  printf '%s\n' '{ "frameStallPollMs": 500, "frameStallSamples": 4, "stopGraceMs": 1000 }' \
    >"${TMP}/limits-other.json"
  for i in "${!rows[@]}"; do
    row="${rows[${i}]}"
    want="${wants[${i}]}"
    _write_passing_docker_stub
    _write_attestation
    printf '%s\n' "${row}" >"${TMP}/loss-other.json"

    run _run_driver_to_completion "OWV_STUB_LOSS_MODE=${TMP}/loss-other.json" \
      "TIER_B_LOSS_LIMITS=${TMP}/limits-other.json"
    if [ "${want}" = pass ]; then
      [ "${status}" -eq 0 ]
      grep -q 'PASS' "${DRIVER_LOG}"
    else
      [ "${status}" -ne 0 ]
      ! grep -q 'PASS' "${DRIVER_LOG}"
    fi
  done

  _write_passing_docker_stub
  _write_attestation
  printf '%s\n' \
    '{"sequence":["reconnecting","terminal"],"elapsedMs":41800,"toleranceMs":7000,"ok":true}' \
    >"${TMP}/loss-nolimits.json"
  run _run_driver_to_completion "OWV_STUB_LOSS_MODE=${TMP}/loss-nolimits.json" \
    "TIER_B_LOSS_LIMITS=${TMP}/does-not-exist.json"
  [ "${status}" -ne 0 ]
  ! grep -q 'PASS' "${DRIVER_LOG}"
  grep -q 'does-not-exist.json is missing' "${DRIVER_LOG}"
}

# why: the producer-loss result (status sequence and elapsed time to the
# terminal state) must be readable from the Tier B log and from the GitHub step
# summary, not only from a file in the artifact dir (owv#198). The expected
# strings are hand-written from the literal the spec is stubbed to write
# (sequence reconnecting -> terminal, 41800 ms), in the two places a reader looks.
@test "tier_b: a passing producer-loss result is reported in the log and the step summary" {
  _write_passing_docker_stub
  _write_attestation
  local summary="${TMP}/step-summary.md"
  : >"${summary}"

  run _run_driver_to_completion GITHUB_STEP_SUMMARY="${summary}"
  [ "${status}" -eq 0 ]

  run grep -cF -- "[tier-b] producer-loss: reconnecting -> terminal after 41800 ms (limit 120000)" "${DRIVER_LOG}"
  assert_output "1"
  run grep -cF -- "### Tier B producer-loss" "${summary}"
  assert_output "1"
  run grep -cF -- "reconnecting -> terminal after 41800 ms" "${summary}"
  assert_output "1"
}

# why: the producer-loss figure is measured from the spec's first sight of the
# producer-stopped marker, and a bare number does not say so. Both report
# shapes (plain, and with the detection tolerance) must name that origin, in
# the log and in the step summary (owv#260, follow-up of owv#239). The
# expected strings are hand-written literals (the stubbed 41800 ms, the 7000 ms
# tolerance the default limits file backs), not rebuilt from the driver.
@test "tier_b: the producer-loss report states its time origin (since producer-stopped)" {
  local summary line
  local -a shapes=(plain tolerance)
  local shape
  for shape in "${shapes[@]}"; do
    _write_passing_docker_stub
    _write_attestation
    summary="${TMP}/step-summary-${shape}.md"
    : >"${summary}"
    if [ "${shape}" = plain ]; then
      run _run_driver_to_completion GITHUB_STEP_SUMMARY="${summary}"
    else
      printf '%s\n' \
        '{"sequence":["reconnecting","terminal"],"elapsedMs":41800,"toleranceMs":7000,"ok":true}' \
        >"${TMP}/loss-origin-tol.json"
      run _run_driver_to_completion GITHUB_STEP_SUMMARY="${summary}" \
        "OWV_STUB_LOSS_MODE=${TMP}/loss-origin-tol.json"
    fi
    [ "${status}" -eq 0 ]

    run grep -cF -- "since producer-stopped" "${DRIVER_LOG}"
    assert_output "1"
    run grep -cF -- "since producer-stopped" "${summary}"
    assert_output "1"

    line="$(grep -F -- "since producer-stopped" "${DRIVER_LOG}")"
    [[ "${line}" == *"after 41800 ms (limit 120000)"* ]]
    if [ "${shape}" = tolerance ]; then
      [[ "${line}" == *"detection tolerance 7000 ms"* ]]
    fi
  done
}

@test "tier_b: an attestation naming a different commit is rejected" {
  _write_passing_docker_stub
  _write_attestation commit=1111111111111111111111111111111111111111

  run _run_driver_to_completion \
    GITHUB_SHA=2222222222222222222222222222222222222222
  [ "${status}" -ne 0 ]
  grep -qiE 'commit' "${DRIVER_LOG}"
}

@test "tier_b: an attestation naming a different run is rejected" {
  _write_passing_docker_stub
  _write_attestation run_id=111

  run _run_driver_to_completion GITHUB_RUN_ID=222
  [ "${status}" -ne 0 ]
  grep -qiE 'run' "${DRIVER_LOG}"
}

@test "tier_b: a black frame in the attestation is rejected" {
  _write_passing_docker_stub
  _write_attestation meanLuma=0 maxLuma=0 brightFraction=0

  run _run_driver_to_completion
  [ "${status}" -ne 0 ]
}

@test "tier_b: a matching attestation with a real frame passes" {
  _write_passing_docker_stub
  _write_attestation commit=abc0000000000000000000000000000000000abc run_id=777

  run _run_driver_to_completion \
    GITHUB_SHA=abc0000000000000000000000000000000000abc \
    GITHUB_RUN_ID=777
  [ "${status}" -eq 0 ]
}

# The bug this case exists for: the acceptance spec reads GITHUB_SHA and
# GITHUB_RUN_ID from ITS OWN process environment, and it runs inside a
# container. The driver runs on the runner, where both are set. If they are
# not plumbed across that boundary the spec writes commit "" -- and the
# verifier, comparing against the runner's real SHA, refuses every single
# run. Fail-closed, so the invariant held; but the release path would have
# been dead on arrival, and no amount of verifier testing would have shown it,
# because the verifier was only ever fed fixtures written the way the author
# wished the producer wrote them.
#
# So this asserts the PLUMBING, not the parsing: the two flags are on the
# command line the driver actually emits.
@test "tier_b: the acceptance container is given the commit and run it must attest to" {
  _write_passing_docker_stub
  _write_attestation commit=abc0000000000000000000000000000000000abc run_id=777

  run _run_driver_to_completion \
    GITHUB_SHA=abc0000000000000000000000000000000000abc \
    GITHUB_RUN_ID=777
  [ "${status}" -eq 0 ]

  # ONLY the acceptance (viewer) container's command line -- the one that runs
  # run-tier-b.sh. The attestation verifier is a container too (#124) and is
  # handed the same two flags, so grepping the whole argv log would stay green
  # even if the viewer stopped receiving them.
  local viewer_argv
  viewer_argv="$(grep -- 'run-tier-b.sh' "${ARGV_LOG}")"
  [ "$(printf '%s\n' "${viewer_argv}" | wc -l)" -eq 1 ]
  [[ "${viewer_argv}" == *"-e GITHUB_SHA=abc0000000000000000000000000000000000abc"* ]]
  [[ "${viewer_argv}" == *"-e GITHUB_RUN_ID=777"* ]]
}

# ---------------------------------------------------------------------------
# THE SCENE (#103): this repo's file, run inside isaac's `stream` image.

# _producer_argv -- the producer's `docker run` line, i.e. the first one the
# driver emits (the viewer is the last).
_producer_argv() {
  head -n 1 "${ARGV_LOG}"
}

# why: The scene is this repo's file now, so the run must mount THAT file
# read-only and hand it to the image's Python launcher AS THE ENTRYPOINT. The
# official image's entrypoint is runheadless.sh, which treats a command as
# extra Kit arguments: passed as a command alone, the scene never ran and
# NVIDIA's full streaming app booted in its place
@test "tier_b: the producer runs this repo's scene, mounted read-only" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion
  [ "${status}" -eq 0 ]

  run _producer_argv
  assert_output --partial "-v ${SCENE_FIXTURE}:/owv/tier_b_producer.py:ro"
  assert_output --partial "--entrypoint /isaac-sim/python.sh"
  assert_output --regexp ' stub/producer:0\.0\.0 /owv/tier_b_producer\.py$'
}

# why: The official image's own user (isaac-sim) owns Kit's directories, so
# nothing needs root; the old `--user 0:0` was a workaround for isaac#244 in
# an image this repo no longer runs. An explicit override is still honoured
@test "tier_b: the producer runs as the image's own user unless told otherwise" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion
  [ "${status}" -eq 0 ]
  run _producer_argv
  refute_output --partial "--user"

  : >"${ARGV_LOG}"
  run _run_driver_to_completion TIER_B_PRODUCER_USER=0:0
  [ "${status}" -eq 0 ]
  run _producer_argv
  assert_output --partial " --user 0:0 "
}

# why: --ipc=host shares the HOST's /dev/shm, where carb names its shared
# memory by PID; container PIDs repeat, so a file another uid left behind
# stopped Kit from booting (`Failed to create shared memory named
# carb-RStringInternals-14`). A private IPC namespace with room for the media
# pipeline (which allocates on client attach) has neither problem
@test "tier_b: the producer gets a private, sized /dev/shm, not the host's" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion
  [ "${status}" -eq 0 ]
  run _producer_argv
  assert_output --partial "--shm-size=2g"
  refute_output --partial "--ipc=host"
}

# why: owv#167 -- with --network=host Kit bound its signaling/media ports in
# the shared runner's namespace, so a Kit stream from another job on the same
# host collided with it (NVST_R_BUSY). This asserts only the ABSENCE half on
# the real argv of every `docker run` the driver emits: no host network, no
# published port. That the producer is private and the viewer joins it is the
# next test's job; absence alone passes for any other network too
@test "tier_b: no docker run uses the host network or publishes a port" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion
  [ "${status}" -eq 0 ]

  # Both the producer and the viewer must have been started.
  [ "$(wc -l <"${ARGV_LOG}")" -ge 2 ]

  run _assert_argv_log_clean "${ARGV_LOG}"
  [ "${status}" -eq 0 ]
}

# _assert_argv_log_clean LOG -- apply _forbidden_run_args to every logged
# `docker run` line; print each offence with its line and return 1 when any
# line is not clean. owv#168.
_assert_argv_log_clean() {
  local line offences rc=0
  while IFS= read -r line; do
    offences="$(_forbidden_run_args "${line}")"
    if [[ -n "${offences}" ]]; then
      printf '%s\n  in: %s\n' "${offences}" "${line}"
      rc=1
    fi
  done <"$1"
  return "${rc}"
}

# _network_args LINE -- print the network selection of one `docker run` argv
# line, one token per line: the value after `--network`/`--net`, or the value
# of `--network=X`/`--net=X`. Structural (token walk), so both spellings of the
# flag are read the same way. Prints nothing when the line selects no network.
_network_args() {
  local prev="" arg
  for arg in $1; do
    case "${prev}" in
      --network | --net) printf '%s\n' "${arg}" ;;
    esac
    case "${arg}" in
      --network=* | --net=*) printf '%s\n' "${arg#*=}" ;;
    esac
    prev="${arg}"
  done
}

# _forbidden_run_args LINE -- token walk over one `docker run` argv line; print
# one offence per line, nothing when the line is clean. owv#168: decides per
# token (and the previous token), so it does not depend on how the flag is
# spelled: `-p 8080:80`, attached `-p8080:80`, `--publish`, `--publish=...`.
_forbidden_run_args() {
  local prev="" arg
  for arg in $1; do
    case "${prev}:${arg}" in
      --network:host | --net:host) printf 'network host: %s %s\n' "${prev}" "${arg}" ;;
    esac
    case "${arg}" in
      --network=host | --net=host) printf 'network host: %s\n' "${arg}" ;;
      -p | --publish | --publish=* | -p?*) printf 'publish: %s\n' "${arg}" ;;
      -P | --publish-all) printf 'publish-all: %s\n' "${arg}" ;;
      -[A-Za-z][A-Za-z]*) _cluster_forbidden "${arg}" ;;
    esac
    prev="${arg}"
  done
}

# _cluster_forbidden ARG -- clustered short flags (`-dp`, `-itp8080:80`): walk
# the letters left to right; a letter that takes a value (-a -c -e -h -l -m -u
# -v -w) ends the cluster because the rest is that value, `p` publishes and `P`
# publishes all.
_cluster_forbidden() {
  local arg="$1" i ch
  for ((i = 1; i < ${#arg}; i++)); do
    ch="${arg:i:1}"
    case "${ch}" in
      p) printf 'publish: %s\n' "${arg}"; return 0 ;;
      P) printf 'publish-all: %s\n' "${arg}"; return 0 ;;
      a | c | e | h | l | m | u | v | w) return 0 ;;
    esac
  done
}

# why: owv#168 -- the argv guard above must not depend on how a human spells a
# flag. `docker run --help` documents `-p, --publish`; the short form accepts a
# detached value (`-p 8080:80`) and an attached one (`-p8080:80`). Each row is
# a literal argv line as the stub logs it (`"$*"`), written by hand, not built
# from the helper's own rules. Reject rows must print an offence; accept rows
# must print nothing (a flag that merely carries a port-looking value is legal)
@test "tier_b: the argv check rejects every spelling of host network and publish" {
  local line
  for line in \
    "run -p8080:80 img" \
    "run -p 8080:80 img"; do
    run _forbidden_run_args "${line}"
    [ "${status}" -eq 0 ]
    [ -n "${output}" ] || { printf 'not rejected: %s\n' "${line}" >&2; return 1; }
  done

  for line in \
    "run -e PORT=8080 img"; do
    run _forbidden_run_args "${line}"
    [ "${status}" -eq 0 ]
    [ -z "${output}" ] || { printf 'wrongly rejected: %s\n' "${line}" >&2; return 1; }
  done
}

# why: owv#168 -- `-P` / `--publish-all` publishes every EXPOSEd port to a
# random host port, the same leak as `-p`. `docker run --help` documents
# `-P, --publish-all`. Reject rows are literal argv lines; accept rows carry a
# value that merely looks like the flag (`MODE=P`) or an `--expose`, which only
# declares a port and publishes nothing, so a bare substring match on `P` or
# `publish` would wrongly reject them
@test "tier_b: the argv check rejects publish-all in both spellings" {
  local line
  for line in \
    "run -P img" \
    "run --publish-all img"; do
    run _forbidden_run_args "${line}"
    [ "${status}" -eq 0 ]
    [ -n "${output}" ] || { printf 'not rejected: %s\n' "${line}" >&2; return 1; }
  done

  for line in \
    "run -e MODE=P img" \
    "run --expose 8080 img"; do
    run _forbidden_run_args "${line}"
    [ "${status}" -eq 0 ]
    [ -z "${output}" ] || { printf 'wrongly rejected: %s\n' "${line}" >&2; return 1; }
  done
}

# why: owv#168 -- `--network` has the alias `--net` (`docker run --help`), and
# each accepts a detached value (`--network host`) or an `=`-joined one
# (`--network=host`). All four spellings put the container on the host network
# and must be rejected. Accept rows join another container's namespace or pick
# a private/none network: only the value `host` is forbidden, so matching any
# `--network` flag (or relying on which spelling comes last) would wrongly
# reject them
@test "tier_b: the argv check rejects the host network in every spelling" {
  local line
  for line in \
    "run --network=host img" \
    "run --network host img" \
    "run --net=host img" \
    "run --net host img"; do
    run _forbidden_run_args "${line}"
    [ "${status}" -eq 0 ]
    [ -n "${output}" ] || { printf 'not rejected: %s\n' "${line}" >&2; return 1; }
  done

  for line in \
    "run --network container:owv-tierb-x-producer img" \
    "run --network=bridge img" \
    "run --net container:x img" \
    "run --net=none img"; do
    run _forbidden_run_args "${line}"
    [ "${status}" -eq 0 ]
    [ -z "${output}" ] || { printf 'wrongly rejected: %s\n' "${line}" >&2; return 1; }
  done
}

# why: owv#168 -- docker accepts clustered short flags (`-dp 8080:80`,
# `-itp8080:80`): boolean letters, then `p`, which publishes. A whole-token
# check never sees the `p`. Accept rows keep the cluster rule from over-reaching:
# `-it` has no `p`, and in `-dv /a:/b` / `-dvp:/x` the `v` takes a value, so the
# `p` after it is part of that value, not a publish flag
@test "tier_b: the argv check rejects publish inside a clustered short flag" {
  local line
  for line in \
    "run -dp 8080:80 img" \
    "run -itp8080:80 img"; do
    run _forbidden_run_args "${line}"
    [ "${status}" -eq 0 ]
    [ -n "${output}" ] || { printf 'not rejected: %s\n' "${line}" >&2; return 1; }
  done

  for line in \
    "run -it img" \
    "run -dv /a:/b img" \
    "run -dvp:/x img"; do
    run _forbidden_run_args "${line}"
    [ "${status}" -eq 0 ]
    [ -z "${output}" ] || { printf 'wrongly rejected: %s\n' "${line}" >&2; return 1; }
  done
}

# why: owv#168 review round 1 -- `--publish` (detached value) and `--publish=`
# (joined value) are the long spellings of `-p`; no other row exercised them, so
# dropping them from the helper went unnoticed. Reject rows are literal argv
# lines. Accept rows carry text that merely resembles a publish flag: the value
# `MODE=--publish`, and the look-alike long flags `--platform` / `--pull` /
# `--pid` that start with `-p` letters but publish nothing
@test "tier_b: the argv check rejects --publish and --publish= and accepts look-alikes" {
  local line
  for line in \
    "run --publish 8080:80 img" \
    "run --publish=8080:80 img" \
    "run -d --publish=127.0.0.1:8080:80 img"; do
    run _forbidden_run_args "${line}"
    [ "${status}" -eq 0 ]
    [ -n "${output}" ] || { printf 'not rejected: %s\n' "${line}" >&2; return 1; }
  done

  for line in \
    "run -e MODE=--publish img" \
    "run --platform linux/amd64 img" \
    "run --pull never --pid host img"; do
    run _forbidden_run_args "${line}"
    [ "${status}" -eq 0 ]
    [ -z "${output}" ] || { printf 'wrongly rejected: %s\n' "${line}" >&2; return 1; }
  done
}

# why: owv#168 -- the spelling-independent rules only protect the driver if the
# scan of the stub's argv log actually applies them to every logged line. Rows
# are hand-written logs: one with an attached `-p8080:80` on its second line
# (the spelling the old whole-token check let through) must fail and name the
# offending line; a log of ordinary value-carrying flags must pass
@test "tier_b: scanning an argv log fails on a line that publishes a port" {
  printf '%s\n' "run --rm --name a img" "run -d -p8080:80 img" >"${ARGV_LOG}"
  run _assert_argv_log_clean "${ARGV_LOG}"
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"-p8080:80"* ]]

  printf '%s\n' "run --rm --name a img" "run -e PORT=8080 --network container:a img" >"${ARGV_LOG}"
  run _assert_argv_log_clean "${ARGV_LOG}"
  [ "${status}" -eq 0 ]
}

# why: owv#167 -- the wiring that makes the isolation usable. The producer
# selects NO network (docker's private default bridge, so its listeners are
# invisible to the host), and the viewer/browser joins THAT namespace so
# 127.0.0.1 reaches Kit. A viewer on its own bridge could not reach a Kit
# bound to the producer's loopback, so absence checks alone cannot catch it
@test "tier_b: the producer has a private network and the viewer joins it, still dialing 127.0.0.1" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion
  [ "${status}" -eq 0 ]

  local producer viewer
  producer="$(head -n 1 "${ARGV_LOG}")"
  viewer="$(grep -F -- "--name owv-tierb-${STUB_INSTANCE}-viewer" "${ARGV_LOG}")"
  [ -n "${viewer}" ]

  # Producer: no network flag at all.
  run _network_args "${producer}"
  [ -z "${output}" ]

  # Viewer: exactly one network flag, container:<producer name>.
  run _network_args "${viewer}"
  [ "${output}" = "container:${STUB_PRODUCER}" ]

  # Still dials loopback, and the producer still advertises it.
  case " ${viewer} " in
    *" SIGNALING_SERVER=127.0.0.1 "*) ;;
    *) printf 'viewer does not dial 127.0.0.1: %s\n' "${viewer}" >&2; return 1 ;;
  esac
  case " ${producer} " in
    *" PUBLIC_IP=127.0.0.1 "*) ;;
    *) printf 'producer does not advertise 127.0.0.1: %s\n' "${producer}" >&2; return 1 ;;
  esac

  # Unaffected by the namespace change.
  case " ${producer} " in
    *" --shm-size=2g "*) ;;
    *) printf 'producer lost --shm-size=2g: %s\n' "${producer}" >&2; return 1 ;;
  esac
  case " ${producer} " in
    *" --gpus all "*) ;;
    *) printf 'producer lost --gpus all: %s\n' "${producer}" >&2; return 1 ;;
  esac
}

# why: owv#167 acceptance 4 -- the isolation is the claim, so prove it with a
# REAL listener on the host holding the default serve and signaling ports. The
# old driver probed host 127.0.0.1 and shifted to 5400/49400; a private
# namespace does not care, so the ports it hands the containers stay the
# defaults and the run still passes. TIER_B_*_PORT are blanked so the default
# path is the one exercised (the helper otherwise pins them)
@test "tier_b: host listeners on the serve and signaling ports do not change the run" {
  _write_passing_docker_stub
  _write_attestation

  local holder="${TMP}/holder.py" ready="${TMP}/holder-ready" hpid waited=0
  printf '%s\n' \
    'import socket, sys, time' \
    'socks = []' \
    'for port in (5399, 49399):' \
    '    s = socket.socket()' \
    '    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)' \
    '    s.bind(("127.0.0.1", port))' \
    '    s.listen(1)' \
    '    socks.append(s)' \
    'open(sys.argv[1], "w").close()' \
    'time.sleep(120)' \
    >"${holder}"
  "${STUB_PYTHON}" "${holder}" "${ready}" &
  hpid=$!
  while [ ! -f "${ready}" ] && [ "${waited}" -lt 100 ]; do
    sleep 0.1
    waited=$((waited + 1))
  done
  [ -f "${ready}" ]

  # Premise: the ports really are taken on the host.
  run bash -c 'exec 3<>/dev/tcp/127.0.0.1/5399 && exec 4<>/dev/tcp/127.0.0.1/49399'
  [ "${status}" -eq 0 ]

  local rc=0
  _run_driver_to_completion TIER_B_SERVE_PORT= TIER_B_SIGNAL_PORT= || rc=$?
  kill "${hpid}" 2>/dev/null || true
  wait "${hpid}" 2>/dev/null || true
  [ "${rc}" -eq 0 ]

  local viewer
  viewer="$(grep -F -- "--name owv-tierb-${STUB_INSTANCE}-viewer" "${ARGV_LOG}")"
  case " ${viewer} " in
    *" SERVE_PORT=5399 "*) ;;
    *) printf 'serve port shifted: %s\n' "${viewer}" >&2; return 1 ;;
  esac
  case " ${viewer} " in
    *" SIGNALING_PORT=49399 "*) ;;
    *) printf 'signaling port shifted: %s\n' "${viewer}" >&2; return 1 ;;
  esac

  # owv#171: the ports above are the driver's fixed defaults whatever the
  # network mode is, so they cannot show the isolation. The viewer must be in
  # the producer's private namespace; --network=host would also keep them.
  run _network_args "${viewer}"
  case "${output}" in
    "container:${STUB_PRODUCER}") ;;
    *) printf 'viewer is not in the producer namespace: %s\n' "${output}" >&2; return 1 ;;
  esac
}

# why: owv#167 -- the private namespace is the producer's own, so the driver
# needs no docker network of its own and therefore has none to leak. Observed
# on every docker subcommand the driver issues (a wrapper logs them), not on
# the script text: a created network would show up as `network create`, and
# would then have to be removed on the cleanup path
@test "tier_b: the driver creates no docker network, so none can leak" {
  _write_passing_docker_stub
  _write_attestation
  mv "${STUB_BIN}/docker" "${STUB_BIN}/docker-real"
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'printf "%s\n" "${1:-}" >>"${OWV_STUB_SUBCMDS}"' \
    'exec "$(dirname "$0")/docker-real" "$@"' \
    >"${STUB_BIN}/docker"
  chmod 0755 "${STUB_BIN}/docker"

  run _run_driver_to_completion OWV_STUB_SUBCMDS="${TMP}/subcmds.log"
  [ "${status}" -eq 0 ]

  # Premise: the wrapper really saw the run (otherwise absence proves nothing).
  grep -qx run "${TMP}/subcmds.log"
  run grep -x network "${TMP}/subcmds.log"
  [ "${status}" -ne 0 ]
}

# why: The official image refuses to start without ACCEPT_EULA=Y (approved by
# the repo owner, 2026-11-21). PRIVACY_CONSENT opts in to data collection and
# must stay off: nothing here needs it
@test "tier_b: the producer accepts the EULA and does not opt in to data collection" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion
  [ "${status}" -eq 0 ]
  run _producer_argv
  assert_output --partial "-e ACCEPT_EULA=Y"
  refute_output --partial "PRIVACY_CONSENT"
}

# why: A missing scene must stop the run before any container exists. Handed
# to docker, a missing bind-mount source is silently CREATED as an empty
# directory, and the failure surfaces minutes later as Kit refusing to run it
@test "tier_b: a missing scene fails before any container starts" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion TIER_B_SCENE="${TMP}/no-such-scene.py"
  [ "${status}" -ne 0 ]
  [ ! -e "${STARTED}" ]
  grep -qF "${TMP}/no-such-scene.py" "${DRIVER_LOG}"
}

# why: Without an override the scene is the one this repo ships, resolved from
# the checkout -- here the driver sits at /ci/, so the checkout root is / and
# the file is absent, which also proves the default path is checked, not
# assumed
@test "tier_b: by default the scene is the repo's test/e2e/producer/tier_b_producer.py" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion TIER_B_SCENE=
  [ "${status}" -ne 0 ]
  [ ! -e "${STARTED}" ]
  grep -qF "/test/e2e/producer/tier_b_producer.py is not a file" "${DRIVER_LOG}"
}

# An attestation planted before the run is not this run's evidence.
@test "tier_b: an attestation left behind before the run is discarded" {
  _write_passing_docker_stub
  _write_attestation
  # Planted directly in the artifact dir, as an earlier step in the job could:
  # the workflow's pre-clean runs before checkout and the driver only mkdir -p's
  # this directory. Staging it (the stub path) is how a REAL run delivers it.
  cp "${ATT_SRC}" "${ARTIFACTS}/${ATTESTATION_NAME}"
  # ...and the acceptance container writes nothing, which is the whole point:
  # the planted file is the ONLY evidence, and it is not this run's.
  rm -f "${ATT_SRC}"

  run _run_driver_to_completion
  [ "${status}" -ne 0 ]
}

# ---------------------------------------------------------------------------
# NO python3 ON THE HOST (#124).
#
# The GPU runner host carries docker, git and just -- and nothing else, by
# rule. The driver used to verify the attestation with the HOST's python3, so
# on that host a run whose browser step had already passed (`1 passed`,
# `tier-b: PASS`) still ended `python3 is required to verify the attestation`,
# exit 1. Fail-closed, so nothing unsafe shipped; but the picture gate could
# never go green there.
#
# These cases run the driver with python3 REMOVED from PATH and only the docker
# stub available, which is that host. The verifier must still run -- in a
# container -- and must still refuse everything it refused before.

# why: The GPU runner host has no python3; a real, matching attestation must
# still be verified there, inside a container, and exit 0
@test "tier_b: with no python3 on the host, a matching attestation is verified" {
  _write_passing_docker_stub
  _write_attestation commit=abc0000000000000000000000000000000000abc run_id=777
  local host_path
  host_path="$(_path_without_python)"

  # The premise, checked rather than assumed.
  run env PATH="${host_path}" bash -c 'command -v python3'
  assert_failure

  run _run_driver_to_completion PATH="${host_path}" \
    GITHUB_SHA=abc0000000000000000000000000000000000abc \
    GITHUB_RUN_ID=777
  [ "${status}" -eq 0 ]
  grep -q 'attestation verified: 1920x1080 meanLuma=' "${DRIVER_LOG}"
}

# why: Moving the verifier into a container must not open the gate: a
# commit that is not this run's is still refused with no host python3
@test "tier_b: with no python3 on the host, a different commit is still rejected" {
  _write_passing_docker_stub
  _write_attestation commit=1111111111111111111111111111111111111111

  run _run_driver_to_completion PATH="$(_path_without_python)" \
    GITHUB_SHA=2222222222222222222222222222222222222222
  [ "${status}" -ne 0 ]
  # The VERIFIER's refusal, not merely a non-zero exit: a driver that never
  # verified at all exits non-zero too.
  grep -qF "attestation commit is '1111111111111111111111111111111111111111', but this run publishes '2222222222222222222222222222222222222222'" "${DRIVER_LOG}"
}

# why: Same for a run that is not this run -- asserted on the verifier's
# own refusal, since a run that never verified also exits non-zero
@test "tier_b: with no python3 on the host, a different run is still rejected" {
  _write_passing_docker_stub
  _write_attestation run_id=111

  run _run_driver_to_completion PATH="$(_path_without_python)" \
    GITHUB_RUN_ID=222
  [ "${status}" -ne 0 ]
  grep -qF "attestation run_id is '111', but this run publishes '222'" "${DRIVER_LOG}"
}

# why: Same for a degenerate (black) frame, asserted on the verifier's
# refusal
@test "tier_b: with no python3 on the host, a black frame is still rejected" {
  _write_passing_docker_stub
  _write_attestation meanLuma=0 maxLuma=0 brightFraction=0

  run _run_driver_to_completion PATH="$(_path_without_python)"
  [ "${status}" -ne 0 ]
  grep -qF "attested frame is black" "${DRIVER_LOG}"
}

# why: Same for an attestation that is not JSON at all, asserted on the
# verifier's refusal
@test "tier_b: with no python3 on the host, an unparseable attestation is rejected" {
  _write_passing_docker_stub
  printf '%s\n' '{"commit": ' > "${ATT_SRC}"

  run _run_driver_to_completion PATH="$(_path_without_python)"
  [ "${status}" -ne 0 ]
  grep -qF "tier-b-attestation.json is not valid JSON" "${DRIVER_LOG}"
}

# why: The verifier image cannot be pulled (registry down, no network):
# nothing verified the picture, so the driver must exit non-zero
@test "tier_b: a verifier image that cannot be pulled is a failure, not a pass" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion PATH="$(_path_without_python)" \
    OWV_STUB_MISSING_IMAGE='/library/python@sha256:'
  [ "${status}" -ne 0 ]
  grep -qF "cannot pull the attestation verifier image" "${DRIVER_LOG}"
}

# why: The summary is what publish-image is handed; a verifier container
# that exits 0 having printed more than the one summary line must not be
# read as a picture
@test "tier_b: verifier output with an extra line is not a frame summary" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion PATH="$(_path_without_python)" \
    OWV_STUB_VERIFIER_EXTRA_LINE='ok'
  [ "${status}" -ne 0 ]
  grep -qF "attestation verifier printed no frame summary" "${DRIVER_LOG}"
}

# why: Same for a verifier container that exits 0 printing something that
# is not the summary shape at all
@test "tier_b: verifier output that is not the summary shape is refused" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion PATH="$(_path_without_python)" \
    OWV_STUB_VERIFIER_REPLACE_STDOUT='ok'
  [ "${status}" -ne 0 ]
  grep -qF "attestation verifier printed no frame summary" "${DRIVER_LOG}"
}

# why: The verifier container is what decides the gate, so it must be the
# image the driver names (pinned by digest: GHCR/Hub tags are mutable), run
# offline, and handed the commit and run it binds the attestation to -- an
# unset GITHUB_SHA reads as "not applicable" to the verifier, so a missing
# `-e` would silently disable the commit check
@test "tier_b: the verifier runs offline in a digest-pinned image with the commit and run passed in" {
  _write_passing_docker_stub
  _write_attestation commit=abc0000000000000000000000000000000000abc run_id=777

  run _run_driver_to_completion PATH="$(_path_without_python)" \
    GITHUB_SHA=abc0000000000000000000000000000000000abc \
    GITHUB_RUN_ID=777
  [ "${status}" -eq 0 ]

  run cat "${VERIFIER_IMAGES}"
  assert_success
  assert_output --regexp '^[^[:space:]]+@sha256:[0-9a-f]{64}$'

  local verify_argv
  verify_argv="$(grep -- 'verify_tier_b_attestation.py' "${ARGV_LOG}")"
  [ "$(printf '%s\n' "${verify_argv}" | wc -l)" -eq 1 ]
  [[ "${verify_argv}" == *"--network=none"* ]]
  [[ "${verify_argv}" == *"--read-only"* ]]
  [[ "${verify_argv}" == *":/verify:ro "* ]]
  [[ "${verify_argv}" == *":/attest/tier-b-attestation.json:ro "* ]]
  [[ "${verify_argv}" == *"python3 -I -B /verify/verify_tier_b_attestation.py"* ]]
  [[ "${verify_argv}" == *"-e GITHUB_SHA=abc0000000000000000000000000000000000abc"* ]]
  [[ "${verify_argv}" == *"-e GITHUB_RUN_ID=777"* ]]
  [[ "${verify_argv}" == *"--name owv-tierb-${STUB_INSTANCE}-verifier"* ]]
}

# ---------------------------------------------------------------------------
# BOOT PHASES (#147).
#
# The driver used to wait for ONE span -- producer start -> scene ready --
# under one 900 s budget, so a slow container start ate the budget meant for
# Kit, and a timeout could not say which part was slow. The wait is now two
# phases, each with its own budget measured from its own start: container
# start -> the scene's start line, printed before Kit is imported
# (TIER_B_KIT_START_TIMEOUT), then that line -> the scene's ready line
# (TIER_B_SCENE_READY_TIMEOUT). The 900 s TIER_B_BOOT_TIMEOUT stays, as the
# backstop over both.
#
# These cases run the driver against a producer whose log unfolds IN TIME
# (`_write_logs_script_emulator`): each line appears that many milliseconds
# after the producer's `docker run`, stamped the way `docker logs
# --timestamps` stamps it. Every line the scene prints -- its start, app and
# ready lines -- is taken from the scene itself.

# _scene_ready_line -- the scene's ready line, from the scene's own function.
_scene_ready_line() {
  python3 -c "import importlib.util, sys
spec = importlib.util.spec_from_file_location('p', sys.argv[1])
p = importlib.util.module_from_spec(spec)
spec.loader.exec_module(p)
print(p._ready_line(49399, '127.0.0.1'))" /e2e-producer/tier_b_producer.py
}

# _scene_line NAME -- one of the scene's boot-line constants (START_MARKER,
# APP_READY_MARKER), from the scene itself.
_scene_line() {
  python3 -c "import importlib.util, sys
spec = importlib.util.spec_from_file_location('p', sys.argv[1])
p = importlib.util.module_from_spec(spec)
spec.loader.exec_module(p)
print(getattr(p, sys.argv[2]))" /e2e-producer/tier_b_producer.py "$1"
}

# _log_script ROW... -- write the producer's timed log; each ROW is
# `<ms after start>|<line>`.
_log_script() {
  local row
  : >"${TMP}/log-script.tsv"
  for row in "$@"; do
    printf '%s\t%s\n' "${row%%|*}" "${row#*|}" >>"${TMP}/log-script.tsv"
  done
  printf '%s' "${TMP}/log-script.tsv"
}

# why: A passing run states every boot phase and ends with one summary line
# (container, Kit start, stream server, app ready, scene ready, first frame,
# total), in the CI log and in the evidence directory alike
@test "tier_b: a passing run reports each boot phase and one summary line" {
  _write_passing_docker_stub
  _write_attestation
  local script
  script="$(_log_script \
    "300|$(_scene_line START_MARKER)" \
    "800|Started primary stream server on signal port 49399" \
    "1200|$(_scene_line APP_READY_MARKER)" \
    "1500|$(_scene_ready_line)")"

  run _run_driver_to_completion OWV_STUB_LOG_SCRIPT="${script}" \
    TIER_B_POLL_SECONDS=1
  [ "${status}" -eq 0 ]

  local pattern='boot phases: container=[0-9]+\.[0-9]s kit_start=[0-9]+\.[0-9]s stream_server=[0-9]+\.[0-9]s app_ready=[0-9]+\.[0-9]s scene_ready=[0-9]+\.[0-9]s first_frame=[0-9]+\.[0-9]s total=[0-9]+\.[0-9]s$'
  run grep -cE "\[tier-b\] ${pattern}" "${DRIVER_LOG}"
  assert_output "1"
  run grep -cE "^${pattern}" "${ARTIFACTS}/boot-phases.txt"
  assert_output "1"
}

# why: The first phase has its own budget: a producer that writes nothing at
# all fails once TIER_B_KIT_START_TIMEOUT is used up -- long before the 900 s
# total -- and the message names the phase and the variable
@test "tier_b: a producer that never starts Kit fails in the container phase" {
  _write_passing_docker_stub
  _write_attestation
  local script started=${SECONDS}
  script="$(_log_script)"

  run _run_driver_to_completion OWV_STUB_LOG_SCRIPT="${script}" \
    TIER_B_POLL_SECONDS=1 TIER_B_KIT_START_TIMEOUT=2 \
    TIER_B_SCENE_READY_TIMEOUT=60 TIER_B_BOOT_TIMEOUT=60
  [ "${status}" -ne 0 ]
  [ $((SECONDS - started)) -lt 30 ]
  grep -qF "phase 'container -> Kit start' timed out" "${DRIVER_LOG}"
  grep -qF "TIER_B_KIT_START_TIMEOUT" "${DRIVER_LOG}"
  # The browser never ran: a boot failure is not handed to the viewer.
  run grep -c -- 'run-tier-b.sh' "${ARGV_LOG}"
  assert_output "0"
}

# why: Output that is not the scene's start line is not Kit starting. A
# launcher line before it, or `docker logs` failing and leaving the daemon's
# own error where the log would be, must keep the driver in the container
# phase -- else the scene budget would start from a moment Kit never reached
# and the container phase's own budget would stop being checked
@test "tier_b: other output, or docker logs failing, is not Kit starting" {
  _write_passing_docker_stub
  _write_attestation
  local script started=${SECONDS}
  script="$(_log_script "0|launcher output that is not the scene")"

  run _run_driver_to_completion OWV_STUB_LOG_SCRIPT="${script}" \
    TIER_B_POLL_SECONDS=1 TIER_B_KIT_START_TIMEOUT=2 \
    TIER_B_SCENE_READY_TIMEOUT=60 TIER_B_BOOT_TIMEOUT=60
  [ "${status}" -ne 0 ]
  [ $((SECONDS - started)) -lt 30 ]
  grep -qF "phase 'container -> Kit start' timed out" "${DRIVER_LOG}"
  run grep -c "Kit started:" "${DRIVER_LOG}"
  assert_output "0"

  started=${SECONDS}
  run _run_driver_to_completion OWV_STUB_LOGS_FAIL=1 \
    TIER_B_POLL_SECONDS=1 TIER_B_KIT_START_TIMEOUT=2 \
    TIER_B_SCENE_READY_TIMEOUT=60 TIER_B_BOOT_TIMEOUT=60
  [ "${status}" -ne 0 ]
  [ $((SECONDS - started)) -lt 30 ]
  grep -qF "phase 'container -> Kit start' timed out" "${DRIVER_LOG}"
  run grep -c "Kit started:" "${DRIVER_LOG}"
  assert_output "0"
}

# why: The second phase has its own budget too: Kit started but the scene
# never reported ready, so the failure names that phase and its variable,
# and the summary still shows the Kit start it did reach
@test "tier_b: a scene that never gets ready fails in the Kit phase, naming it" {
  _write_passing_docker_stub
  _write_attestation
  local script started=${SECONDS}
  script="$(_log_script "0|$(_scene_line START_MARKER)")"

  run _run_driver_to_completion OWV_STUB_LOG_SCRIPT="${script}" \
    TIER_B_POLL_SECONDS=1 TIER_B_KIT_START_TIMEOUT=60 \
    TIER_B_SCENE_READY_TIMEOUT=2 TIER_B_BOOT_TIMEOUT=60
  [ "${status}" -ne 0 ]
  [ $((SECONDS - started)) -lt 30 ]
  grep -qF "phase 'Kit start -> scene ready' timed out" "${DRIVER_LOG}"
  grep -qF "TIER_B_SCENE_READY_TIMEOUT" "${DRIVER_LOG}"
  grep -qE 'boot phases: container=[^ ]+ kit_start=[0-9]+\.[0-9]s stream_server=n/a app_ready=n/a scene_ready=n/a first_frame=n/a' "${DRIVER_LOG}"
}

# why: The point of #147: the scene budget is counted from Kit's start, not
# from the container's. Kit starts 4 s in and is ready 1 s later; a 3 s scene
# budget holds, which it could not if it were counted from the container
@test "tier_b: the scene budget starts when Kit starts, not when the container does" {
  _write_passing_docker_stub
  _write_attestation
  local script
  script="$(_log_script \
    "4000|$(_scene_line START_MARKER)" \
    "5000|$(_scene_ready_line)")"

  run _run_driver_to_completion OWV_STUB_LOG_SCRIPT="${script}" \
    TIER_B_POLL_SECONDS=1 TIER_B_KIT_START_TIMEOUT=30 \
    TIER_B_SCENE_READY_TIMEOUT=3 TIER_B_BOOT_TIMEOUT=60
  [ "${status}" -eq 0 ]
  grep -qF "PASS: a real browser rendered" "${DRIVER_LOG}"
  # ...and the driver saw the boundary it measured from.
  grep -qE "Kit started: the scene's start line [0-9]+\.[0-9]s after the container was started" "${DRIVER_LOG}"
}

# why: The total stays as the last line of defence: with both phase budgets
# generous, TIER_B_BOOT_TIMEOUT still ends the wait, and says which phase the
# producer was stuck in
@test "tier_b: the total budget is still the backstop over both phases" {
  _write_passing_docker_stub
  _write_attestation
  local script started=${SECONDS}
  script="$(_log_script "0|$(_scene_line START_MARKER)")"

  run _run_driver_to_completion OWV_STUB_LOG_SCRIPT="${script}" \
    TIER_B_POLL_SECONDS=1 TIER_B_KIT_START_TIMEOUT=60 \
    TIER_B_SCENE_READY_TIMEOUT=60 TIER_B_BOOT_TIMEOUT=3
  [ "${status}" -ne 0 ]
  [ $((SECONDS - started)) -lt 30 ]
  grep -qF "TIER_B_BOOT_TIMEOUT" "${DRIVER_LOG}"
  grep -qF "still in phase 'Kit start -> scene ready'" "${DRIVER_LOG}"
}

# why: The defaults: 180 s to Kit's start, 720 s from there to the scene, and
# the 900 s total unchanged (#147 asks for it not to shrink). Isaac measured a
# cold-cache boot at 215-262 s, and at least 349 s under load (isaac#529)
@test "tier_b: by default the phases get 180 s and 720 s, inside an unchanged 900 s" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion TIER_B_BOOT_TIMEOUT= \
    TIER_B_KIT_START_TIMEOUT= TIER_B_SCENE_READY_TIMEOUT=
  [ "${status}" -eq 0 ]
  grep -qF "container -> Kit start up to 180s" "${DRIVER_LOG}"
  grep -qF "Kit start -> scene ready up to 720s" "${DRIVER_LOG}"
  grep -qF "900s in all" "${DRIVER_LOG}"
}

# why: A budget is whole seconds. `10m` or `1.5` would otherwise reach shell
# arithmetic minutes into a run (or silently mean something else), so both
# are refused before any container exists
@test "tier_b: a budget that is not whole seconds is refused before anything starts" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion TIER_B_SCENE_READY_TIMEOUT=10m
  [ "${status}" -ne 0 ]
  [ ! -e "${STARTED}" ]
  grep -qF "TIER_B_SCENE_READY_TIMEOUT" "${DRIVER_LOG}"

  run _run_driver_to_completion TIER_B_KIT_START_TIMEOUT=1.5
  [ "${status}" -ne 0 ]
  [ ! -e "${STARTED}" ]
  grep -qF "TIER_B_KIT_START_TIMEOUT" "${DRIVER_LOG}"
}

# why: A budget with a leading zero is still decimal seconds. Bash arithmetic
# reads `08` and `0900` as octal and dies on them (`value too great for
# base`) -- after the producer container is already running -- and reads
# `010` as 8. Whole seconds written either way mean what they say
@test "tier_b: a budget with leading zeros is read as decimal seconds" {
  _write_passing_docker_stub
  _write_attestation

  run _run_driver_to_completion TIER_B_KIT_START_TIMEOUT=08 \
    TIER_B_SCENE_READY_TIMEOUT=010 TIER_B_BOOT_TIMEOUT=0900
  [ "${status}" -eq 0 ]
  grep -qF "container -> Kit start up to 8s" "${DRIVER_LOG}"
  grep -qF "Kit start -> scene ready up to 10s" "${DRIVER_LOG}"
  grep -qF "900s in all" "${DRIVER_LOG}"
}

# why: On GitHub Actions the producer's whole timestamped log goes into the
# job log, folded in a group, on success too: it is where the phase markers
# come from, and the evidence upload happens only on failure
@test "tier_b: in CI the producer's timestamped log is printed, folded" {
  _write_passing_docker_stub
  _write_attestation
  local script
  script="$(_log_script \
    "0|$(_scene_line START_MARKER)" \
    "200|$(_scene_ready_line)")"

  run _run_driver_to_completion OWV_STUB_LOG_SCRIPT="${script}" \
    TIER_B_POLL_SECONDS=1 GITHUB_ACTIONS=true
  [ "${status}" -eq 0 ]
  run grep -c '^::group::' "${DRIVER_LOG}"
  assert_output "1"
  run grep -c '^::endgroup::' "${DRIVER_LOG}"
  assert_output "1"
  # The scene's start line is in the group, with docker's timestamp in front.
  run bash -c 'sed -n "/^::group::/,/^::endgroup::/p" "$1" \
    | grep -E "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z " | grep -cF -- "$2"' \
    _ "${DRIVER_LOG}" "$(_scene_line START_MARKER)"
  assert_output "1"

  # Off CI there is no group syntax in the output.
  run _run_driver_to_completion OWV_STUB_LOG_SCRIPT="${script}" \
    TIER_B_POLL_SECONDS=1
  [ "${status}" -eq 0 ]
  run grep -c '^::group::' "${DRIVER_LOG}"
  assert_output "0"
}

# why: owv#175 -- the VRAM library is only worth anything if the driver calls
# it: the baseline is taken BEFORE the producer's `docker run`, and the report
# comes after teardown, in the job log and in $GITHUB_STEP_SUMMARY. The fake
# nvidia-smi answers as the real one does under csv,noheader,nounits: the
# one-shot memory.used query says 1200 the first time (baseline), `-l 1`
# streams 15420 (the peak), later one-shots say 1210 (the final sample), and
# name,memory.total says the model and capacity. The expected delta 14220 is
# a worked literal (15420 - 1200). The fake notes whether the producer had
# been started when the baseline query came in.
@test "tier_b: the driver takes the VRAM baseline before the producer starts and reports the peak after teardown" {
  _write_passing_docker_stub
  _write_attestation
  cat >"${STUB_BIN}/nvidia-smi" <<FAKE
#!/usr/bin/env bash
echo "\$*" >>"${TMP}/smi-argv.log"
case "\$*" in
  *name,memory.total*) echo "NVIDIA GeForce RTX 5090, 32607" ;;
  *-l\ 1*)
    echo 15420
    while true; do sleep 1; done
    ;;
  *memory.used*)
    n=\$(cat "${TMP}/smi-oneshot.count" 2>/dev/null || echo 0)
    n=\$((n + 1))
    echo "\${n}" >"${TMP}/smi-oneshot.count"
    if [ "\${n}" -eq 1 ]; then
      if grep -q 'stub/producer' "${ARGV_LOG}" 2>/dev/null; then
        echo late >"${TMP}/smi-baseline-when"
      else
        echo early >"${TMP}/smi-baseline-when"
      fi
      echo 1200
    else
      echo 1210
    fi
    ;;
  *) exit 1 ;;
esac
FAKE
  chmod 0755 "${STUB_BIN}/nvidia-smi"
  local summary="${TMP}/step-summary.md"
  : >"${summary}"

  run _run_driver_to_completion TIER_B_POLL_SECONDS=1 \
    GITHUB_STEP_SUMMARY="${summary}"
  [ "${status}" -eq 0 ]

  run cat "${TMP}/smi-baseline-when"
  assert_output "early"
  run grep -c -x -- '--query-gpu=memory.used --format=csv,noheader,nounits -l 1' "${TMP}/smi-argv.log"
  assert_output "1"
  run grep -cF -- "[tier-b] VRAM peak: 14220 MiB (baseline 1200 MiB, max 15420 MiB, NVIDIA GeForce RTX 5090, total 32607 MiB)" "${DRIVER_LOG}"
  assert_output "1"
  run bash -c 'sed -n "/teardown: dropping/,\$p" "$1" | grep -c "VRAM peak: 14220 MiB"' _ "${DRIVER_LOG}"
  assert_output "1"
  run grep -cF -- "| 14220 | 1200 | 15420 | NVIDIA GeForce RTX 5090 | 32607 |" "${summary}"
  assert_output "1"
}

# _install_gpu_diag_fakes -- owv#254 driver seam. Puts a `docker` wrapper in
# front of the stub docker and a fake `nvidia-smi` on STUB_BIN. Both append one
# line to the same append-only ${TMP}/gpu-events.log as they are EXECUTED
# (`DOCKER <subcommand>` / `SMI <argv>`), so ordering is read from what ran, not
# from the driver's source text. The fake answers only the two exact queries
# the diagnostics are specified to send (worked literals 2,30,9500 and
# 1234,python,5120) and exits 1 for anything else, including the VRAM
# library's queries.
_install_gpu_diag_fakes() {
  GPU_EVENTS="${TMP}/gpu-events.log"
  : >"${GPU_EVENTS}"
  mv "${STUB_BIN}/docker" "${STUB_BIN}/docker.real"
  cat >"${STUB_BIN}/docker" <<WRAP
#!/usr/bin/env bash
echo "DOCKER \${1:-}" >>"${GPU_EVENTS}"
exec "${STUB_BIN}/docker.real" "\$@"
WRAP
  chmod 0755 "${STUB_BIN}/docker"
  cat >"${STUB_BIN}/nvidia-smi" <<FAKE
#!/usr/bin/env bash
echo "SMI \$*" >>"${GPU_EVENTS}"
case "\$*" in
  "--query-gpu=encoder.stats.sessionCount,encoder.stats.averageFps,encoder.stats.averageLatency --format=csv,noheader,nounits")
    echo "2, 30, 9500" ;;
  "--query-compute-apps=pid,process_name,used_memory --format=csv,noheader,nounits")
    echo "1234, python, 5120" ;;
  *) exit 1 ;;
esac
FAKE
  chmod 0755 "${STUB_BIN}/nvidia-smi"
}

# why: owv#254 -- the baseline is only evidence if it is taken before the
# producer's `docker run` (the producer is what takes an encoder session), and
# it has to reach the job log and $GITHUB_STEP_SUMMARY. A run that fails in the
# boot phase (Kit never starts) still records the baseline. Ordering comes
# from the events file written by the executed docker wrapper and fake
# nvidia-smi.
@test "tier_b: the driver records the GPU encoder state before the producer starts, in the log and the step summary" {
  _write_passing_docker_stub
  _write_attestation
  _install_gpu_diag_fakes
  local summary="${TMP}/step-summary.md"
  : >"${summary}"
  local script
  script="$(_log_script)"

  run _run_driver_to_completion OWV_STUB_LOG_SCRIPT="${script}" \
    GITHUB_STEP_SUMMARY="${summary}" \
    TIER_B_POLL_SECONDS=1 TIER_B_KIT_START_TIMEOUT=2 \
    TIER_B_SCENE_READY_TIMEOUT=60 TIER_B_BOOT_TIMEOUT=60
  [ "${status}" -ne 0 ]

  run grep -n -m1 '^SMI --query-gpu=encoder' "${GPU_EVENTS}"
  assert_success
  local smi_line="${output%%:*}"
  run grep -n -m1 '^DOCKER run' "${GPU_EVENTS}"
  assert_success
  local run_line="${output%%:*}"
  [ "${smi_line}" -lt "${run_line}" ]

  run grep -F "[tier-b] GPU encoder (before producer start): sessions=2 avgFps=30 avgLatency=9500" "${DRIVER_LOG}"
  assert_success
  run grep -F "### Tier B GPU encoder (before producer start)" "${summary}"
  assert_success
}

# why: owv#254 -- a failed run has to leave the encoder state AT failure, taken
# while the producer still holds its encoder session (before teardown removes
# it), and recording must not change the exit status. The boot-phase timeout
# exits 1; the driver's own pre-run `docker rm` happens before the baseline, so
# the teardown's two removals are the ones counted after the second query.
@test "tier_b: a failed run records the GPU encoder state at failure, before teardown, in the log and the step summary" {
  _write_passing_docker_stub
  _write_attestation
  _install_gpu_diag_fakes
  local summary="${TMP}/step-summary.md"
  : >"${summary}"
  local script
  script="$(_log_script)"

  run _run_driver_to_completion OWV_STUB_LOG_SCRIPT="${script}" \
    GITHUB_STEP_SUMMARY="${summary}" \
    TIER_B_POLL_SECONDS=1 TIER_B_KIT_START_TIMEOUT=2 \
    TIER_B_SCENE_READY_TIMEOUT=60 TIER_B_BOOT_TIMEOUT=60
  assert_equal "${status}" 1

  run grep -c '^SMI --query-gpu=encoder' "${GPU_EVENTS}"
  assert_output "2"
  local second_line
  second_line="$(grep -n '^SMI --query-gpu=encoder' "${GPU_EVENTS}" | sed -n 2p)"
  second_line="${second_line%%:*}"
  run awk -v n="${second_line}" 'NR > n && /^DOCKER rm/ { c++ } END { print c + 0 }' "${GPU_EVENTS}"
  assert_output "2"

  run grep -cF "[tier-b] GPU encoder (at failure): sessions=2 avgFps=30 avgLatency=9500" "${DRIVER_LOG}"
  assert_output "1"
  local before_line fail_line
  before_line="$(grep -nF '### Tier B GPU encoder (before producer start)' "${summary}" | head -n1)"
  fail_line="$(grep -nF '### Tier B GPU encoder (at failure)' "${summary}" | head -n1)"
  [ -n "${before_line}" ]
  [ -n "${fail_line}" ]
  [ "${before_line%%:*}" -lt "${fail_line%%:*}" ]
}

# A docker whose producer disappears early (owv#214, #168 item 5). It wraps the
# passing stub (moved to docker-base) and only adds what that stub cannot say:
# it logs every `docker rm` and the producer / viewer starts to
# ${OWV_STUB_EVENTS} when the driver really calls them, and it lists the
# producer as gone from a point in the run on. OWV_STUB_GONE_AFTER names that
# point: "boot" = right after the producer `docker run`; "viewer" = after the
# viewer `docker run`, which then fails the way the daemon refuses to join the
# network of a container that is not running. Only the daemon is imitated; no
# assertion relies on the stub's stderr text.
_write_early_death_docker_stub() {
  _write_passing_docker_stub
  mv "${STUB_BIN}/docker" "${STUB_BIN}/docker-base"
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'base="$(dirname "$0")/docker-base"' \
    'ev="${OWV_STUB_EVENTS:?}"' \
    'sub="${1:-}"' \
    'case "${sub}" in' \
    '  rm)' \
    '    printf "RM %s\\n" "${!#}" >>"${ev}"' \
    '    exit 0' \
    '    ;;' \
    '  run)' \
    '    for a in "$@"; do' \
    '      case "${a}" in' \
    '        */producer:*) printf "PRODUCER_RUN\\n" >>"${ev}" ;;' \
    '        */viewer:*)' \
    '          if [ "${OWV_STUB_GONE_AFTER:-}" = viewer ]; then' \
    '            printf "VIEWER_RUN\\n" >>"${ev}"' \
    '            echo "docker: Error response from daemon: cannot join network of a non running container" >&2' \
    '            exit 125' \
    '          fi' \
    '          ;;' \
    '      esac' \
    '    done' \
    '    ;;' \
    '  ps)' \
    '    # `ps --filter` is the orphan reaper: leave it to the base stub.' \
    '    filtered=0' \
    '    for a in "$@"; do [ "${a}" = "--filter" ] && filtered=1; done' \
    '    if [ "${filtered}" = 0 ]; then' \
    '      case "${OWV_STUB_GONE_AFTER:-}" in' \
    '        boot) grep -q "^PRODUCER_RUN\$" "${ev}" 2>/dev/null && exit 0 ;;' \
    '        viewer) grep -q "^VIEWER_RUN\$" "${ev}" 2>/dev/null && exit 0 ;;' \
    '      esac' \
    '    fi' \
    '    ;;' \
    'esac' \
    'exec "${base}" "${sub}" "$@"' \
    > "${STUB_BIN}/docker"
  chmod 0755 "${STUB_BIN}/docker"
}

# why: a producer that dies while the driver waits for it to boot must fail the
# run with a readable reason, and the cleanup must remove the viewer before the
# producer, because the viewer shares the producer's network namespace
# (owv#214, #168 item 5). The order comes from the stub's own event log, taken
# only after PRODUCER_RUN so the pre-start clean-up removals do not count. The
# producer name in the output comes from the driver's teardown line, not from
# the "exited before..." line, which does not carry it.
@test "tier_b: a producer that dies during the boot wait fails with its name and a readable reason" {
  _write_early_death_docker_stub
  _write_attestation

  run _run_driver_to_completion OWV_STUB_GONE_AFTER=boot
  [ "${status}" -ne 0 ]
  [ "${status}" -eq 1 ]
  grep -q 'exited before the streaming server started' "${DRIVER_LOG}"
  grep -q "${STUB_PRODUCER}" "${DRIVER_LOG}"

  [ -f "${EVENTS_LOG}" ]
  local p v r
  p="$(grep -n '^PRODUCER_RUN$' "${EVENTS_LOG}" | head -n1 | cut -d: -f1)"
  v="$(grep -n "^RM ${STUB_VIEWER}\$" "${EVENTS_LOG}" | tail -n1 | cut -d: -f1)"
  r="$(grep -n "^RM ${STUB_PRODUCER}\$" "${EVENTS_LOG}" | tail -n1 | cut -d: -f1)"
  [ -n "${p}" ]
  [ -n "${v}" ]
  [ -n "${r}" ]
  [ "${v}" -gt "${p}" ]
  [ "${r}" -gt "${p}" ]
  [ "${v}" -lt "${r}" ]
}

# why: the second place the driver learns the producer is gone is the viewer
# `docker run --network container:<producer>` failing (owv#214, #168 item 5).
# The driver must surface that exit status as its own, name the producer in its
# own output, and still tear down viewer before producer. The producer name is
# asserted from driver-authored lines (the teardown line), not from the stub's
# stderr text.
@test "tier_b: a producer gone before the viewer starts fails with its name and the viewer is removed before the producer" {
  _write_early_death_docker_stub
  _write_attestation

  run _run_driver_to_completion OWV_STUB_GONE_AFTER=viewer
  [ "${status}" -ne 0 ]
  [ "${status}" -eq 125 ]
  grep -q 'visual acceptance failed (exit 125)' "${DRIVER_LOG}"
  grep -q "${STUB_PRODUCER}" "${DRIVER_LOG}"

  [ -f "${EVENTS_LOG}" ]
  local p vr
  p="$(grep -n '^PRODUCER_RUN$' "${EVENTS_LOG}" | head -n1 | cut -d: -f1)"
  vr="$(grep -n '^VIEWER_RUN$' "${EVENTS_LOG}" | head -n1 | cut -d: -f1)"
  [ -n "${p}" ]
  [ -n "${vr}" ]
  [ "${p}" -lt "${vr}" ]

  local -a lines
  mapfile -t lines < <(awk 'f;/^PRODUCER_RUN$/{f=1}' "${EVENTS_LOG}" | grep '^RM ')
  [ "${#lines[@]}" -ge 2 ]
  [ "${lines[0]}" = "RM ${STUB_VIEWER}" ]
  [ "${lines[1]}" = "RM ${STUB_PRODUCER}" ]
  # The viewer start precedes every teardown removal.
  local first_rm
  first_rm="$(awk 'f&&/^RM /{print NR;exit} /^PRODUCER_RUN$/{f=1}' "${EVENTS_LOG}")"
  [ "${vr}" -lt "${first_rm}" ]
}
