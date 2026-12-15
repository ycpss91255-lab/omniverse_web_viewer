#!/usr/bin/env bats
#
# Coverage for script/ci/runtime_default_cmd_smoke.sh (#115).
#
# The runtime image's default start command -- the `ENTRYPOINT` + `CMD` of the
# Dockerfile `runtime` stage -- used to be executed by nothing: runtime-test
# runs its own RUNTIME_SMOKE_CMD, e2e-test and Tier B call
# `/entrypoint.sh serve ...` themselves, and the only spec that looked at the
# CMD grepped its text. Changing `${SERVE_PORT}` to `${SERVE_PORTX}` in that
# one line left every test green while the deployed container restarted in a
# loop (`restart: unless-stopped`, `ARG_MISSING_REQUIRED_LONGARG`).
#
# The smoke script reads the runtime stage's ENTRYPOINT and CMD out of the
# Dockerfile, runs them exactly as Docker would (ENTRYPOINT argv + CMD argv),
# and requires the served page to be the selected app's index.html. The
# `e2e-test` stage (FROM runtime) runs it against the real image ENV; these
# specs prove it discriminates. Every broken Dockerfile here is DERIVED from
# the real /lint/Dockerfile by a one-line sed inside one stage, never written
# by hand, and each derivation is checked to have actually changed the file.

SMOKE="/ci/runtime_default_cmd_smoke.sh"
DOCKERFILE="/lint/Dockerfile"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
  WORK_DIR="$(mktemp -d)"
  MUTANT="${WORK_DIR}/Dockerfile"
  # Short wait for the cases that must fail by never answering; the passing
  # cases answer in well under a second, so this never makes them flaky.
  export OWV_SMOKE_TIMEOUT_S=8
}

teardown() {
  if [ -n "${BLOCKER_PID:-}" ]; then
    kill "${BLOCKER_PID}" 2>/dev/null || true
    wait "${BLOCKER_PID}" 2>/dev/null || true
  fi
  rm -rf "${WORK_DIR}"
}

# _mutate_stage <stage> <sed-expression>
# Writes ${MUTANT}: the real Dockerfile with <sed-expression> applied only to
# the lines of <stage> (from its `FROM ... AS <stage>` to the next `FROM`).
# Fails the test if the expression changed nothing, so a mutation that stops
# matching after a Dockerfile edit cannot turn into a vacuous pass.
_mutate_stage() {
  local stage="$1"
  local expr="$2"
  sed -E "/^FROM .* AS ${stage}\$/,/^FROM /{${expr}}" "${DOCKERFILE}" > "${MUTANT}"
  if cmp -s "${DOCKERFILE}" "${MUTANT}"; then
    echo "mutation '${expr}' did not change stage '${stage}'" >&2
    return 1
  fi
}

# -- the shipped Dockerfile passes -------------------------------------------

# why: The shipped runtime ENTRYPOINT + CMD, run unmodified with the image's
# own defaults (no override at all), must serve the default app's
# index.html on `SERVE_PORT`. This is the path an operator who sets nothing
# deploys.
@test "the shipped runtime CMD serves the default app with no override" {
  run "${SMOKE}" "${DOCKERFILE}"
  assert_success
  assert_output --partial "serves /app/stream-only/dist"
}

# why: Second spelling of a valid deployment: the operator selects another
# port through the environment, which is what `setup.toml`
# `env_N = KEY=VALUE` turns into. The same CMD must follow it (owv#153:
# stream-only is the only app, so only the port can vary).
@test "the shipped runtime CMD follows an operator-selected port" {
  SERVE_PORT=5191 run "${SMOKE}" "${DOCKERFILE}"
  assert_success
  assert_output --partial "serves /app/stream-only/dist"
}

# why: owv#154 removed the VIEWER_UI_MODE selector: stream-only is the only
# app, so the start command and its smoke must not depend on that variable.
# With it unset, the shipped runtime CMD must still serve stream-only's
# index.html on `SERVE_PORT`; a CMD that still expands `${VIEWER_UI_MODE}`
# would serve `/app//dist` and never answer 200.
@test "the shipped runtime CMD serves stream-only with VIEWER_UI_MODE unset" {
  run env -u VIEWER_UI_MODE "${SMOKE}" "${DOCKERFILE}"
  assert_success
  assert_output --partial "serves /app/stream-only/dist"
}

# -- a broken runtime start command fails ------------------------------------

