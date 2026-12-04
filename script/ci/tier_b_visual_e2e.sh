#!/usr/bin/env bash
#
# tier_b_visual_e2e.sh -- Tier B visual acceptance driver (#48).
#
# Proves, without a human in front of a browser, that a REAL Kit producer's
# picture reaches the viewer: boots NVIDIA's official Isaac Sim image, pinned
# by digest, running THIS repo's deterministic scene
# (test/e2e/producer/tier_b_producer.py, #103) bind-mounted read-only, waits
# for the scene to report ready, then runs the `e2e-test` image against
# it. That container serves the REAL stream-only dist through the production
# entrypoint and drives headless Chromium at it (test/e2e/run-tier-b.sh ->
# tier-b-visual.spec.ts), asserting a connected RTCPeerConnection, a remote
# track, videoWidth > 0 and a sampled NON-BLACK frame.
#
# GPU host only (NVENC + RTX). Nightly / manual, never per-PR: the producer
# boots Kit, which is minutes, and contends for the GPU.
#
# ISOLATION (#48 acceptance criterion; the incident class is isaac#237 / #239 /
# #240 / #241 -- CI actors on a shared GPU host tearing down a manual stack):
#   - every container this script creates is named `owv-tierb-<instance>-*`,
#     an instance-scoped namespace no dev/demo stack can own. `_drop` REFUSES
#     to touch a name outside that prefix, so a mistyped override cannot turn
#     the teardown into someone else's outage;
#   - teardown removes ONLY those two names -- no compose project, no
#     `down --remove-orphans`, nothing that reconciles anything it does not own;
#   - startup additionally reaps `owv-tierb-*` containers left by a HARD-KILLED
#     earlier run (the producer is not `--rm`, so only the trap removes it, and
#     the trap does not run on SIGKILL). Still prefix-guarded through `_drop`,
#     and only for containers older than TIER_B_ORPHAN_MAX_AGE_MIN, so a live
#     instance is never touched;
#   - the producer gets its own network namespace (default bridge, no published
#     port) and the viewer joins it, so no other stack on the host can collide
#     with the serve/signaling ports (owv#167);
#   - nothing here touches a compose project, an image tag or a shared name.
#
# THE SCENE IS OURS, THE KIT IS NVIDIA'S (#103). The scene used to be baked
# into an image the isaac repo published (`isaac-stream-source`, its
# `producer` stage); isaac now provides an environment only and each consumer
# brings its own scene (isaac#426 / isaac#432). This repo goes one step
# further and does not run isaac's image at all: the viewer's contract is
# with NVIDIA's Kit, so the producer is the unmodified official image and the
# scene starts its stream the way NVIDIA's own livestream example does. A
# defect in how the isaac repo assembles Kit can then neither hide a viewer
# bug nor be mistaken for one.
#
# Usage:
#   tier_b_visual_e2e.sh                          run the acceptance
#   tier_b_visual_e2e.sh --print-producer-image   print the pinned producer ref
#
# Env knobs (all optional):
#   TIER_B_PRODUCER_IMAGE  Isaac Sim image (default: the official
#                          nvcr.io/nvidia/isaac-sim:6.2.0.1, pinned BY DIGEST)
#   TIER_B_PRODUCER_USER   --user for the producer (default: empty, i.e. the
#                          image's own user)
#   TIER_B_SCENE           the scene script to mount (default:
#                          <repo>/test/e2e/producer/tier_b_producer.py)
#   TIER_B_VIEWER_IMAGE    e2e-test image (default: from .env.generated)
#   TIER_B_INSTANCE        instance scope (default: GITHUB_RUN_ID, else $$)
#   TIER_B_SERVE_PORT      static server port (default: first free from 5399)
#   TIER_B_SIGNAL_PORT     producer signaling port (default: first free 49399)
#   TIER_B_PUBLIC_IP       publicEndpointAddress (default: 127.0.0.1)
#   TIER_B_KIT_START_TIMEOUT
#                          seconds from starting the producer container to
#                          the scene's start line (default: 180; #147)
#   TIER_B_SCENE_READY_TIMEOUT
#                          seconds from the scene's start line to its
#                          ready line (default: 720; #147)
#   TIER_B_BOOT_TIMEOUT    seconds to wait for the producer in all, the
#                          backstop over both phases (default: 900)
#   TIER_B_POLL_SECONDS    seconds between looks at the producer's log
#                          (default: 5)
#   TIER_B_ARTIFACT_DIR    evidence dir (default: <repo>/.tier-b-artifacts)
#   TIER_B_ORPHAN_MAX_AGE_MIN
#                          minutes before an owv-tierb-* container from ANOTHER
#                          instance counts as orphaned and is reaped
#                          (default: 120, i.e. twice the job's timeout-minutes)
#
# Exit 0 = a real browser saw a real, non-black frame from a real producer.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

# Boot phase timing (#147): where each phase boundary comes from, and the
# summary line. Kept beside this script so the bats can test it directly.
# shellcheck source=script/ci/tier_b_boot_phases.sh
. "${SCRIPT_DIR}/tier_b_boot_phases.sh"
# shellcheck source=script/ci/tier_b_vram.sh
. "${SCRIPT_DIR}/tier_b_vram.sh"
# GPU encoder state (owv#254): recorded before the producer starts.
# shellcheck source=script/ci/tier_b_gpu_diag.sh
. "${SCRIPT_DIR}/tier_b_gpu_diag.sh"

# PINNED BY DIGEST, not by the mutable `:6.2.0.1` tag.
#
# This container runs with `--gpus all` on a PERSISTENT
# self-hosted GPU runner. The busybox in the same workflow job is pinned by
# digest and .github/workflows/main.yaml states the reason ("runs as root with
# the workspace bind-mounted, BEFORE checkout, on a persistent self-hosted GPU
# host"); the same file separately states that registry tags are MUTABLE. A
# version tag on nvcr.io is no different.
#
# The digest is the `nvcr.io/nvidia/isaac-sim:6.2.0.1` OCI index digest,
# resolved from the registry (`docker buildx imagetools inspect`); 6.2.0.1 is
# the Isaac Sim release the isaac repo builds on as well. Moving the pin is a
# deliberate edit here (or a TIER_B_PRODUCER_IMAGE override for a one-off), not
# something a registry push can do on our behalf.
PRODUCER_IMAGE_DEFAULT="nvcr.io/nvidia/isaac-sim@sha256:72d85e83fe76ac0dbe3cf6e77523c9ee9664db02c2e0fc92be35ee3c16cf3402"
PRODUCER_IMAGE="${TIER_B_PRODUCER_IMAGE:-${PRODUCER_IMAGE_DEFAULT}}"

