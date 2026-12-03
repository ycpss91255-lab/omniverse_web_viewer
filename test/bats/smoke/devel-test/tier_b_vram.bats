#!/usr/bin/env bats
#
# Tier B VRAM peak (#175): script/ci/tier_b_vram.sh, the library the Tier B
# driver uses to measure how much GPU memory a run takes, so the two
# self-hosted runners can be capacity-planned.
#
# Nothing here is a GPU. A fake `nvidia-smi` on PATH answers with what the real
# one prints under `--format=csv,noheader,nounits`: bare integers in MiB, one
# per line for memory.used, and `<name>, <total>` for name,memory.total. The
# sample values and the expected deltas below are worked literals, not output
# of the parser under test.
#
# The library is copied into the image at /ci/ by the `devel-test` stage.

LIB="/ci/tier_b_vram.sh"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
  TMP="${BATS_TEST_TMPDIR:-$(mktemp -d)}"
  mkdir -p "${TMP}/bin"
  cat >"${TMP}/bin/nvidia-smi" <<'FAKE'
#!/usr/bin/env bash
case "$*" in
  *name,memory.total*) echo "NVIDIA GeForce RTX 5090, 32607" ;;
  *) exit 1 ;;
esac
FAKE
  chmod +x "${TMP}/bin/nvidia-smi"
  export PATH="${TMP}/bin:${PATH}"
  unset GITHUB_STEP_SUMMARY
  # shellcheck source=/dev/null
  source "${LIB}"
}

# why: the number Tier B reports is the HIGHEST sample minus the baseline taken
# before the producer started, in MiB. The last sample (teardown, memory back
# near baseline) and the first sample are not the peak, and the peak is not
# the raw maximum (other tenants on the shared runner are in the baseline).
# Two differently shaped sample files: ascending-then-falling, and unsorted
# with the peak in the middle plus CRLF and trailing-space lines
@test "tier_b_vram: report is the max sample minus the baseline, in MiB" {
  printf '%s\n' 1200 9876 15420 15310 1210 >"${TMP}/a.txt"
  run tbv_report 1200 "${TMP}/a.txt"
  assert_success
  assert_output "[tier-b] VRAM peak: 14220 MiB (baseline 1200 MiB, max 15420 MiB, NVIDIA GeForce RTX 5090, total 32607 MiB) [sampled every 1 s, lower bound]"

  printf '%s\r\n' 4000 "21000 " 5000 >"${TMP}/b.txt"
  run tbv_report 3000 "${TMP}/b.txt"
  assert_success
  assert_output "[tier-b] VRAM peak: 18000 MiB (baseline 3000 MiB, max 21000 MiB, NVIDIA GeForce RTX 5090, total 32607 MiB) [sampled every 1 s, lower bound]"
}

# why: the job summary page is where people look for the number, not the raw
# log. $GITHUB_STEP_SUMMARY must receive the peak delta, the baseline, the
# maximum, the GPU model and the total capacity (AC2). It is appended to, not
# truncated (other steps write to it too), and the log line is still printed.
# With the variable unset (local run) the report must still succeed.
@test "tier_b_vram: report appends delta, baseline, max, GPU and total to GITHUB_STEP_SUMMARY" {
  printf '%s\n' 1200 9876 15420 15310 1210 >"${TMP}/a.txt"
  printf 'earlier step\n' >"${TMP}/summary.md"
  export GITHUB_STEP_SUMMARY="${TMP}/summary.md"
  run tbv_report 1200 "${TMP}/a.txt"
  assert_success
  assert_output --partial "VRAM peak: 14220 MiB"
  run cat "${TMP}/summary.md"
  assert_line --index 0 "earlier step"
  assert_output --partial "14220"
  assert_output --partial "1200"
  assert_output --partial "15420"
  assert_output --partial "NVIDIA GeForce RTX 5090"
  assert_output --partial "32607"
  # owv#229: the summary must say the peak is a 1 s sampling lower bound, as a
  # heading note and as a sentence, with a blank line before the table.
  assert_output --partial "### Tier B VRAM peak (sampled every 1 s; lower bound)"
  assert_output --partial "nvidia-smi sampled at 1 s intervals, so the peak is a lower bound."
  assert_output --partial "lower bound."$'\n\n'"| Peak (MiB)"

  unset GITHUB_STEP_SUMMARY
  run tbv_report 1200 "${TMP}/a.txt"
  assert_success
}

