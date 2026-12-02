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