# The image the attestation verifier runs in (#124): the official
# python:3.13-slim, PINNED BY DIGEST (the OCI index, re-resolved from the
# registry), for the producer's reason above -- tags are mutable.
#
# A container, because the GPU runner host carries docker, git and just and
# nothing else; the verifier used to run on the host's python3, which that host
# does not have. NOT the e2e-test image under test: nothing in the Dockerfile
# installs python3 there (runtime is a node image), and the image that took the
# picture is the wrong thing to have check the picture. The verifier is stdlib
# only (json, math, os, sys), so a bare interpreter is all it needs.
#
# Deliberately NOT overridable from the environment. TIER_B_PRODUCER_IMAGE is,
# and $GITHUB_ENV aiming it at busybox was one of round 8's bypasses -- which
# the attestation closes. An override here would hand that same one-line edit
# the verifier itself: point it at an image whose `python3` prints a summary.
VERIFIER_IMAGE="docker.io/library/python@sha256:7249d5587b78209a006dc4a3b5340678f84ea729239193aa559962cd8c1fce50"

# `--print-producer-image` prints the resolved producer reference and exits, so
# the workflow's separate pull step (kept so a registry problem is
# distinguishable from an acceptance failure, and so a multi-GB pull does not
# eat the acceptance step's budget) pulls exactly what this script will run
# instead of carrying a second copy of the pin that can drift from it.
if [ "${1:-}" = "--print-producer-image" ]; then
  printf '%s\n' "${PRODUCER_IMAGE}"
  exit 0
fi
PRODUCER_USER="${TIER_B_PRODUCER_USER-}"
# The scene this repo owns (#103), and where it appears in the container. The
# in-container path is fixed: it is what the producer's command names.
SCENE="${TIER_B_SCENE:-${REPO_ROOT}/test/e2e/producer/tier_b_producer.py}"
SCENE_IN_CONTAINER="/owv/tier_b_producer.py"
INSTANCE="${TIER_B_INSTANCE:-${GITHUB_RUN_ID:-$$}}"
PUBLIC_IP="${TIER_B_PUBLIC_IP:-127.0.0.1}"
# The wait is two phases, each budgeted from its OWN start (#147), under the
# old single budget kept as the backstop over both:
#   container -> Kit start    the scene's start line, printed before it
#                             imports Isaac Sim. Seconds normally; a slow
#                             container start or a stuck entrypoint shows
#                             here and no longer eats Kit's budget
#   Kit start -> scene ready  everything Kit does: extensions, the stream
#                             server, the cold-cache RTX compile (isaac
#                             measured first picture at 215-262 s after start,
#                             and at least 349 s under load, isaac#529), the
#                             scene. The 720 s default is the old 900 s total
#                             less the first phase's 180 s. The scene's
#                             app-ready line (SimulationApp() returned) splits
#                             it in the summary; no budget waits on it
# BOOT_TIMEOUT stays at 900 s: #147 keeps it as the last line of defence, and
# it was never the budget a healthy run came near (132 s in run 46216940808).
KIT_START_TIMEOUT="${TIER_B_KIT_START_TIMEOUT:-180}"
SCENE_READY_TIMEOUT="${TIER_B_SCENE_READY_TIMEOUT:-720}"
BOOT_TIMEOUT="${TIER_B_BOOT_TIMEOUT:-900}"
POLL_SECONDS="${TIER_B_POLL_SECONDS:-5}"
ARTIFACT_DIR="${TIER_B_ARTIFACT_DIR:-${REPO_ROOT}/.tier-b-artifacts}"
ORPHAN_MAX_AGE_MIN="${TIER_B_ORPHAN_MAX_AGE_MIN:-120}"

# The name prefix is the isolation guarantee; keep it in ONE place.
NAME_PREFIX="owv-tierb-${INSTANCE}"
PRODUCER_NAME="${NAME_PREFIX}-producer"
VIEWER_NAME="${NAME_PREFIX}-viewer"
VERIFIER_NAME="${NAME_PREFIX}-verifier"

# The scene's ready line, read from OUR container's log only. The scene
# (tier_b_producer.py) prints exactly this as READY_MARKER, and
# tier_b_producer.bats fails if the two strings ever disagree -- a renamed line
# on one side would otherwise be a boot timeout with nothing in the log to say
# why.
#
# NOT a port probe: the signaling socket binds early in startup, well before
# the scene exists.
#
# And NOT `Streaming server started.`, the marker isaac's Tier A smoke uses
# (script/ci/stream_smoke.sh). That is the right marker for Tier A, which only
# asks whether the streaming server came up -- but it is about 11 seconds too
# early for Tier B, which needs a scene to look at. Measured on this producer:
#   ~14s  Streaming server started.          <- signaling accepts clients
#   ~25s  app ready                          <- SimulationApp finished starting
#   ~26s  [PRODUCER] empty lit stage ...     <- scene built, camera framed
# The driver prints its own line only after `_build_empty_lit_stage()` and the
# camera-framing `app.update()` warmup, i.e. exactly when a connecting browser
# can be shown something. Connecting inside the earlier window is not merely
# early, it is worse than waiting: observed once here, the browser got a
# session and a track and decoded frames, then the session died as the driver
# took the app over -- leaving every sampled frame black and the viewer
# correctly reporting `stream ended -- the source is gone`.
READY_MARKER='[PRODUCER] empty lit stage streaming'

# The scene's two boot-phase lines (#147), copies of tier_b_producer.py's
# START_MARKER and APP_READY_MARKER (tier_b_producer.bats checks they agree):
# printed before the scene imports anything of Isaac Sim, and as soon as
# SimulationApp() returns. Kit's start is THIS line, not merely the first
# output: a launcher line, or `docker logs` failing and leaving the daemon's
# own error where the log would be, is not Kit starting.
KIT_START_MARKER='[PRODUCER] scene script started'
APP_READY_MARKER='[PRODUCER] SimulationApp started'

