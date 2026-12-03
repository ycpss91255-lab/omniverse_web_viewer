#!/usr/bin/env bats
#
# owv#221：git index 不得再追蹤 gitlink（mode 160000）、overlay/ 與 .gitmodules
# （owv#156 移除 src submodule 後的守門，Refs #191 項目 2）。
#
# 這裡直接執行 /ci/check_no_gitlink_overlay.sh，對象是真的暫存 git repo，
# 不是只檢查 yaml 有沒有那一行。腳本由 devel-test stage 的 `COPY script/ci/ /ci/`
# 帶到 /ci/。

bats_require_minimum_version 1.5.0

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"

  CHECK="/ci/check_no_gitlink_overlay.sh"

  REPO="${BATS_TEST_TMPDIR}/repo"
  git init -q -b main "${REPO}"
  git -C "${REPO}" config user.email t@example.com
  git -C "${REPO}" config user.name t
  git -C "${REPO}" commit -q --allow-empty -m "base"
}

# why: 這是 #221 要擋的核心情境：index 內有 mode 160000 的 gitlink。
# 在沒有 checkout submodule 的工作樹中，gitlink 不會留下任何目錄項，
# 既有的 ctx-listing 檢查看不到；永遠 exit 0 的 stub 或腳本不存在都會讓本案失敗。
# gitlink 的 sha 取自該 repo 真的 HEAD，不是測試手寫。
@test "check_no_gitlink_overlay.sh: index 內有 mode 160000 的 gitlink 會失敗並指名路徑 (#221)" {
  local _sha
  _sha="$(git -C "${REPO}" rev-parse HEAD)"
  git -C "${REPO}" update-index --add --cacheinfo "160000,${_sha},x"

  run "${CHECK}" "${REPO}"

  assert_equal "${status}" 1
  assert_output --partial "::error::tracked gitlink: x"
}

# why: overlay/ 在 #156 已移除，不得再被追蹤。檢查讀的是 index，所以只 `git add`
# 沒 commit 的檔案也要被抓到（只看 HEAD tree 或只看 gitlink 的實作會漏）。
# 預期的路徑 overlay/x 是測試自設的 fixture 名稱，錯誤格式取自腳本約定的 annotation。
@test "check_no_gitlink_overlay.sh: index 內追蹤 overlay/ 下的檔案（僅 staged）會失敗並指名路徑 (#221)" {
  mkdir -p "${REPO}/overlay"
  echo data > "${REPO}/overlay/x"
  git -C "${REPO}" add overlay/x

  run "${CHECK}" "${REPO}"

  assert_equal "${status}" 1
  assert_output --partial "::error::tracked overlay: overlay/x"
}

# why: .gitmodules 在 #156 已移除，任何深度的 .gitmodules 都不得再被追蹤。
# 根目錄與子目錄各自獨立斷言（先 git rm --cached 根目錄那份再測子目錄），
# 避免「只擋根目錄」或「只比對檔名開頭」的實作漏掉巢狀情況。
@test "check_no_gitlink_overlay.sh: 追蹤根目錄與子目錄的 .gitmodules 都會失敗並指名路徑 (#221)" {
  echo "[submodule \"s\"]" > "${REPO}/.gitmodules"
  git -C "${REPO}" add .gitmodules

  run "${CHECK}" "${REPO}"

  assert_equal "${status}" 1
  assert_output --partial "::error::tracked .gitmodules: .gitmodules"

  git -C "${REPO}" rm -q --cached .gitmodules
  mkdir -p "${REPO}/a"
  echo "[submodule \"s\"]" > "${REPO}/a/.gitmodules"
  git -C "${REPO}" add a/.gitmodules

  run "${CHECK}" "${REPO}"

  assert_equal "${status}" 1
  assert_output --partial "::error::tracked .gitmodules: a/.gitmodules"
}

# why: fail-closed。不在 git repo 內時 `git ls-files` 會失敗；若腳本把 git 的錯誤
# 當成「沒有輸出 = 乾淨」就會 exit 0，讓守門形同虛設。必須明確 exit 2（不是任意非 0），
# 與「有違規」的 exit 1 區分。目錄放在 BATS_TEST_TMPDIR 下且不 git init。
@test "check_no_gitlink_overlay.sh: 非 git repo 的目錄 fail-closed 以 exit 2 結束 (#221)" {
  local _plain="${BATS_TEST_TMPDIR}/plain"
  mkdir -p "${_plain}"

  run "${CHECK}" "${_plain}"

  assert_equal "${status}" 2
  refute_output --partial "OK:"
}

# why: 追蹤一般檔案的乾淨 repo 應通過檢查，避免守門腳本誤擋正常的 index 項目。
@test "check_no_gitlink_overlay.sh: 只追蹤一般檔案的乾淨 git repo 會成功 (#221)" {
  echo data > "${REPO}/README"
  git -C "${REPO}" add README
  git -C "${REPO}" commit -q -m "add README"

  run "${CHECK}" "${REPO}"

  assert_equal "${status}" 0
  assert_output --partial 'OK:'
}

# why: 腳本寫了沒接線就等於沒守門。這裡解析 main.yaml（devel-test 已裝 python3-yaml，
# release_gate_workflow.bats 同樣用 yaml 解析，不用 regex 掃文字），要求：
# 有一個 step 的 run 恰為 `bash ./script/ci/check_no_gitlink_overlay.sh`、沒有
# `|| true` / continue-on-error / if:，所在 job 跑在 ubuntu-latest（hosted、無 GPU），
# 且該 job 在 gate.needs 內（失敗才會讓 gate 變紅）。「在 gate.needs」經由 `changes` job
# 滿足：release_gate_workflow.bats 寫死整行 gate needs，不能在本 PR 動它。
@test "main.yaml: check_no_gitlink_overlay.sh 是 hosted job 內無條件的 step，且該 job 在 gate.needs (#221)" {
  run python3 - <<'PY'
import sys
import yaml

with open("/workflows/main.yaml", encoding="utf-8") as f:
    wf = yaml.safe_load(f)

want = "bash ./script/ci/check_no_gitlink_overlay.sh"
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
assert "if" not in step, "step must be unconditional"
assert not step.get("continue-on-error"), "step must not continue-on-error"
assert "|| true" not in step["run"], "step must not swallow failure"
assert "if" not in job, "job must be unconditional"
assert not job.get("continue-on-error"), "job must not continue-on-error"
assert job["runs-on"] == "ubuntu-latest", "job must be hosted"
needs = jobs["gate"]["needs"]
needs = [needs] if isinstance(needs, str) else needs
assert name in needs, "job %s is not in gate.needs %s" % (name, needs)
print("OK job=%s" % name)
PY
  assert_success
  assert_output --partial "OK job="
}

# why: ctx-listing stage 只看工作樹頂層名稱，no_upstream_submodule.bats 的註解
# 又曾宣稱 git tree 由「CI commands」檢查，但沒有任何步驟存在。這兩處註解必須
# 點名真正把守 git index 的腳本；這是註解指標，所以對檔案內容 grep 是合理的斷言對象。
# 預期值是腳本檔名本身（也是 CHECK 指向的檔案），不是由註解重算。
@test "註解指標: Dockerfile ctx-listing 與 no_upstream_submodule.bats 點名 check_no_gitlink_overlay.sh (#221)" {
  local name
  name="$(basename "${CHECK}")"
  [ -f "${CHECK}" ]
  run grep -c -F "${name}" /lint/Dockerfile
  assert_success
  run grep -c -F "${name}" "${BATS_TEST_DIRNAME}/no_upstream_submodule.bats"
  assert_success
}
