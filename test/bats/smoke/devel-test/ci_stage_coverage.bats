#!/usr/bin/env bats
#
# Dockerfile 裡每一個 stage，CI 都要 build 得到（#116）。
#
# `example` 階段（examples/embedded-site-demo 的展示站）有自己的 ENTRYPOINT
# 與 CMD，RUN 裡跑 eslint、單元測試、vite build 與 sentinel 檢查，但 CI 從來
# 沒有 build 過它：build-worker 只 build 標準流程的 stage 和 `extra_stages`
# 列出來的 stage，而 `extra_stages` 只有 `e2e-test`。展示站壞掉的變更因此可以
# 全綠合併。
#
# 這裡不寫死「extra_stages 要有 example」。CI 會 build 哪些 stage 是從兩個真
# 的檔案推導出來的：
#   - workflow：每一個呼叫 base build-worker.yaml 的 job，標準流程固定 build
#     `devel` / `devel-test`，`build_runtime` 不是 false 時再加 `runtime` /
#     `runtime-test`；`extra_stages` 逗號分隔、去空白（與 build-worker 的
#     `tr -d '[:space:]'` 相同），每個 stage 若有 `<stage>-test` 也一起 build。
#   - Dockerfile：從這些 stage 沿著 `FROM <stage>` 與 `--from=<stage>` 往上
#     走，走得到的 stage 都會被 build。
# 走不到的 stage 就是 CI 永遠不會 build 的 stage。下一個新增的可部署 stage
# 沒有加進 `extra_stages`，同一個測試就會紅，不用再補一條規則。
#
# Dockerfile 與 workflow 由 devel-test stage 複製到 /lint/Dockerfile 與
# /workflows/。變形案例都改寫這兩個真的檔案的複本，不手寫 fixture。

DOCKERFILE_SRC="/lint/Dockerfile"
WORKFLOW_SRC="/workflows/main.yaml"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
  WORK="$(mktemp -d)"
  DOCKERFILE="${WORK}/Dockerfile"
  WORKFLOW="${WORK}/main.yaml"
  cp "${DOCKERFILE_SRC}" "${DOCKERFILE}"
  cp "${WORKFLOW_SRC}" "${WORKFLOW}"
}

teardown() {
  rm -rf "${WORK}"
}

# _unbuilt_stages DOCKERFILE WORKFLOW -- print, one per line and sorted, every
# Dockerfile stage that no build-worker call in WORKFLOW builds, directly or as
# a dependency. Prints nothing when every stage is built.
_unbuilt_stages() {
  python3 - "$1" "$2" <<'PY'
import re
import sys

import yaml

dockerfile_path, workflow_path = sys.argv[1], sys.argv[2]

FROM_RE = re.compile(
    r"^\s*FROM\s+(?:--\S+\s+)*(\S+)\s+AS\s+(\S+)\s*$", re.IGNORECASE)
DEP_RE = re.compile(r"--from[= ](\S+?)(?:[,\s]|$)", re.IGNORECASE)

stages = []
deps = {}
current = None
with open(dockerfile_path, encoding="utf-8") as handle:
    for line in handle:
        if line.lstrip().startswith("#"):
            continue
        match = FROM_RE.match(line)
        if match:
            parent, current = match.group(1), match.group(2)
            stages.append(current)
            deps[current] = {parent}
            continue
        if current is not None:
            deps[current].update(DEP_RE.findall(line))

with open(workflow_path, encoding="utf-8") as handle:
    workflow = yaml.safe_load(handle)

roots = set()
for job in (workflow.get("jobs") or {}).values():
    if "/build-worker.yaml@" not in str(job.get("uses", "")):
        continue
    inputs = job.get("with") or {}
    roots.update({"devel", "devel-test"})
    if str(inputs.get("build_runtime", True)).lower() != "false":
        roots.update({"runtime", "runtime-test"})
    for stage in str(inputs.get("extra_stages", "") or "").split(","):
        stage = "".join(stage.split())
        if stage:
            roots.add(stage)
            roots.add(stage + "-test")

built = set()
pending = [stage for stage in roots if stage in deps]
while pending:
    stage = pending.pop()
    if stage in built:
        continue
    built.add(stage)
    pending.extend(dep for dep in deps[stage] if dep in deps)

for stage in sorted(set(stages) - built):
    print(stage)
PY
}

