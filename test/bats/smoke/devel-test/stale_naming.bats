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
