#!/usr/bin/env bats
#
# Tier B GPU encoder diagnostics (owv#254): script/ci/tier_b_gpu_diag.sh, the
# library the Tier B driver uses to record the GPU encoder state (session
# count, average FPS, average latency) and the GPU process list, once before
# the producer starts and once when a run fails, so an NVST_R_BUSY flake leaves
# evidence behind.
#
# Nothing here is a GPU. A fake `nvidia-smi` on PATH answers only the exact
# query argument strings the library is specified to send (and exits 1 for any
# other, so a wrong column list fails the test). The answers and the expected
# output below are worked literals taken from the documented
# `--format=csv,noheader,nounits` shape, not output of the code under test.
#
# The library is copied into the image at /ci/ by the `devel-test` stage.

LIB="/ci/tier_b_gpu_diag.sh"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
  TMP="${BATS_TEST_TMPDIR:-$(mktemp -d)}"
  mkdir -p "${TMP}/bin"
  cat >"${TMP}/bin/nvidia-smi" <<'FAKE'
#!/usr/bin/env bash
case "$*" in
  "--query-gpu=encoder.stats.sessionCount,encoder.stats.averageFps,encoder.stats.averageLatency --format=csv,noheader,nounits")
    echo "2, 30, 9500" ;;
  "--query-compute-apps=pid,process_name,used_memory --format=csv,noheader,nounits")
    echo "1234, python, 5120" ;;
  *) exit 1 ;;
esac
FAKE
  chmod +x "${TMP}/bin/nvidia-smi"
  export PATH="${TMP}/bin:${PATH}"
  unset GITHUB_STEP_SUMMARY
  # shellcheck source=/dev/null
  source "${LIB}"
}

# why: the record has to reach BOTH places people look: the job log (stdout)
# and $GITHUB_STEP_SUMMARY (AC1). The log line carries the three encoder
# columns and the label; the process list follows. The summary is appended to,
# not truncated (other steps write to it too). Each destination is checked on
# its own, so logging to only one of them fails.
@test "tier_b_gpu_diag: snapshot writes labelled encoder and process data to the log and the step summary" {
  printf 'earlier step\n' >"${TMP}/summary.md"
  export GITHUB_STEP_SUMMARY="${TMP}/summary.md"
  run tbg_snapshot "before producer start"
  assert_success
  assert_output --partial "[tier-b] GPU encoder (before producer start): sessions=2 avgFps=30 avgLatency=9500"
  assert_output --partial "1234, python, 5120"

  run cat "${TMP}/summary.md"
  assert_line --index 0 "earlier step"
  assert_output --partial "### Tier B GPU encoder (before producer start)"
  assert_output --partial "1234, python, 5120"
}

# why: a wedged driver (Xid 79 / GSP timeout) makes nvidia-smi hang. The
# snapshot runs in the EXIT trap, before the producer container is dropped, so
# an unbounded call would hold the GPU until the job timeout. The bound is the
# one env var the library reads (TIER_B_GPU_DIAG_TIMEOUT_S); the test sets it
# and derives its time limit from the same value. When the first query times
# out the second is skipped (worst case one bound, not two), and the warning
# names the label and the reason.
@test "tier_b_gpu_diag: a hanging nvidia-smi is cut off at the timeout, warns with label and reason, returns 0" {
  cat >"${TMP}/bin/nvidia-smi" <<FAKE
#!/usr/bin/env bash
echo "\$*" >>"${TMP}/smi.calls"
sleep 30
FAKE
  chmod +x "${TMP}/bin/nvidia-smi"
  export TIER_B_GPU_DIAG_TIMEOUT_S=1
  # shellcheck source=/dev/null
  source "${LIB}"
  local start="${SECONDS}"
  run tbg_snapshot "at failure"
  local elapsed=$((SECONDS - start))
  assert_success
  [ "${elapsed}" -lt $((TIER_B_GPU_DIAG_TIMEOUT_S + 2)) ]
  assert_output --partial "warning: GPU diag 'at failure' not recorded"
  assert_output --partial "timed out"
  [ "$(wc -l <"${TMP}/smi.calls")" -eq 1 ]
}

# why: nvidia-smi prints NOTHING (exit 0) from the compute-apps query when no
# process is on the GPU. That is itself evidence (an idle GPU at failure says
# the encoder session is not held by a process), and an empty list must not be
# readable as "not recorded". The snapshot says so explicitly, in the log and
# in the step summary.
@test "tier_b_gpu_diag: an empty GPU process list is recorded as 'no compute processes'" {
  cat >"${TMP}/bin/nvidia-smi" <<'FAKE'
#!/usr/bin/env bash
case "$*" in
  "--query-gpu=encoder.stats.sessionCount,encoder.stats.averageFps,encoder.stats.averageLatency --format=csv,noheader,nounits")
    echo "0, 0, 0" ;;
  "--query-compute-apps=pid,process_name,used_memory --format=csv,noheader,nounits")
    : ;;
  *) exit 1 ;;
