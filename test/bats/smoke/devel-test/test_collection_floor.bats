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

@test "check_test_floor.py: 清查會辨識 *.bats、*.test.js、*.test.mjs、*.spec.ts 四種測試檔命名，未列入任何套件時各自回報其路徑 (#302)" {
  local root="${BATS_TEST_TMPDIR}/root"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${root}/test/bats/smoke/devel-test" "${root}/packages/x/test" "${root}/test/e2e"
  printf '%s\n' '@test "a" { true; }' > "${root}/test/bats/smoke/devel-test/a.bats"
  printf '%s\n' '@test "p" { true; }' > "${root}/test/bats/smoke/devel-test/p.bats"
  printf '%s\n' 'void 0;' > "${root}/packages/x/test/q.test.js"
  printf '%s\n' 'void 0;' > "${root}/test/e2e/r.test.mjs"
  printf '%s\n' 'void 0;' > "${root}/test/e2e/s.spec.ts"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":1,"files":["test/bats/smoke/devel-test/a.bats"]}]}' > "${floor}"

  run python3 /ci/check_test_floor.py inventory --root "${root}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "test/bats/smoke/devel-test/p.bats"
  assert_output --partial "packages/x/test/q.test.js"
  assert_output --partial "test/e2e/r.test.mjs"
  assert_output --partial "test/e2e/s.spec.ts"
}

@test "check_test_floor.py: 清查發現套件列出的檔案已不在磁碟上時以狀態碼 1 結束並回報 stale 與該檔案路徑 (#302)" {
  local root="${BATS_TEST_TMPDIR}/root"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${root}/test/bats/smoke/devel-test"
  printf '%s\n' '@test "a" { true; }' > "${root}/test/bats/smoke/devel-test/a.bats"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":2,"files":["test/bats/smoke/devel-test/a.bats","test/bats/smoke/devel-test/deleted.bats"]}]}' > "${floor}"

  run python3 /ci/check_test_floor.py inventory --root "${root}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "stale"
  assert_output --partial "bats-repo"
  assert_output --partial "test/bats/smoke/devel-test/deleted.bats"
}

@test "check_test_floor.py: Playwright 報告存在但完成的非跳過測試數低於下限時以狀態碼 1 結束並回報 1 < 2 (#302)" {
  local reports="${BATS_TEST_TMPDIR}/reports"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${reports}"
  printf '%s\n' '{"suites":[{"id":"chromium","runner":"playwright","stage":"e2e-test","min":2,"files":["test/e2e/config-dial.spec.ts"]}]}' > "${floor}"
  printf '%s\n' '{"config":{"projects":[{"name":"chromium"}]},"suites":[{"title":"config-dial.spec.ts","file":"config-dial.spec.ts","specs":[{"title":"dial","file":"config-dial.spec.ts","tests":[{"projectName":"chromium","status":"expected","results":[{"status":"passed"}]}]},{"title":"skipped dial","file":"config-dial.spec.ts","tests":[{"projectName":"chromium","status":"skipped","results":[{"status":"skipped"}]}]}]}]}' > "${reports}/playwright-chromium.json"

  run python3 /ci/check_test_floor.py check --stage e2e-test --reports "${reports}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "chromium"
  assert_output --partial "1 < 2"
}

@test "check_test_floor.py: 清查發現兩個來源目錄有同名 Bats 檔會在 /smoke_test 攤平時互相覆蓋，以狀態碼 1 結束並回報 basename collision 與兩個路徑 (#302)" {
  local root="${BATS_TEST_TMPDIR}/root"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${root}/test/bats/smoke/devel-test" "${root}/.base/test/smoke/shared"
  printf '%s\n' '@test "repo" { true; }' > "${root}/test/bats/smoke/devel-test/same.bats"
  printf '%s\n' '@test "base" { true; }' > "${root}/.base/test/smoke/shared/same.bats"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":1,"files":["test/bats/smoke/devel-test/same.bats"]},{"id":"bats-base","runner":"bats","stage":"devel-test","min":1,"files":[".base/test/smoke/shared/same.bats"]}]}' > "${floor}"

  run python3 /ci/check_test_floor.py inventory --root "${root}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "basename collision"
  assert_output --partial "test/bats/smoke/devel-test/same.bats"
  assert_output --partial ".base/test/smoke/shared/same.bats"
}

