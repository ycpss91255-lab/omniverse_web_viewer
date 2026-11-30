#!/usr/bin/env bats
#
# owv#162：PR / merge queue 要跑 base subtree 的 check_commit_attribution.sh，
# 範圍內任一 commit 帶 AI 署名就讓 CI 失敗。
#
# 這裡直接執行那支腳本，對象是真的暫存 git repo 與真的 commit range，
# 不是只檢查 yaml 有沒有那一行。腳本由 devel-test stage 複製到 /base-ci/。
#
# 標記字串在執行期用片段拼接，避免本檔觸發 repo 自己的署名 hook。

bats_require_minimum_version 1.5.0

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"

  CHECK="/base-ci/check_commit_attribution.sh"

  REPO="${BATS_TEST_TMPDIR}/repo"
  git init -q -b main "${REPO}"
  git -C "${REPO}" config user.email t@example.com
  git -C "${REPO}" config user.name t
  git -C "${REPO}" commit -q --allow-empty -m "base"
  BASE="$(git -C "${REPO}" rev-parse HEAD)"
}

_cab() { printf '%s-%s-%s' "Co" "Authored" "By"; }
_model() { printf '%s%s' "Cla" "ude"; }
_addr() { printf '%s@%s.%s' "noreply" "anthropic" "com"; }

# why: 這是 #162 要擋的核心情境：PR 範圍內有帶署名 trailer 的 commit。
# 永遠 exit 0 的 stub 或腳本根本不存在都會讓這案例失敗；斷言非 0 且輸出
# 指名該 commit 的 sha（sha 取自 git，不是測試手寫）。
@test "check_commit_attribution.sh: PR 範圍內有署名 trailer 的 commit 會失敗並指名 sha (#162)" {
  git -C "${REPO}" commit -q --allow-empty \
    -m "$(printf 'feat: x\n\n%s: %s X <%s>' "$(_cab)" "$(_model)" "$(_addr)")"
  local _sha
  _sha="$(git -C "${REPO}" rev-parse HEAD)"

  cd "${REPO}"
  export EVENT_NAME=pull_request
  export BASE_SHA="${BASE}"
  export HEAD_SHA="${_sha}"
  run bash "${CHECK}"

  assert_equal "${status}" 1
  assert_output --partial "::error::commit ${_sha}"
}

# why: 確認沒有 trailer 的一般 commit 會通過，且成功摘要只計入範圍內的一筆 commit。
@test "check_commit_attribution.sh: PR 範圍內只有一筆一般 commit 時會通過 (#162)" {
  git -C "${REPO}" commit -q --allow-empty -m "feat: plain message"
  local _head
  _head="$(git -C "${REPO}" rev-parse HEAD)"

  cd "${REPO}"
  export EVENT_NAME=pull_request
  export BASE_SHA="${BASE}"
  export HEAD_SHA="${_head}"
  run bash "${CHECK}"

  assert_equal "${status}" 0
  assert_output --partial "no AI attribution in 1 commit(s)"
  refute_output --partial "::error::"
}

# why: 人工簽署 trailer 應通過，成功摘要應計入範圍內的兩筆 commit。
@test "check_commit_attribution.sh: PR 範圍內兩筆 commit 含人工簽署 trailer 時會通過 (#162)" {
  git -C "${REPO}" commit -q --allow-empty -m "feat: plain message"
  git -C "${REPO}" commit -q --allow-empty \
    -m "feat: signed off" -m "Signed-off-by: t <t@example.com>"
  local _head
  _head="$(git -C "${REPO}" rev-parse HEAD)"

  cd "${REPO}"
  export EVENT_NAME=pull_request
  export BASE_SHA="${BASE}"
  export HEAD_SHA="${_head}"
  run bash "${CHECK}"

  assert_equal "${status}" 0
  refute_output --partial "::error::"
  assert_output --partial "no AI attribution in 2 commit(s)"
}

