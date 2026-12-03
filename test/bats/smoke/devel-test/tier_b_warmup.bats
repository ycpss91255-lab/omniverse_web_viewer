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
  run node --test "${E2E}/tier-b-warmup.test.mjs"
  assert_success
}

# why: The tests only prove the module; the gate is the spec, so the spec must
# take its warm-up from the module and not keep a loop of its own
@test "tier_b_warmup: the spec takes its warm-up from the module" {
  run grep -cF "import { isPicture, warmUpSession } from './tier-b-warmup.mjs';" \
    "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  run grep -cF "await warmUpSession({" "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  # Every new session is a page.goto; one call site means the module's loop is
  # the only thing that opens sessions.
  run grep -cF "page.goto(" "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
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
# the patch fraction the verifier re-checks
@test "tier_b_warmup: the spec reduces with reduceFrame and attests patchFraction (owv#143)" {
  run grep -cF "reduceFrame" "${E2E}/tier-b-visual.spec.ts"
  assert_success
  run grep -cF "isVerifiedPicture(stats, visualThresholds)" "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  run grep -cF "patchFraction: stats.patchFraction," "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
}
