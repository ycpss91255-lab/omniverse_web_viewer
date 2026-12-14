#!/usr/bin/env bats

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

GENERATOR=/ci/commands_table.py
WORKFLOW=/workflows/main.yaml
TABLE=/doc/commands.toml
COMMANDS_DOC=/doc/COMMANDS.md
README=/doc/README.md

_write_table() {
  cat > "${BATS_TEST_TMPDIR}/commands.toml" <<TOML
[[command]]
checkout = "owv"
command = "just docker build"
kind = "recipe"
job = "call-docker-build"

[[command]]
checkout = "owv"
command = "just docker run -t runtime -d"
kind = "invocation"
reason = "${1}"
manual_step = "${2}"
TOML
}

@test "command table requires evidence" {
  _write_table "runtime-boot bypasses just until owv#306" "Run just docker run -t runtime -d on a Docker host"
  run python3 "${GENERATOR}" validate "${BATS_TEST_TMPDIR}/commands.toml" --workflow "${WORKFLOW}"
  assert_success

  _write_table "   " "Run just docker run -t runtime -d on a Docker host"
  run python3 "${GENERATOR}" validate "${BATS_TEST_TMPDIR}/commands.toml" --workflow "${WORKFLOW}"
  assert_failure 1
  assert_output --partial "just docker run -t runtime -d"
  assert_output --partial "reason"

  _write_table "runtime-boot bypasses just until owv#306" ""
  run python3 "${GENERATOR}" validate "${BATS_TEST_TMPDIR}/commands.toml" --workflow "${WORKFLOW}"
  assert_failure 1
  assert_output --partial "just docker run -t runtime -d"
  assert_output --partial "manual_step"
}

@test "command table jobs exist in the workflow" {
  local table="${BATS_TEST_TMPDIR}/commands.toml"

  _write_table "CI bypasses just" "Run the recipe"
  sed -i 's/job = "call-docker-build"/job = "nonexistent-job"/' "${table}"
  run python3 "${GENERATOR}" validate "${table}" --workflow "${WORKFLOW}"
  assert_failure 1
  assert_output "just docker build: job 'nonexistent-job' is not a workflow job"

  _write_table "CI bypasses just" "Run the recipe"
  printf '%s\n' 'interim_job = "nonexistent-job"' >> "${table}"
  run python3 "${GENERATOR}" validate "${table}" --workflow "${WORKFLOW}"
  assert_failure 1
  assert_output "just docker run -t runtime -d: interim_job 'nonexistent-job' is not a workflow job"

  _write_table "CI bypasses just" "Run the recipe"
  sed -i '/^job = /a interim_job = "call-docker-build"' "${table}"
  run python3 "${GENERATOR}" validate "${table}" --workflow "${WORKFLOW}"
  assert_failure 1
  assert_output "just docker build: interim_job cannot be used with job"

  _write_table "CI bypasses just" "Run the recipe"
  sed -i 's/job = "call-docker-build"/job = 123/' "${table}"
  printf '%s\n' 'interim_job = 456' >> "${table}"
  run python3 "${GENERATOR}" validate "${table}" --workflow "${WORKFLOW}"
  assert_failure 1
  assert_output --partial "just docker build: job 123 is not a workflow job"
  assert_output --partial "just docker run -t runtime -d: interim_job 456 is not a workflow job"
}

@test "generated command document is current" {
  local table="${BATS_TEST_TMPDIR}/commands.toml"
  local doc="${BATS_TEST_TMPDIR}/COMMANDS.md"
  local expected="${BATS_TEST_TMPDIR}/expected.md"

  cat > "${table}" <<'TOML'
[[command]]
checkout = "owv"
command = "just docker build"
kind = "recipe"
job = "call-docker-build"
TOML

  run python3 "${GENERATOR}" generate "${table}" --output "${doc}"
  assert_success

  printf '%s\n' \
    '# Command coverage' \
    '' \
    '| Checkout | Command | Kind | Evidence |' \
    '|---|---|---|---|' \
    '| owv | `just docker build` | recipe | job: `call-docker-build` |' > "${expected}"
  cmp "${expected}" "${doc}"

  run python3 "${GENERATOR}" generate "${table}" --output "${doc}" --check
  assert_success

  sed -i 's/call-docker-build/runtime-boot/' "${doc}"
  run python3 "${GENERATOR}" generate "${table}" --output "${doc}" --check
  assert_failure 1
  assert_output --partial "${doc}"
  grep -qF 'runtime-boot' "${doc}"
}

