#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

write_gh_stub() {
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'printf "%s\n" "$*" >> "${STUB_GH_LOG}"' \
    'if [[ "${1:-}" != run || "${2:-}" != list ]]; then' \
    '  printf "Unexpected gh arguments: %s\n" "$*" >&2' \
    '  exit 99' \
    'fi' \
    'if [[ ! ( " $* " == *" --event push "* &&' \
    '          " $* " == *" --workflow main.yaml "* &&' \
    '          " $* " == *" --limit 1 "* &&' \
    '          " $* " == *" --repo ycpss91255-lab/omniverse_web_viewer "* ) ]]; then' \
    '  exit 99' \
    'fi' \
    'if [[ -n "${STUB_GH_BRANCH:-}" && " $* " != *" --branch ${STUB_GH_BRANCH} "* ]]; then' \
    '  exit 99' \
    'fi' \
    'if [[ "${STUB_GH_FAIL:-0}" == 1 ]]; then' \
    '  exit 1' \
    'fi' \
    'if [[ -v STUB_GH_JSON ]]; then' \
    '  printf "%s\n" "${STUB_GH_JSON}"' \
    '  exit 0' \
    'fi' \
    'printf "[{\"headBranch\":\"v1.2.3-rc1\",\"headSha\":\"%s\",\"status\":\"completed\",\"conclusion\":\"success\"}]\n" "${STUB_RC_SHA}"' \
    > "${STUB_BIN}/gh"
  chmod +x "${STUB_BIN}/gh"
}

run_release_tree() {
  run env GITHUB_REF_NAME="${1:-v1.2.3}" GITHUB_REPOSITORY=ycpss91255-lab/omniverse_web_viewer /ci/check_release_tree.sh
}

set_stub_run() {
  printf -v STUB_GH_JSON '[{"headBranch":"%s","headSha":"%s","status":"%s","conclusion":"%s"}]' "$1" "$2" "$3" "$4"
  export STUB_GH_JSON
}

assert_run_rejected() {
  assert_equal "${status}" 1
  assert_output --partial 'Expected one completed, successful workflow run'
}

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"

  REPO="${BATS_TEST_TMPDIR}/repo"
  STUB_BIN="${BATS_TEST_TMPDIR}/bin"
  export STUB_GH_LOG="${BATS_TEST_TMPDIR}/gh.log"

  git init -q -b main "${REPO}"
  git -C "${REPO}" config --local user.email t@example.com
  git -C "${REPO}" config --local user.name t
  printf '%s' 'release-bytes' > "${REPO}/payload.txt"
  git -C "${REPO}" add payload.txt
  git -C "${REPO}" commit -q -m payload
  git -C "${REPO}" tag -a v1.2.3-rc1 -m rc
  git -C "${REPO}" commit -q --allow-empty -m release
  git -C "${REPO}" tag -a v1.2.3 -m release
  git -C "${REPO}" checkout -q v1.2.3

  mkdir -p "${STUB_BIN}"
  unset STUB_GH_BRANCH STUB_GH_FAIL STUB_GH_JSON
  write_gh_stub
  export PATH="${STUB_BIN}:${PATH}"
}

@test "release tree accepts identical content at different commits" {
  cd "${REPO}"

  local release_sha release_tree rc_tree
  STUB_RC_SHA="$(git rev-parse 'v1.2.3-rc1^{commit}')"
  export STUB_RC_SHA
  release_sha="$(git rev-parse 'v1.2.3^{commit}')"
  release_tree="$(git rev-parse 'v1.2.3^{tree}')"
  rc_tree="$(git rev-parse 'v1.2.3-rc1^{tree}')"
  [[ "${release_sha}" != "${STUB_RC_SHA}" ]]
  assert_equal "${release_tree}" "${rc_tree}"

  run env GITHUB_REF_NAME=v1.2.3 GITHUB_REPOSITORY=ycpss91255-lab/omniverse_web_viewer /ci/check_release_tree.sh
  assert_equal "${status}" 0

  run cat "${STUB_GH_LOG}"
  assert_output --partial 'run list'
  assert_output --partial '--branch v1.2.3-rc1'
  assert_output --partial '--repo ycpss91255-lab/omniverse_web_viewer'
}

