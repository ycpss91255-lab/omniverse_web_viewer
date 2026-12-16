#!/usr/bin/env bats
#
# The Tier B session warm-up (#126): which session tier-b-visual.spec.ts
# accepts before it asserts a picture.
#
# The spec itself needs a GPU and a real Kit, so it runs only in Tier B. The
# DECISION it makes about each session does not: it lives in
# test/e2e/tier-b-warmup.mjs as a pure function of what the page reports, and
# its unit tests replay the readings of the run that failed. This spec runs
# those tests in the devel-test image and checks that the spec is actually
# wired to that decision, rather than carrying a second copy of it.
#
# The devel-test stage copies the three files under /tierb/ in the repo's own
# layout, so the test resolves visual_thresholds.json exactly as it does from
# a checkout.

E2E="/tierb/test/e2e"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

# why: Replays run 46061434067: a first session with advancing BLACK frames
# was accepted, then the spec sampled it for 120 s after it died
# (SERVER_DISCONNECTED, NVST_R_BUSY) instead of opening a new one
@test "tier_b_warmup: unit tests pass (node --test)" {
  run env NODE_TEST_FLOOR_REPORT=/tmp/owv-floor-reports/warmup.json \
    node --test --test-reporter=/ci/node_test_floor.mjs "${E2E}/tier-b-warmup.test.mjs"
  assert_success
}

@test "tier_b_warmup: webrtc stats unit tests pass (node --test)" {
  run env NODE_TEST_FLOOR_REPORT=/tmp/owv-floor-reports/webrtc-stats.json \
    node --test --test-reporter=/ci/node_test_floor.mjs "${E2E}/tier-b-webrtc-stats.test.mjs"
  assert_success
}