# Fixed defaults. The producer's network namespace is private (owv#167), so
# nothing else on the host can hold these ports and no free-port probe is
# needed. Overridable through TIER_B_SERVE_PORT / TIER_B_SIGNAL_PORT.
SERVE_PORT_DEFAULT=5399
SIGNAL_PORT_DEFAULT=49399

log() { printf '[tier-b] %s\n' "$*"; }
fail() { printf '[tier-b] FAIL: %s\n' "$*" >&2; }

# _whole_seconds NAME VALUE -- VALUE as a plain decimal number of seconds, or
# fail naming NAME. Checked before anything starts: `10m` or `1.5` would
# otherwise reach shell arithmetic minutes into the run. And normalised, not
# only checked: bash arithmetic reads a leading zero as octal, so `08` or
# `0900` would die there (`value too great for base`) after the producer is
# already running, and `010` would quietly mean 8.
_whole_seconds() {
  if ! [[ "$2" =~ ^[0-9]+$ ]]; then
    fail "$1='$2' is not a whole number of seconds"
    return 1
  fi
  printf '%d\n' "$((10#$2))"
}
KIT_START_TIMEOUT="$(_whole_seconds TIER_B_KIT_START_TIMEOUT "${KIT_START_TIMEOUT}")" || exit 1
SCENE_READY_TIMEOUT="$(_whole_seconds TIER_B_SCENE_READY_TIMEOUT "${SCENE_READY_TIMEOUT}")" || exit 1
BOOT_TIMEOUT="$(_whole_seconds TIER_B_BOOT_TIMEOUT "${BOOT_TIMEOUT}")" || exit 1
POLL_SECONDS="$(_whole_seconds TIER_B_POLL_SECONDS "${POLL_SECONDS}")" || exit 1

# _drop NAME -- remove a container this script owns. The prefix check is the
# whole point: teardown must be incapable of reaching a name another stack
# could own, no matter what an override sets INSTANCE to.
_drop() {
  local name="$1"
  case "${name}" in
    owv-tierb-*) ;;
    *)
      fail "refusing to remove '${name}': not an owv-tierb-* container"
      return 0
      ;;
  esac
  docker rm -f "${name}" >/dev/null 2>&1 || true
}

# THE `grep -q` TRAP, and why every check below counts instead.
#
# This script runs under `set -o pipefail`. `docker ... | grep -q PATTERN`
# exits grep on its FIRST match, which closes the pipe while docker is still
# writing; docker then dies of SIGPIPE (141), and pipefail hands that 141 up as
# the pipeline's status. The `if` therefore reads "not found" for something that
# is plainly there -- and it does so only once the output is long enough for
# docker to still be writing when grep leaves, i.e. it passes in every small
# reproduction and fails against a real multi-megabyte Kit log.
#
# `grep -c` reads to EOF, so docker always finishes writing and never gets the
# signal; the count is what decides. `|| true` absorbs grep's exit 1 on zero
# matches so the count, not an exit status, is the answer in that case too.
#
# _container_exists NAME  -- a container with exactly NAME exists (any state).
_container_exists() {
  local hits
  hits="$(docker ps -a --format '{{.Names}}' | grep -cxF -- "$1" || true)"
  [ "${hits:-0}" -gt 0 ]
}

# _container_running NAME -- a container with exactly NAME is currently up.
_container_running() {
  local hits
  hits="$(docker ps --format '{{.Names}}' | grep -cxF -- "$1" || true)"
  [ "${hits:-0}" -gt 0 ]
}

# _snapshot_producer_log -- the producer's whole log (stdout+stderr), each
# line prefixed by docker with the instant it was written, into
# PRODUCER_SNAPSHOT. Written to a file rather than piped into grep, so the
# SIGPIPE trap above cannot arise, and so one capture answers every question
# the wait loop asks of it.
#
# stderr has to come along (it is half the producer's output), and with it any
# error of `docker logs` itself. So a capture replaces the last one only when
# `docker logs` succeeded: a daemon that briefly fails to answer leaves the
# previous snapshot in place rather than its own error text.
_snapshot_producer_log() {
  if docker logs --timestamps "${PRODUCER_NAME}" >"${PRODUCER_SNAPSHOT}.next" 2>&1; then
    mv -f "${PRODUCER_SNAPSHOT}.next" "${PRODUCER_SNAPSHOT}"
  else
    rm -f "${PRODUCER_SNAPSHOT}.next"
  fi
}

# _snapshot_contains MARKER -- the last snapshot contains MARKER.
_snapshot_contains() {
  local hits
  hits="$(grep -cF -- "$1" "${PRODUCER_SNAPSHOT}" 2>/dev/null || true)"
  [ "${hits:-0}" -gt 0 ]
}

# _report_boot_phases -- print each boot phase and the one-line summary, and
# write the summary to the evidence directory (#147). Works from whatever the
# run reached: a point it never got to is `n/a`. Needs the producer's log
# saved to producer.log first, so `cleanup` calls it.
_report_boot_phases() {
  local container_ms="" kit_ms="" stream_ms="" app_ms="" scene_ms="" frame_ms=""
  local producer_log="${ARTIFACT_DIR}/producer.log" summary started
  [ -n "${LAUNCH_MS:-}" ] || return 0
  started="$(docker inspect -f '{{.State.StartedAt}}' "${PRODUCER_NAME}" 2>/dev/null || true)"
  container_ms="$(tbp_to_ms "${started}" || true)"
  kit_ms="$(tbp_line_ms "${producer_log}" "${KIT_START_MARKER}" || true)"
  stream_ms="$(tbp_stream_server_ms "${producer_log}" || true)"
  app_ms="$(tbp_line_ms "${producer_log}" "${APP_READY_MARKER}" || true)"
  scene_ms="$(tbp_line_ms "${producer_log}" "${READY_MARKER}" || true)"
  frame_ms="$(tbp_first_frame_ms "${VIEWER_LOG:-}" || true)"
  summary="$(tbp_summary "${LAUNCH_MS}" "${container_ms}" "${kit_ms}" \
    "${stream_ms}" "${app_ms}" "${scene_ms}" "${frame_ms}")"
  log "${summary}"
  printf '%s\n' "${summary}" >"${ARTIFACT_DIR}/boot-phases.txt" 2>/dev/null || true
}

