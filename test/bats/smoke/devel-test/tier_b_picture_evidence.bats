#!/usr/bin/env bats

E2E="/tierb/test/e2e"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

@test "tier_b_picture_evidence: unit tests pass (node --test)" {
  run env NODE_TEST_FLOOR_REPORT=/tmp/owv-floor-reports/picture-evidence.json \
    node --test --test-reporter=/ci/node_test_floor.mjs "${E2E}/tier-b-picture-evidence.test.mjs"
  assert_success
}
