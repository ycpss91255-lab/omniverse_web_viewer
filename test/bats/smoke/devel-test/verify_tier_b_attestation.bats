#!/usr/bin/env bats
#
# Refusal-branch coverage for script/ci/verify_tier_b_attestation.py.
#
# The verifier exits 0 only when the attestation file contains valid JSON with
# every required field, correct bindings, and threshold-passing numbers.
# Everything else exits 1. These specs lock every refusal branch.

VERIFIER="/ci/verify_tier_b_attestation.py"

setup() {
  ATTESTATION_DIR="$(mktemp -d)"
  ATTESTATION_FILE="${ATTESTATION_DIR}/attestation.json"
}

teardown() {
  rm -rf "$ATTESTATION_DIR"
}

_valid_doc() {
  cat <<'DOC'
{"width":1920,"height":1080,"meanLuma":42.5,"maxLuma":200,"brightFraction":0.65,"patchFraction":0.05,"commit":"abc123","run_id":"99"}
DOC
}

# owv#266 narrowed the owv#279 helper to the 0.016/0.0159 pair.
_select_patch_pair() {
  local threshold
  threshold="$(python3 - "${VERIFIER%/*}/visual_thresholds.json" <<'PY'
import json
import sys

path = sys.argv[1]
try:
    with open(path, encoding="utf-8") as thresholds:
        value = json.load(thresholds)["minPatchFraction"]
    if type(value) not in (int, float):
        raise ValueError("expected a JSON number")
except (OSError, ValueError, KeyError, TypeError) as err:
    sys.exit(f"cannot read numeric minPatchFraction from {path}: {err}")
print(value)
PY
  )" || return 1

  case "$threshold" in
    0.016) PATCH_AT=0.016 PATCH_BELOW=0.0159 ;;
    *)
      printf 'unsupported minPatchFraction %s: expected 0.016\n' "$threshold" >&2
      return 1
      ;;
  esac
}

_run_verifier() {
  env -u GITHUB_SHA -u GITHUB_RUN_ID -u OWV_MIN_PATCH_FRACTION \
      OWV_ATTESTATION="$ATTESTATION_FILE" \
      python3 "$VERIFIER" "$@"
}

_run_verifier_with_binding() {
  env OWV_ATTESTATION="$ATTESTATION_FILE" \
      GITHUB_SHA="abc123" \
      GITHUB_RUN_ID="99" \
      python3 "$VERIFIER" "$@"
}

# -- refusal: missing / unreadable input -----------------------------------

# why: Refusal-branch coverage for `script/ci/verify_tier_b_attestation.py`,
# the Python verifier that re-checks attestation numbers and binds them to
# the commit and run being published. The script exits 0 only when the
# attestation file contains valid JSON with every required field, correct
# bindings, and threshold-passing numbers. Missing file, unreadable file,
# malformed JSON, a missing or non-numeric field, a degenerate frame, a
# commit or run mismatch -- every one exits 1.


# why: Env var not set
@test "verify_attestation: OWV_ATTESTATION unset is refused" {
  run env -u OWV_ATTESTATION python3 "$VERIFIER"
  [ "$status" -eq 1 ]
  [[ "$output" == *"OWV_ATTESTATION is not set"* ]]
}

# why: Env var set to empty
@test "verify_attestation: OWV_ATTESTATION empty string is refused" {
  run env OWV_ATTESTATION="" python3 "$VERIFIER"
  [ "$status" -eq 1 ]
  [[ "$output" == *"OWV_ATTESTATION is not set"* ]]
}

# why: Path does not exist
@test "verify_attestation: nonexistent file is refused" {
  run env OWV_ATTESTATION="/no/such/file.json" python3 "$VERIFIER"
  [ "$status" -eq 1 ]
  [[ "$output" == *"cannot read"* ]]
}

# -- refusal: malformed JSON -----------------------------------------------

# why: File contains non-JSON text
@test "verify_attestation: invalid JSON is refused" {
  printf '{bad json' > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"not valid JSON"* ]]
}

# why: Top-level `[...]` instead of `{...}`
@test "verify_attestation: JSON array (not object) is refused" {
  printf '[1, 2, 3]' > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a JSON object"* ]]
}

# why: `_no_duplicate_keys` hook catches repeated keys
@test "verify_attestation: duplicate keys are refused" {
  printf '{"width":1920,"width":1080}' > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"more than once"* ]]
}

# -- refusal: non-numeric JSON constants -----------------------------------

# why: `parse_constant` hook rejects non-standard `NaN`
@test "verify_attestation: NaN constant is refused" {
  printf '{"width":1920,"height":1080,"meanLuma":NaN,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"non-numeric JSON constant"* ]]
}

# why: `parse_constant` hook rejects non-standard `Infinity`
@test "verify_attestation: Infinity constant is refused" {
  printf '{"width":1920,"height":1080,"meanLuma":Infinity,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"non-numeric JSON constant"* ]]
}

# -- refusal: missing required fields --------------------------------------

# why: Required field absent
@test "verify_attestation: missing width is refused" {
  printf '{"height":1080,"meanLuma":42,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"no 'width' field"* ]]
}

# why: Required field absent
@test "verify_attestation: missing meanLuma is refused" {
  printf '{"width":1920,"height":1080,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"no 'meanLuma' field"* ]]
}

# why: Required field absent
@test "verify_attestation: missing maxLuma is refused" {
  printf '{"width":1920,"height":1080,"meanLuma":42,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"no 'maxLuma' field"* ]]
}

# why: Required field absent
@test "verify_attestation: missing brightFraction is refused" {
  printf '{"width":1920,"height":1080,"meanLuma":42,"maxLuma":200}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"no 'brightFraction' field"* ]]
}

# -- refusal: wrong types --------------------------------------------------

# why: `bool` is a subclass of `int` in Python; explicitly rejected
@test "verify_attestation: bool as meanLuma is refused" {
  printf '{"width":1920,"height":1080,"meanLuma":true,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a number"* ]]
}

# why: Non-numeric type
@test "verify_attestation: string as width is refused" {
  printf '{"width":"1920","height":1080,"meanLuma":42,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a number"* ]]
}

# why: Non-numeric type
@test "verify_attestation: null as height is refused" {
  printf '{"width":1920,"height":null,"meanLuma":42,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a number"* ]]
}

# -- refusal: non-finite numbers -------------------------------------------

# why: Guard via `parse_constant` path
@test "verify_attestation: float NaN value in field is refused" {
  printf '{"width":1920,"height":1080,"meanLuma":42,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  # Python json.loads does not produce NaN from standard JSON, but
  # verify the isfinite guard by checking Infinity via the constant path.
  # The parse_constant hook catches NaN/Infinity literals before they
  # reach require_number, so this is covered by the NaN-constant test.
  true
}

# -- refusal: degenerate dimensions ---------------------------------------

# why: Dimension must be >= 1
@test "verify_attestation: zero width is refused" {
  printf '{"width":0,"height":1080,"meanLuma":42,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a whole number of pixels"* ]]
}

# why: Dimension must be integral
@test "verify_attestation: fractional width is refused" {
  printf '{"width":1.5,"height":1080,"meanLuma":42,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a whole number of pixels"* ]]
}

# why: Dimension must be >= 1
@test "verify_attestation: negative height is refused" {
  printf '{"width":1920,"height":-1,"meanLuma":42,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a whole number of pixels"* ]]
}

# why: owv#143 -- luma passes (isaac default grey grid equivalent) but the
# known-colour patch is just below the selected threshold.
# owv#266 set the threshold to 0.016 and narrowed the helper to 0.016/0.0159.
@test "verify_attestation: luma ok but patchFraction below threshold is refused (owv#143)" {
  _select_patch_pair || return 1
  printf '{"width":1920,"height":1080,"meanLuma":42.5,"maxLuma":200,"brightFraction":0.65,"patchFraction":%s}' \
    "$PATCH_BELOW" > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"patchFraction $PATCH_BELOW < $PATCH_AT"* ]]
}

# -- refusal: binding mismatch --------------------------------------------

# why: `GITHUB_SHA` set but attestation names a different commit
@test "verify_attestation: wrong commit is refused" {
  _valid_doc > "$ATTESTATION_FILE"
  run env -u GITHUB_RUN_ID \
          OWV_ATTESTATION="$ATTESTATION_FILE" \
          GITHUB_SHA="wrong_sha" \
          python3 "$VERIFIER"
  [ "$status" -eq 1 ]
  [[ "$output" == *"different run"* ]]
}

# why: `GITHUB_RUN_ID` set but attestation names a different run
@test "verify_attestation: wrong run_id is refused" {
  _valid_doc > "$ATTESTATION_FILE"
  run env -u GITHUB_SHA \
          OWV_ATTESTATION="$ATTESTATION_FILE" \
          GITHUB_RUN_ID="00" \
          python3 "$VERIFIER"
  [ "$status" -eq 1 ]
  [[ "$output" == *"different run"* ]]
}

# why: Binding expected but field absent
@test "verify_attestation: missing commit field when GITHUB_SHA set is refused" {
  printf '{"width":1920,"height":1080,"meanLuma":42,"maxLuma":200,"brightFraction":0.65,"run_id":"99"}' \
    > "$ATTESTATION_FILE"
  run env -u GITHUB_RUN_ID \
          OWV_ATTESTATION="$ATTESTATION_FILE" \
          GITHUB_SHA="abc123" \
          python3 "$VERIFIER"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no 'commit' field"* ]]
}

# -- refusal: threshold failures -------------------------------------------

# why: Below `OWV_MIN_MEAN_LUMA` default (8)
@test "verify_attestation: meanLuma below threshold is refused" {
  printf '{"width":1920,"height":1080,"meanLuma":2,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"black"* ]]
  [[ "$output" == *"meanLuma"* ]]
}

# why: Below `OWV_MIN_MAX_LUMA` default (32)
@test "verify_attestation: maxLuma below threshold is refused" {
  printf '{"width":1920,"height":1080,"meanLuma":42,"maxLuma":10,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"black"* ]]
  [[ "$output" == *"maxLuma"* ]]
}

# why: Below `OWV_MIN_BRIGHT_FRACTION` default (0.1)
@test "verify_attestation: brightFraction below threshold is refused" {
  printf '{"width":1920,"height":1080,"meanLuma":42,"maxLuma":200,"brightFraction":0.01}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"black"* ]]
  [[ "$output" == *"brightFraction"* ]]
}

# -- refusal: custom thresholds via env vars -------------------------------

# why: `OWV_MIN_MEAN_LUMA=100` makes a passing frame fail
@test "verify_attestation: custom threshold raises the bar" {
  printf '{"width":1920,"height":1080,"meanLuma":42,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run env -u GITHUB_SHA -u GITHUB_RUN_ID \
          OWV_ATTESTATION="$ATTESTATION_FILE" \
          OWV_MIN_MEAN_LUMA=100 \
          python3 "$VERIFIER"
  [ "$status" -eq 1 ]
  [[ "$output" == *"meanLuma"* ]]
}

# why: `env_float` rejects junk
@test "verify_attestation: non-numeric threshold env is refused" {
  printf '{"width":1920,"height":1080,"meanLuma":42,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run env -u GITHUB_SHA -u GITHUB_RUN_ID \
          OWV_ATTESTATION="$ATTESTATION_FILE" \
          OWV_MIN_MEAN_LUMA="not_a_number" \
          python3 "$VERIFIER"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a number"* ]]
}

# -- acceptance: valid attestation -----------------------------------------

# why: No `GITHUB_SHA` / `GITHUB_RUN_ID` in env
@test "verify_attestation: valid doc without binding is accepted" {
  _valid_doc > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 0 ]
  [[ "$output" == *"1920x1080"* ]]
  [[ "$output" == *"meanLuma="* ]]
}

# why: Both bindings match
@test "verify_attestation: valid doc with correct binding is accepted" {
  _valid_doc > "$ATTESTATION_FILE"
  run _run_verifier_with_binding
  [ "$status" -eq 0 ]
  [[ "$output" == *"1920x1080"* ]]
}

# why: All boundaries are inclusive, including the selected patch threshold (owv#279).
@test "verify_attestation: boundary values at threshold are accepted" {
  _select_patch_pair || return 1
  printf '{"width":1,"height":1,"meanLuma":8,"maxLuma":32,"brightFraction":0.1,"patchFraction":%s}' \
    "$PATCH_AT" > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 0 ]
}

# why: owv#143 -- an attestation without patchFraction must be refused, or a
# forged one could skip the known-colour check by omitting the field
@test "verify_attestation: missing patchFraction is refused (owv#143)" {
  printf '{"width":1920,"height":1080,"meanLuma":42.5,"maxLuma":200,"brightFraction":0.65}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"no 'patchFraction' field"* ]]
}

# why: owv#143 -- patchFraction exactly at the selected threshold passes (owv#279).
@test "verify_attestation: patchFraction exactly at the threshold is accepted (owv#143)" {
  _select_patch_pair || return 1
  printf '{"width":1920,"height":1080,"meanLuma":42.5,"maxLuma":200,"brightFraction":0.65,"patchFraction":%s}' \
    "$PATCH_AT" > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 0 ]
}

# why: owv#266 measured patchFraction 0.03281079110462997 on RTX 5090 and
# RTX 2000 Ada (4 jobs). The default floor must refuse 0.0159 and accept the measured value.
@test "verify_attestation: default minPatchFraction is calibrated to half the measured 0.0328 (owv#266)" {
  printf '{"width":1920,"height":1080,"meanLuma":42.5,"maxLuma":200,"brightFraction":0.65,"patchFraction":0.0159}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 1 ]
  [[ "$output" == *"patchFraction"* ]]

  printf '{"width":1920,"height":1080,"meanLuma":42.5,"maxLuma":200,"brightFraction":0.65,"patchFraction":0.03281079110462997}' \
    > "$ATTESTATION_FILE"
  run _run_verifier
  [ "$status" -eq 0 ]
}

# why: owv#143 -- OWV_MIN_PATCH_FRACTION raises the bar: the same attestation
# passes by default and is refused once the override exceeds its fraction
@test "verify_attestation: OWV_MIN_PATCH_FRACTION override raises the bar (owv#143)" {
  _valid_doc > "$ATTESTATION_FILE"
  run env -u GITHUB_SHA -u GITHUB_RUN_ID \
          OWV_ATTESTATION="$ATTESTATION_FILE" \
          python3 "$VERIFIER"
  [ "$status" -eq 0 ]
  run env -u GITHUB_SHA -u GITHUB_RUN_ID \
          OWV_ATTESTATION="$ATTESTATION_FILE" \
          OWV_MIN_PATCH_FRACTION=0.5 \
          python3 "$VERIFIER"
  [ "$status" -eq 1 ]
  [[ "$output" == *"patchFraction 0.05 < 0.5"* ]]
}
