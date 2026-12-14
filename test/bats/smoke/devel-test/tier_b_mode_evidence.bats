#!/usr/bin/env bats

E2E="/tierb/test/e2e"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

@test "tier_b_mode_evidence: unit tests pass (node --test)" {
  run node --test "${E2E}/tier-b-mode-evidence.test.mjs"
  assert_success
}