@test "check_test_floor.py: 清查略過 .base/test 內的同名 Bats 檔並以狀態碼 0 結束 (#302)" {
  local root="${BATS_TEST_TMPDIR}/root"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${root}/.base/test/bats/unit" "${root}/.base/test/bats/integration" \
    "${root}/test/bats/smoke/devel-test"
  touch "${root}/.base/test/bats/unit/x_spec.bats" \
    "${root}/.base/test/bats/integration/x_spec.bats" \
    "${root}/test/bats/smoke/devel-test/a.bats"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":1,"files":["test/bats/smoke/devel-test/a.bats"]}]}' > "${floor}"

  run python3 /ci/check_test_floor.py inventory --root "${root}" --floor "${floor}"

  assert_equal "${status}" 0
  refute_output --partial ".base/test"
  refute_output --partial "basename collision"
}

@test "check_test_floor.py: 清查只回報 .base/dist/test 內未列入套件的 Bats 檔並以狀態碼 1 結束 (#302)" {
  local root="${BATS_TEST_TMPDIR}/root"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${root}/.base/test/bats/unit" "${root}/.base/test/bats/integration" \
    "${root}/test/bats/smoke/devel-test"
  touch "${root}/.base/test/bats/unit/x_spec.bats" \
    "${root}/.base/test/bats/integration/x_spec.bats" \
    "${root}/test/bats/smoke/devel-test/a.bats"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":1,"files":["test/bats/smoke/devel-test/a.bats"]}]}' > "${floor}"

  mkdir -p "${root}/.base/dist/test/bats"
  touch "${root}/.base/dist/test/bats/y_spec.bats"

  run python3 /ci/check_test_floor.py inventory --root "${root}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output "unassigned: .base/dist/test/bats/y_spec.bats"
}

@test "check_test_floor.py: 清查略過 CI 的 .worker-base 內的 Bats 檔，以狀態碼 0 結束且輸出為空 (#302)" {
  local root="${BATS_TEST_TMPDIR}/root"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${root}/test/bats/smoke/devel-test" \
    "${root}/.worker-base/dist/test/bats/smoke/shared" \
    "${root}/.worker-base/dist/test/bats/smoke/devel-test"
  touch "${root}/test/bats/smoke/devel-test/a.bats" \
    "${root}/.worker-base/dist/test/bats/smoke/shared/entrypoint.bats" \
    "${root}/.worker-base/dist/test/bats/smoke/devel-test/display_env.bats"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":1,"files":["test/bats/smoke/devel-test/a.bats"]}]}' > "${floor}"

  run python3 /ci/check_test_floor.py inventory --root "${root}" --floor "${floor}"

  assert_output ""
  assert_equal "${status}" 0
}

@test "check_test_floor.py: 清查使用實際建置上下文與下限檔時以狀態碼 0 結束 (#302)" {
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  test -d /ctx-snapshot/.base/test/bats/unit
  test -d /ctx-snapshot/.base/test/bats/integration
  cp /ctx-snapshot/test/test-floor.json "${floor}"

  run python3 /ci/check_test_floor.py inventory --root /ctx-snapshot --floor "${floor}"

  assert_output ""
  assert_equal "${status}" 0
}

@test "node_test_floor.mjs: 報告以測試檔路徑為鍵並記錄該檔案通過的兩個測試 (#302)" {
  local fixture="${BATS_TEST_TMPDIR}/pair.test.mjs"
  local report="${BATS_TEST_TMPDIR}/node.json"

  printf '%s\n' \
    "import test from 'node:test';" \
    "test('one', () => {});" \
    "test('two', () => {});" > "${fixture}"

  run env NODE_TEST_FLOOR_REPORT="${report}" node --test --test-reporter=/ci/node_test_floor.mjs "${fixture}"

  assert_success
  run python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["files"][sys.argv[2]])' "${report}" "${fixture}"
  assert_success
  assert_output "2"
}

@test "check_test_floor.py: devel-test 階段缺少 Node 報告時以狀態碼 1 結束並回報套件 ID 與 node.json (#302)" {
  local reports="${BATS_TEST_TMPDIR}/reports"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${reports}"
  printf '%s\n' '{"suites":[{"id":"node-example","runner":"node","stage":"devel-test","min":1,"files":["packages/x/test/a.test.js"]}]}' > "${floor}"

  run python3 /ci/check_test_floor.py check --stage devel-test --reports "${reports}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "missing report: node.json"
  assert_output --partial "node-example"
}

@test "check_test_floor.py: Node 套件的總數已達下限但報告中某個檔案通過數為 0 時以狀態碼 1 結束並回報該檔案 (#302)" {
  local reports="${BATS_TEST_TMPDIR}/reports"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${reports}"
  printf '%s\n' '{"suites":[{"id":"node-core","runner":"node","stage":"stream-only-build","min":3,"files":["packages/x/test/a.test.js","packages/x/test/b.test.js"]}]}' > "${floor}"
  printf '%s\n' '{"files":{"packages/x/test/a.test.js":5,"packages/x/test/b.test.js":0}}' > "${reports}/node.json"

  run python3 /ci/check_test_floor.py check --stage stream-only-build --reports "${reports}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "node-core"
  assert_output --partial "packages/x/test/b.test.js"
}

