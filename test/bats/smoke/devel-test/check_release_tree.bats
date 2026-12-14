#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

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
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'printf "%s\n" "$*" >> "${STUB_GH_LOG}"' \
    'if [[ "${1:-}" != run || "${2:-}" != list ]]; then' \
    '  printf "Unexpected gh arguments: %s\n" "$*" >&2' \
    '  exit 99' \
    'fi' \
    'printf "[{\"headBranch\":\"v1.2.3-rc1\",\"headSha\":\"%s\",\"status\":\"completed\",\"conclusion\":\"success\"}]\n" "${STUB_RC_SHA}"' \
    > "${STUB_BIN}/gh"
  chmod +x "${STUB_BIN}/gh"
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
