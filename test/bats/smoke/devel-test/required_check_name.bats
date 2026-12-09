#!/usr/bin/env bats
#
# owv#244: the merge queue's required context `gate` was implicit from the
# job key. Compare the committed ruleset declaration with the real workflow
# to require an explicit name for the check.

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

@test "shipped workflow pins the required check name" {
  run python3 /ci/check_required_checks.py /ci/required_checks.json /workflows/main.yaml
  assert_success
  refute_output --partial "explicit name missing"
}

CHECKER=/ci/check_required_checks.py
DECLARATION=/ci/required_checks.json
WORKFLOW=/workflows/main.yaml

# Require every edit to change its input, including each edit in a combined
# mutation. The checker always receives a copy in the per-test directory.
_assert_changed() {
  if cmp -s "$1" "$2"; then
    echo "mutation matched nothing: ${3}" >&2
    return 1
  fi
}

_mutate_workflow() {
  local source="${BATS_TEST_TMPDIR}/main.yaml"
  local edited="${BATS_TEST_TMPDIR}/edited.yaml"
  if [[ ! -f "${source}" ]]; then
    cp "${WORKFLOW}" "${source}"
  fi
  sed "$1" "${source}" > "${edited}" || return 1
  _assert_changed "${source}" "${edited}" "$1" || return 1
  mv "${edited}" "${source}"
}

# Keep job edits inside the top-level jobs mapping.
_mutate_jobs() {
  _mutate_workflow "/^jobs:$/,/^[^ #]/{$1;}"
}

# Restrict field edits to the named job's block. The end address can match
# the next job header, so field expressions must start at job-field indent.
_edit_job_field() {
  _mutate_jobs "/^  $1:$/,/^[^ ]\\|^  [^ ]/{$2;}"
}

_append_job() {
  local source="$1"
  local edited="${BATS_TEST_TMPDIR}/appended.yaml"
  { cat "${source}"; printf '\n'; cat; } > "${edited}"
  _assert_changed "${source}" "${edited}" "append job" || return 1
  # Confirm the append lands under jobs and preserves every existing entry.
  python3 - "${source}" "${edited}" "$2" <<'PY' || return 1
import sys
from pathlib import Path

import yaml

source, edited, key = sys.argv[1:]
before = yaml.safe_load(Path(source).read_text())
after = yaml.safe_load(Path(edited).read_text())
assert key not in before["jobs"], key
del after["jobs"][key]
assert before == after, "appending a job changed existing workflow entries"
PY
  mv "${edited}" "${BATS_TEST_TMPDIR}/main.yaml"
}

_mutate_declaration() {
  local edited="${BATS_TEST_TMPDIR}/required_checks.json"
  python3 - "${DECLARATION}" "${edited}" "$1" <<'PY' || return 1
import json
import sys
from pathlib import Path

source, edited, mutation = sys.argv[1:]
text = Path(source).read_text()
declaration = json.loads(text)
checks = declaration["required_checks"]
if mutation == "not-json":
    Path(edited).write_text("!" + text)
    sys.exit(0)
if mutation == "not-object":
    declaration = checks
elif mutation == "empty-checks":
    checks.clear()
else:
    index, field, value = json.loads(mutation)
    assert checks[index][field] != value, mutation
    checks[index][field] = value
Path(edited).write_text(json.dumps(declaration))
PY
  _assert_changed "${DECLARATION}" "${edited}" "$1"
}

_assert_violation() {
  assert_failure 1 || return 1
  assert_output --partial "$1"
}

_assert_input_error() {
  assert_failure 2 || return 1
  assert_output --partial "$1" || return 1
  refute_output --partial "Traceback"
}

# why: The job key alone cannot pin the required check name.
@test "gate without an explicit name fails" {
  _edit_job_field gate '/^    name: gate$/d'
  run python3 "${CHECKER}" "${DECLARATION}" "${BATS_TEST_TMPDIR}/main.yaml"
  _assert_violation "[explicit-name-missing] job 'gate': explicit name missing for 'gate'"
}

# why: The diagnostic must identify the required name and the renamed check.
@test "gate renamed to gate2 fails" {
  _edit_job_field gate 's/^    name: gate$/    name: gate2/'
  run python3 "${CHECKER}" "${DECLARATION}" "${BATS_TEST_TMPDIR}/main.yaml"
  _assert_violation "[name-mismatch] job 'gate': expected name 'gate', observed 'gate2'"
}