@test "check_test_floor.py: Playwright 套件的案例數已達下限但報告缺少一個宣告的檔案時以狀態碼 1 結束並回報該檔案 (#302)" {
  local reports="${BATS_TEST_TMPDIR}/reports"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${reports}"
  printf '%s\n' '{"suites":[{"id":"chromium-loopback","runner":"playwright","stage":"e2e-test","min":1,"files":["test/e2e/status-loopback.spec.ts","test/e2e/extra-loopback.spec.ts"]}]}' > "${floor}"
  printf '%s\n' '{"config":{"projects":[{"name":"chromium-loopback"}]},"suites":[{"title":"status-loopback.spec.ts","file":"status-loopback.spec.ts","specs":[{"title":"loopback","file":"status-loopback.spec.ts","tests":[{"projectName":"chromium-loopback","status":"expected","results":[{"status":"passed"}]}]}]}]}' > "${reports}/playwright-chromium-loopback.json"

  run python3 /ci/check_test_floor.py check --stage e2e-test --reports "${reports}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "chromium-loopback"
  assert_output --partial "extra-loopback.spec.ts"
}

@test "check_test_floor.py: 階段名稱在下限檔中沒有任何套件時以狀態碼 1 結束並回報該階段名稱 (#302)" {
  local reports="${BATS_TEST_TMPDIR}/reports"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${reports}"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":1,"files":["test/bats/smoke/devel-test/a.bats"]}]}' > "${floor}"
  printf '%s\n' '{"files":{"test/bats/smoke/devel-test/a.bats":1}}' > "${reports}/bats.json"

  run python3 /ci/check_test_floor.py check --stage devel-tset --reports "${reports}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "devel-tset"
}

@test "check_test_floor.py: Bats 套件總數已達下限但報告缺少一個宣告的檔案時以狀態碼 1 結束並回報該檔案 (#302)" {
  local reports="${BATS_TEST_TMPDIR}/reports"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${reports}"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":3,"files":["test/bats/smoke/devel-test/a.bats","test/bats/smoke/devel-test/b.bats"]}]}' > "${floor}"
  printf '%s\n' '{"files":{"test/bats/smoke/devel-test/a.bats":3}}' > "${reports}/bats.json"

  run python3 /ci/check_test_floor.py check --stage devel-test --reports "${reports}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "bats-repo"
  assert_output --partial "missing: test/bats/smoke/devel-test/b.bats"
}

@test "check_test_floor.py: 套件的下限 min 不是正整數（0）時以狀態碼 1 結束並回報該套件 ID 與 min (#302)" {
  local reports="${BATS_TEST_TMPDIR}/reports"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${reports}"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":0,"files":["test/bats/smoke/devel-test/a.bats"]}]}' > "${floor}"
  printf '%s\n' '{"files":{"test/bats/smoke/devel-test/a.bats":0}}' > "${reports}/bats.json"

  run python3 /ci/check_test_floor.py check --stage devel-test --reports "${reports}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "bats-repo"
  assert_output --partial "min"
}

@test "check_test_floor.py: 清查略過 node_modules 與 .git 目錄內的測試檔，只有目錄外已列入的檔案時以狀態碼 0 結束 (#302)" {
  local root="${BATS_TEST_TMPDIR}/root"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${root}/test/bats/smoke/devel-test" "${root}/packages/x/node_modules/dep/test" "${root}/.git/hooks"
  printf '%s\n' '@test "a" { true; }' > "${root}/test/bats/smoke/devel-test/a.bats"
  printf '%s\n' 'void 0;' > "${root}/packages/x/node_modules/dep/test/vendored.test.js"
  printf '%s\n' 'void 0;' > "${root}/packages/x/node_modules/dep/test/vendored.spec.ts"
  printf '%s\n' '@test "g" { true; }' > "${root}/.git/hooks/g.bats"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":1,"files":["test/bats/smoke/devel-test/a.bats"]}]}' > "${floor}"

  run python3 /ci/check_test_floor.py inventory --root "${root}" --floor "${floor}"

  assert_equal "${status}" 0
  refute_output --partial "node_modules"
  refute_output --partial ".git/"
}