@test "release tree queries only push runs of main.yaml for the rc branch" {
  cd "${REPO}"

  STUB_RC_SHA="$(git rev-parse 'v1.2.3-rc1^{commit}')"
  export STUB_RC_SHA

  run_release_tree
  assert_success
  assert_equal "$(cat "${STUB_GH_LOG}")" 'run list --repo ycpss91255-lab/omniverse_web_viewer --workflow main.yaml --event push --branch v1.2.3-rc1 --limit 1 --json headBranch,headSha,status,conclusion'
}

@test "release tree rejects a final tag whose tree differs from the checked-out tree" {
  cd "${REPO}"

  printf '%s' 'checked-out-different-bytes' > payload.txt
  git add payload.txt
  git commit -q -m 'change checked-out payload'

  local head_tree release_tree
  STUB_RC_SHA="$(git rev-parse 'v1.2.3-rc1^{commit}')"
  export STUB_RC_SHA
  head_tree="$(git rev-parse 'HEAD^{tree}')"
  release_tree="$(git rev-parse 'v1.2.3^{tree}')"
  [[ "${head_tree}" != "${release_tree}" ]]

  run env GITHUB_REF_NAME=v1.2.3 GITHUB_REPOSITORY=ycpss91255-lab/omniverse_web_viewer /ci/check_release_tree.sh
  assert_equal "${status}" 1
  assert_output --partial 'checked-out'
}

@test "release tree rejects ambiguous rc numbering" {
  cd "${REPO}"

  git tag -a v1.2.3-rc01 -m rc 'v1.2.3-rc1^{commit}'
  STUB_RC_SHA="$(git rev-parse 'v1.2.3-rc1^{commit}')"
  export STUB_RC_SHA

  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'printf "%s\n" "$*" >> "${STUB_GH_LOG}"' \
    'if [[ "${1:-}" != run || "${2:-}" != list ]]; then' \
    '  printf "Unexpected gh arguments: %s\n" "$*" >&2' \
    '  exit 99' \
    'fi' \
    'shift 2' \
    'while (( $# >= 2 )); do' \
    '  if [[ "$1" == --branch ]]; then' \
    '    printf "[{\"headBranch\":\"%s\",\"headSha\":\"%s\",\"status\":\"completed\",\"conclusion\":\"success\"}]\n" "$2" "${STUB_RC_SHA}"' \
    '    exit 0' \
    '  fi' \
    '  shift' \
    'done' \
    'exit 99' \
    > "${STUB_BIN}/gh"
  chmod +x "${STUB_BIN}/gh"

  run env GITHUB_REF_NAME=v1.2.3 GITHUB_REPOSITORY=ycpss91255-lab/omniverse_web_viewer /ci/check_release_tree.sh
  assert_equal "${status}" 1
  assert_output --partial 'rc01'
  [[ ! -s "${STUB_GH_LOG}" ]]
}

@test "release tree rejects a final tag whose tree differs from the newest rc" {
  cd "${REPO}"

  printf '%s' 'different-release-bytes' > payload.txt
  git add payload.txt
  git commit -q -m 'change release payload'
  git tag -f -a v1.2.3 -m release
  git checkout -q v1.2.3

  run_release_tree
  assert_equal "${status}" 1
  assert_output --partial 'differs from v1.2.3-rc1'
  [[ ! -s "${STUB_GH_LOG}" ]]
}

@test "release tree requires a same-version rc" {
  cd "${REPO}"

  local rc_sha
  rc_sha="$(git rev-parse 'v1.2.3-rc1^{commit}')"
  git tag -a v1.2.4-rc1 -m rc "${rc_sha}"
  git tag -d v1.2.3-rc1
  set_stub_run v1.2.4-rc1 "${rc_sha}" completed success

  run_release_tree
  assert_equal "${status}" 1
  assert_output --partial 'No local release candidate tag found for v1.2.3'
  [[ ! -s "${STUB_GH_LOG}" ]]
}

@test "release tree ignores rc tags of a longer version prefix" {
  cd "${REPO}"

  git tag -a v1.2.30-rc1 -m rc 'v1.2.3-rc1^{commit}'
  git tag -a v1.2.3-foo-rc1 -m rc 'v1.2.3-rc1^{commit}'
  git tag -d v1.2.3-rc1

  run_release_tree
  assert_equal "${status}" 1
  assert_output --partial 'No local release candidate tag found for v1.2.3'
  [[ ! -s "${STUB_GH_LOG}" ]]
}