# why: measuring VRAM must never decide the Tier B gate (AC4). Whatever is
# wrong with nvidia-smi -- it errors out, prints something that is not a
# number (`N/A`, `[Not Supported]`), or is not installed at all -- start, stop
# and report each return 0, say `warning`, and do NOT print a VRAM-peak number
# (an unparsable sample is not 0 MiB). Three different failure shapes.
@test "tier_b_vram: a broken or missing nvidia-smi only warns and returns 0" {
  local mode
  for mode in error garbage absent; do
    rm -f "${TMP}/bin/nvidia-smi"
    case "${mode}" in
      error)
        printf '#!/usr/bin/env bash\necho "NVIDIA-SMI has failed" >&2\nexit 9\n' >"${TMP}/bin/nvidia-smi"
        ;;
      garbage)
        printf '#!/usr/bin/env bash\necho "[Not Supported]"\necho "N/A"\n' >"${TMP}/bin/nvidia-smi"
        ;;
    esac
    [ -e "${TMP}/bin/nvidia-smi" ] && chmod +x "${TMP}/bin/nvidia-smi"
    printf 'N/A\n[Not Supported]\n' >"${TMP}/junk.txt"

    run tbv_start_sampler "${TMP}/${mode}.out"
    assert_success
    assert_output --partial "warning"

    run tbv_stop_sampler
    assert_success

    run tbv_report 1200 "${TMP}/junk.txt"
    assert_success
    assert_output --partial "warning"
    refute_output --partial "VRAM peak:"
  done
}

# why: the sampler is the part that spans the run (AC3). It must be exactly
# `nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits -l 1` in
# the background (not a shell polling loop), already running when
# tbv_start_sampler returns, followed by one more one-shot sample taken by
# tbv_stop_sampler (teardown is when the memory is released, so the peak must
# not depend on the loop's last tick), and gone after stop (a leaked
# `-l 1` child would hang the CI step). `--query-compute-apps` is never used.
# The fake answers by call shape: the 1st one-shot query is the baseline
# (1111), later one-shots are the final sample (2222), `-l 1` streams 5555.
# Not run under `run`: the sampler pid lives in the library's shell globals.
@test "tier_b_vram: sampler is nvidia-smi -l 1 in the background, stop takes a final sample and kills it" {
  cat >"${TMP}/bin/nvidia-smi" <<FAKE
#!/usr/bin/env bash
echo "\$*" >>"${TMP}/argv.log"
case "\$*" in
  *-l\ 1*)
    echo "\$\$" >"${TMP}/sampler.pid"
    echo 5555
    while true; do sleep 1; done
    ;;
  *memory.used*)
    n=\$(cat "${TMP}/oneshot.count" 2>/dev/null || echo 0)
    n=\$((n + 1))
    echo "\${n}" >"${TMP}/oneshot.count"
    if [ "\${n}" -eq 1 ]; then echo 1111; else echo 2222; fi
    ;;
  *) exit 1 ;;
esac
FAKE
  chmod +x "${TMP}/bin/nvidia-smi"

  tbv_start_sampler "${TMP}/samples.txt" >/dev/null 2>&1 </dev/null
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -s "${TMP}/sampler.pid" ] && break
    sleep 0.5
  done
  [ -s "${TMP}/sampler.pid" ]
  local pid
  pid="$(cat "${TMP}/sampler.pid")"
  kill -0 "${pid}"

  tbv_stop_sampler >/dev/null 2>&1 </dev/null
  ! kill -0 "${pid}" 2>/dev/null

  run grep -c -x -- '--query-gpu=memory.used --format=csv,noheader,nounits -l 1' "${TMP}/argv.log"
  assert_output "1"
  run grep -c -- 'compute-apps' "${TMP}/argv.log"
  assert_output "0"
  run tail -n 1 "${TMP}/samples.txt"
  assert_output "2222"
  run grep -c -x 5555 "${TMP}/samples.txt"
  assert_output "1"
}

# why: owv#176 item 1. tbv_stop_sampler appends the final one-shot sample to
# the same file the background sampler streams into. If the sampler opened the
# file with `>` (own offset, not O_APPEND), a later sampler write would land at
# its stale offset and overwrite that final line; `>>` sends every write to
# the then-current end of file. The fake sampler therefore writes once more
# AFTER the final sample (in its TERM handler, which runs during
# tbv_stop_sampler's kill + wait). Expected file, from the fake's script and
# not from the library: 5555 (stream start), 2222 (final one-shot), 7777
# (written while being stopped). A `>` open would leave `5555` then `7777`.
# owv#230: the fake publishes its pid file LAST, after the TERM handler and the
# first sample are in place, so "pid file present" means "ready to be stopped";
# no sleep is needed to wait for the handler.
@test "tier_b_vram: sampler writes after the final sample do not overwrite it (O_APPEND)" {
  cat >"${TMP}/bin/nvidia-smi" <<FAKE
#!/usr/bin/env bash
case "\$*" in
  *-l\ 1*)
    trap 'echo 7777; exit 0' TERM
    echo 5555
    echo "\$\$" >"${TMP}/sampler.pid"
    while true; do sleep 1 & wait \$!; done
    ;;
  *memory.used*)
    n=\$(cat "${TMP}/oneshot.count" 2>/dev/null || echo 0)
    n=\$((n + 1))
    echo "\${n}" >"${TMP}/oneshot.count"
    if [ "\${n}" -eq 1 ]; then echo 1111; else echo 2222; fi
    ;;
  *) exit 1 ;;