@test "check_test_floor.py: Bats 套件總數已達下限但報告中某個檔案收集數為 0時以狀態碼 1 結束並回報該檔案 (#302)" {
  local reports="${BATS_TEST_TMPDIR}/reports"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${reports}"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":3,"files":["test/bats/smoke/devel-test/a.bats","test/bats/smoke/devel-test/b.bats"]}]}' > "${floor}"
  printf '%s\n' '{"files":{"test/bats/smoke/devel-test/a.bats":3,"test/bats/smoke/devel-test/b.bats":0}}' > "${reports}/bats.json"

  run python3 /ci/check_test_floor.py check --stage devel-test --reports "${reports}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "bats-repo"
  assert_output --partial "no collected tests: test/bats/smoke/devel-test/b.bats"
}

@test "check_test_floor.py: Playwright 報告的測試全屬其他專案時不計入該套件，以狀態碼 1 結束並回報 chromium 的 0 < 1 (#302)" {
  local reports="${BATS_TEST_TMPDIR}/reports"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${reports}"
  printf '%s\n' '{"suites":[{"id":"chromium","runner":"playwright","stage":"e2e-test","min":1,"files":["test/e2e/config-dial.spec.ts"]}]}' > "${floor}"
  printf '%s\n' '{"config":{"projects":[{"name":"chromium-loopback"}]},"suites":[{"title":"config-dial.spec.ts","file":"config-dial.spec.ts","specs":[{"title":"dial","file":"config-dial.spec.ts","tests":[{"projectName":"chromium-loopback","status":"expected","results":[{"status":"passed"}]}]}]}]}' > "${reports}/playwright-chromium.json"

  run python3 /ci/check_test_floor.py check --stage e2e-test --reports "${reports}" --floor "${floor}"

  assert_equal "${status}" 1
  assert_output --partial "chromium: 0 < 1"
}

@test "check_test_floor.py: count 為 collected 的 Playwright 套件以 --list 報告的收集案例數計算，results 為空仍以狀態碼 0 結束 (#302)" {
  local reports="${BATS_TEST_TMPDIR}/reports"
  local floor="${BATS_TEST_TMPDIR}/floor.json"

  mkdir -p "${reports}"
  printf '%s\n' '{"suites":[{"id":"chromium-tier-b","runner":"playwright","stage":"e2e-test","count":"collected","min":1,"files":["test/e2e/tier-b-visual.spec.ts"]}]}' > "${floor}"
  printf '%s\n' '{"config":{"projects":[{"name":"chromium-tier-b"}]},"suites":[{"title":"tier-b-visual.spec.ts","file":"tier-b-visual.spec.ts","specs":[{"title":"visual","file":"tier-b-visual.spec.ts","tests":[{"projectName":"chromium-tier-b","status":"skipped","results":[]}]}]}]}' > "${reports}/playwright-chromium-tier-b.json"

  run python3 /ci/check_test_floor.py check --stage e2e-test --reports "${reports}" --floor "${floor}"

  assert_equal "${status}" 0
}

@test "test-floor.json: 隨映像放入的下限檔涵蓋 bats、node、playwright 三種執行器，套件 ID 不重複且 min 皆為正整數 (#302)" {
  run python3 -c '
import json
floor = json.load(open("/floor/test-floor.json", encoding="utf-8"))
suites = floor["suites"]
ids = [s["id"] for s in suites]
assert len(ids) == len(set(ids)), "duplicate id"
assert {s["runner"] for s in suites} == {"bats", "node", "playwright"}, "runners"
for s in suites:
    assert type(s["min"]) is int and s["min"] >= 1, s["id"]
    assert s["files"], s["id"]
'

  assert_equal "${status}" 0
}

@test "check_test_floor.py: collect-bats 將攤平的 /smoke_test 檔案依檔名對回下限檔宣告的路徑，並以 bats --count 記錄各檔收集數 (#302)" {
  local smoke="${BATS_TEST_TMPDIR}/smoke"
  local floor="${BATS_TEST_TMPDIR}/floor.json"
  local report="${BATS_TEST_TMPDIR}/bats.json"

  mkdir -p "${smoke}"
  printf '%s\n' '#!/usr/bin/env bats' '@test "one" { true; }' '@test "two" { true; }' > "${smoke}/a.bats"
  printf '%s\n' '#!/usr/bin/env bats' '@test "one" { true; }' > "${smoke}/b.bats"
  printf '%s\n' '{"suites":[{"id":"bats-repo","runner":"bats","stage":"devel-test","min":3,"files":["test/bats/smoke/devel-test/a.bats","test/bats/smoke/devel-test/b.bats"]}]}' > "${floor}"

  run python3 /ci/check_test_floor.py collect-bats --smoke-dir "${smoke}" --floor "${floor}" --out "${report}"
  assert_success

  run python3 -c '
import json
import sys

files = json.load(open(sys.argv[1], encoding="utf-8"))["files"]
print(files["test/bats/smoke/devel-test/a.bats"], files["test/bats/smoke/devel-test/b.bats"])
' "${report}"
  assert_success
  assert_output "2 1"
}

