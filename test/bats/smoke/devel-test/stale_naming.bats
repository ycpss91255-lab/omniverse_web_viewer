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

@test "main.yaml: changes job 在 checkout 之後無條件執行 check_stale_naming.py，且 changes 在 gate.needs (#303)" {
  run python3 - <<'PY'
import sys
import yaml

with open("/workflows/main.yaml", encoding="utf-8") as f:
    wf = yaml.safe_load(f)

want = "python3 script/ci/check_stale_naming.py"
jobs = wf["jobs"]
job = jobs["changes"]
steps = job["steps"]
hits = [
    index
    for index, step in enumerate(steps)
    if isinstance(step.get("run"), str) and step["run"].strip() == want
]
if len(hits) != 1:
    sys.exit("expected exactly one step running %r in changes, found %d" % (want, len(hits)))

index = hits[0]
step = steps[index]
assert "if" not in step, "step must be unconditional"
assert "continue-on-error" not in step, "step must not set continue-on-error"
assert "if" not in job, "changes job must be unconditional"
assert "continue-on-error" not in job, "changes job must not set continue-on-error"
assert job["runs-on"] == "ubuntu-latest", "changes job must run on ubuntu-latest"
assert any(
    earlier.get("uses", "").startswith("actions/checkout")
    for earlier in steps[:index]
), "stale naming check must run after checkout"

needs = jobs["gate"]["needs"]
needs = [needs] if isinstance(needs, str) else needs
assert "changes" in needs, "changes job is not in gate.needs %s" % (needs,)
PY
  assert_success
}

@test "check_stale_naming.py: 已移除的 usd-viewer app 以連字號或底線拼寫出現在一般檔案都會 exit 1 並指名該行 (#303)" {
  local tree="${BATS_TEST_TMPDIR}/tree"
  local list="${BATS_TEST_TMPDIR}/files.lst"

  mkdir -p "${tree}"
  printf '%s\n' 'FROM scratch' 'COPY apps/usd''-viewer/dist /srv' > "${tree}/build_notes.txt"
  printf 'build_notes.txt\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 1
  assert_output --partial "build_notes.txt:2"

  rm -f "${tree}/build_notes.txt"
  printf '%s\n' 'image: ghcr.io/ycpss91255-lab/omniverse_web_viewer' 'app: Usd_Viewer' > "${tree}/deploy.yaml"
  printf 'deploy.yaml\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 1
  assert_output --partial "deploy.yaml:2"
}

@test "check_stale_naming.py: Dockerfile 與 script/entrypoint.sh 的歷史註解行放行為 exit 0，同樣的行出現在 notes.md 則 exit 1 (#303)" {
  local tree="${BATS_TEST_TMPDIR}/tree"
  local list="${BATS_TEST_TMPDIR}/files.lst"

  mkdir -p "${tree}/script"
  printf '%s\n' '# no_usd_viewer_dist.bats for leftover mode env plumbing.' > "${tree}/Dockerfile"
  printf '%s\n' \
    '# serve-layer selector, owv#153 removed usd-viewer): the entrypoint renders the' \
    '# A leftover VIEWER_UI_MODE / viewer.ui_mode is ignored, never read.' \
    > "${tree}/script/entrypoint.sh"
  printf 'Dockerfile\0script/entrypoint.sh\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 0

  cp "${tree}/script/entrypoint.sh" "${tree}/notes.md"
  printf 'notes.md\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 1
  assert_output --partial "notes.md:1"
}

@test "check_stale_naming.py: 追蹤的 symlink 只讀連結文字，不跟進樹外含舊 org 的目標檔，連結文字含舊 org 則 exit 1 (#303)" {
  local tree="${BATS_TEST_TMPDIR}/tree"
  local outside="${BATS_TEST_TMPDIR}/outside.txt"
  local list="${BATS_TEST_TMPDIR}/files.lst"

  mkdir -p "${tree}"
  printf '%s\n' 'see ycpss91255-docker for details' > "${outside}"
  ln -s "${outside}" "${tree}/link.txt"
  printf 'link.txt\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 0

  ln -s "ycpss91255-docker-target" "${tree}/named.txt"
  printf 'named.txt\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 1
  assert_output --partial "named.txt:1"
}

