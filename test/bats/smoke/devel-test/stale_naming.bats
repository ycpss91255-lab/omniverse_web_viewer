#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

@test "check_stale_naming.py: 舊 org ycpss91255-docker 出現在一般檔案會 exit 1 並指名 notes.txt:1 (#303)" {
  local tree="${BATS_TEST_TMPDIR}/tree"
  local list="${BATS_TEST_TMPDIR}/files.lst"

  mkdir -p "${tree}"
  printf '%s\n' 'see ycpss91255-docker for details' > "${tree}/notes.txt"
  printf 'notes.txt\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 1
  assert_output --partial "notes.txt:1"
}

@test "check_stale_naming.py: 檔名含大小寫混用的舊 org 而內容乾淨也會 exit 1 並指名該路徑 (#303)" {
  local tree="${BATS_TEST_TMPDIR}/tree"
  local list="${BATS_TEST_TMPDIR}/files.lst"

  mkdir -p "${tree}/docs"
  printf '%s\n' 'nothing special here' > "${tree}/docs/YCPSS91255-Docker-notes.txt"
  printf 'docs/YCPSS91255-Docker-notes.txt\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 1
  assert_output --partial "docs/YCPSS91255-Docker-notes.txt"
}

@test "check_stale_naming.py: 一般檔案出現已移除的 VIEWER_UI_MODE 指派會 exit 1 並指名 run_viewer.sh:2 (#303)" {
  local tree="${BATS_TEST_TMPDIR}/tree"
  local list="${BATS_TEST_TMPDIR}/files.lst"

  mkdir -p "${tree}"
  printf '%s\n' '#!/bin/sh' 'export VIEWER_UI_MODE=stream-only' > "${tree}/run_viewer.sh"
  printf 'run_viewer.sh\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 1
  assert_output --partial "run_viewer.sh:2"
}

@test "check_stale_naming.py: README.md 的歷史 org 改名說明行放行為 exit 0，同一行出現在 notes.md 則 exit 1 並指名 notes.md:1 (#303)" {
  local tree="${BATS_TEST_TMPDIR}/tree"
  local list="${BATS_TEST_TMPDIR}/files.lst"

  mkdir -p "${tree}"
  printf '%s\n' '**Path change (2026-11-22):** the GitHub org was renamed from `ycpss91255-docker` to `ycpss91255-lab`. The image now lives at `ghcr.io/ycpss91255-lab/omniverse_web_viewer`; the old `ghcr.io/ycpss91255-docker/...` path is no longer pullable, so update any pinned references.' > "${tree}/README.md"
  printf 'README.md\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 0

  cp "${tree}/README.md" "${tree}/notes.md"
  printf 'notes.md\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 1
  assert_output --partial "notes.md:1"
}

@test "check_stale_naming.py: 不帶 --file-list 時走 git index，未追蹤的檔案與 .base、node_modules 底下的追蹤檔不掃，暫存的 stale 檔 exit 1 並指名路徑 (#303)" {
  local repo="${BATS_TEST_TMPDIR}/repo"

  git init -q -b main "${repo}"
  git -C "${repo}" config user.email t@example.com
  git -C "${repo}" config user.name t
  git -C "${repo}" config commit.gpgsign false

  printf '%s\n' 'see ycpss91255-docker' > "${repo}/untracked_notes.txt"
  mkdir -p "${repo}/.base" "${repo}/node_modules/pkg"
  printf '%s\n' 'see ycpss91255-docker' > "${repo}/.base/vendor.txt"
  printf '%s\n' 'see ycpss91255-docker' > "${repo}/node_modules/pkg/index.js"
  git -C "${repo}" add -f -- .base/vendor.txt node_modules/pkg/index.js

  printf '%s\n' 'nothing here' > "${repo}/clean.txt"
  git -C "${repo}" add -- clean.txt

  run python3 /ci/check_stale_naming.py --root "${repo}"
  assert_equal "${status}" 0

  run git -C "${repo}" ls-files
  assert_equal "${status}" 0
  assert_output --partial ".base/vendor.txt"
  assert_output --partial "node_modules/pkg/index.js"
  refute_output --partial "untracked_notes.txt"

  mkdir -p "${repo}/docs"
  printf '%s\n' 'see ycpss91255-docker here' > "${repo}/docs/leak.txt"
  git -C "${repo}" add -- docs/leak.txt

  run python3 /ci/check_stale_naming.py --root "${repo}"
  assert_equal "${status}" 1
  assert_output --partial "docs/leak.txt:1"
}