esac
FAKE
  chmod +x "${TMP}/bin/nvidia-smi"

  tbv_start_sampler "${TMP}/samples.txt" >/dev/null 2>&1 </dev/null
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -s "${TMP}/sampler.pid" ] && break
    sleep 0.5
  done
  [ -s "${TMP}/sampler.pid" ]

  tbv_stop_sampler >/dev/null 2>&1 </dev/null

  run cat "${TMP}/samples.txt"
  assert_output $'5555\n2222\n7777'
}

# why: a Windows-style or padded nvidia-smi answer (`1200\r\n`, `1200 \r\n`) is
# still the number 1200. `$(...)` strips only the trailing LF, so the CR must
# be trimmed by the library (script/ci/tier_b_vram.sh:61, owv#228, Refs #176);
# otherwise a valid baseline is discarded as "not measured". Two spellings.
# tbv_start_sampler sets library globals, so it is not run under `run`: its
# stdout goes to a file. The fake exits at once, so no `-l 1` child lingers.
@test "tier_b_vram: a CRLF memory.used baseline is trimmed, then stop and report return 0" {
  local spelling answer
  for spelling in cr-lf space-cr-lf; do
    case "${spelling}" in
      cr-lf) answer='1200\r\n' ;;
      space-cr-lf) answer='1200 \r\n' ;;
    esac
    printf '#!/usr/bin/env bash\nprintf "%s"\n' "${answer}" >"${TMP}/bin/nvidia-smi"
    chmod +x "${TMP}/bin/nvidia-smi"
    printf '%s\r\n' 1200 1500 >"${TMP}/crlf.txt"

    tbv_start_sampler "${TMP}/${spelling}.out" >"${TMP}/${spelling}.stdout" 2>"${TMP}/${spelling}.stderr"
    run cat "${TMP}/${spelling}.stdout"
    assert_output "[tier-b] VRAM baseline: 1200 MiB"
    run cat "${TMP}/${spelling}.stderr"
    refute_output --partial "warning"

    run tbv_stop_sampler
    assert_success

    run tbv_report 1200 "${TMP}/crlf.txt"
    assert_success
    assert_output --partial "VRAM peak: 300 MiB"
  done
}

# why: "no usable output" is not 0 MiB (owv#228, Refs #176). When nvidia-smi
# exits 0 but prints nothing for memory.used, tbv_start_sampler must warn,
# print NO baseline line (an empty answer taken as 0 would later inflate the
# peak by the whole of memory.used) and return 0; stop and report then return 0
# too, and report prints no VRAM-peak number for a file with no numeric
# sample. Two spellings of empty: a bare newline (`echo ""`) and no output at
# all. tbv_start_sampler sets library globals, so its stdout and stderr go to
# files instead of `run`.
@test "tier_b_vram: an empty memory.used answer warns and returns 0" {
  local spelling
  for spelling in bare-newline no-output; do
    case "${spelling}" in
      bare-newline) printf '#!/usr/bin/env bash\necho ""\n' >"${TMP}/bin/nvidia-smi" ;;
      no-output) printf '#!/usr/bin/env bash\nexit 0\n' >"${TMP}/bin/nvidia-smi" ;;
    esac
    chmod +x "${TMP}/bin/nvidia-smi"
    printf '\n\n' >"${TMP}/empty.txt"

    tbv_start_sampler "${TMP}/${spelling}.out" >"${TMP}/${spelling}.stdout" 2>"${TMP}/${spelling}.stderr"
    run cat "${TMP}/${spelling}.stdout"
    refute_output --partial "VRAM baseline:"
    run cat "${TMP}/${spelling}.stderr"
    assert_output --partial "warning"

    run tbv_stop_sampler
    assert_success

    run tbv_report 1200 "${TMP}/empty.txt"
    assert_success
    assert_output --partial "warning"
    refute_output --partial "VRAM peak:"
  done
}