# cleanup -- teardown, and NOTHING ELSE. It must not decide the exit status.
#
# It used to open with `local rc=$?` and close with `exit "${rc}"` while being
# trapped on EXIT INT TERM, and both halves of that were wrong on a signal:
#
#   - on a signal path `$?` is the status of the last COMPLETED command (the
#     `sleep 5` in the boot-wait loop, i.e. 0), not a failure. Signalling this
#     script's pid alone therefore made it exit 0 -- and line 57 says exit 0
#     means "a real browser saw a real, non-black frame", which the workflow's
#     picture gate believes. A killed run reported the picture VERIFIED having
#     asserted nothing. Only a process-GROUP signal happened to give 130/143,
#     because there the trap never got to overwrite the status;
#   - the same function being the INT/TERM handler AND the EXIT handler meant
#     its own `exit` re-entered it through the EXIT trap, so teardown ran twice
#     and producer.log was written twice.
#
# The sibling runners (test/e2e/run-tier-b.sh, test/e2e/run-in-image.sh) have
# always had the right shape: a teardown function on EXIT with no `exit` in it,
# so the status the shell was already exiting with is preserved. This follows
# them, and the signal paths get an EXPLICIT non-zero of their own (128+signo,
# the shell convention) so a killed run can never be read as a pass.
cleanup() {
  # owv#254: capture the exit status FIRST, before any other command. This is
  # the same status contract as the #147 header: every failure path reaches
  # here through the EXIT trap with the status that says what happened.
  local status=$?
  if [ -n "${LOSS_WATCHER_PID:-}" ]; then
    kill "${LOSS_WATCHER_PID}" 2>/dev/null || true
  fi
  # Save the producer log BEFORE removing it -- it is the only diagnosis a
  # nightly failure leaves behind. Timestamped (#147): every line says when
  # it was written, which is what the boot phases are read from.
  if _container_exists "${PRODUCER_NAME}"; then
    docker logs --timestamps "${PRODUCER_NAME}" >"${ARTIFACT_DIR}/producer.log" 2>&1 || true
    _report_boot_phases || true
    # On GitHub Actions, the whole log goes into the job log as well, folded:
    # the evidence upload runs only on failure, and a passing run's log is
    # where the phase markers are confirmed against the real producer.
    if [ "${GITHUB_ACTIONS:-}" = true ]; then
      printf '::group::[tier-b] producer log (docker logs --timestamps)\n'
      cat "${ARTIFACT_DIR}/producer.log" 2>/dev/null || true
      printf '::endgroup::\n'
    fi
  fi
  # owv#254: encoder state at failure, taken while the producer still holds its
  # encoder session (before _drop) and after the producer log is saved.
  [ "${status}" -eq 0 ] || tbg_snapshot "at failure" || true
  rm -f "${PRODUCER_SNAPSHOT:-}" "${PRODUCER_SNAPSHOT:-}.next"
  log "teardown: dropping ${VIEWER_NAME} + ${PRODUCER_NAME}"
  _drop "${VIEWER_NAME}"
  _drop "${PRODUCER_NAME}"
  # VRAM peak (owv#175): the final sample is taken after teardown. Measuring
  # never decides the exit status, so every call is `|| true`.
  tbv_stop_sampler || true
  if [ -n "${TBV_BASELINE}" ]; then
    tbv_report "${TBV_BASELINE}" "${TBV_SAMPLE_FILE}" || true
  fi
}
trap cleanup EXIT
# `exit` here runs cleanup once, through the EXIT trap, with a status that says
# what happened. GitHub's step timeout and the runner's job cancellation both
# arrive as one of these.
trap 'fail "interrupted (SIGINT) -- no picture was verified"; exit 130' INT
trap 'fail "terminated (SIGTERM) -- no picture was verified"; exit 143' TERM

# _env_value NAME DEFAULT -- read one variable from the derived .env files
# WITHOUT letting them into this shell.
#
# They used to be sourced wholesale, and by the time that happened this script
# had already resolved INSTANCE, PRODUCER_NAME, VIEWER_NAME, PUBLIC_IP,
# BOOT_TIMEOUT, ARTIFACT_DIR and more -- so any of those names appearing in the
# hand-authored .env silently replaced them. PRODUCER_NAME is the dangerous
# one: `_drop` REFUSES a name outside the owv-tierb-* prefix (that refusal is
# the isolation guarantee and must stay), so teardown would decline to remove
# the container this script had just started under the overridden name, and the
# script would exit 0 leaving a `--gpus all` Kit container running on the
# shared host. Exactly two values are wanted from those files, so exactly two
# are taken, and the sourcing happens in a subshell that dies with the
# substitution.
_env_value() {
  local name="$1" default="$2"
  (
    # shellcheck source=/dev/null
    if [ -f "${REPO_ROOT}/.env.generated" ]; then . "${REPO_ROOT}/.env.generated"; fi
    # shellcheck source=/dev/null
    if [ -f "${REPO_ROOT}/.env" ]; then . "${REPO_ROOT}/.env"; fi
    printf '%s\n' "${!name:-${default}}"
  )
}

# Viewer image: the e2e-test stage tag the build wrapper produces
# (${DOCKER_HUB_USER}/${IMAGE_NAME}:e2e-test). Read from the derived .env so
# this follows whatever the repo is configured as, with a plain default.
DOCKER_HUB_USER="$(_env_value DOCKER_HUB_USER local)"
IMAGE_NAME="$(_env_value IMAGE_NAME omniverse_web_viewer)"
VIEWER_IMAGE="${TIER_B_VIEWER_IMAGE:-${DOCKER_HUB_USER}/${IMAGE_NAME}:e2e-test}"

SERVE_PORT="${TIER_B_SERVE_PORT:-${SERVE_PORT_DEFAULT}}"
SIGNAL_PORT="${TIER_B_SIGNAL_PORT:-${SIGNAL_PORT_DEFAULT}}"

# 0777: the artifact dir is bind-mounted into a container running as a
# different uid than the runner, and evidence must not be lost to a mode bit.
mkdir -p "${ARTIFACT_DIR}"
chmod 0777 "${ARTIFACT_DIR}" 2>/dev/null || true

