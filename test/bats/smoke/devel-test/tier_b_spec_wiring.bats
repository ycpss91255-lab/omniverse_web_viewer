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

@test "tier_b_spec_wiring: the legacy first-frame line and frame artifacts are emitted by the headless project only" {
  local needle
  for needle in \
    '[tier-b] first frame at' \
    "saveArtifact('tier-b-frame-stats.json'" \
    "saveArtifact('tier-b-frame.png'"; do
    run awk -v needle="$needle" '
      {
        lines[NR] = $0
        if (index($0, needle)) {
          count++
          matched_line = NR
        }
      }
      END {
        if (count != 1) {
          printf "Expected one line containing %s, found %d\n", needle, count
          exit 1
        }

        match(lines[matched_line], /^[[:blank:]]*/)
        indentation = RLENGTH
        for (line = matched_line - 1; line > 0; line--) {
          if (lines[line] ~ /^[[:space:]]*$/)
            continue
          match(lines[line], /^[[:blank:]]*/)
          if (RLENGTH < indentation)
            break
        }

        if (line == 0 || lines[line] !~ /testInfo\.project\.name === (\047chromium-tier-b\047|"chromium-tier-b")\)/) {
          printf "Expected a headless project guard for %s on line %d, found: %s\n", needle, matched_line, lines[line]
          exit 1
        }
      }
    ' "${E2E}/tier-b-visual.spec.ts"
    assert_success
  done
}

@test "tier_b_spec_wiring: the spec derives the status capture screen from parseXvfbScreen(OWV_XVFB_SCREEN), not a literal" {
  run grep -cE "^[[:blank:]]*import[[:blank:]]*\{[[:blank:]]*parseXvfbScreen[[:blank:]]*,?[[:blank:]]*\}[[:blank:]]*from[[:blank:]]*(['\"])\./tier-b-screen\.mjs\1[[:blank:]]*;?[[:blank:]]*$" \
    "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  run grep -cF 'parseXvfbScreen(process.env.OWV_XVFB_SCREEN)' "${E2E}/tier-b-visual.spec.ts"
  assert_output "1"
  run grep -cE 'width:[[:blank:]]*1280' "${E2E}/tier-b-visual.spec.ts"
  assert_output "0"
  run grep -cE 'height:[[:blank:]]*720' "${E2E}/tier-b-visual.spec.ts"
  assert_output "0"
}

@test "tier_b_spec_wiring: headed picture samples are logged with the [tier-b-headed] prefix and the headless sample line keeps [tier-b]" {
  run grep -cF '[tier-b-headed] sample:' "${E2E}/tier-b-visual.spec.ts"
  [ "${output}" -ge 1 ]
  run grep -cF '[tier-b] sample:' "${E2E}/tier-b-visual.spec.ts"
  assert_success
  [ "${output}" -ge 1 ]
}