@test "check_stale_naming.py: test/bats/smoke/devel-test/no_usd_viewer_dist.bats 的檔名含 usd_viewer 放行為 exit 0（內容乾淨），同樣檔名換到 test/bats/smoke/devel-test/other_usd_viewer_dist.bats 則 exit 1 並指名該路徑 (#303)" {
  local tree="${BATS_TEST_TMPDIR}/tree"
  local list="${BATS_TEST_TMPDIR}/files.lst"
  local allowed="test/bats/smoke/devel-test/no_usd_viewer_dist.bats"
  local other="test/bats/smoke/devel-test/other_usd_viewer_dist.bats"

  mkdir -p "${tree}/test/bats/smoke/devel-test"
  printf '%s\n' '@test "placeholder" { true; }' > "${tree}/${allowed}"
  printf '%s\0' "${allowed}" > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 0

  mv "${tree}/${allowed}" "${tree}/${other}"
  printf '%s\0' "${other}" > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 1
  assert_output --partial "${other}"
}

@test "check_stale_naming.py: git index 內已追蹤但在工作樹被刪除的檔案會被略過，不影響其他檔案掃描：乾淨樹 exit 0，另有暫存的 stale 檔時 exit 1 並指名該檔 (#303)" {
  local repo="${BATS_TEST_TMPDIR}/repo"

  git init -q -b main "${repo}"
  git -C "${repo}" config user.email t@example.com
  git -C "${repo}" config user.name t
  git -C "${repo}" config commit.gpgsign false

  printf '%s\n' 'nothing here' > "${repo}/gone.txt"
  printf '%s\n' 'nothing here' > "${repo}/clean.txt"
  git -C "${repo}" add -- gone.txt clean.txt
  rm "${repo}/gone.txt"

  run python3 /ci/check_stale_naming.py --root "${repo}"
  assert_equal "${status}" 0

  mkdir -p "${repo}/docs"
  printf '%s\n' 'see ycpss91255-docker here' > "${repo}/docs/leak.txt"
  git -C "${repo}" add -- docs/leak.txt

  run python3 /ci/check_stale_naming.py --root "${repo}"
  assert_equal "${status}" 1
  assert_output --partial "docs/leak.txt:1"
}

@test "check_stale_naming.py: CHANGELOG、ADR、TEST.md 內的歷史紀錄含舊 org、VIEWER_UI_MODE、usd-viewer 放行為 exit 0，同樣內容出現在 notes.md 則 exit 1 (#303)" {
  local tree="${BATS_TEST_TMPDIR}/tree"
  local list="${BATS_TEST_TMPDIR}/files.lst"
  local record='- ghcr.io/ycpss91255-docker/omniverse_web_viewer 改名；VIEWER_UI_MODE=usd-viewer 移除，apps/usd_viewer 刪除'

  mkdir -p "${tree}/doc/changelog" "${tree}/doc/adr" "${tree}/doc/test"
  printf '%s\n' "${record}" > "${tree}/doc/changelog/CHANGELOG.md"
  printf '%s\n' "${record}" > "${tree}/doc/adr/0001-dockerfile-stage-topology.md"
  printf '%s\n' "${record}" > "${tree}/doc/test/TEST.md"
  printf 'doc/changelog/CHANGELOG.md\0doc/adr/0001-dockerfile-stage-topology.md\0doc/test/TEST.md\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 0

  printf '%s\n' "${record}" > "${tree}/notes.md"
  printf 'notes.md\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 1
  assert_output --partial "notes.md:1"
}

@test "check_stale_naming.py: 三份翻譯 README 的歷史 org 改名說明行放行為 exit 0，同樣的行出現在 notes.md 則 exit 1 (#303)" {
  local tree="${BATS_TEST_TMPDIR}/tree"
  local list="${BATS_TEST_TMPDIR}/files.lst"

  mkdir -p "${tree}/doc"
  printf '%s\n' '> **路徑變更（2026-11-22）：** GitHub 組織已由 `ycpss91255-docker` 改名為 `ycpss91255-lab`。映像檔新路徑為 `ghcr.io/ycpss91255-lab/omniverse_web_viewer`，舊的 `ghcr.io/ycpss91255-docker/...` 已無法拉取，請更新既有的固定引用。' > "${tree}/doc/README.zh-TW.md"
  printf '%s\n' '> **路径变更（2026-11-22）：** GitHub 组织已由 `ycpss91255-docker` 改名为 `ycpss91255-lab`。镜像新路径为 `ghcr.io/ycpss91255-lab/omniverse_web_viewer`，旧的 `ghcr.io/ycpss91255-docker/...` 已无法拉取，请更新已有的固定引用。' > "${tree}/doc/README.zh-CN.md"
  printf '%s\n' '> **パス変更（2026-11-22）：** GitHub organization が `ycpss91255-docker` から `ycpss91255-lab` に改名されました。イメージの新しいパスは `ghcr.io/ycpss91255-lab/omniverse_web_viewer` です。旧 `ghcr.io/ycpss91255-docker/...` は取得できなくなったため、固定している参照を更新してください。' > "${tree}/doc/README.ja.md"
  printf 'doc/README.zh-TW.md\0doc/README.zh-CN.md\0doc/README.ja.md\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 0

  cp "${tree}/doc/README.zh-CN.md" "${tree}/notes.md"
  printf 'notes.md\0' > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 1
  assert_output --partial "notes.md:1"
}

