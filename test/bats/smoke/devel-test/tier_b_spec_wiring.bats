#!/usr/bin/env bats

E2E="/tierb/test/e2e"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

@test "tier_b_spec_wiring: the spec imports the evidence and window capture helpers" {
  run grep -cE "^[[:blank:]]*import[[:blank:]]*\{[[:blank:]]*recordPictureEvidence[[:blank:]]*,?[[:blank:]]*\}[[:blank:]]*from[[:blank:]]*(['\"])\./tier-b-picture-evidence\.mjs\1[[:blank:]]*;?" \
    "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  run grep -cE "^[[:blank:]]*import[[:blank:]]*\{[[:blank:]]*captureWindow[[:blank:]]*,?[[:blank:]]*\}[[:blank:]]*from[[:blank:]]*(['\"])\./tier-b-window-capture\.mjs\1[[:blank:]]*;?" \
    "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  run grep -cF 'await recordPictureEvidence({' "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
}

@test "tier_b_spec_wiring: the spec captures the startup status through captureStatusEvidence on the headed project only" {
  run grep -cE "^[[:blank:]]*import[[:blank:]]*\{[[:blank:]]*captureStatusEvidence[[:blank:]]*,?[[:blank:]]*\}[[:blank:]]*from[[:blank:]]*(['\"])\./tier-b-status-evidence\.mjs\1[[:blank:]]*;?" \
    "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  run grep -cF 'await captureStatusEvidence({' "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  run grep -cF "testInfo.project.name === 'chromium-tier-b-headed'" "${E2E}/tier-b-visual.spec.ts"
  [ "${output}" -ge 1 ]
}