# why: The tests only prove the module; the gate is the spec, so the spec must
# take its warm-up from the module and not keep a loop of its own
@test "tier_b_warmup: the spec takes its warm-up from the module" {
  # One import statement from the module (owv#242 added buildAttestation to it
  # rather than a second import), naming both isPicture and warmUpSession.
  run grep -cE "^import \{[^}]*\bisPicture\b[^}]*\bwarmUpSession\b[^}]*\} from './tier-b-warmup.mjs';" \
    "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  run grep -cF "await warmUpSession({" "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  # Every new session is a page.goto; one call site means the module's loop is
  # the only thing that opens sessions.
  run grep -cF "page.goto(" "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
}

@test "tier_b_warmup: the spec takes its getStats window from the module (owv#290)" {
  run grep -cE "^import \{[^}]*\brunStatsWindow\b[^}]*\} from './tier-b-webrtc-stats\.mjs';$" \
    "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  run grep -cF "await runStatsWindow({" "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  run grep -cF "statsWindowBudgetMs(visualThresholds)" "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  run awk '/await runStatsWindow\(\{/,/^    \}\);$/' "${E2E}/tier-b-visual.spec.ts"
  assert_success
  assert_output --partial "      sample,"
  assert_output --partial "      wait:"
  assert_output --partial "      writeEvidence:"
  assert_output --partial "      log:"
  refute_output --partial "5000"
  refute_output --partial "webrtcStatsWindowMs"
}

@test "tier_b_warmup: the spec hands a copy of visualThresholds to runStatsWindow (owv#290)" {
  run awk '/await runStatsWindow\(\{/,/^    \}\);$/' "${E2E}/tier-b-visual.spec.ts"
  assert_success
  assert_output --partial "      thresholds: { ...visualThresholds },"
  run grep -cF "const thresholds = visualThresholds" "${E2E}/tier-b-visual.spec.ts"
  assert_output "0"
}

# why: The warm-up and the picture assertion must agree on what a picture is,
# or the warm-up could accept a session the assertion then rejects
@test "tier_b_warmup: the picture poll uses the same predicate as the warm-up" {
  run grep -cF "return isPicture(stats, visualThresholds);" "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
}

# why: owv#143 -- the spec must reach the same verdict as the module: the
# sampled frame is reduced by the shared reduceFrame (not an inline copy), the
# final assertion needs the known-colour patch, and the attestation carries
# the patch fraction the verifier re-checks (the attestation contract itself is
# proven by the buildAttestation test below, owv#242)
@test "tier_b_warmup: the spec reduces with reduceFrame and attests patchFraction (owv#143)" {
  run grep -cF "reduceFrame" "${E2E}/tier-b-visual.spec.ts"
  assert_success
  run grep -cF "isVerifiedPicture(stats, visualThresholds)" "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  # The attestation is built by buildAttestation (owv#242), not inline: the call
  # site is wired once and no inline copy of the object is left beside it.
  run grep -cE "buildAttestation\(stats,[[:space:]]*process\.env\)" "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  run grep -c "patchFraction: stats.patchFraction" "${E2E}/tier-b-visual.spec.ts"
  assert_output "0"
  run grep -cF "JSON.stringify(attestation, null, 2)" "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
}

# Writes the attestation buildAttestation builds from the stats JSON in $1 to
# the file in $2, with GITHUB_SHA=abc123 and GITHUB_RUN_ID=99 as its env.
_build_attestation() {
  STATS="$1" \
  ENV='{"GITHUB_SHA":"abc123","GITHUB_RUN_ID":"99"}' \
  OUT="$2" \
    node --input-type=module -e '
      import { writeFileSync } from "node:fs";
      const { buildAttestation } = await import("/tierb/test/e2e/tier-b-warmup.mjs");
      const doc = buildAttestation(JSON.parse(process.env.STATS), JSON.parse(process.env.ENV));
      writeFileSync(process.env.OUT, JSON.stringify(doc, null, 2));
    '
}

# Runs the real verifier on the file in $1 with the commit binding set and the
# OWV_MIN_* overrides cleared so ambient CI variables cannot change the verdict.
_verify_attestation() {
  env -u OWV_MIN_MEAN_LUMA -u OWV_MIN_MAX_LUMA \
      -u OWV_MIN_BRIGHT_FRACTION -u OWV_MIN_PATCH_FRACTION \
      OWV_ATTESTATION="$1" \
      GITHUB_SHA="abc123" GITHUB_RUN_ID="99" \
      python3 /ci/verify_tier_b_attestation.py
}

# why: owv#242 -- the attestation the spec writes must satisfy the verifier
# the gate re-runs. The grep this replaces only proved a source line existed;
# this feeds buildAttestation's real output to the real verifier, so a renamed
# or dropped field fails here and not only on the GPU run. Thresholds come
# from visual_thresholds.json via the verifier, not restated here.
@test "tier_b_warmup: buildAttestation output passes the verifier (owv#242)" {
  local attestation="${BATS_TEST_TMPDIR}/attestation.json"
  run _build_attestation \
    '{"width":1920,"height":1080,"meanLuma":42.5,"maxLuma":200,"brightFraction":0.65,"patchFraction":0.05,"sampled":1000}' \
    "${attestation}"
  assert_success
  run _verify_attestation "${attestation}"
  assert_success
  assert_output --partial "1920x1080 meanLuma=42.5 brightFraction=0.65"
}

# why: owv#242 -- the same pipeline with stats that lack patchFraction (the
# real failure mode: undefined is dropped by JSON.stringify) must be refused
# with exit 1 and the verifier's own message, so a producer and verifier that
# both tolerated a missing field would fail here
@test "tier_b_warmup: buildAttestation output missing patchFraction is refused (owv#242)" {
  local attestation="${BATS_TEST_TMPDIR}/attestation.json"
  run _build_attestation \
    '{"width":1920,"height":1080,"meanLuma":42.5,"maxLuma":200,"brightFraction":0.65,"sampled":1000}' \
    "${attestation}"
  assert_success
  run --separate-stderr _verify_attestation "${attestation}"
  assert_failure 1
  assert_regex "${stderr}" "attestation has no 'patchFraction' field"
}