@test "public recipes match the command table" {
  local justfile_dir="${BATS_TEST_TMPDIR}"
  local table="${BATS_TEST_TMPDIR}/commands.toml"
  local module="${justfile_dir}/docker/mod.just"

  mkdir -p "${justfile_dir}/docker"
  cat > "${justfile_dir}/justfile" <<'JUST'
mod docker

default:
    @true
JUST
  cat > "${module}" <<'JUST'
build:
    @true

stop:
    @true
JUST
  cat > "${table}" <<'TOML'
[[command]]
checkout = "owv"
command = "just default"
kind = "recipe"
job = "call-docker-build"

[[command]]
checkout = "owv"
command = "just docker build"
kind = "recipe"
job = "call-docker-build"

[[command]]
checkout = "owv"
command = "just docker stop"
kind = "recipe"
job = "call-docker-build"

[[command]]
checkout = "isaac"
command = "just run stream"
kind = "invocation"
reason = "Streaming requires an Isaac checkout"
manual_step = "Run just run stream from the Isaac checkout"
TOML

  run python3 "${GENERATOR}" recipes "${table}" --justfile-dir "${justfile_dir}"
  assert_success

  printf '\ndeploy:\n    @true\n' >> "${module}"
  run python3 "${GENERATOR}" recipes "${table}" --justfile-dir "${justfile_dir}"
  assert_failure 1
  assert_output --partial "just docker deploy"

  cat > "${module}" <<'JUST'
build:
    @true
JUST
  run python3 "${GENERATOR}" recipes "${table}" --justfile-dir "${justfile_dir}"
  assert_failure 1
  assert_output --partial "just docker stop"

  rm "${justfile_dir}/justfile" "${module}"
  rmdir "${justfile_dir}/docker"
  run python3 "${GENERATOR}" recipes "${table}" --justfile-dir "${justfile_dir}"
  assert_failure
}