# why: A quoted literal preserves the context through a job-key rename.
@test "gate key renamed to summary with quoted gate name passes" {
  _edit_job_field gate 's/^    name: gate$/    name: "gate"/'
  _mutate_jobs 's/^  gate:$/  summary:/'
  run python3 "${CHECKER}" "${DECLARATION}" "${BATS_TEST_TMPDIR}/main.yaml"
  assert_success
  assert_output --partial "required check declarations hold"
  assert_output --partial "Required context 'call-docker-build / docker-build': inner check 'docker-build' is not verifiable offline."
}

# why: Once the key changes, the implicit name no longer produces gate.
@test "gate key renamed to summary without a name fails" {
  _edit_job_field gate '/^    name: gate$/d'
  _mutate_jobs 's/^  gate:$/  summary:/'
  run python3 "${CHECKER}" "${DECLARATION}" "${BATS_TEST_TMPDIR}/main.yaml"
  _assert_violation "[missing-context] no ordinary job produces expected context 'gate'"
}

# why: Even an expression that evaluates to gate does not pin a literal name.
@test "gate with an expression name fails" {
  _edit_job_field gate "s/^    name: gate$/    name: \${{ format('gate') }}/"
  run python3 "${CHECKER}" "${DECLARATION}" "${BATS_TEST_TMPDIR}/main.yaml"
  _assert_violation "[nonliteral-name] job 'gate': expected literal name 'gate', observed \"\${{ format('gate') }}\""
}

# why: YAML can parse a job name as an integer.
@test "gate with an integer name fails" {
  _edit_job_field gate 's/^    name: gate$/    name: 5/'
  run python3 "${CHECKER}" "${DECLARATION}" "${BATS_TEST_TMPDIR}/main.yaml"
  _assert_violation "[nonliteral-name] job 'gate': expected literal name 'gate', observed 5"
}

# why: The required context must have a unique ordinary producer.
@test "second ordinary job named gate fails" {
  _append_job "${WORKFLOW}" extra-summary <<'YAML'
  extra-summary:
    name: gate
    runs-on: ubuntu-latest
    steps:
      - run: "true"
YAML
  run python3 "${CHECKER}" "${DECLARATION}" "${BATS_TEST_TMPDIR}/main.yaml"
  _assert_violation "[duplicate-context] expected one producer of 'gate', observed jobs gate, extra-summary"
}

# why: A caller's display name cannot supply an ordinary job context.
@test "reusable workflow caller named gate fails as sole producer" {
  _edit_job_field gate 's/^    name: gate$/    name: summary/'
  _mutate_jobs 's/^  gate:$/  summary:/'
  _append_job "${BATS_TEST_TMPDIR}/main.yaml" extra-caller <<'YAML'
  extra-caller:
    name: gate
    uses: ycpss91255-lab/base/.github/workflows/build-worker.yaml@v0.43.0-rc9
YAML
  run python3 "${CHECKER}" "${DECLARATION}" "${BATS_TEST_TMPDIR}/main.yaml"
  _assert_violation "[missing-context] no ordinary job produces expected context 'gate'"
}

# why: The ordinary context comes from the declaration.
@test "declaration requiring no-such-check fails" {
  _mutate_declaration '[0, "context", "no-such-check"]'
  run python3 "${CHECKER}" "${BATS_TEST_TMPDIR}/required_checks.json" "${WORKFLOW}"
  _assert_violation "[missing-context] no ordinary job produces expected context 'no-such-check'"
}

# why: The tag context includes the caller's job key.
@test "renamed call-docker-build key fails" {
  _mutate_jobs 's/^  call-docker-build:$/  renamed-docker-build:/'
  run python3 "${CHECKER}" "${DECLARATION}" "${BATS_TEST_TMPDIR}/main.yaml"
  _assert_violation "[missing-workflow-call] expected job 'call-docker-build' with uses for 'call-docker-build / docker-build'"
}

# why: The tag context requires a reusable workflow invocation at that key.
@test "call-docker-build without uses fails" {
  _edit_job_field call-docker-build '/^    uses: /d'
  run python3 "${CHECKER}" "${DECLARATION}" "${BATS_TEST_TMPDIR}/main.yaml"
  _assert_violation "[missing-workflow-call] expected job 'call-docker-build' with uses for 'call-docker-build / docker-build'"
}

