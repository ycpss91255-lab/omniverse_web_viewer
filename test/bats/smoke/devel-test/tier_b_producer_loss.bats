#!/usr/bin/env bats
#
# The Tier B producer-loss judge (owv#198): the order reconnecting -> terminal
# the viewer status must show after the producer disappears mid-stream.
#
# The spec needs a GPU and a real Kit, so it runs only in Tier B. The DECISION
# about what was observed lives in test/e2e/tier-b-producer-loss.mjs as a pure
# function of the sampled status; its unit tests run here in the devel-test
# image.

E2E="/tierb/test/e2e"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

# why: Without a judge that sees the whole ordered stream, Tier B cannot tell
# "reconnecting then terminal" from a viewer that jumped straight to a final
# state, or never reconnected
@test "tier_b_producer_loss: unit tests pass (node --test)" {
  run node --test "${E2E}/tier-b-producer-loss.test.mjs"
  assert_success
}

# why: The spec's test timeout was sized for one stream session. The
# producer-loss phase waits up to 60 s for the stop plus 120 s for the terminal
# state; a timeout that does not include that budget kills the run mid-phase
# and reads as a producer-loss failure (owv#198)
@test "tier_b_producer_loss: the spec timeout includes the producer-loss budget" {
  run grep -cF "producerLossBudgetMs({ deadlineMs: 120_000, stopWaitMs: 60_000, marginMs: 30_000 })" \
    "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  # The old terms stay: the new budget is added, nothing was shrunk.
  run grep -cF "MAX_SESSION_ATTEMPTS * SESSION_ATTEMPT_TIMEOUT_MS + FRAME_TIMEOUT_MS + 120_000" \
    "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
}

# why: The driver stops the producer only when the spec says the picture is
# stable. If the spec wrote producer-loss-ready before the attestation (the
# picture gate), the stop could land before a verified frame and the picture
# acceptance would fail for the wrong reason (owv#198)
@test "tier_b_producer_loss: the spec signals producer-loss-ready only after the attestation is written" {
  local spec="${E2E}/tier-b-visual.spec.ts"
  run grep -cF "'producer-loss-ready'" "${spec}"
  assert_output "1"
  local att_line ready_line
  att_line="$(grep -nF "'tier-b-attestation.json'" "${spec}" | head -n1 | cut -d: -f1)"
  ready_line="$(grep -nF "'producer-loss-ready'" "${spec}" | head -n1 | cut -d: -f1)"
  [ -n "${att_line}" ]
  [ -n "${ready_line}" ]
  [ "${ready_line}" -gt "${att_line}" ]
}