# Boot phase state (#147). LAUNCH_MS stays empty until the producer is
# started, so a run that never got that far reports no phases.
LAUNCH_MS=""
# The wait loop's scratch copy of the producer log; not evidence (cleanup
# saves the real one), so it lives outside the artifact directory.
PRODUCER_SNAPSHOT="$(mktemp)"
VIEWER_LOG="${ARTIFACT_DIR}/viewer.log"
rm -f "${VIEWER_LOG}" "${ARTIFACT_DIR}/boot-phases.txt"

log "instance=${INSTANCE} serve=${SERVE_PORT} signaling=${SIGNAL_PORT} public_ip=${PUBLIC_IP}"
log "producer=${PRODUCER_IMAGE}"
log "scene=${SCENE}"
log "viewer=${VIEWER_IMAGE}"
log "artifacts=${ARTIFACT_DIR}"

# Before any container exists. A missing scene would otherwise reach docker as
# a bind mount of a path that does not exist, which docker satisfies by
# CREATING an empty directory there -- and Kit would then fail to run a
# directory, minutes into the boot budget, in a log that never mentions this
# repo.
if [ ! -f "${SCENE}" ]; then
  fail "scene ${SCENE} is not a file -- the producer has nothing to run (#103)"
  exit 1
fi

if ! docker image inspect "${VIEWER_IMAGE}" >/dev/null 2>&1; then
  fail "viewer image ${VIEWER_IMAGE} is not present -- build it first (just docker build -t e2e-test)"
  exit 1
fi

# Reap STALE containers from the whole owv-tierb-* namespace first. The
# producer is deliberately not --rm and is removed only by the EXIT/INT/TERM
# trap, so a SIGKILLed run (runner reboot, docker daemon restart, the GHA hard
# kill after the grace period, the job's own timeout-minutes) leaves a Kit
# container alive holding `--gpus all` and its network namespace. INSTANCE is
# GITHUB_RUN_ID, which differs on every run, so the per-instance pre-clean
# below walks straight past it and nothing else in the repo removes it either
# -- the workflow's pre-checkout step only deletes .tier-b-artifacts. The next
# Tier B then contends with a stale Kit for GPU memory and can fail for reasons
# that have nothing to do with the viewer, which by the release invariant is a
# blocked release with a misleading symptom.
#
# Two guards keep this from becoming the outage it is meant to prevent:
#   - the names come from a `^owv-tierb-` docker filter and still go through
#     `_drop`, which refuses anything outside that prefix, so the isolation
#     guarantee is exactly as strong as before;
#   - only containers OLDER than ORPHAN_MAX_AGE_MIN are touched. The job's
#     budget is `timeout-minutes: 60`, so at twice that nothing reaped here can
#     belong to a live run -- a concurrent instance (TIER_B_INSTANCE override,
#     local dev) is left alone even though the `concurrency` group already
#     serialises the CI ones.
_reap_orphans() {
  local names name created started now age
  now="$(date -u +%s)"
  mapfile -t names < <(
    docker ps -a --filter 'name=^owv-tierb-' --format '{{.Names}}' 2>/dev/null || true
  )
  for name in "${names[@]}"; do
    [ -n "${name}" ] || continue
    case "${name}" in
      "${PRODUCER_NAME}" | "${VIEWER_NAME}") continue ;;
    esac
    created="$(docker inspect -f '{{.Created}}' "${name}" 2>/dev/null || true)"
    started="$(date -u -d "${created}" +%s 2>/dev/null || echo 0)"
    age=$((now - started))
    if [ "${age}" -lt $((ORPHAN_MAX_AGE_MIN * 60)) ]; then
      log "leaving ${name} alone (age ${age}s < ${ORPHAN_MAX_AGE_MIN}m; another instance may own it)"
      continue
    fi
    log "reaping orphaned ${name} (age ${age}s) -- a hard-killed run left it holding the GPU"
    _drop "${name}"
  done
}
_reap_orphans

# Pre-clean OUR OWN names only: a hard-killed earlier run of the same instance
# can leave the (non---rm) producer behind, and `docker run --name` would then
# fail on the conflict. Prefix-guarded, same as the teardown.
_drop "${VIEWER_NAME}"
_drop "${PRODUCER_NAME}"

# No host network and no published port (owv#167): Kit listens inside the
# producer's own namespace, invisible to every other job on this host. The
# browser container joins that namespace (--network container:<producer>) so it
# reaches Kit on 127.0.0.1.
# --gpus all: NVENC encodes the frames; without it the producer has no picture
# to send.
# --shm-size=2g, and deliberately NOT --ipc=host. Kit boots fine on the
# default private 64 MB /dev/shm, but the streaming media pipeline allocates
# shared memory when a client ATTACHES, so a small /dev/shm only fails once a
# browser connects -- which is precisely what Tier B does and Tier A does not
# (observed here: connect, remote track, decoded frames, then `Stream
# disconnected from server, FrameGrabFailed.` about 16 s in; isaac#233 records
# the same signature). This used to be solved with --ipc=host, which shares the
# HOST's /dev/shm -- and carb names its shared memory by PID
# (`carb-RStringInternals-<pid>`). Container PIDs are small and repeat, the
# host's /dev/shm is sticky, and this runner's held about 1600 such files from
# four different uids. Once the producer stopped running as root, it collided
# with one of them on its first boot (`Failed to create shared memory named
# carb-RStringInternals-14`, left by an earlier root Kit) and never started. A
# private IPC namespace with room for the media pipeline has neither problem,
# and keeps one more thing on the shared host out of reach.
#
# Deliberately NOT --rm: the container's log is the only diagnosis a nightly
# failure leaves behind, and --rm would take it with the container the moment
# a crashed producer stopped. `cleanup` removes it by its instance-scoped name
# instead, after saving the log.
#
# The scene is mounted READ-ONLY and run by the image's own Python launcher,
# named as the ENTRYPOINT. The official image's entrypoint is
# /isaac-sim/runheadless.sh, which boots NVIDIA's full streaming app and takes
# a command as extra Kit arguments -- so passing the scene as a command alone
# ran NVIDIA's app instead of ours and never printed the ready line.
#
# ACCEPT_EULA=Y: the official image refuses to start without it. Accepting the
# NVIDIA Isaac Sim Additional Software and Materials License for this job was
# approved by the repo owner (2026-11-21); the isaac repo sets the same value.
# PRIVACY_CONSENT is deliberately NOT set: it opts in to data collection, and
# nothing here needs it.
#
# As the image's own user (isaac-sim, which owns /isaac-sim/kit, so Kit can
# write its caches without any mounts). The `--user 0:0` this used to pass was
# a workaround for isaac#244, a mode bit on a directory baked into the old
# producer image; nothing here needs root any more.
log "starting producer ${PRODUCER_NAME}"
producer_args=(-d --name "${PRODUCER_NAME}" --shm-size=2g --gpus all
  --entrypoint /isaac-sim/python.sh)
