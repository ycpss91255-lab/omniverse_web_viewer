#!/usr/bin/env bats
#
# owv#298: the user-facing commands (just recipes and README invocations)
# are inventoried in doc/test/commands.toml. Each row must be backed by a
# real CI job or by a stated reason plus a manual step.

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

GENERATOR=/ci/commands_table.py
WORKFLOW=/workflows/main.yaml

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

# why: A row without a job must carry a nonblank reason and manual step.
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