@test "README invocations are in the command table" {
  local table="${BATS_TEST_TMPDIR}/commands.toml"
  local readme="${BATS_TEST_TMPDIR}/README.md"
  local isaac_row="${BATS_TEST_TMPDIR}/isaac_row.toml"

  cat > "${table}" <<'TOML'
[[command]]
checkout = "owv"
command = "just docker build"
kind = "recipe"
job = "call-docker-build"

[[command]]
checkout = "owv"
command = "just docker run -t runtime -d"
kind = "invocation"
reason = "runtime-boot bypasses just"
manual_step = "Run just docker run -t runtime -d on a Docker host"

[[command]]
checkout = "owv"
command = "just docker build -t e2e-test"
kind = "invocation"
job = "call-docker-build"

TOML
  cat > "${isaac_row}" <<'TOML'

[[command]]
checkout = "isaac"
command = "OWV_IMAGE=<image> just run stream"
kind = "invocation"
reason = "Needs an isaac checkout"
manual_step = "Run it from the isaac checkout"
TOML
  cat "${isaac_row}" >> "${table}"

  cat > "${readme}" <<'MD'
Build with `just docker build` first.

```bash
just docker run -t runtime -d
just docker build \
  -t e2e-test
OWV_IMAGE=ghcr.io/example/viewer:1 just run stream
```
MD
  run python3 "${GENERATOR}" readme "${table}" --readme "${readme}"
  assert_success

  cat > "${readme}" <<'MD'
```bash
just docker run -d -t runtime
env OWV_IMAGE=ghcr.io/example/viewer:2 just run stream  # override
just docker build -t e2e-test
```
Also `just docker build`.
MD
  run python3 "${GENERATOR}" readme "${table}" --readme "${readme}"
  assert_success

  sed -i 's/-t runtime/-t stream/' "${readme}"
  run python3 "${GENERATOR}" readme "${table}" --readme "${readme}"
  assert_failure 1
  assert_output --partial "just docker run -d -t stream"
  assert_output --partial "${readme}:2"

  cat > "${readme}" <<'MD'
```bash
just docker run -t runtime -d
OWV_IMAGE=x just run stream
```
MD
  run python3 "${GENERATOR}" readme "${table}" --readme "${readme}"
  assert_success
  head -n -"$(wc -l < "${isaac_row}")" "${table}" > "${table}.new"
  mv "${table}.new" "${table}"
  run grep -c OWV_IMAGE "${table}"
  assert_output "0"
  run python3 "${GENERATOR}" readme "${table}" --readme "${readme}"
  assert_failure 1
  assert_output --partial "just run stream"

  printf '%s\n' 'No commands here.' > "${readme}"
  run python3 "${GENERATOR}" readme "${table}" --readme "${readme}"
  assert_failure
  assert_output --partial "no commands"

  local isaac_table="${BATS_TEST_TMPDIR}/isaac_commands.toml"
  cat "${isaac_row}" > "${isaac_table}"
  cat >> "${isaac_table}" <<'TOML'

[[command]]
checkout = "isaac"
command = "just run stream"
kind = "invocation"
reason = "Needs an isaac checkout"
manual_step = "Run it from the isaac checkout"
TOML

  cat > "${readme}" <<'MD'
## Use with isaac

```bash
just run stream
OWV_IMAGE=x just run stream
```

### Restart

Run `just run stream` again.
MD
  run python3 "${GENERATOR}" readme "${isaac_table}" --readme "${readme}"
  assert_success

  cat > "${readme}" <<'MD'
## Build

```bash
just run stream
```

## Use with isaac
MD
  run python3 "${GENERATOR}" readme "${isaac_table}" --readme "${readme}"
  assert_failure 1
  assert_output --partial "${readme}:4: just run stream"

  cat > "${readme}" <<'MD'
## Use with isaac

## Other

```bash
just run stream
```
MD
  run python3 "${GENERATOR}" readme "${isaac_table}" --readme "${readme}"
  assert_failure 1
  assert_output --partial "${readme}:6: just run stream"

  cat > "${readme}" <<'MD'
## Use with sibling

~~~bash
## Use with isaac
just run stream
~~~
MD
  run python3 "${GENERATOR}" readme "${isaac_table}" --readme "${readme}"
  assert_failure 2
  assert_output --partial "no isaac heading in ${readme}"
}

@test "committed command table matches the repository inputs" {
  assert [ -s "${TABLE}" ]
  assert [ -s "${COMMANDS_DOC}" ]

  run python3 "${GENERATOR}" validate "${TABLE}" --workflow "${WORKFLOW}"
  assert_success

  run python3 "${GENERATOR}" generate "${TABLE}" --output "${COMMANDS_DOC}" --check
  assert_success

  run python3 "${GENERATOR}" readme "${TABLE}" --readme "${README}"
  assert_success
}

@test "committed command table links to workflow jobs" {
  local workflow="${BATS_TEST_TMPDIR}/main.yaml"
  local job

  python3 - "${TABLE}" <<'PY'
import sys
import tomllib

with open(sys.argv[1], "rb") as table:
    rows = {row["command"]: row for row in tomllib.load(table)["command"]}
assert rows["just docker run -t runtime -d"]["interim_job"] == "runtime-boot"
assert rows["just docker build"]["interim_job"] == "call-docker-build"
PY

  for job in runtime-boot call-docker-build; do
    sed "s/^  ${job}:$/  ${job}-renamed:/" "${WORKFLOW}" > "${workflow}"
    run python3 "${GENERATOR}" validate "${TABLE}" --workflow "${workflow}"
    assert_failure 1
    assert_output --partial "interim_job '${job}' is not a workflow job"
  done
}