if [ -n "${PRODUCER_USER}" ]; then
  producer_args+=(--user "${PRODUCER_USER}")
fi
# Baseline GPU encoder state (owv#254), taken before the first producer
# `docker run`. Recording never decides the gate, hence `|| true`.
tbg_snapshot "before producer start" || true
tbv_start_sampler "${ARTIFACT_DIR}/vram-samples.txt" || true
LAUNCH_MS="$(tbp_now_ms)"
docker run "${producer_args[@]}" \
  -v "${SCENE}:${SCENE_IN_CONTAINER}:ro" \
  -e ACCEPT_EULA=Y \
  -e PUBLIC_IP="${PUBLIC_IP}" \
  -e ISAAC_SIGNAL_PORT="${SIGNAL_PORT}" \
  "${PRODUCER_IMAGE}" \
  "${SCENE_IN_CONTAINER}" >/dev/null

log "waiting for the producer (#147): container -> Kit start up to ${KIT_START_TIMEOUT}s," \
  "Kit start -> scene ready up to ${SCENE_READY_TIMEOUT}s, ${BOOT_TIMEOUT}s in all"
log "scene ready = ${READY_MARKER}"
# Each phase's budget runs from that phase's own start, in the producer's
# timestamps; SECONDS keeps the total, which is the backstop over both.
deadline=$((SECONDS + BOOT_TIMEOUT))
ready=false
kit_ms=""
phase="container -> Kit start"
while [ "${SECONDS}" -lt "${deadline}" ]; do
  if ! _container_running "${PRODUCER_NAME}"; then
    fail "producer container exited before the streaming server started (phase '${phase}')"
    docker logs "${PRODUCER_NAME}" 2>&1 | tail -n 60 || true
    exit 1
  fi
  _snapshot_producer_log
  now_ms="$(tbp_now_ms)"
  # Ready ends the wait whatever phase it arrives in.
  if _snapshot_contains "${READY_MARKER}"; then
    ready=true
    break
  fi
  if [ -z "${kit_ms}" ] && _snapshot_contains "${KIT_START_MARKER}"; then
    # The start line's own timestamp; if docker's prefix ever cannot be read,
    # the moment it was seen, which is at most one poll late.
    kit_ms="$(tbp_line_ms "${PRODUCER_SNAPSHOT}" "${KIT_START_MARKER}" || true)"
    kit_ms="${kit_ms:-${now_ms}}"
    phase="Kit start -> scene ready"
    log "Kit started: the scene's start line $(tbp_secs $((kit_ms - LAUNCH_MS))) after the container was started"
  fi
  if [ -z "${kit_ms}" ]; then
    if tbp_overdue "${LAUNCH_MS}" "${now_ms}" "${KIT_START_TIMEOUT}"; then
      fail "phase 'container -> Kit start' timed out: the scene's start line '${KIT_START_MARKER}' did not appear within ${KIT_START_TIMEOUT}s of the container being started (TIER_B_KIT_START_TIMEOUT)"
      docker logs "${PRODUCER_NAME}" 2>&1 | tail -n 60 || true
      exit 1
    fi
  else
    if tbp_overdue "${kit_ms}" "${now_ms}" "${SCENE_READY_TIMEOUT}"; then
      fail "phase 'Kit start -> scene ready' timed out: Kit started, but '${READY_MARKER}' did not appear within ${SCENE_READY_TIMEOUT}s of it (TIER_B_SCENE_READY_TIMEOUT)"
      docker logs "${PRODUCER_NAME}" 2>&1 | tail -n 60 || true
      exit 1
    fi
  fi
  sleep "${POLL_SECONDS}"
done

if [ "${ready}" != true ]; then
  fail "producer did not report '${READY_MARKER}' within ${BOOT_TIMEOUT}s in all (TIER_B_BOOT_TIMEOUT, the backstop); it was still in phase '${phase}'"
  docker logs "${PRODUCER_NAME}" 2>&1 | tail -n 60 || true
  exit 1
fi
log "producer is streaming; handing over to the browser"

# One container is both the viewer and the browser: e2e-test is FROM runtime,
# so it carries the real dist AND Playwright/Chromium. Joined to the producer's
# namespace so the page it serves and the producer it dials are both on
# 127.0.0.1.
# Remove any attestation that exists BEFORE the browser runs. The workflow's
# pre-clean happens before checkout, and the driver only mkdir -p's this
# directory -- so a step that plants a well-formed attestation early would
# have it survive and be read as this run's evidence. The file must be
# written by the acceptance spec, in this run, or not exist.
rm -f "${ARTIFACT_DIR}/tier-b-attestation.json"

# Producer loss (owv#198). The browser runs inside the viewer container, which
# has no docker, so the producer is stopped from here: a watcher waits for the
# spec to announce a stable stream (producer-loss-ready, written only after
# its picture gate has passed) and only then stops the producer. A stale file
# from an earlier run must not trigger the stop, so it is removed first.
LOSS_READY="${ARTIFACT_DIR}/producer-loss-ready"
VIEWER_EXITED="${ARTIFACT_DIR}/.viewer-exited"
rm -f "${LOSS_READY}" "${VIEWER_EXITED}" "${ARTIFACT_DIR}/producer-stopped"

# _producer_loss_watch -- stop the producer once the spec reports a stable
# stream. Gives up when the viewer has exited without announcing it.
_producer_loss_watch() {
  local interval="${TIER_B_LOSS_POLL_SECONDS:-1}"
  while [ ! -f "${LOSS_READY}" ]; do
    if [ -f "${VIEWER_EXITED}" ]; then
      return 0
    fi
    sleep "${interval}"
  done
  log "stopping producer after stable picture"
  # Tell the spec the producer is gone only when it really is; a failed stop
  # leaves no marker, and the driver fails the run for it (owv#198).
  if docker stop --time 2 "${PRODUCER_NAME}" >/dev/null 2>&1; then
    : >"${ARTIFACT_DIR}/producer-stopped"
  fi
}
_producer_loss_watch &
LOSS_WATCHER_PID=$!