@test "check_stale_naming.py: example_demo、legacy_ui_mode_ignored、no_upstream_submodule、readme_operator_claims、runtime_boot_smoke、runtime_default_cmd 六份回歸 spec 含 usd-viewer 與 VIEWER_UI_MODE 放行為 exit 0，同樣內容出現在 other_spec.bats 則 exit 1 (#303)" {
  local tree="${BATS_TEST_TMPDIR}/tree"
  local list="${BATS_TEST_TMPDIR}/files.lst"
  local dir="test/bats/smoke/devel-test"
  local spec

  mkdir -p "${tree}/${dir}"
  : > "${list}"
  for spec in example_demo legacy_ui_mode_ignored no_upstream_submodule readme_operator_claims runtime_boot_smoke runtime_default_cmd; do
    printf '%s\n' 'run env -u VIEWER_UI_MODE grep -c "usd-viewer" Dockerfile' > "${tree}/${dir}/${spec}.bats"
    printf '%s\0' "${dir}/${spec}.bats" >> "${list}"
  done

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 0

  cp "${tree}/${dir}/example_demo.bats" "${tree}/${dir}/other_spec.bats"
  printf '%s\0' "${dir}/other_spec.bats" > "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 1
  assert_output --partial "other_spec.bats:1"
}

@test "check_stale_naming.py: 以映像內真實的 checker 設定、本 spec、README、CHANGELOG、workflows 依 repo 路徑組成樹掃描為 exit 0 (#303)" {
  local tree="${BATS_TEST_TMPDIR}/real"
  local list="${BATS_TEST_TMPDIR}/files.lst"
  local spec="test/bats/smoke/devel-test/stale_naming.bats"

  mkdir -p "${tree}/script/ci" "${tree}/${spec%/*}" "${tree}/doc/changelog" "${tree}/.github/workflows"
  cp -a /ci/. "${tree}/script/ci/"
  cp /smoke_test/stale_naming.bats "${tree}/${spec}"
  cp /doc/README.md "${tree}/README.md"
  cp /doc/README.zh-TW.md /doc/README.zh-CN.md /doc/README.ja.md "${tree}/doc/"
  cp /doc/CHANGELOG.md "${tree}/doc/changelog/"
  cp -a /workflows/. "${tree}/.github/workflows/"

  (cd "${tree}" && find . \( -type f -o -type l \) -printf '%P\0') > "${list}"
  grep -zFxq -- 'script/ci/stale_naming.json' "${list}"
  grep -zFxq -- 'script/ci/check_stale_naming.py' "${list}"
  grep -zFxq -- "${spec}" "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_equal "${status}" 0
  assert_output ""
}

@test "check_stale_naming.py: 測試下限檔掃描為 exit 0 且無輸出，同一行出現在 notes.md 則 exit 1 並指名 notes.md:1 (#302)" {
  local tree="${BATS_TEST_TMPDIR}/tree"
  local list="${BATS_TEST_TMPDIR}/files.lst"
  local floor="test/test-floor.json"

  mkdir -p "${tree}/test"
  cp /floor/test-floor.json "${tree}/${floor}"
  printf '%s\0' "${floor}" > "${list}"
  grep -zFxq -- "${floor}" "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_success
  assert_output ""

  grep -F -- 'no_usd_viewer_dist.bats' "${tree}/${floor}" > "${tree}/notes.md"
  printf '%s\0' notes.md >> "${list}"

  run python3 /ci/check_stale_naming.py --root "${tree}" --file-list "${list}"

  assert_failure 1
  assert_output --partial "notes.md:1"
}
