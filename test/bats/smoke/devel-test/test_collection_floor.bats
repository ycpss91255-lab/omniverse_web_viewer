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

@test "check_test_floor.py: 清查發現未列入任何套件的 Bats 測試檔時以狀態碼 1 結束並回報該檔案 (#302)" {
  local root="${BATS_TEST_TMPDIR}/root"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${root}/test/bats/smoke/devel-test"
  printf '%s\n' '@test "a" { true; }' > "${root}/test/bats/smoke/devel-test/a.bats"
  printf '%s\n' '@test "unassigned" { true; }' > "${root}/test/bats/smoke/devel-test/unassigned.bats"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":1,"files":["test/bats/smoke/devel-test/a.bats"]}]}' > "${floor}"

  run python3 /ci/check_test_floor.py inventory --root "${root}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "test/bats/smoke/devel-test/unassigned.bats"
}

@test "check_test_floor.py: 清查發現 Bats 測試檔重複列入兩個套件時以狀態碼 1 結束並回報兩個套件 ID 與檔案路徑 (#302)" {
  local root="${BATS_TEST_TMPDIR}/root"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${root}/test/bats/smoke/devel-test"
  printf '%s\n' '@test "a" { true; }' > "${root}/test/bats/smoke/devel-test/a.bats"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":1,"files":["test/bats/smoke/devel-test/a.bats"]},{"id":"bats-extra","runner":"bats","stage":"devel-test","min":1,"files":["test/bats/smoke/devel-test/a.bats"]}]}' > "${floor}"

  run python3 /ci/check_test_floor.py inventory --root "${root}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "duplicate"
  assert_output --partial "bats-repo"
  assert_output --partial "bats-extra"
  assert_output --partial "test/bats/smoke/devel-test/a.bats"
}

@test "check_test_floor.py: Node 套件的測試數已達下限但缺少一個檔案時以狀態碼 1 結束並回報缺少的檔案 (#302)" {
  local reports="${BATS_TEST_TMPDIR}/reports"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${reports}"
  printf '%s\n' '{"suites":[{"id":"node-core","runner":"node","stage":"stream-only-build","min":3,"files":["packages/x/test/a.test.js","packages/x/test/b.test.js"]}]}' > "${floor}"
  printf '%s\n' '{"files":{"packages/x/test/a.test.js":5}}' > "${reports}/node.json"

  run python3 /ci/check_test_floor.py check --stage stream-only-build --reports "${reports}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "node-core"
  assert_output --partial "packages/x/test/b.test.js"
}

@test "check_test_floor.py: e2e-test 階段缺少 chromium-loopback 專案的 Playwright 報告時以狀態碼 1 結束並回報該專案 ID (#302)" {
  local reports="${BATS_TEST_TMPDIR}/reports"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${reports}"
  printf '%s\n' '{"suites":[{"id":"chromium","runner":"playwright","stage":"e2e-test","min":1,"files":["test/e2e/config-dial.spec.ts"]},{"id":"chromium-loopback","runner":"playwright","stage":"e2e-test","min":1,"files":["test/e2e/status-loopback.spec.ts"]}]}' > "${floor}"
  printf '%s\n' '{"config":{"projects":[{"name":"chromium"}]},"suites":[{"title":"config-dial.spec.ts","file":"config-dial.spec.ts","specs":[{"title":"dial","file":"config-dial.spec.ts","tests":[{"projectName":"chromium","status":"expected","results":[{"status":"passed"}]}]}]}]}' > "${reports}/playwright-chromium.json"

  run python3 /ci/check_test_floor.py check --stage e2e-test --reports "${reports}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "chromium-loopback"
}