# The viewer's output is also kept in the evidence directory: the acceptance
# spec prints its first-frame time there, the last boot phase (#147). Under
# pipefail the pipeline's status is docker's whenever tee succeeds.
rc=0
docker run --rm \
  --name "${VIEWER_NAME}" \
  --network "container:${PRODUCER_NAME}" \
  -e SIGNALING_SERVER="${PUBLIC_IP}" \
  -e SIGNALING_PORT="${SIGNAL_PORT}" \
  -e SERVE_PORT="${SERVE_PORT}" \
  -e OWV_ARTIFACT_DIR=/artifacts \
  -e GITHUB_SHA="${GITHUB_SHA:-}" \
  -e GITHUB_RUN_ID="${GITHUB_RUN_ID:-}" \
  -v "${ARTIFACT_DIR}":/artifacts \
  "${VIEWER_IMAGE}" \
  bash /e2e/run-tier-b.sh 2>&1 | tee "${VIEWER_LOG}" || rc=$?

: >"${VIEWER_EXITED}"
if [ "${rc}" -ne 0 ]; then
  kill "${LOSS_WATCHER_PID}" 2>/dev/null || true
fi
wait "${LOSS_WATCHER_PID}" 2>/dev/null || true

if [ "${rc}" -ne 0 ]; then
  fail "visual acceptance failed (exit ${rc}); producer log tail follows"
  docker logs "${PRODUCER_NAME}" 2>&1 | tail -n 60 || true
  exit "${rc}"
fi

# --------------------------------------------------------------------------
# The browser step returning 0 is NOT the picture. Require the evidence.
#
# Review round 8 produced five single-step, checker-green edits to main.yaml
# that each make this job report success without a picture: truncating this
# file (`: > script/ci/tier_b_visual_e2e.sh --print-x`), `sed -i '1a exit 0'
# script/ci/*.sh`, a $GITHUB_PATH entry shadowing `bash`, a job-level
# `container:` whose bash is a stub, and $GITHUB_ENV aiming
# TIER_B_PRODUCER_IMAGE at busybox. Reading main.yaml cannot separate those
# from a real run -- they are all "the driver did not sample a frame" -- so
# the driver stops asserting it and starts checking for what a real run leaves
# behind: an attestation the acceptance spec writes only after it has sampled
# a frame that passed every threshold.
#
# This fails CLOSED by construction. Missing file, unparseable file, a
# verifier container that cannot be pulled or started, wrong commit, wrong
# run, degenerate frame -- every one of them exits non-zero, which blocks
# call-release and publish-image. A gate that cannot prove the picture must
# never let the picture be claimed.
ATTESTATION="${ARTIFACT_DIR}/tier-b-attestation.json"

if [ ! -f "${ATTESTATION}" ]; then
  fail "no attestation at ${ATTESTATION}: the acceptance spec never sampled a frame"
  fail "the browser step exited 0 but produced no evidence -- refusing to claim a picture"
  exit 1
fi

# The verifier runs in VERIFIER_IMAGE, never on the host (#124): the GPU
# runner host has no python3. Pulled here, quietly, so a registry problem is
# its own named failure and no pull progress can reach the summary below.
if ! docker image inspect "${VERIFIER_IMAGE}" >/dev/null 2>&1 \
  && ! docker pull --quiet "${VERIFIER_IMAGE}" >/dev/null; then
  fail "cannot pull the attestation verifier image ${VERIFIER_IMAGE}; refusing to claim an unverified picture"
  exit 1
fi

# Bound the frame thresholds to the single-source values in
# script/ci/visual_thresholds.json (shared with tier-b-visual.spec.ts and
# verify_tier_b_attestation.py). The verifier reads the JSON from beside
# itself, so the whole script/ci directory is mounted, read-only.
#
# What crosses into the container is exactly what is named here:
#   - the attestation, read-only, and nothing else of the artifact dir;
#   - GITHUB_SHA / GITHUB_RUN_ID, EXPLICITLY. The verifier reads an unset
#     variable as "not applicable", so leaving either behind would silently
#     switch the commit or run binding off;
#   - no OWV_MIN_* threshold overrides: the job never sets them, and an
#     override that only loosens could only ever loosen the gate.
# No network, read-only root, `-I` (ignore PYTHON* env and user site) and
# `-B` (write no bytecode). stdout is the summary alone; stderr is the
# verifier's reason and stays in the step log.
if ! ATTESTATION_SUMMARY="$(
  docker run --rm \
    --name "${VERIFIER_NAME}" \
    --network=none \
    --read-only \
    -v "${SCRIPT_DIR}":/verify:ro \
    -v "${ATTESTATION}":/attest/tier-b-attestation.json:ro \
    -e OWV_ATTESTATION=/attest/tier-b-attestation.json \
    -e GITHUB_SHA="${GITHUB_SHA:-}" \
    -e GITHUB_RUN_ID="${GITHUB_RUN_ID:-}" \
    "${VERIFIER_IMAGE}" \
    python3 -I -B /verify/verify_tier_b_attestation.py
)"; then
  fail "attestation did not verify; refusing to claim a picture"
  exit 1
fi

# The summary is what publish-image is handed, so it must BE a frame summary:
# one line, the verifier's own shape (require_attestation.sh checks the same).
# A container that exited 0 having printed anything else is not a picture.
if ! printf '%s\n' "${ATTESTATION_SUMMARY}" \
  | grep -qxE '[0-9]+x[0-9]+ meanLuma=[0-9.e+-]+ brightFraction=[0-9.e+-]+' \
  || [ "$(printf '%s\n' "${ATTESTATION_SUMMARY}" | wc -l)" -ne 1 ]; then
  fail "attestation verifier printed no frame summary: ${ATTESTATION_SUMMARY}"
  exit 1
fi

log "attestation verified: ${ATTESTATION_SUMMARY}"

# The producer-loss phase must have run (owv#198). A spec that exits 0 having
# written the attestation but never announced producer-loss-ready skipped it;
# absence of evidence is a failure, not a pass.
if [ ! -f "${LOSS_READY}" ]; then
  fail "the spec never reached the producer-loss phase (no ${LOSS_READY})"
  exit 1