# why: push 不執行 PR 範圍檢查，即使給定的範圍包含帶 AI 署名的 commit。
@test "check_commit_attribution.sh: push 有署名 trailer 時會通過並輸出通知 (#162)" {
  git -C "${REPO}" commit -q --allow-empty \
    -m "$(printf 'feat: x\n\n%s: %s X <%s>' "$(_cab)" "$(_model)" "$(_addr)")"
  local _head
  _head="$(git -C "${REPO}" rev-parse HEAD)"

  cd "${REPO}"
  export EVENT_NAME=push
  export BASE_SHA="${BASE}"
  export HEAD_SHA="${_head}"
  run bash "${CHECK}"

  assert_equal "${status}" 0
  assert_output --partial "::notice::"
}

# why: HEAD 沒有 AI 署名時，仍要走訪完整範圍並指名中間帶署名的 commit。
@test "check_commit_attribution.sh: PR 範圍中間的署名 trailer 會失敗並指名 sha (#162)" {
  git -C "${REPO}" commit -q --allow-empty -m "feat: before"
  git -C "${REPO}" commit -q --allow-empty \
    -m "$(printf 'feat: x\n\n%s: %s X <%s>' "$(_cab)" "$(_model)" "$(_addr)")"
  local _sha
  _sha="$(git -C "${REPO}" rev-parse HEAD)"
  git -C "${REPO}" commit -q --allow-empty -m "feat: after"
  local _head
  _head="$(git -C "${REPO}" rev-parse HEAD)"

  cd "${REPO}"
  export EVENT_NAME=pull_request
  export BASE_SHA="${BASE}"
  export HEAD_SHA="${_head}"
  run bash "${CHECK}"

  assert_equal "${status}" 1
  assert_output --partial "::error::commit ${_sha}"
}

# why: 腳本能擋不代表 CI 有接上。這案例解析 main.yaml（不是 regex 掃文字），
# 要求：有一個 job 的唯一 run 就是 base 腳本、checkout 為 fetch-depth: 0、
# env 的三個變數運算式與 `changes` job 同一 step 逐字相同（期望值取自
# `changes` 本身，不是手寫），且 `gate.needs` 含該 job。少 fetch-depth、
# run 被 `|| true` 吞掉、沒進 gate.needs 都會讓它失敗。
@test "main.yaml: commit-attribution job 接上 base 腳本並列入 gate.needs (#162)" {
  run python3 - <<'PY'
import sys, yaml

wf = yaml.safe_load(open("/workflows/main.yaml"))
jobs = wf["jobs"]
want_run = "bash ./.base/script/ci/check_commit_attribution.sh"

def env_of(job):
    for step in jobs[job]["steps"]:
        if "env" in step and "EVENT_NAME" in step["env"]:
            return step["env"]
    return None

errs = []
job = jobs.get("commit-attribution")
if job is None:
    errs.append("job commit-attribution missing")
else:
    steps = job["steps"]
    co = [s for s in steps if str(s.get("uses", "")).startswith("actions/checkout@")]
    if len(co) != 1 or str(co[0].get("with", {}).get("fetch-depth")) != "0":
        errs.append("checkout must set fetch-depth: 0")
    runs = [s["run"].strip() for s in steps if "run" in s]
    if runs != [want_run]:
        errs.append("run steps must be exactly [%r], got %r" % (want_run, runs))
    env = env_of("commit-attribution") or {}
    ref = env_of("changes")
    for k in ("EVENT_NAME", "BASE_SHA", "HEAD_SHA"):
        if env.get(k) is None or env.get(k) != ref[k]:
            errs.append("env %s differs from changes job" % k)
if "commit-attribution" not in jobs["gate"]["needs"]:
    errs.append("gate.needs lacks commit-attribution")
print("\n".join(errs))
sys.exit(1 if errs else 0)
PY
  [ "${status}" -eq 0 ] || { echo "${output}"; false; }
}