@test "Dockerfile: devel-test 在 bats /smoke_test/ 之後依序以 collect-bats 記錄收集數並以 check --stage devel-test 驗證下限 (#302)" {
  local dockerfile="/lint/Dockerfile"
  local run_line collect_line check_line

  run_line="$(grep -n -m1 'bats /smoke_test/' "${dockerfile}" | cut -d: -f1)"
  collect_line="$(grep -n -m1 'check_test_floor.py collect-bats --smoke-dir /smoke_test' "${dockerfile}" | cut -d: -f1)"
  check_line="$(grep -n -m1 'check_test_floor.py check --stage devel-test' "${dockerfile}" | cut -d: -f1)"

  [ -n "${run_line}" ]
  [ -n "${collect_line}" ]
  [ -n "${check_line}" ]
  [ "${run_line}" -lt "${collect_line}" ]
  [ "${collect_line}" -lt "${check_line}" ]
}

@test "main.yaml: changes job 以無條件 step 執行 check_test_floor.py inventory 且在 gate.needs (#302)" {
  run python3 - <<'PY'
import sys
import yaml

with open("/workflows/main.yaml", encoding="utf-8") as f:
    wf = yaml.safe_load(f)

want = "python3 script/ci/check_test_floor.py inventory --root . --floor test/test-floor.json"
jobs = wf["jobs"]
hits = [
    (name, step)
    for name, job in jobs.items()
    for step in job.get("steps", [])
    if isinstance(step.get("run"), str) and step["run"].strip() == want
]
if len(hits) != 1:
    sys.exit("expected exactly one step running %r, found %d" % (want, len(hits)))
name, step = hits[0]
job = jobs[name]
assert name == "changes", "step must live in the changes job, got %s" % name
assert "if" not in step, "step must be unconditional"
assert not step.get("continue-on-error"), "step must not continue-on-error"
assert "if" not in job, "job must be unconditional"
needs = jobs["gate"]["needs"]
needs = [needs] if isinstance(needs, str) else needs
assert name in needs, "job %s is not in gate.needs %s" % (name, needs)
print("OK job=%s" % name)
PY
  assert_success
  assert_output --partial "OK job=changes"
}

@test "Dockerfile: stream-only-build 以 NODE_TEST_FLOOR_REPORT 記錄 stream-core 與 stream-only 的 Node 測試，並在搬出 dist 前以 check --stage stream-only-build 驗證下限 (#302)" {
  local dockerfile="/lint/Dockerfile"
  local build_stage runtime_stage run_line check_line move_line

  build_stage="$(awk '/^FROM devel-base AS stream-only-build$/ { found = 1; next } found && /^FROM / { exit } found' "${dockerfile}")"
  runtime_stage="$(awk '/^FROM devel-base AS runtime$/ { found = 1; next } found && /^FROM / { exit } found' "${dockerfile}")"

  grep -Eq '^COPY[[:space:]]+([^[:space:]]+[[:space:]]+)*script/ci/check_test_floor\.py[[:space:]]' <<< "${build_stage}"
  grep -Eq '^COPY[[:space:]]+([^[:space:]]+[[:space:]]+)*script/ci/node_test_floor\.mjs[[:space:]]' <<< "${build_stage}"
  grep -Eq '^COPY[[:space:]]+([^[:space:]]+[[:space:]]+)*test/test-floor\.json[[:space:]]' <<< "${build_stage}"
  grep -Fq 'NODE_TEST_FLOOR_REPORT' <<< "${build_stage}"

  run_line="$(grep -Fn -m1 'npm -w stream-only test' <<< "${build_stage}" | cut -d: -f1)"
  check_line="$(grep -Fn -m1 'check_test_floor.py check --stage stream-only-build' <<< "${build_stage}" | cut -d: -f1)"
  move_line="$(grep -Fn -m1 'sudo mv /build/apps/stream-only/dist' <<< "${build_stage}" | cut -d: -f1)"

  [ -n "${run_line}" ]
  [ -n "${check_line}" ]
  [ -n "${move_line}" ]
  [ "${run_line}" -lt "${check_line}" ]
  [ "${check_line}" -lt "${move_line}" ]

  [ -n "${runtime_stage}" ]
  run grep -E 'check_test_floor|node_test_floor' <<< "${runtime_stage}"
  assert_equal "${status}" 1
}

