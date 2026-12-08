#!/usr/bin/env bats
#
# owv#244: the merge queue's required context `gate` was implicit from the
# job key. Compare the committed ruleset declaration with the real workflow
# to require an explicit name for the check.

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

@test "shipped workflow pins the required check name" {
  run python3 /ci/check_required_checks.py /ci/required_checks.json /workflows/main.yaml
  assert_success
  refute_output --partial "explicit name missing"
}