@test "committed command table links the runtime smoke driver to its direct job" {
  local workflow="${BATS_TEST_TMPDIR}/main.yaml"

  python3 - "${TABLE}" <<'PY'
import sys
import tomllib

with open(sys.argv[1], "rb") as table:
    rows = {row["command"]: row for row in tomllib.load(table)["command"]}
command = "bash script/ci/runtime_boot_smoke.sh"
assert command in rows
assert rows[command]["job"] == "runtime-boot"
PY

  run python3 "${GENERATOR}" validate "${TABLE}" --workflow "${WORKFLOW}"
  assert_success

  sed "s/^  runtime-boot:$/  runtime-boot-renamed:/" "${WORKFLOW}" > "${workflow}"
  run python3 "${GENERATOR}" validate "${TABLE}" --workflow "${workflow}"
  assert_failure 1
  assert_output --partial "job 'runtime-boot' is not a workflow job"
}

@test "committed command table lists the real just recipes" {
  local snapshot=/ctx-snapshot

  assert [ -f "${snapshot}/justfile" ]

  run just --justfile "${snapshot}/justfile" --working-directory "${snapshot}" --list --list-submodules
  assert_success
  assert_output --partial "docker:"
  assert_output --partial "build"

  run python3 "${GENERATOR}" recipes "${TABLE}" --justfile-dir "${snapshot}"
  assert_success
}

@test "command table catalogue counts match bats" {
  local doc=/ctx-snapshot/doc/test/TEST.md
  local mutated="${BATS_TEST_TMPDIR}/TEST.md"
  local count

  assert [ -f "${doc}" ]
  count="$(bats --count /smoke_test/commands_table.bats)"
  assert [ "${count}" -gt 0 ]

  run python3 "${GENERATOR}" catalogue "${doc}" --spec commands_table.bats --count "${count}"
  assert_success

  sed "s/^\(## test\/bats\/smoke\/devel-test\/commands_table.bats\) ([0-9]*)/\1 ($((count + 1)))/" "${doc}" > "${mutated}"
  run cmp -s "${doc}" "${mutated}"
  assert_failure
  run python3 "${GENERATOR}" catalogue "${mutated}" --spec commands_table.bats --count "${count}"
  assert_failure 1
  assert_output --partial "heading"
  assert_output --partial "commands_table.bats"

  sed "s/^\(| \`commands_table.bats\` | \)[0-9]* /\1$((count + 1)) /" "${doc}" > "${mutated}"
  run cmp -s "${doc}" "${mutated}"
  assert_failure
  run python3 "${GENERATOR}" catalogue "${mutated}" --spec commands_table.bats --count "${count}"
  assert_failure 1
  assert_output --partial "index"
  assert_output --partial "commands_table.bats"
}

@test "gate builds devel-test on pull_request and merge_group" {
  run python3 -I - "${WORKFLOW}" <<'PY'
import sys

import yaml

with open(sys.argv[1], encoding="utf-8") as workflow_file:
    workflow = yaml.safe_load(workflow_file)

gate = workflow["jobs"]["gate"]
assert gate["runs-on"] == "ubuntu-latest", gate["runs-on"]
steps = [
    step for step in gate["steps"]
    if "devel-test" in str(step.get("run", "")) + str(step.get("with", ""))
]
assert len(steps) == 1, steps
step = steps[0]
condition = str(step.get("if", ""))
assert "pull_request" in condition and "merge_group" in condition, condition
assert not step.get("continue-on-error"), step
assert "build" in str(step.get("run", "")) + str(step.get("with", "")), step
assert gate["steps"].index(step) < len(gate["steps"]) - 1
assert "gate_result.py" in gate["steps"][-1]["run"]
PY
  assert_success
}