@test "Dockerfile: 下限檔宣告的每個階段皆執行對應的下限檢查，且 e2e-test 複製 Playwright 套件所需檔案 (#302)" {
  run python3 - <<'PY'
import json
import re
import shlex
import sys
from pathlib import Path, PurePosixPath

with open("/floor/test-floor.json", encoding="utf-8") as floor:
    suites = json.load(floor)["suites"]

stages = sorted({suite["stage"] for suite in suites})
blocks = {}
block = None
continued = ""
for line in Path("/lint/Dockerfile").read_text(encoding="utf-8").splitlines():
    line = line.strip()
    if not line or line.startswith("#"):
        continue
    if line.endswith("\\"):
        continued += line[:-1]
        continue
    instruction, _, arguments = (continued + line).partition(" ")
    continued = ""
    if instruction.upper() == "FROM":
        alias = re.fullmatch(r".*\s+AS\s+(\S+)", arguments, re.IGNORECASE)
        block = blocks.setdefault(alias[1], []) if alias else None
    elif block is not None:
        block.append((instruction.upper(), arguments))

def commands(arguments):
    command = []
    for token in shlex.split(arguments):
        if token == "&&":
            yield command
            command = []
        else:
            command.append(token)
    yield command

missing = False
for stage in stages:
    wired = any(
        PurePosixPath(token).name == "check_test_floor.py"
        and command[index + 1:index + 4] == ["check", "--stage", stage]
        for instruction, arguments in blocks.get(stage, [])
        if instruction == "RUN"
        for command in commands(arguments)
        for index, token in enumerate(command)
    )
    if not wired:
        print(f"{stage}: missing RUN check_test_floor.py check --stage {stage}")
        missing = True

copy_sources = {
    source
    for instruction, arguments in blocks.get("e2e-test", [])
    if instruction == "COPY"
    for source in shlex.split(arguments)[:-1]
}
required_sources = {"script/ci/check_test_floor.py", "test/test-floor.json"}
missing_sources = sorted(required_sources - copy_sources)
for suite in suites:
    if suite["runner"] == "playwright" and missing_sources:
        print(f'e2e-test: {suite["id"]} missing COPY sources: {", ".join(missing_sources)}')
        missing = True

if missing:
    sys.exit(1)
print(f'OK stages={",".join(stages)}')
PY
  assert_success
  assert_output --partial "OK stages="
  assert_output --partial "devel-test"
  assert_output --partial "stream-only-build"
  assert_output --partial "example"
  assert_output --partial "e2e-test"
}

make_record_fixture() {
  local floor="$1"
  local reports="$2"

  cp /floor/test-floor.json "${floor}"
  mkdir -p "${reports}"
  python3 - "${floor}" "${reports}" <<'PY'
import json
import sys
from pathlib import Path

floor, reports = map(Path, sys.argv[1:])
manifest = json.loads(floor.read_text())
ids = {"bats-repo", "bats-base", "node-stream-core", "node-example", "chromium"}
manifest["suites"] = [suite for suite in manifest["suites"] if suite["id"] in ids]
counts = {"bats": {}, "node": {}}
for suite in manifest["suites"]:
    path = suite["files"][0]
    suite["files"] = [path]
    suite["min"] = 1
    runner = suite["runner"]
    if runner == "playwright":
        project = suite["id"]
        filename = Path(path).name
        report = {
            "config": {"projects": [{"name": project}]},
            "suites": [{
                "title": filename,
                "file": filename,
                "specs": [{
                    "title": "dial",
                    "file": filename,
                    "tests": [{
                        "projectName": project,
                        "status": "expected",
                        "results": [{"status": "passed"}],
                    }],
                }],
            }],
        }
        (reports / f"playwright-{project}.json").write_text(json.dumps(report))
    else:
        counts[runner][path] = 2 if suite["id"] == "bats-repo" else 1

for runner, files in counts.items():
    (reports / f"{runner}.json").write_text(json.dumps({"files": files}))
floor.write_text(json.dumps(manifest))
PY
}

