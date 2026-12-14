#!/usr/bin/env bats

E2E="/tierb/test/e2e"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

@test "tier_b_status_evidence: unit tests pass (node --test)" {
  run node --test "${E2E}/tier-b-status-evidence.test.mjs"
  assert_success
}