esac
FAKE
  chmod +x "${TMP}/bin/nvidia-smi"
  export GITHUB_STEP_SUMMARY="${TMP}/summary.md"
  : >"${GITHUB_STEP_SUMMARY}"
  run tbg_snapshot "at failure"
  assert_success
  assert_output --partial "[tier-b] GPU encoder (at failure): sessions=0 avgFps=0 avgLatency=0"
  assert_output --partial "no compute processes"
  refute_output --partial "not recorded"

  run cat "${GITHUB_STEP_SUMMARY}"
  assert_output --partial "### Tier B GPU encoder (at failure)"
  assert_output --partial "no compute processes"
}

# why: a multi-GPU host prints one CSV row per GPU for the encoder query. Only
# the first row used to be read, so the second GPU's encoder state was lost
# (or smeared into the last column). Every row is recorded on its own log line,
# tagged with its zero-based row index (`gpuN`, the order nvidia-smi printed
# them), and each gets its own table row in the step summary. The two answers
# differ in every column so a swapped or merged row fails the assertions.
@test "tier_b_gpu_diag: a two-GPU host records one encoder line per GPU, tagged with its row index" {
  cat >"${TMP}/bin/nvidia-smi" <<'FAKE'
#!/usr/bin/env bash
case "$*" in
  "--query-gpu=encoder.stats.sessionCount,encoder.stats.averageFps,encoder.stats.averageLatency --format=csv,noheader,nounits")
    echo "2, 30, 9500"
    echo "0, 0, 0" ;;
  "--query-compute-apps=pid,process_name,used_memory --format=csv,noheader,nounits")
    echo "1234, python, 5120" ;;
  *) exit 1 ;;
esac
FAKE
  chmod +x "${TMP}/bin/nvidia-smi"
  export GITHUB_STEP_SUMMARY="${TMP}/summary.md"
  : >"${GITHUB_STEP_SUMMARY}"
  run tbg_snapshot "at failure"
  assert_success
  assert_output --partial "[tier-b] GPU encoder (at failure): sessions=2 avgFps=30 avgLatency=9500 gpu=0"
  assert_output --partial "[tier-b] GPU encoder (at failure): sessions=0 avgFps=0 avgLatency=0 gpu=1"

  run cat "${GITHUB_STEP_SUMMARY}"
  assert_output --partial "| 2 | 30 | 9500 |"
  assert_output --partial "| 0 | 0 | 0 |"
}

# why: a driver wedged in Xid 79 / GSP timeout can ignore SIGTERM, so a plain
# `timeout N` only sends TERM and then waits forever in waitpid; the EXIT-trap
# snapshot would hold the `--gpus all` producer until the job timeout. The fake
# ignores SIGTERM (an ignored disposition is inherited by its sleep child), so
# only a follow-up SIGKILL (`timeout -k`) frees the snapshot. The time limit is
# derived from the env var the test sets plus a fixed grace far below the
# fake's 60 s sleep, so a missing -k fails by running the full sleep.
@test "tier_b_gpu_diag: a nvidia-smi that ignores SIGTERM is still cut off, returns 0" {
  cat >"${TMP}/bin/nvidia-smi" <<'FAKE'
#!/usr/bin/env bash
trap '' TERM
sleep 60
FAKE
  chmod +x "${TMP}/bin/nvidia-smi"
  export TIER_B_GPU_DIAG_TIMEOUT_S=1
  # shellcheck source=/dev/null
  source "${LIB}"
  local start="${SECONDS}"
  run tbg_snapshot "at failure"
  local elapsed=$((SECONDS - start))
  assert_success
  [ "${elapsed}" -lt $((TIER_B_GPU_DIAG_TIMEOUT_S + 20)) ]
  assert_output --partial "warning: GPU diag 'at failure' not recorded"
}