@test "release tree prefers rc10 over rc2" {
  cd "${REPO}"

  local rc_sha
  rc_sha="$(git rev-parse 'v1.2.3-rc1^{commit}')"
  GIT_COMMITTER_DATE='2020-01-01T00:00:00Z' git tag -a v1.2.3-rc10 -m rc "${rc_sha}"

  printf '%s' 'different-rc2-bytes' > payload.txt
  git add payload.txt
  git commit -q -m 'change rc2 payload'
  GIT_COMMITTER_DATE='2020-01-02T00:00:00Z' git tag -a v1.2.3-rc2 -m rc
  git checkout -q v1.2.3

  export STUB_GH_BRANCH=v1.2.3-rc10
  set_stub_run v1.2.3-rc10 "${rc_sha}" completed success

  run_release_tree
  assert_equal "${status}" 0

  run cat "${STUB_GH_LOG}"
  assert_output --partial '--branch v1.2.3-rc10'
  [[ "${output}" != *v1.2.3-rc2* ]]
}

@test "release tree rejects a failed rc run" {
  cd "${REPO}"

  local run_sha
  run_sha="$(git rev-parse 'v1.2.3-rc1^{commit}')"
  set_stub_run v1.2.3-rc1 "${run_sha}" completed failure
  run_release_tree
  assert_run_rejected
}

@test "release tree rejects a pending rc run" {
  cd "${REPO}"

  local run_sha
  run_sha="$(git rev-parse 'v1.2.3-rc1^{commit}')"
  set_stub_run v1.2.3-rc1 "${run_sha}" in_progress ''
  run_release_tree
  assert_run_rejected
}

@test "release tree rejects an rc run at a different commit" {
  cd "${REPO}"

  local run_sha
  run_sha="$(git rev-parse 'v1.2.3^{commit}')"
  set_stub_run v1.2.3-rc1 "${run_sha}" completed success
  run_release_tree
  assert_run_rejected
}

@test "release tree rejects an rc run for a different branch" {
  cd "${REPO}"

  local run_sha
  run_sha="$(git rev-parse 'v1.2.3-rc1^{commit}')"
  set_stub_run v1.2.3-rc9 "${run_sha}" completed success
  run_release_tree
  assert_run_rejected
}

@test "release tree rejects an empty rc run list" {
  cd "${REPO}"

  export STUB_GH_JSON='[]'
  run_release_tree
  assert_run_rejected
}

@test "release tree rejects a failing run lookup" {
  cd "${REPO}"

  export STUB_GH_FAIL=1
  run_release_tree
  assert_equal "${status}" 1
  assert_output --partial 'Could not query workflow runs'
}

@test "release tree rejects malformed run json" {
  cd "${REPO}"

  export STUB_GH_JSON='not json'
  run_release_tree
  assert_run_rejected
}

@test "release tree accepts a lightweight rc tag" {
  cd "${REPO}"

  local rc_sha
  rc_sha="$(git rev-parse 'v1.2.3-rc1^{commit}')"
  git tag -d v1.2.3-rc1
  git tag v1.2.3-rc1 "${rc_sha}"
  set_stub_run v1.2.3-rc1 "${rc_sha}" completed success

  run_release_tree
  assert_equal "${status}" 0
}

@test "release tree skips an rc tag" {
  cd "${REPO}"

  run_release_tree v1.2.3-rc1
  assert_equal "${status}" 0
  [[ ! -s "${STUB_GH_LOG}" ]]
}

@test "release tree requires GITHUB_REF_NAME and GITHUB_REPOSITORY" {
  cd "${REPO}"

  run env -u GITHUB_REF_NAME GITHUB_REPOSITORY=ycpss91255-lab/omniverse_web_viewer /ci/check_release_tree.sh
  assert_equal "${status}" 1
  assert_output --partial 'must both be set'

  run env -u GITHUB_REPOSITORY GITHUB_REF_NAME=v1.2.3 /ci/check_release_tree.sh
  assert_equal "${status}" 1
  assert_output --partial 'must both be set'
}