# why: The checker needs the declaration to establish the required contexts.
@test "missing declaration file is an input error" {
  local missing="${BATS_TEST_TMPDIR}/missing.json"
  run python3 "${CHECKER}" "${missing}" "${WORKFLOW}"
  _assert_input_error "error: [Errno 2] No such file or directory: '${missing}'"
}

# why: A JSON syntax error must produce a parser diagnostic.
@test "declaration containing invalid JSON is an input error" {
  _mutate_declaration not-json
  run python3 "${CHECKER}" "${BATS_TEST_TMPDIR}/required_checks.json" "${WORKFLOW}"
  _assert_input_error "error: Expecting value: line 1 column 1"
}

# why: The checker requires an object containing the checks list.
@test "declaration with a non-object root is an input error" {
  _mutate_declaration not-object
  run python3 "${CHECKER}" "${BATS_TEST_TMPDIR}/required_checks.json" "${WORKFLOW}"
  _assert_input_error "error: ${BATS_TEST_TMPDIR}/required_checks.json must contain a nonempty required_checks list"
}

# why: An empty list would let the checker succeed without checking a context.
@test "declaration with an empty required_checks list is an input error" {
  _mutate_declaration empty-checks
  run python3 "${CHECKER}" "${BATS_TEST_TMPDIR}/required_checks.json" "${WORKFLOW}"
  _assert_input_error "error: ${BATS_TEST_TMPDIR}/required_checks.json must contain a nonempty required_checks list"
}

# why: Integration IDs must be JSON integers.
@test "declaration with a string integration_id is an input error" {
  _mutate_declaration '[0, "integration_id", "15368"]'
  run python3 "${CHECKER}" "${BATS_TEST_TMPDIR}/required_checks.json" "${WORKFLOW}"
  _assert_input_error "error: ${BATS_TEST_TMPDIR}/required_checks.json has an invalid required_checks[0] record"
}

# why: The declaration must select an implemented kind of check.
@test "declaration with an unknown kind is an input error" {
  _mutate_declaration '[0, "kind", "unknown-kind"]'
  run python3 "${CHECKER}" "${BATS_TEST_TMPDIR}/required_checks.json" "${WORKFLOW}"
  _assert_input_error "error: unknown required check kind 'unknown-kind'"
}

# why: The reusable context must identify both the caller and the inner check.
@test "declaration with no reusable context separator is an input error" {
  _mutate_declaration '[1, "context", "call-docker-build"]'
  run python3 "${CHECKER}" "${BATS_TEST_TMPDIR}/required_checks.json" "${WORKFLOW}"
  _assert_input_error "error: invalid reusable workflow context 'call-docker-build'"
}

# why: A separator with a blank inner check is also malformed.
@test "declaration with a blank reusable inner check is an input error" {
  _mutate_declaration '[1, "context", "call-docker-build / "]'
  run python3 "${CHECKER}" "${BATS_TEST_TMPDIR}/required_checks.json" "${WORKFLOW}"
  _assert_input_error "error: invalid reusable workflow context 'call-docker-build / '"
}

# why: A workflow without a jobs mapping cannot produce the declared checks.
@test "workflow without a jobs mapping is an input error" {
  _mutate_workflow 's/^jobs:$/renamed-jobs:/'
  run python3 "${CHECKER}" "${DECLARATION}" "${BATS_TEST_TMPDIR}/main.yaml"
  _assert_input_error "error: ${BATS_TEST_TMPDIR}/main.yaml must contain a jobs mapping"
}

# why: Job entries must be mappings before their fields can be checked.
@test "workflow with a scalar gate job is an input error" {
  _mutate_jobs '/^  gate:$/,/^[^ ]\|^  [^ ]/{ /^  gate:$/s/$/ 5/; /^    /d; }'
  run python3 "${CHECKER}" "${DECLARATION}" "${BATS_TEST_TMPDIR}/main.yaml"
  _assert_input_error "error: ${BATS_TEST_TMPDIR}/main.yaml has an invalid job entry for 'gate'"
}

# why: An unreadable workflow should identify the input that could not be read.
@test "missing workflow file is an input error" {
  local missing="${BATS_TEST_TMPDIR}/missing.yaml"
  run python3 "${CHECKER}" "${DECLARATION}" "${missing}"
  _assert_input_error "check_release_gates: cannot read workflow ${missing} (No such file or directory)"
}

# why: Importing the checker must leave CLI argument parsing to the entry point.
@test "importing the checker does not run the CLI" {
  run env PYTHONPATH="${CHECKER%/*}" python3 -c 'import check_required_checks'
  assert_success
  assert_output ""
}