# why: a failed query must say WHY it was not recorded, not just that it was
# not. When nvidia-smi exits non-zero (e.g. 3) the warning names the label and
# that exit status, so a reader of the job log can tell a driver error from a
# timeout. The flow is not interrupted (returns 0) and no summary section is
# written for an unrecorded snapshot. The fake's exit status 3 is a literal
# chosen by the test, distinct from 1 (the generic failure) and 124 (timeout).
@test "tier_b_gpu_diag: a nvidia-smi that exits non-zero warns with label and exit status, returns 0, writes no section" {
  cat >"${TMP}/bin/nvidia-smi" <<'FAKE'
#!/usr/bin/env bash
exit 3
FAKE
  chmod +x "${TMP}/bin/nvidia-smi"
  local summary="${TMP}/step-summary.md"
  : >"${summary}"
  export GITHUB_STEP_SUMMARY="${summary}"
  run --separate-stderr tbg_snapshot "before producer start"
  assert_success
  [[ "${stderr}" == *"warning: GPU diag 'before producer start' not recorded"* ]]
  [[ "${stderr}" == *"exit 3"* ]]
  [ ! -s "${summary}" ]
}

# why: nvidia-smi can exit 0 and still print no encoder row (no GPU visible to
# the query). Recording nothing without a word would look like a recorded
# snapshot with an empty table. It is "not recorded": the warning names the
# label and says the answer was empty, no summary section is written, and the
# flow goes on (returns 0).
@test "tier_b_gpu_diag: an empty encoder answer with exit 0 warns with label and reason, writes no section" {
  cat >"${TMP}/bin/nvidia-smi" <<'FAKE'
#!/usr/bin/env bash
exit 0
FAKE
  chmod +x "${TMP}/bin/nvidia-smi"
  local summary="${TMP}/step-summary.md"
  : >"${summary}"
  export GITHUB_STEP_SUMMARY="${summary}"
  run --separate-stderr tbg_snapshot "at failure"
  assert_success
  [[ "${stderr}" == *"warning: GPU diag 'at failure' not recorded"* ]]
  [[ "${stderr}" == *"no output"* ]]
  [ ! -s "${summary}" ]
}

# why: acceptance criterion 3 names two cases: nvidia-smi exits non-zero (the
# test above) and nvidia-smi MISSING. A runner without the NVIDIA tools makes
# `timeout` fail to exec it (exit 127). PATH is a curated directory holding
# only a symlink to `timeout`, so nvidia-smi is certainly absent while the
# bound itself still works (an empty PATH would pass for the wrong reason).
# The snapshot still returns 0, warns with the label and `exit 127`, and
# writes no summary section.
@test "tier_b_gpu_diag: a missing nvidia-smi warns with label and exit 127, returns 0, writes no section" {
  mkdir -p "${TMP}/only"
  ln -s "$(command -v timeout)" "${TMP}/only/timeout"
  local summary="${TMP}/step-summary.md"
  : >"${summary}"
  export GITHUB_STEP_SUMMARY="${summary}"
  # PATH is narrowed inside the called function only: bats' own `run` needs
  # the normal PATH (mktemp, cat).
  _snapshot_without_nvidia_smi() {
    local PATH="${TMP}/only"
    tbg_snapshot "$@"
  }
  run --separate-stderr _snapshot_without_nvidia_smi "before producer start"
  assert_success
  [[ "${stderr}" == *"warning: GPU diag 'before producer start' not recorded"* ]]
  [[ "${stderr}" == *"exit 127"* ]]
  [ ! -s "${summary}" ]
}

# why: the process list is the data used to judge a stale encoder session. An
# EMPTY compute-apps answer with exit 0 means "no process" (test above), but a
# compute-apps query that FAILS must not be recorded as "no compute
# processes": that would be false evidence. The fake answers the encoder query
# and exits 4 for compute-apps: the encoder line is still recorded, the
# process list is reported as not recorded with the exit status, in the log
# and in the step summary, and the false claim is absent from both.
@test "tier_b_gpu_diag: a failing process query is recorded as not recorded, never as 'no compute processes'" {
  cat >"${TMP}/bin/nvidia-smi" <<'FAKE'
#!/usr/bin/env bash
case "$*" in
  "--query-gpu=encoder.stats.sessionCount,encoder.stats.averageFps,encoder.stats.averageLatency --format=csv,noheader,nounits")
    echo "2, 30, 9500" ;;
  *) exit 4 ;;
esac
FAKE
  chmod +x "${TMP}/bin/nvidia-smi"
  local summary="${TMP}/step-summary.md"
  : >"${summary}"
  export GITHUB_STEP_SUMMARY="${summary}"
  run tbg_snapshot "at failure"
  assert_success
  assert_output --partial "sessions=2 avgFps=30 avgLatency=9500"
  assert_output --partial "process list not recorded (nvidia-smi failed, exit 4)"
  refute_output --partial "no compute processes"

  run cat "${summary}"
  assert_output --partial "### Tier B GPU encoder (at failure)"
  assert_output --partial "process list not recorded (nvidia-smi failed, exit 4)"
  refute_output --partial "no compute processes"
}