# why: the callers (script/ci/tier_b_visual_e2e.sh runs under `set -e` and
# calls the tbv_* functions with `|| true`) rely on the library itself never
# aborting the shell, whatever nvidia-smi prints (owv#228, Refs #176). Each
# abnormal mode (error, garbage, empty, crlf, absent) runs start, stop and
# report in a child bash with `set -e` and must still reach the trailing echo.
# The plain-call child is the form that carries the guarantee: no `||` guards
# it, so any non-zero return (for example `peak="$(tbv_parse_peak ...)"`
# losing its `|| peak=""` in tbv_report, which fails on a junk sample file)
# aborts it before `reached`. The `( ... ) || true` child is the caller's
# spelling, but `set -e` is suppressed on the left of `||`, so it proves only
# that the subshell is runnable; it is kept for that, not for the guarantee.
# LIB is exported and the file paths are positional args, not interpolated.
@test "tier_b_vram: under set -e the tbv_* functions never abort the caller, in every abnormal mode" {
  local mode
  export LIB
  for mode in error garbage empty crlf absent; do
    rm -f "${TMP}/bin/nvidia-smi"
    case "${mode}" in
      error) printf '#!/usr/bin/env bash\nexit 9\n' >"${TMP}/bin/nvidia-smi" ;;
      garbage) printf '#!/usr/bin/env bash\necho "[Not Supported]"\necho "N/A"\n' >"${TMP}/bin/nvidia-smi" ;;
      empty) printf '#!/usr/bin/env bash\necho ""\n' >"${TMP}/bin/nvidia-smi" ;;
      crlf) printf '#!/usr/bin/env bash\nprintf "1200\\r\\n"\n' >"${TMP}/bin/nvidia-smi" ;;
    esac
    [ -e "${TMP}/bin/nvidia-smi" ] && chmod +x "${TMP}/bin/nvidia-smi"
    printf 'N/A\n[Not Supported]\n' >"${TMP}/junk.txt"

    run bash -c 'set -e; source "$LIB"; tbv_start_sampler "$1"; tbv_stop_sampler; tbv_report 1200 "$2"; echo reached' \
      _ "${TMP}/${mode}.out" "${TMP}/junk.txt"
    if [ "${status}" -ne 0 ]; then
      echo "mode=${mode}: plain set -e call exited ${status}: ${output}" >&2
      return 1
    fi
    assert_line "reached"

    run bash -c 'set -e; source "$LIB"; ( tbv_start_sampler "$1"; tbv_stop_sampler; tbv_report 1200 "$2" ) || true; echo reached' \
      _ "${TMP}/${mode}.out" "${TMP}/junk.txt"
    if [ "${status}" -ne 0 ]; then
      echo "mode=${mode}: || true form exited ${status}: ${output}" >&2
      return 1
    fi
    assert_line "reached"
  done
}

# why: the library has no GPU identity (owv#226, Refs #176). With more than one
# GPU, nvidia-smi prints one memory.used line per GPU; the baseline would be
# GPU 0 while the peak is the max over every GPU, so the delta compares two
# different devices (1000 vs 24000 would report 23000 MiB for a card that never
# held more than 1000). Decision: single-GPU runners only. When the baseline
# query returns more than one numeric line, tbv_start_sampler must warn with the
# GPU count, print NO baseline line, start NO sampler and return 0; stop and
# report (also on a file that was never created) then return 0 and print no
# VRAM-peak number. Three spellings: 2 GPUs, 2 GPUs with CRLF and trailing
# spaces, 3 GPUs. Counts are worked literals. tbv_start_sampler sets library
# globals, so it is not run under `run`: stdout and stderr go to files.
@test "tier_b_vram: more than one GPU warns and measures nothing, returns 0" {
  local spelling answer count
  for spelling in two-gpus two-gpus-crlf three-gpus; do
    case "${spelling}" in
      two-gpus) answer='1000\n24000\n'; count="2 GPUs" ;;
      two-gpus-crlf) answer='1000 \r\n24000\r\n'; count="2 GPUs" ;;
      three-gpus) answer='1000\n24000\n500\n'; count="3 GPUs" ;;
    esac
    printf '#!/usr/bin/env bash\ncase "$*" in\n  *name,memory.total*) echo "NVIDIA GeForce RTX 5090, 32607" ;;\n  *) printf "%s" ;;\nesac\n' "${answer}" >"${TMP}/bin/nvidia-smi"
    chmod +x "${TMP}/bin/nvidia-smi"
    TBV_SAMPLER_PID=""
    TBV_BASELINE=""

    tbv_start_sampler "${TMP}/${spelling}.out" >"${TMP}/${spelling}.stdout" 2>"${TMP}/${spelling}.stderr"
    run cat "${TMP}/${spelling}.stdout"
    refute_output --partial "VRAM baseline:"
    run cat "${TMP}/${spelling}.stderr"
    assert_output --partial "warning"
    assert_output --partial "${count}"
    assert_output --partial "owv#226"
    [ -z "${TBV_SAMPLER_PID}" ]
    [ -z "${TBV_BASELINE}" ]
    [ ! -s "${TMP}/${spelling}.out" ]

    run tbv_stop_sampler
    assert_success

    run tbv_report "${TMP}/${spelling}.out"
    assert_success
    assert_output --partial "warning"
    refute_output --partial "VRAM peak:"
    refute_output --partial "No such file"
  done
}