# _mutate FILE SED_EXPR -- edit FILE in place; refuse an edit that changed
# nothing, because such a case would prove nothing.
_mutate() {
  local file="$1" expr="$2"
  cp "${file}" "${file}.orig"
  sed -i -e "${expr}" "${file}"
  if cmp -s "${file}" "${file}.orig"; then
    echo "mutation matched nothing, so this case proves nothing: ${expr}" >&2
    return 1
  fi
}

# why: 出貨的 Dockerfile 與 main.yaml：每一個 stage CI 都 build 得到（#116 前
# `example` 不在 extra_stages，從來沒有在 CI build 過）
@test "stage coverage: CI builds every Dockerfile stage" {
  run _unbuilt_stages "${DOCKERFILE}" "${WORKFLOW}"
  assert_success
  assert_output ""
}

# why: 把 `example` 從 extra_stages 拿掉，測試要抓到它（#116 的回歸）
@test "stage coverage: dropping example from extra_stages is caught" {
  _mutate "${WORKFLOW}" 's/^\(      extra_stages: \)e2e-test,example$/\1e2e-test/'
  run _unbuilt_stages "${DOCKERFILE}" "${WORKFLOW}"
  assert_success
  assert_output "example"
}

# why: extra_stages 整個拿掉，`e2e-test` 與 `example` 都要被列出來
@test "stage coverage: dropping extra_stages entirely lists both extra stages" {
  _mutate "${WORKFLOW}" '/^      extra_stages: /d'
  run _unbuilt_stages "${DOCKERFILE}" "${WORKFLOW}"
  assert_success
  assert_line --index 0 "e2e-test"
  assert_line --index 1 "example"
}

# why: build-worker 會去掉空白、不管順序；有空白、換順序、加引號的寫法不能
# 被誤判成漏 build
@test "stage coverage: other spellings of the same extra_stages are accepted" {
  _mutate "${WORKFLOW}" "s/^\(      extra_stages: \)e2e-test,example\$/\1'example, e2e-test'/"
  run _unbuilt_stages "${DOCKERFILE}" "${WORKFLOW}"
  assert_success
  assert_output ""

  cp "${WORKFLOW_SRC}" "${WORKFLOW}"
  _mutate "${WORKFLOW}" 's/^\(      extra_stages: \)e2e-test,example$/\1"e2e-test , example"/'
  run _unbuilt_stages "${DOCKERFILE}" "${WORKFLOW}"
  assert_success
  assert_output ""
}

# why: 新增一個沒有任何東西 build 的 stage，同一個測試就會紅，不用另外補規則
@test "stage coverage: a new stage nothing builds is reported" {
  printf '\nFROM devel-base AS another-demo\nCMD ["true"]\n' >> "${DOCKERFILE}"
  run _unbuilt_stages "${DOCKERFILE}" "${WORKFLOW}"
  assert_success
  assert_output "another-demo"
}

# why: `COPY --from=` 是依賴：kcov-builder 只靠 devel-test 的 COPY --from 被
# build，拿掉那一行它就要被列出來
@test "stage coverage: a stage reached only through COPY --from is tracked" {
  _mutate "${DOCKERFILE}" '/^COPY --from=kcov-builder /d'
  run _unbuilt_stages "${DOCKERFILE}" "${WORKFLOW}"
  assert_success
  assert_output "kcov-builder"
}

# why: `build_runtime: false` 時 build-worker 不 build runtime-test；runtime
# 仍經由 e2e-test 的 FROM 被 build
@test "stage coverage: build_runtime false drops runtime-test only" {
  _mutate "${WORKFLOW}" 's/^\(      build_runtime: \)true$/\1false/'
  run _unbuilt_stages "${DOCKERFILE}" "${WORKFLOW}"
  assert_success
  assert_output "runtime-test"
}

# why: workflow 裡沒有任何 build-worker 呼叫時，所有 stage 都沒有人 build
@test "stage coverage: no build-worker call builds nothing" {
  _mutate "${WORKFLOW}" 's#ycpss91255-lab/base/.github/workflows/build-worker.yaml@#ycpss91255-lab/base/.github/workflows/not-the-worker.yaml@#'
  run _unbuilt_stages "${DOCKERFILE}" "${WORKFLOW}"
  assert_success
  assert_line "devel-test"
  assert_line "example"
  assert_line "runtime"
}
