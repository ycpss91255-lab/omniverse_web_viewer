# shellcheck shell=bash
#
# tier_b_vram.sh -- Tier B VRAM peak (owv#175). SOURCED, not run: by
# script/ci/tier_b_visual_e2e.sh, and by tier_b_vram.bats.
#
# Tier B runs the real Isaac Sim producer on one of two self-hosted GPU
# runners. These helpers turn the samples `nvidia-smi --query-gpu=memory.used
# --format=csv,noheader,nounits` took during a run into one number: the
# highest sample minus the baseline taken before the producer started, in MiB
# (the baseline carries what other tenants of the shared runner already hold).
# Multi-GPU (owv#226): single-GPU only. Samples carry no GPU identity, so with
# more than one GPU the baseline and the peak would be different devices; the
# sampler then warns and measures nothing. Measuring never decides the gate:
# every function here returns 0.

# tbv_parse_peak FILE
#   Prints the highest integer line of FILE. Lines are trimmed of CR and
#   blanks; anything that is not a plain integer (`N/A`, errors) is ignored.
#   Prints nothing and returns 1 when no line is numeric.
tbv_parse_peak() {
  local file="${1:?tbv_parse_peak: sample file required}"
  local peak=""
  local line
  while IFS= read -r line || [ -n "${line}" ]; do
    line="${line//[[:space:]]/}"
    case "${line}" in
      '' | *[!0-9]*) continue ;;
    esac
    if [ -z "${peak}" ] || [ "${line}" -gt "${peak}" ]; then
      peak="${line}"
    fi
  done <"${file}"
  [ -n "${peak}" ] || return 1
  printf '%s\n' "${peak}"
}

# Sampler state, set by tbv_start_sampler and read by tbv_stop_sampler.
TBV_SAMPLER_PID=""
TBV_SAMPLE_FILE=""
TBV_BASELINE=""
# Sampling interval in seconds. Single source for the nvidia-smi `-l` argument
# and the "sampled every N s" note in tbv_report (owv#229), so they cannot drift.
TBV_SAMPLE_INTERVAL_S=1

# tbv_start_sampler OUTFILE
#   Takes the baseline with one one-shot memory.used query, then starts
#   `nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits -l N`
#   (N = TBV_SAMPLE_INTERVAL_S, 1 s) in the background, appending to OUTFILE.
#   When nvidia-smi is missing, fails, prints something that is not a number or
#   reports more than one GPU (owv#226), warns and returns 0 without a
#   sampler: measuring never decides the gate.
tbv_start_sampler() {
  local outfile="${1:?tbv_start_sampler: output file required}"
  local out line gpus=0
  out="$(nvidia-smi --query-gpu=memory.used \
    --format=csv,noheader,nounits 2>/dev/null)" || out=""
  # Count the plain-integer lines (CR and blanks trimmed): one per GPU. Lines
  # that are not numeric (`N/A`, errors) are not counted, so they stay on the
  # "no usable memory.used" path below (owv#226).
  while IFS= read -r line || [ -n "${line}" ]; do
    line="${line//[[:space:]]/}"
    case "${line}" in
      '' | *[!0-9]*) ;;
      *) gpus=$((gpus + 1)); out="${line}" ;;
    esac
  done <<<"${out}"
  if [ "${gpus}" -gt 1 ]; then
    echo "warning: VRAM not measured (nvidia-smi reported ${gpus} GPUs; only single-GPU runners are supported, owv#226)" >&2
    return 0
  fi
  [ "${gpus}" -eq 1 ] || out=""
  case "${out}" in
    '' | *[!0-9]*)
      echo "warning: VRAM baseline not measured (nvidia-smi gave no usable memory.used)" >&2
      return 0
      ;;
  esac
  printf '[tier-b] VRAM baseline: %s MiB\n' "${out}"
  TBV_SAMPLE_FILE="${outfile}"
  TBV_BASELINE="${out}"
  nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits \
    -l "${TBV_SAMPLE_INTERVAL_S}" \
    >>"${outfile}" 2>/dev/null &
  TBV_SAMPLER_PID=$!
  return 0
}

# tbv_stop_sampler
#   Takes one final one-shot sample (teardown is when the memory is released,
#   so the peak must not depend on the loop's last tick), then kills the
#   background sampler and waits for it. Idempotent. Always returns 0.
tbv_stop_sampler() {
  [ -n "${TBV_SAMPLER_PID}" ] || return 0
  nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits \
    >>"${TBV_SAMPLE_FILE}" 2>/dev/null || true
  kill "${TBV_SAMPLER_PID}" 2>/dev/null || true
  wait "${TBV_SAMPLER_PID}" 2>/dev/null || true
  TBV_SAMPLER_PID=""
  return 0
}

# tbv_report [BASELINE] FILE   (BASELINE defaults to the one tbv_start_sampler took)
#   Single-GPU only (owv#226): name/total take the first line; a multi-GPU run
#   never gets here with a peak because tbv_start_sampler refused it.
#   Prints the one-line VRAM report, suffixed with a note that the peak is a
#   lower bound because it is sampled every TBV_SAMPLE_INTERVAL_S s (owv#229),
#   and, when $GITHUB_STEP_SUMMARY is set, appends a heading carrying the same
#   note, a one-sentence explanation and a markdown table with the same
#   fields. Always returns 0.
tbv_report() {
  local baseline="${1:-${TBV_BASELINE}}"
  local file="${2:-}"
  local peak info name total
  peak="$(tbv_parse_peak "${file}" 2>/dev/null)" || peak=""
  if [ -z "${peak}" ]; then
    echo "warning: VRAM peak not measured (no numeric sample in ${file})" >&2
    return 0
  fi
  info="$(nvidia-smi --query-gpu=name,memory.total \
    --format=csv,noheader,nounits 2>/dev/null | head -n 1)" || info=""
  name="${info%,*}"
  total="${info##*, }"
  printf '[tier-b] VRAM peak: %s MiB (baseline %s MiB, max %s MiB, %s, total %s MiB) [sampled every %s s, lower bound]\n' \
    "$((peak - baseline))" "${baseline}" "${peak}" "${name}" "${total}" \
    "${TBV_SAMPLE_INTERVAL_S}"
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
      printf '\n### Tier B VRAM peak (sampled every %s s; lower bound)\n\n' \
        "${TBV_SAMPLE_INTERVAL_S}"
      printf 'nvidia-smi sampled at %s s intervals, so the peak is a lower bound.\n\n' \
        "${TBV_SAMPLE_INTERVAL_S}"
      printf '| Peak (MiB) | Baseline (MiB) | Max (MiB) | GPU | Total (MiB) |\n'
      printf '|---|---|---|---|---|\n'
      printf '| %s | %s | %s | %s | %s |\n' \
        "$((peak - baseline))" "${baseline}" "${peak}" "${name}" "${total}"
    } >>"${GITHUB_STEP_SUMMARY}" 2>/dev/null || true
  fi
  return 0
}
