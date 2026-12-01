#!/usr/bin/env bats
#
# owv#155: the image no longer builds or ships the usd-viewer dist
# (owv#153 / owv#154 left stream-only as the only app the entrypoint serves).
#
# The runtime smoke command exists in two copies: the Dockerfile
# `RUNTIME_SMOKE_CMD` ARG default and the workflow `build_args` value. Their
# quoting differs, so the specs compare the DECODED commands (Dockerfile ARG
# value decoded by a shell, workflow value decoded by a YAML parser), and read
# the dist path the entrypoint really serves out of script/entrypoint.sh
# instead of hard-coding it.

DOCKERFILE="/lint/Dockerfile"
WORKFLOW="/workflows/main.yaml"
ENTRYPOINT_SH="/lint/entrypoint.sh"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
  WORK_DIR="$(mktemp -d)"
}

teardown() {
  rm -rf "${WORK_DIR}"
}

# Decoded Dockerfile ARG default -> ${WORK_DIR}/dockerfile.cmd
_decode_dockerfile_cmd() {
  local line
  line="$(grep -E '^ARG RUNTIME_SMOKE_CMD=' "${DOCKERFILE}")"
  [ -n "${line}" ]
  bash -c 'eval "$1"; printf %s "${RUNTIME_SMOKE_CMD}"' _ "${line#ARG }" \
    > "${WORK_DIR}/dockerfile.cmd"
}

# Decoded workflow build_args value -> ${WORK_DIR}/workflow.cmd
_decode_workflow_cmd() {
  python3 - "${WORKFLOW}" "${WORK_DIR}/workflow.cmd" <<'PY'
import sys
import yaml

doc = yaml.safe_load(open(sys.argv[1]))
found = []
for job in doc["jobs"].values():
    args = (job.get("with") or {}).get("build_args")
    if not isinstance(args, str):
        continue
    for line in args.splitlines():
        if line.startswith("RUNTIME_SMOKE_CMD="):
            found.append(line[len("RUNTIME_SMOKE_CMD="):])
if len(found) != 1:
    sys.exit("expected exactly one RUNTIME_SMOKE_CMD in build_args, got %d" % len(found))
open(sys.argv[2], "w").write(found[0])
PY
}

# The directory entrypoint.sh serves, derived from its assets_dir assignment.
_entrypoint_dist() {
  local assets
  assets="$(sed -n 's|^assets_dir="\(.*\)/assets"$|\1|p' "${ENTRYPOINT_SH}")"
  [ -n "${assets}" ]
  printf '%s' "${assets}"
}

# why: owv#155. The smoke command must serve exactly the dist the entrypoint
# serves (stream-only), curl the same port it serves on, and mention no
# usd-viewer; and the Dockerfile default and the CI copy must be the same
# command once decoded, so editing one side only (or re-adding usd-viewer to
# either) fails here.
@test "both RUNTIME_SMOKE_CMD copies decode to one stream-only-only serve+curl (#155)" {
  local dist
  dist="$(_entrypoint_dist)"
  _decode_dockerfile_cmd
  _decode_workflow_cmd

  run cmp "${WORK_DIR}/dockerfile.cmd" "${WORK_DIR}/workflow.cmd"
  assert_success

  local which
  for which in dockerfile workflow; do
    run python3 - "${WORK_DIR}/${which}.cmd" "${dist}" <<'PY'
import re
import shlex
import sys

argv = shlex.split(open(sys.argv[1]).read())
dist = sys.argv[2]
body = argv[argv.index("-c") + 1]
assert "usd-viewer" not in body, "usd-viewer still in smoke command"
serves = re.findall(r"serve -s (\S+) -l (\d+)", body)
assert serves == [(dist, serves[0][1])] if serves else False, \
    "must serve only %s, got %r" % (dist, serves)
port = serves[0][1]
curls = re.findall(r"curl [^;&|]*http://127\.0\.0\.1:(\d+)", body)
assert curls and set(curls) == {port}, "curl ports %r != serve port %s" % (curls, port)
PY
    assert_success
  done
}

# why: owv#155. The Dockerfile builds no usd-viewer stage and the devel-test
# image (FROM devel) therefore carries no /app/usd-viewer, while the
# stream-only dist the entrypoint serves is still present.
@test "image ships no usd-viewer dist and keeps the stream-only dist (owv#155)" {
  run grep -n 'usd-viewer-build' "${DOCKERFILE}"
  [ "${status}" -eq 1 ]
  [ ! -e /app/usd-viewer ]
  [ -f "$(_entrypoint_dist)/index.html" ]
}

# why: owv#188. owv#155 removed the app but left a stub tree and stale
# comments in sibling specs. Scan the test trees the devel-test image carries
# for any `/`-prefixed spelling of the removed app (path, comment, variable
# join). The absence assertion in this file is the only allowed match. The
# pattern is split so this file does not match itself. This is the secondary
# text guard; the fixture directory set is guarded by runtime_boot_smoke.bats.
@test "test tree has no path reference to the removed app outside the absence assertion (owv#188)" {
  run grep -rlE -e '/+usd''-viewer' /smoke_test /tierb /e2e-producer /ci
  [ "${output}" = "/smoke_test/no_usd_viewer_dist.bats" ]
}

# why: owv#194. owv#154/#155 left stream-only as the only app, but the e2e
# spec and both drivers kept passing a mode env var nobody selects on. Scan
# the e2e spec/drivers (copied to /e2e-scan) plus the existing test trees for
# the whole-word variable name. status 1 (not 2) also proves /e2e-scan exists,
# so the guard cannot go idle if the Dockerfile COPY is dropped. The pattern
# is split so this file does not match itself.
@test "test tree has no e2e mode env var plumbing (owv#194)" {
  run grep -rnwE -e 'OWV''_MODE' /smoke_test /tierb /e2e-producer /ci /e2e-scan
  [ "${status}" -eq 1 ]
  [ -z "${output}" ]
}