fi

# A producer that could not be stopped is still streaming, so any result the
# spec wrote cannot be about a real loss (owv#198).
if [ ! -f "${ARTIFACT_DIR}/producer-stopped" ]; then
  fail "producer was never stopped (no ${ARTIFACT_DIR}/producer-stopped)"
  exit 1
fi

# Announcing the phase is not a verdict: the spec writes producer-loss.json
# with its judged result. No result (spec threw or was killed while sampling)
# is a failure (owv#198).
LOSS_RESULT="${ARTIFACT_DIR}/producer-loss.json"
if [ ! -f "${LOSS_RESULT}" ]; then
  fail "the producer-loss phase left no result (no ${LOSS_RESULT})"
  exit 1
fi

# The spec's "ok" is not trusted alone: re-check the result (owv#198). Spaces
# are dropped so a spaced or compact spelling reads the same; the terminal
# state must come after reconnecting, inside TERMINAL_ESCALATION_MS (120000).
LOSS_JSON="$(tr -d ' \t\r\n' <"${LOSS_RESULT}")"
LOSS_ELAPSED_MS="$(printf '%s' "${LOSS_JSON}" \
  | sed -n 's/.*"elapsedMs":\([0-9][0-9]*\)[,}].*/\1/p')"
# The spec measures from the stop, the app arms its timer at the loss verdict
# a few frozen samples later; the result carries that detection tolerance
# (absent means none) and the 120000 ms limit applies after it (owv#237).
LOSS_TOLERANCE_MS="$(printf '%s' "${LOSS_JSON}" \
  | sed -n 's/.*"toleranceMs":\([0-9][0-9]*\)[,}].*/\1/p')"
# A toleranceMs that is present but not a non-negative integer (a string, a
# negative number) matches no pattern above; it must fail, not read as 0.
if [ -z "${LOSS_TOLERANCE_MS}" ] \
  && printf '%s' "${LOSS_JSON}" | grep -q '"toleranceMs"'; then
  fail "the producer-loss result has a malformed toleranceMs: ${LOSS_JSON}"
  exit 1
fi
LOSS_TOLERANCE_MS="${LOSS_TOLERANCE_MS:-0}"
# The result is written by the spec, so a claimed tolerance must equal what the
# shared limits file allows (poll x samples + stop grace), or the spec could
# launder any lateness (owv#237).
if [ "${LOSS_TOLERANCE_MS}" -gt 0 ]; then
  # TIER_B_LOSS_LIMITS is for tests only, so a test can point the driver at
  # another or a missing file (owv#237).
  LOSS_LIMITS="${TIER_B_LOSS_LIMITS:-${SCRIPT_DIR}/producer-loss-limits.json}"
  if [ ! -f "${LOSS_LIMITS}" ]; then
    fail "the producer-loss result claims a ${LOSS_TOLERANCE_MS} ms detection tolerance but ${LOSS_LIMITS} is missing"
    exit 1
  fi
  LOSS_LIMITS_JSON="$(tr -d ' \t\r\n' <"${LOSS_LIMITS}" 2>/dev/null || true)"
  LIMIT_POLL_MS="$(printf '%s' "${LOSS_LIMITS_JSON}" \
    | sed -n 's/.*"frameStallPollMs":\([0-9][0-9]*\)[,}].*/\1/p')"
  LIMIT_SAMPLES="$(printf '%s' "${LOSS_LIMITS_JSON}" \
    | sed -n 's/.*"frameStallSamples":\([0-9][0-9]*\)[,}].*/\1/p')"
  LIMIT_GRACE_MS="$(printf '%s' "${LOSS_LIMITS_JSON}" \
    | sed -n 's/.*"stopGraceMs":\([0-9][0-9]*\)[,}].*/\1/p')"
  if [ -z "${LIMIT_POLL_MS}" ] || [ -z "${LIMIT_SAMPLES}" ] \
    || [ -z "${LIMIT_GRACE_MS}" ] \
    || [ $((LIMIT_POLL_MS * LIMIT_SAMPLES + LIMIT_GRACE_MS)) \
      -ne "${LOSS_TOLERANCE_MS}" ]; then
    fail "producer-loss tolerance mismatch: the result claims ${LOSS_TOLERANCE_MS} ms, ${LOSS_LIMITS} does not back it"
    exit 1
  fi
fi
if ! printf '%s' "${LOSS_JSON}" | grep -q '"ok":true' \
  || ! printf '%s' "${LOSS_JSON}" \
    | grep -q '"sequence":\["reconnecting","terminal"\]' \
  || [ -z "${LOSS_ELAPSED_MS}" ] \
  || [ $((LOSS_ELAPSED_MS - LOSS_TOLERANCE_MS)) -gt 120000 ]; then
  fail "the producer-loss result is not reconnecting -> terminal within 120000 ms: ${LOSS_JSON}"
  exit 1
fi

# Report the result where a reader looks: the Tier B log and the step summary
# (owv#198). The sequence is fixed by the check above, so it is spelled out.
LOSS_REPORT="producer-loss: reconnecting -> terminal after ${LOSS_ELAPSED_MS} ms (limit 120000)"
if [ "${LOSS_TOLERANCE_MS}" -gt 0 ]; then
  LOSS_REPORT="${LOSS_REPORT} + detection tolerance ${LOSS_TOLERANCE_MS} ms"
fi
# The figure is measured from the spec's first sight of the producer-stopped
# marker (up to one 500 ms poll after docker stop returned), so say so (owv#260).
LOSS_REPORT="${LOSS_REPORT}, measured since producer-stopped"
log "${LOSS_REPORT}"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    printf '### Tier B producer-loss\n\n'
    printf '%s\n' "${LOSS_REPORT}"
  } >>"${GITHUB_STEP_SUMMARY}" 2>/dev/null || true
fi

# Hand the publisher a value it can require. publish-image refuses to push
# without it, so a tier-b job that never sampled a frame cannot be laundered
# into a release by a green job status alone.
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  printf 'attestation=%s\n' "${ATTESTATION_SUMMARY}" >>"${GITHUB_OUTPUT}"
fi

log "PASS: a real browser rendered a real, non-black frame from a real Kit producer"