@test "下限檢查通過時寫入清單摘要、階段與套件計數，低於下限時以狀態碼 1 結束且不寫入記錄 (#302)" {
  local floor="${BATS_TEST_TMPDIR}/floor.json"
  local reports="${BATS_TEST_TMPDIR}/reports"
  local record="${BATS_TEST_TMPDIR}/verified/devel-test.json"
  local failed_record="${BATS_TEST_TMPDIR}/failed/devel-test.json"

  make_record_fixture "${floor}" "${reports}"
  run python3 /ci/check_test_floor.py check --stage devel-test --reports "${reports}" --floor "${floor}" --record "${record}"
  assert_success

  run python3 - "${floor}" "${record}" <<'PY'
import hashlib
import json
import sys
from pathlib import Path

floor, record = map(Path, sys.argv[1:])
data = json.loads(record.read_text())
assert data["manifest_sha256"] == hashlib.sha256(floor.read_bytes()).hexdigest(), data
assert data["stage"] == "devel-test", data
assert data["suites"] == {"bats-repo": 2, "bats-base": 1}, data
assert all(type(count) is int for count in data["suites"].values()), data
PY
  assert_success

  python3 - "${floor}" <<'PY'
import json
import sys
from pathlib import Path

floor = Path(sys.argv[1])
manifest = json.loads(floor.read_text())
for suite in manifest["suites"]:
    if suite["id"] == "bats-repo":
        suite["min"] = 3
floor.write_text(json.dumps(manifest))
PY
  run python3 /ci/check_test_floor.py check --stage devel-test --reports "${reports}" --floor "${floor}" --record "${failed_record}"
  assert_equal "${status}" 1
  assert_output --partial "bats-repo: 2 < 3"
  [ ! -e "${failed_record}" ]
}

@test "驗證記錄齊全時列出四個階段，缺少記錄或清單摘要不符時以狀態碼 1 結束並回報階段 (#302)" {
  local floor="${BATS_TEST_TMPDIR}/floor.json"
  local reports="${BATS_TEST_TMPDIR}/reports"
  local records="${BATS_TEST_TMPDIR}/verified"
  local others="${BATS_TEST_TMPDIR}/other-records"
  local stage directory

  make_record_fixture "${floor}" "${reports}"
  for stage in devel-test e2e-test example stream-only-build; do
    directory="${records}"
    if [ "${stage}" = e2e-test ]; then
      directory="${others}"
    fi
    run python3 /ci/check_test_floor.py check --stage "${stage}" --reports "${reports}" --floor "${floor}" --record "${directory}/${stage}.json"
    assert_success
  done

  run python3 /ci/check_test_floor.py verify-records --floor "${floor}" --records "${records}" --records "${others}"
  assert_success
  assert_output "OK stages=devel-test,e2e-test,example,stream-only-build"

  mv "${others}/e2e-test.json" "${BATS_TEST_TMPDIR}/e2e-test.json"
  run --separate-stderr python3 /ci/check_test_floor.py verify-records --floor "${floor}" --records "${records}" --records "${others}"
  assert_equal "${status}" 1
  [[ "${stderr}" == *"e2e-test: missing verification record"* ]]

  python3 - "${BATS_TEST_TMPDIR}/e2e-test.json" "${others}/e2e-test.json" <<'PY'
import json
import sys
from pathlib import Path

original, stale = map(Path, sys.argv[1:])
record = json.loads(original.read_text())
record["manifest_sha256"] = "0" * 64
stale.write_text(json.dumps(record))
PY
  run --separate-stderr python3 /ci/check_test_floor.py verify-records --floor "${floor}" --records "${records}" --records "${others}"
  assert_equal "${status}" 1
  [[ "${stderr}" == *"e2e-test: manifest digest mismatch"* ]]
}

