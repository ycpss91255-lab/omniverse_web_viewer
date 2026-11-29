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
