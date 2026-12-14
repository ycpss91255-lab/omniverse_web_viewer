#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

@test "check_test_floor.py: Bats 套件缺少一個檔案，收集數低於下限時以狀態碼 1 結束並回報 3 < 5 與缺少的檔案 (#302)" {
  local reports="${BATS_TEST_TMPDIR}/reports"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${reports}"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":5,"files":["test/bats/smoke/devel-test/a.bats","test/bats/smoke/devel-test/b.bats"]}]}' > "${floor}"
  printf '%s\n' '{"files":{"test/bats/smoke/devel-test/a.bats":3}}' > "${reports}/bats.json"

  run python3 /ci/check_test_floor.py check --stage devel-test --reports "${reports}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "bats-repo"
  assert_output --partial "3 < 5"
  assert_output --partial "test/bats/smoke/devel-test/b.bats"
}
