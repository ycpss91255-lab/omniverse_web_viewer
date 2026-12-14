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
  run env NODE_TEST_FLOOR_REPORT=/tmp/owv-floor-reports/producer-loss.json \
    node --test --test-reporter=/ci/node_test_floor.mjs "${E2E}/tier-b-producer-loss.test.mjs"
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

# why: The spec must wait for the host driver's `producer-stopped` before it
# starts timing the terminal state, and must hand the verdict back as
# producer-loss.json (the file the driver re-checks). A spec that writes the
# result without waiting for the stop, or never writes it, leaves the case
# unproven (owv#198)
@test "tier_b_producer_loss: the spec waits for producer-stopped then writes producer-loss.json from the judge" {
  local spec="${E2E}/tier-b-visual.spec.ts"
  run grep -cF "'producer-stopped'" "${spec}"
  assert_output "1"
  run grep -cF "'producer-loss.json'" "${spec}"
  assert_output "1"
  run grep -cF "judgeProducerLoss(" "${spec}"
  assert_output "1"
  local ready_line stopped_line judge_line json_line
  ready_line="$(grep -nF "'producer-loss-ready'" "${spec}" | head -n1 | cut -d: -f1)"
  stopped_line="$(grep -nF "'producer-stopped'" "${spec}" | head -n1 | cut -d: -f1)"
  judge_line="$(grep -nF "judgeProducerLoss(" "${spec}" | head -n1 | cut -d: -f1)"
  json_line="$(grep -nF "'producer-loss.json'" "${spec}" | head -n1 | cut -d: -f1)"
  [ "${stopped_line}" -gt "${ready_line}" ]
  [ "${judge_line}" -gt "${stopped_line}" ]
  [ "${json_line}" -gt "${judge_line}" ]
}

# why: The issue asks for "within TERMINAL_ESCALATION_MS", but the driver and
# the spec cannot import it (bash, and a spec that must stay a plain literal
# for the budget). Their 120000 ms limits are copies; if the app's constant
# moves and a copy does not, Tier B judges against a limit that is no longer
# the app's (owv#198 review round 1). The number is read from the app source
# here, so the check follows the constant instead of restating it.
@test "tier_b_producer_loss: the driver and spec limits equal the app's TERMINAL_ESCALATION_MS" {
  local app_src="/tierb/apps/stream-only/src/streamStatus.js"
  local driver="/ci/tier_b_visual_e2e.sh"
  local spec="${E2E}/tier-b-visual.spec.ts"
  local raw plain
  raw="$(sed -n 's/^export const TERMINAL_ESCALATION_MS = \([0-9_]*\);.*/\1/p' "${app_src}")"
  [ -n "${raw}" ]
  plain="${raw//_/}"

  # Driver: the comparison and both report/failure strings.
  run grep -cF -- "-gt ${plain} ]" "${driver}"
  assert_output "1"
  run grep -cF -- "(limit ${plain})" "${driver}"
  assert_output "1"
  run grep -cF -- "within ${plain} ms" "${driver}"
  assert_output "1"
  # Spec: the sampling deadline and the sample budget.
  run grep -cF -- "deadlineMs: ${raw}" "${spec}"
  assert_output "1"
  run grep -cF -- "const sampleBudgetMs = ${raw} +" "${spec}"
  assert_output "1"
}

# why: streamStatus.js hide() only adds the `hidden` class and leaves the last
# textContent in place, so on a healthy stream the element is hidden but still
# holds stale text. A spec that feeds raw textContent to the judge reads the
# first sample as `other` and fails a correct app (owv#198 review round 2).
# The spec must read the hidden state and map the sample through toObservation
@test "tier_b_producer_loss: the spec maps each status sample through toObservation with the hidden state" {
  local spec="${E2E}/tier-b-visual.spec.ts"
  run grep -cF "toObservation(" "${spec}"
  assert_output "1"
  run grep -cF "classList.contains('hidden')" "${spec}"
  assert_output "1"
  run grep -cF "getComputedStyle(el).display" "${spec}"
  assert_output "1"
  run grep -cF "observations.push({ t, ...sample })" "${spec}"
  assert_output "0"
}

# why: The judge and the driver only agree on the detection tolerance if the
# spec feeds the judge the tolerance from the shared limits file and records it
# in producer-loss.json for the driver to cross-check (owv#237). This is a text
# check of the wiring; the behaviour itself is covered by the judge unit tests
# and the driver bats, and the live run is Tier B only
@test "tier_b_producer_loss: the spec passes the shared detection tolerance to the judge and records it" {
  local spec="${E2E}/tier-b-visual.spec.ts"
  run grep -cF "import producerLossLimits from '../../script/ci/producer-loss-limits.json' with { type: 'json' };" "${spec}"
  assert_output "1"
  run grep -cF "detectionToleranceMs(producerLossLimits)" "${spec}"
  assert_output "1"
  run grep -cF "judgeProducerLoss(observations, { toleranceMs: LOSS_TOLERANCE_MS })" "${spec}"
  assert_output "1"
  run grep -cF "toleranceMs: lossVerdict.toleranceMs" "${spec}"
  assert_output "1"
}

# why: The spec logs the producer-loss verdict (elapsedMs inside the JSON)
# with no time origin, so a reader cannot tell what the figure is measured
# from. The origin is the first spec observation of producer-stopped, not
# the driver's docker stop (owv#260). Text check of the console.log line that
# carries producer-loss only (the live run is GPU-only); a mention elsewhere
# in the file does not count.
@test "tier_b_producer_loss: the spec's producer-loss console line states the time origin (since producer-stopped)" {
  local spec="${E2E}/tier-b-visual.spec.ts"
  run bash -c "grep -F 'console.log(' '${spec}' | grep -F 'producer-loss' | grep -cF 'since producer-stopped'"
  assert_output "1"
}

# why: The spec samples for 120000 ms + the detection tolerance after the
# stop (sampleBudgetMs), after waiting up to 60000 ms for the stop. A test
# timeout sized without the tolerance is shorter than that worst case and
# kills the run mid-phase, which reads as a producer-loss failure (owv#237
# review round 1). Text check only (the live run is GPU-only).
@test "tier_b_producer_loss: the spec timeout covers the stop wait plus the tolerance-extended sampling budget" {
  local spec="${E2E}/tier-b-visual.spec.ts"
  # The tolerance term is part of the setTimeout expression itself.
  run bash -c "sed -n '/test.setTimeout(/,/^  );/p' '${spec}' | grep -cF '+ LOSS_TOLERANCE_MS'"
  assert_output "1"
}

# The user-facing changelog ships in the image at /doc/CHANGELOG.md (owv#239).
# Print the [Unreleased] "### Added" section (stops at the next "## [" or
# "### "); fail loudly if the file or the section is missing so a header
# rename cannot turn every assertion below into a vacuous zero-match pass.
# Note for owv#260: an elapsed-start-point note belongs inside the single
# consolidated producer-loss entry, not in a second producer-loss bullet.
_unreleased_added() {
  [ -f /doc/CHANGELOG.md ] || { echo "missing /doc/CHANGELOG.md" >&2; return 1; }
  local out
  out="$(awk '
    /^## \[Unreleased\]/ { u = 1; next }
    /^## \[/ { u = 0 }
    u && /^### / { a = ($0 == "### Added"); next }
    u && a { print }
  ' /doc/CHANGELOG.md)"
  [ -n "${out}" ] || { echo "empty [Unreleased] Added section" >&2; return 1; }
  printf '%s\n' "${out}"
}

# why: The changelog is user-facing. The owv#198/owv#237 producer-loss work
# landed as per-commit progress notes ("step N", "review round", "follow-up
# commit"), which tell a reader nothing about the product. Any numeral form,
# spacing and case is covered so a re-added "第十六步" or "Review-Round 2"
# is caught too (owv#239).
@test "changelog: no internal progress wording on producer-loss entries" {
  run _unreleased_added
  assert_success
  local scoped
  scoped="$(printf '%s\n' "${output}" | grep -iE 'producer[- _]loss|owv#198|owv#237')"
  [ -n "${scoped}" ]
  run bash -c "printf '%s\n' \"\$1\" | grep -iE '第 *([0-9]+|一|二|三|四|五|六|七|八|九|十|百|兩|两)+ *步|後續.{0,3}commit|review[ -]*round'" _ "${scoped}"
  assert_output ""
}

# why: owv#239 acceptance: the Added section carries exactly ONE entry about
# producer-loss. Count entries structurally (a bullet plus its indented
# continuation lines), not physical lines, so a bullet wrapped over several
# lines or a second bullet that only repeats the topic is judged as entries.
# Spelling variants (producer loss, producer_loss) count too.
@test "changelog: exactly one Added entry mentions producer-loss" {
  run _unreleased_added
  assert_success
  run bash -c "printf '%s\n' \"\$1\" | awk '
    function flush() { if (e != \"\" && tolower(e) ~ /producer[- _]loss/) n++; e = \"\" }
    /^- / { flush(); e = \$0; next }
    /^[ \t]*\$/ { next }
    { e = e \" \" \$0 }
    END { flush(); print n + 0 }'" _ "${output}"
  assert_output "1"
}