# why: The #115 reproduction. A misspelled variable in the runtime CMD makes
# `serve -l` receive no value; serve exits 1 and the deployed container
# restarts forever. The smoke must fail and show serve's own error.
@test "a runtime CMD reading a misspelled port variable fails (#115)" {
  _mutate_stage runtime 's/\$\{SERVE_PORT\}/${SERVE_PORTX}/'
  run "${SMOKE}" "${MUTANT}"
  assert_failure 1
  assert_output --partial "ARG_MISSING_REQUIRED_LONGARG"
}

# why: A CMD that stays alive but listens somewhere other than
# `SERVE_PORT` is a container that is `running` and unreachable.
@test "a runtime CMD listening on a port other than SERVE_PORT fails" {
  _mutate_stage runtime 's/-l \$\{SERVE_PORT\}/-l 5999/'
  run "${SMOKE}" "${MUTANT}"
  assert_failure 1
  # The process stayed alive and nothing answered: the timeout branch, not
  # an early exit or a wrong page.
  assert_output --partial "nothing answered 200 on http://127.0.0.1:${SERVE_PORT}/"
  refute_output --partial "exited (status"
}

# why: The ENTRYPOINT is half of the start command; a broken one must fail
# the same way, which also proves the smoke runs it rather than the CMD
# alone.
@test "a broken runtime ENTRYPOINT fails" {
  _mutate_stage runtime 's|^ENTRYPOINT \["/usr/local/lib/base/entrypoint.sh"\]|ENTRYPOINT ["/entrypoint-missing.sh"]|'
  run "${SMOKE}" "${MUTANT}"
  assert_failure 1
  # It failed because the broken ENTRYPOINT was executed and died, which is
  # only true if the smoke runs the ENTRYPOINT and not the CMD alone.
  assert_output --partial "start command: /entrypoint-missing.sh"
  assert_output --partial "the start command exited (status"
}

# -- the right stage, and refusal to guess -----------------------------------

# why: Other stages carry a CMD with the same text. Breaking `devel`'s copy
# must not affect the runtime verdict, which proves the smoke reads the
# `runtime` stage and not the first or last CMD in the file.
@test "a broken CMD in another stage does not change the runtime verdict" {
  _mutate_stage devel 's/\$\{SERVE_PORT\}/${SERVE_PORTX}/'
  run "${SMOKE}" "${MUTANT}"
  assert_success
}

# why: No runtime stage means nothing to check; that is a usage error
# (exit 2), never a pass.
@test "a Dockerfile with no runtime stage is a usage error" {
  sed -E 's/ AS runtime$/ AS runtime-renamed/' "${DOCKERFILE}" > "${MUTANT}"
  run cmp -s "${DOCKERFILE}" "${MUTANT}"
  assert_failure
  run "${SMOKE}" "${MUTANT}"
  assert_failure 2
}

# why: Shell-form CMD is wrapped by Docker in `/bin/sh -c`; rather than
# re-implement that, the smoke refuses anything but one-line exec form.
@test "a shell-form runtime CMD is refused rather than guessed at" {
  _mutate_stage runtime 's|^CMD \[.*\]$|CMD exec serve -s /app/stream-only/dist -l ${SERVE_PORT}|'
  run "${SMOKE}" "${MUTANT}"
  assert_failure 2
}

# why: serve moves to a random port when its port is taken, so a server
# already on `SERVE_PORT` would answer 200 for a CMD that is broken. The
# smoke must refuse to start rather than report that server's answer.
@test "a SERVE_PORT that is already answering is refused, not passed" {
  serve -s "/app/stream-only/dist" -l 5193 >/dev/null 2>&1 &
  BLOCKER_PID="$!"
  local _
  for _ in $(seq 1 40); do
    curl -fsS http://127.0.0.1:5193/ >/dev/null 2>&1 && break
    sleep 0.25
  done
  _mutate_stage runtime 's/\$\{SERVE_PORT\}/${SERVE_PORTX}/'
  SERVE_PORT=5193 run "${SMOKE}" "${MUTANT}"
  assert_failure 2
  assert_output --partial "already answering"
}

