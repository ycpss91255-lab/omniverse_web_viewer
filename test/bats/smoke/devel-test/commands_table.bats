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
