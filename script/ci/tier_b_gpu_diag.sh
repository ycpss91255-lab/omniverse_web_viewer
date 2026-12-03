# shellcheck shell=bash
#
# tier_b_gpu_diag.sh -- Tier B GPU encoder diagnostics (owv#254). SOURCED, not
# run: by script/ci/tier_b_visual_e2e.sh, and by tier_b_gpu_diag.bats.
#
# A Tier B run sometimes fails with an all-black picture and NVST_R_BUSY and
# passes on re-run. The driver never asked the GPU anything, so a failed run
# left nothing to tell a stale encoder session from a bad frame. These helpers
# record the encoder state (session count, average FPS, average latency) and
# the list of processes on the GPU, so the cause can be judged from data.
#
# Recording never decides the gate: every function here returns 0.

# The single bound on one nvidia-smi query, in seconds. A wedged driver (Xid 79
# / GSP timeout) makes nvidia-smi hang; the snapshot runs in the EXIT trap, so
# an unbounded call would hold the GPU until the job timeout.
TBG_TIMEOUT_S="${TIER_B_GPU_DIAG_TIMEOUT_S:-20}"
# Seconds between SIGTERM and SIGKILL (`timeout -k`): a driver in a bad state
# can ignore SIGTERM, and a plain `timeout` would then wait on it forever.
# A process in uninterruptible sleep ignores SIGKILL too; that residual risk
# is not covered here.
TBG_KILL_GRACE_S=5

# tbg_snapshot LABEL
#   Queries `nvidia-smi --query-gpu=encoder.stats.sessionCount,
#   encoder.stats.averageFps,encoder.stats.averageLatency` and
#   `--query-compute-apps=pid,process_name,used_memory`, prints the encoder
#   line and the process lines to stdout (the job log) and, when
#   $GITHUB_STEP_SUMMARY is set, appends a `### Tier B GPU encoder (LABEL)`
#   section to it. When nvidia-smi is missing or fails, warns on stderr and
#   returns 0. Always returns 0.
tbg_snapshot() {
  local label="${1:?tbg_snapshot: label required}"
  local enc procs sessions fps latency rc idx line rows
  rc=0
  enc="$(timeout -k "${TBG_KILL_GRACE_S}" "${TBG_TIMEOUT_S}" nvidia-smi \
    --query-gpu=encoder.stats.sessionCount,encoder.stats.averageFps,encoder.stats.averageLatency \
    --format=csv,noheader,nounits 2>/dev/null)" || rc=$?
  if [ "${rc}" -ne 0 ]; then
    if [ "${rc}" -eq 124 ]; then
      echo "warning: GPU diag '${label}' not recorded (nvidia-smi timed out after ${TBG_TIMEOUT_S}s)" >&2
    else
      echo "warning: GPU diag '${label}' not recorded (nvidia-smi failed, exit ${rc})" >&2
    fi
    return 0
  fi
  # Exit 0 with no encoder row (no GPU visible to the query) is "not
  # recorded" too, not an empty snapshot.
  if [ -z "${enc//[[:space:]]/}" ]; then
    echo "warning: GPU diag '${label}' not recorded (nvidia-smi printed no output)" >&2
    return 0
  fi
  rc=0
  procs="$(timeout -k "${TBG_KILL_GRACE_S}" "${TBG_TIMEOUT_S}" nvidia-smi --query-compute-apps=pid,process_name,used_memory \
    --format=csv,noheader,nounits 2>/dev/null)" || rc=$?
  if [ "${rc}" -eq 124 ]; then
    procs="process list not recorded (nvidia-smi timed out after ${TBG_TIMEOUT_S}s)"
  elif [ "${rc}" -ne 0 ]; then
    # A failed query is not "no processes": say it was not recorded.
    procs="process list not recorded (nvidia-smi failed, exit ${rc})"
  elif [ -z "${procs//[[:space:]]/}" ]; then
    # An empty answer with exit 0 means no process is on the GPU; say so, so
    # an empty list is not mistaken for "not recorded".
    procs="no compute processes"
  fi
  # A multi-GPU host prints one row per GPU: record each, tagged gpuN.
  idx=0
  rows=""
  while IFS= read -r line; do
    [ -n "${line}" ] || continue
    IFS=',' read -r sessions fps latency <<<"${line}"
    sessions="${sessions//[[:space:]]/}"
    fps="${fps//[[:space:]]/}"
    latency="${latency//[[:space:]]/}"
    printf '[tier-b] GPU encoder (%s): sessions=%s avgFps=%s avgLatency=%s gpu=%s\n' \
      "${label}" "${sessions}" "${fps}" "${latency}" "${idx}"
    rows+="$(printf '| %s | %s | %s |' "${sessions}" "${fps}" "${latency}")"$'\n'
    idx=$((idx + 1))
  done <<<"${enc}"
  printf '%s\n' "${procs}"
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
      printf '\n### Tier B GPU encoder (%s)\n\n' "${label}"
      printf '| Sessions | Avg FPS | Avg latency |\n'
      printf '|---|---|---|\n'
      printf '%s\n\n' "${rows%$'\n'}"
      printf '```\n%s\n```\n' "${procs}"
    } >>"${GITHUB_STEP_SUMMARY}" 2>/dev/null || true
  fi
  return 0
}
