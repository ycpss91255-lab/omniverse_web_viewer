#!/usr/bin/env bats
#
# script/ci/*.py 的 Python line coverage 關卡（#85）。
#
# 關卡本身是 devel-test stage 最後那個 RUN：在 COVERAGE_PROCESS_START 底下跑
# 一次 bats，再 `coverage report`，低於 rcfile 的 fail_under 就讓 build 失敗。
# 這裡測的是那個 RUN 看不到的兩件事：
#   - 接線：specs 是用子行程跑 CI 腳本（`python3 /ci/x.py`，也有
#     `python3 -I -B`），量不到子行程的話，數字只會是「剛好被量到的那幾支」
#   - 關卡：rcfile 真的會在低於門檻時讓 report 失敗，而且分母是 /ci 底下
#     每一支 .py，沒跑到的檔案以 0% 算進去，不會因為沒人測就消失
#
# build 有沒有真的用到它們（RUN 的寫法、COPY 的位置）由
# coverage_gate_wiring.bats 讀 Dockerfile 鎖住。
#
# 每個 case 用自己的 COVERAGE_FILE，不寫進外層關卡的資料目錄。rcfile 與
# .pth 都是 devel-test 實際安裝的那一份，測試不自己寫設定。

RC="/coverage/python.coveragerc"
GATE_PY="/ci/gate_result.py"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
  TMP="$(mktemp -d)"
  export COVERAGE_FILE="${TMP}/.coverage"
}

teardown() {
  rm -rf "${TMP}"
}

# _measured CMD... -- run CMD with the gate's startup hook armed.
_measured() {
  COVERAGE_PROCESS_START="${RC}" "$@"
}

# _report [ARGS...] -- combine this case's data and print the report.
_report() {
  env -u COVERAGE_PROCESS_START python3 -m coverage combine -q --rcfile="${RC}" >/dev/null
  env -u COVERAGE_PROCESS_START python3 -m coverage report --rcfile="${RC}" "$@"
}

# why: 子行程有被量到 -- 兩種實際出現在 specs 裡的叫法（一般、`-I -B`）都要
@test "pycov: a plain and an isolated python3 subprocess are both measured" {
  _measured env NEEDS_JSON='{"changes":{"result":"success"}}' \
    python3 "${GATE_PY}" >/dev/null
  _measured env NEEDS_JSON='not json' python3 -I -B "${GATE_PY}" 2>/dev/null || true
  # One data file per process, before combine.
  [ "$(find "${TMP}" -name '.coverage.*' | wc -l)" -eq 2 ]
  run _report --include="${GATE_PY}" --fail-under=0
  assert_success
  assert_output --regexp "${GATE_PY} +[0-9]+ +[0-9]+ +[1-9][0-9.]*%"
}

# why: 沒有 COVERAGE_PROCESS_START 時 hook 什麼都不做，不載入 coverage
@test "pycov: the startup hook is inert without COVERAGE_PROCESS_START" {
  run env -u COVERAGE_PROCESS_START \
    python3 -c 'import sys; print("coverage" in sys.modules)'
  assert_success
  assert_output "False"
  run env -u COVERAGE_PROCESS_START \
    python3 -I -c 'import sys; print("coverage" in sys.modules)'
  assert_success
  assert_output "False"
}

# why: 門檻是真的 -- 只跑一支腳本的資料必須讓 report 失敗，並報出門檻值
@test "pycov: the report fails below the threshold" {
  _measured env NEEDS_JSON='{"changes":{"result":"success"}}' \
    python3 "${GATE_PY}" >/dev/null
  run _report
  # coverage exits 2 for "total below fail_under".
  assert_failure 2
  assert_output --partial "fail-under=90"
}

# why: 分母是 /ci 底下每一支 .py -- 沒跑到的檔案也列出來，不會靜靜消失
@test "pycov: every script under /ci is in the denominator, run or not" {
  _measured env NEEDS_JSON='{"changes":{"result":"success"}}' \
    python3 "${GATE_PY}" >/dev/null
  run _report --fail-under=0
  assert_success
  local f found=0
  for f in /ci/*.py; do
    assert_output --partial "${f} "
    found=$((found + 1))
  done
  # The glob must have matched something, or the loop proved nothing.
  [ "${found}" -ge 2 ]
}