_devel_start_argv() {
  local instructions
  instructions="$(awk '
    toupper($1) == "FROM" {
      in_devel = (NF >= 4 && toupper($(NF - 1)) == "AS" && $NF == "devel")
      next
    }
    in_devel && toupper($1) == "ENTRYPOINT" { entrypoint = $0 }
    in_devel && toupper($1) == "CMD" { cmd = $0 }
    END {
      if (entrypoint == "" || cmd == "") exit 1
      print entrypoint
      print cmd
    }
  ' "${DOCKERFILE}")" || return 1
  node -e '
    for (const line of process.argv[1].split("\n")) {
      const args = JSON.parse(line.replace(/^\s*\S+\s+/, ""));
      if (!Array.isArray(args) || !args.length ||
          args.some((arg) => typeof arg !== "string")) process.exit(1);
      process.stdout.write(args.join("\0") + "\0");
    }
  ' "${instructions}"
}

_listen_ports() {
  local -a tables=(/proc/net/tcp)
  if [ -r /proc/net/tcp6 ]; then
    tables+=(/proc/net/tcp6)
  fi
  awk '$4 == "0A" { split($2, address, ":"); print address[2] }' "${tables[@]}" |
    LC_ALL=C sort -u
}

@test "the shipped devel CMD fails startup when SERVE_PORT is already occupied (#318)" {
  local blocker_log="${WORK_DIR}/blocker.log"
  local serve_log="${WORK_DIR}/serve.log"
  local baseline="${WORK_DIR}/listen-before"
  local sample="${WORK_DIR}/listen-sample"
  local delta="${WORK_DIR}/listen-delta"
  local attempt pid deadline exit_status=0 timed_out=0 failed=0
  local -a argv

  node -e '
    require("net").createServer().listen(5199, "0.0.0.0", () => {
      console.log("listening");
    });
  ' > "${blocker_log}" 2>&1 &
  BLOCKER_PID="$!"
  for ((attempt = 0; attempt < 40; attempt++)); do
    grep -qx 'listening' "${blocker_log}" && break
    sleep 0.25
  done
  if ! grep -qx 'listening' "${blocker_log}" || ! kill -0 "${BLOCKER_PID}" 2>/dev/null; then
    echo "The TCP blocker did not listen on 0.0.0.0:5199." >&2
    cat "${blocker_log}" >&2
    return 1
  fi

  if ! _devel_start_argv > "${WORK_DIR}/argv"; then
    echo "Could not read the devel ENTRYPOINT and CMD as JSON argv." >&2
    return 1
  fi
  mapfile -d '' -t argv < "${WORK_DIR}/argv"
  _listen_ports > "${baseline}"
  : > "${delta}"

  SERVE_PORT=5199 setsid "${argv[@]}" > "${serve_log}" 2>&1 &
  pid="$!"
  deadline=$((SECONDS + 10))
  while [ "${SECONDS}" -lt "${deadline}" ] && kill -0 "${pid}" 2>/dev/null; do
    _listen_ports > "${sample}"
    LC_ALL=C comm -13 "${baseline}" "${sample}" >> "${delta}"
    sleep 0.25
  done
  if kill -0 "${pid}" 2>/dev/null; then
    timed_out=1
    kill -TERM -- "-${pid}" 2>/dev/null || true
    sleep 0.25
    kill -KILL -- "-${pid}" 2>/dev/null || true
  fi
  wait "${pid}" || exit_status=$?
  _listen_ports > "${sample}"
  LC_ALL=C comm -13 "${baseline}" "${sample}" >> "${delta}"

  if [ "${timed_out}" -ne 0 ]; then
    echo "The devel start command did not exit before the deadline." >&2
    failed=1
  fi
  if [ "${exit_status}" -eq 0 ] || [ "${exit_status}" -eq 143 ]; then
    echo "Expected a startup failure, got exit status ${exit_status}." >&2
    failed=1
  fi
  if ! grep -Eq 'EADDRINUSE.*5199|5199.*EADDRINUSE' "${serve_log}"; then
    echo "Expected EADDRINUSE and 5199 on the same output line." >&2
    failed=1
  fi
  if grep -q 'Accepting connections' "${serve_log}"; then
    echo "Devel logs contain a successful startup message." >&2
    failed=1
  fi
  if [ -s "${delta}" ]; then
    echo "Unexpected new LISTEN ports appeared." >&2
    failed=1
  fi
  if [ "${failed}" -ne 0 ]; then
    echo "Devel start command output:" >&2
    cat "${serve_log}" >&2
    echo "New LISTEN ports (hex):" >&2
    LC_ALL=C sort -u "${delta}" >&2
    return 1
  fi
}