analyze_floor_dockerfile() {
  python3 - "$1" <<'PY'
import json
import re
import shlex
import sys
from pathlib import Path, PurePosixPath

def instructions(dockerfile):
    continued = ""
    for line in dockerfile.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if line.endswith("\\"):
            continued += line[:-1] + " "
            continue
        yield continued + line
        continued = ""

def stage_blocks(dockerfile):
    blocks = {}
    block = None
    for index, line in enumerate(instructions(dockerfile)):
        instruction, _, arguments = line.partition(" ")
        if instruction.upper() == "FROM":
            alias = re.fullmatch(r".*\s+AS\s+(\S+)", arguments, re.IGNORECASE)
            block = blocks.setdefault(alias[1], []) if alias else None
        elif block is not None:
            block.append((index, instruction.upper(), arguments))
    return blocks

def runs(block):
    for index, instruction, arguments in block:
        if instruction != "RUN":
            continue
        tokens = shlex.split(arguments)
        mounts = []
        while tokens and tokens[0].startswith("--"):
            option = tokens.pop(0)
            if option.startswith("--mount="):
                mounts.append(dict(field.split("=", 1) for field in option[8:].split(",") if "=" in field))
        command = []
        for token in tokens:
            if token in {"&&", "||", ";", "|"}:
                yield index, mounts, command
                command = []
            else:
                command.append(token)
        yield index, mounts, command

def checker(command, subcommand):
    return (
        len(command) >= 3
        and command[0] == "python3"
        and PurePosixPath(command[1]).name == "check_test_floor.py"
        and command[2] == subcommand
    )

def option_values(command, option):
    return {value for flag, value in zip(command, command[1:]) if flag == option}

def stage_checks(block, stage):
    for index, _, command in runs(block):
        if checker(command, "check") and option_values(command, "--stage") == {stage}:
            yield index, command

def analyze(dockerfile, stages):
    blocks = stage_blocks(dockerfile)
    missing = []
    check_indices = {}
    for stage in sorted(stages):
        record = f"/tmp/owv-floor-verified/{stage}.json"
        indices = [
            index for index, command in stage_checks(blocks.get(stage, []), stage)
            if option_values(command, "--record") == {record}
        ]
        if indices:
            check_indices[stage] = min(indices)
        else:
            missing.append(f"{stage}: missing checker RUN with --record {record}")

    dependencies = stages - {"example"}
    required_dirs = {"/tmp/owv-floor-verified"} | {f"/verified/{stage}" for stage in dependencies}
    for index, mounts, command in runs(blocks.get("example", [])):
        mounted_stages = {
            mount.get("from") for mount in mounts
            if mount.get("type") == "bind"
            and mount.get("source") == "/tmp/owv-floor-verified"
            and mount.get("target") == f'/verified/{mount.get("from")}'
        }
        if (
            "example" in check_indices
            and index > check_indices["example"]
            and checker(command, "verify-records")
            and option_values(command, "--floor")
            and required_dirs <= option_values(command, "--records")
            and dependencies <= mounted_stages
        ):
            break
    else:
        missing.append("example: missing verification RUN after its check with all stage mounts and record directories")

    if missing:
        sys.exit("\n".join(missing))

def e2e_order(dockerfile):
    block = stage_blocks(dockerfile).get("e2e-test", [])
    runners = [
        index for index, _, command in runs(block)
        if command == ["bash", "/e2e/run-in-image.sh"]
    ]
    checks = [index for index, _ in stage_checks(block, "e2e-test")]
    if len(runners) != 1 or len(checks) != 1 or runners[0] >= checks[0]:
        sys.exit("e2e-test: checker RUN must follow RUN bash /e2e/run-in-image.sh")
    return runners[0], checks[0]

dockerfile = Path("/lint/Dockerfile").read_text()
suites = json.loads(Path("/floor/test-floor.json").read_text())["suites"]
stages = {suite["stage"] for suite in suites}
mode = sys.argv[1]
if mode == "structure":
    analyze(dockerfile, stages)
elif mode == "order":
    e2e_order(dockerfile)
else:
    lines = list(instructions(dockerfile))
    block = stage_blocks(dockerfile).get("e2e-test", [])
    checks = [index for index, _ in stage_checks(block, "e2e-test")]
    if len(checks) != 1:
        sys.exit("expected one e2e-test checker RUN before mutation")
    check = checks[0]
    if mode == "echo":
        lines[check] = (
            "RUN echo /e2e-floor/check_test_floor.py check --stage e2e-test "
            "--reports /tmp/owv-floor-reports --floor /e2e-floor/test-floor.json"
        )
    elif mode == "delete":
        del lines[check]
    elif mode == "swap":
        runner, check = e2e_order(dockerfile)
        lines[runner], lines[check] = lines[check], lines[runner]
        e2e_order("\n".join(lines))
        sys.exit(0)
    analyze("\n".join(lines), stages)
PY
}

@test "映像建置的各階段執行下限檢查並寫入記錄，範例階段掛載其餘階段的記錄後一併驗證 (#302)" {
  run analyze_floor_dockerfile structure
  assert_success
}

@test "映像建置的端對端下限檢查改成輸出命令或刪除時，結構檢查以狀態碼 1 結束並回報該階段 (#302)" {
  run analyze_floor_dockerfile echo
  assert_equal "${status}" 1
  assert_output --partial "e2e-test: missing checker RUN"

  run analyze_floor_dockerfile delete
  assert_equal "${status}" 1
  assert_output --partial "e2e-test: missing checker RUN"
}

@test "映像建置先執行端對端測試再檢查下限，對調順序時檢查失敗，測試腳本遇錯停止並按專案輸出報告 (#302)" {
  run analyze_floor_dockerfile order
  assert_success

  run analyze_floor_dockerfile swap
  assert_equal "${status}" 1
  assert_output --partial "e2e-test: checker RUN must follow RUN bash /e2e/run-in-image.sh"

  grep -Fq 'set -euo pipefail' /e2e-scan/run-in-image.sh
  grep -Fq 'PLAYWRIGHT_JSON_OUTPUT_FILE="${FLOOR_REPORT_DIR}/playwright-${project}.json"' /e2e-scan/run-in-image.sh
}
