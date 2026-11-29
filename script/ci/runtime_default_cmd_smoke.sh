#!/usr/bin/env bash
#
# Run the runtime image's DEFAULT start command and require it to serve (#115).
#
# WHY THIS EXISTS
# ---------------
# Nothing executed the `ENTRYPOINT` + `CMD` of the Dockerfile `runtime` stage:
# runtime-test runs its own RUNTIME_SMOKE_CMD, e2e-test and Tier B call
# `/entrypoint.sh serve ...` themselves, and the one bats case that looks at
# the CMD greps its text. Measured on main 90a1ba8: changing `${SERVE_PORT}`
# to `${SERVE_PORTX}` in that line left `just docker build test` green, while
# the container started by `./script/run.sh -t runtime -d` restarted in a loop
# (`restart: unless-stopped`, serve exiting on ARG_MISSING_REQUIRED_LONGARG).
# That is the path operators deploy.
#
# WHAT IT DOES
# ------------
# A build stage cannot read its own image config, so the start command is read
# from the Dockerfile that produced it: the LAST `ENTRYPOINT` and the LAST
# `CMD` of the named stage (Docker's own rule), each required to be one-line
# JSON exec form and parsed as JSON -- the same argv Docker would build. It is
# then run as ENTRYPOINT argv + CMD argv with the ambient environment, which in
# a stage `FROM runtime` is the image's own ENV. It passes only when
# http://127.0.0.1:${SERVE_PORT}/ answers 200 with exactly
# /app/${VIEWER_UI_MODE}/dist/index.html while the started process is alive.
#
# WHAT IT DOES NOT COVER (#136)
# -----------------------------
# Only the image's own start command under the image's own ENV. The compose
# deployment adds what a build step cannot run: `env_file: [.env, .env.local]`
# (setup.toml `env_N` values override the image ENV -- an empty SERVE_PORT
# there still restarts the container while this passes), `init`,
# `network_mode`, `privileged`, the work volume, and `restart:` itself. A
# host-side `./script/run.sh -t runtime -d` check needs its own CI job that
# rebuilds runtime, which is an owner decision tracked in #136.
#
# Usage: runtime_default_cmd_smoke.sh <Dockerfile> [stage]   (stage: runtime)
# Env:   VIEWER_UI_MODE, SERVE_PORT  the values the start command reads
#        OWV_SMOKE_TIMEOUT_S         seconds to wait for a 200 (default 30)
# Exit:  0 the start command serves the selected app
#        1 it does not (exited, never answered, or served the wrong page)
#        2 nothing could be checked (usage, stage or instruction not found,
#          non-exec-form instruction, port already taken)
set -euo pipefail

readonly PREFIX='[runtime-default-cmd]'

log() { printf '%s %s\n' "${PREFIX}" "$*"; }
err() { printf '%s %s\n' "${PREFIX}" "$*" >&2; }
die_usage() {
  err "$*"
  exit 2
}

#######################################
# Print the last <instruction> line of <stage> in <dockerfile>.
# Arguments: dockerfile, stage, instruction (upper case).
# Outputs: the line, or nothing when the stage has no such instruction.
# Returns: 3 when the stage does not exist.
#######################################
stage_instruction() {
  awk -v stage="$2" -v instr="$3" '
    toupper($1) == "FROM" {
      in_stage = (NF >= 4 && toupper($(NF - 1)) == "AS" && $NF == stage)
      if (in_stage) found = 1
      next
    }
    in_stage && toupper($1) == instr { line = $0 }
    END {
      if (!found) exit 3
      if (line != "") print line
    }
  ' "$1"
}

#######################################
# Parse one exec-form instruction line into NUL-separated argv on stdout.
# Arguments: instruction name, the full line.
# Returns: non-zero (via die_usage) when the line is not one-line exec form.
#######################################
exec_form_argv() {
  local name="$1"
  local line="$2"
  local json="${line#* }"
  case "${line}" in
    *\\) die_usage "${name} continues onto the next line; only one-line exec form is checked: ${line}" ;;
  esac
  case "${json}" in
    \[*\]) ;;
    *) die_usage "${name} is not JSON exec form; refusing to guess what Docker runs: ${line}" ;;
  esac
  node -e '
    const a = JSON.parse(process.argv[1]);
    if (!Array.isArray(a) || a.length === 0 ||
        a.some((x) => typeof x !== "string")) process.exit(3);
    process.stdout.write(a.join("\0") + "\0");
  ' "${json}" || die_usage "${name} is not a non-empty JSON array of strings: ${line}"
}

main() {
  if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    die_usage "usage: $(basename "$0") <Dockerfile> [stage]"
  fi
  local dockerfile="$1"
  local stage="${2:-runtime}"
  local timeout_s="${OWV_SMOKE_TIMEOUT_S:-30}"
  [ -r "${dockerfile}" ] || die_usage "cannot read ${dockerfile}"

  local mode="${VIEWER_UI_MODE:-}"
  local port="${SERVE_PORT:-}"
  [ -n "${mode}" ] || die_usage "VIEWER_UI_MODE is unset; nothing says which app should be served"
  [ -n "${port}" ] || die_usage "SERVE_PORT is unset; nothing says where to look"
  local index="/app/${mode}/dist/index.html"
  [ -f "${index}" ] || die_usage "${index} does not exist; VIEWER_UI_MODE=${mode} names no built app"

  local entry_line cmd_line rc=0
  entry_line="$(stage_instruction "${dockerfile}" "${stage}" ENTRYPOINT)" || rc=$?
  [ "${rc}" -eq 0 ] || die_usage "no stage named '${stage}' in ${dockerfile}"
  cmd_line="$(stage_instruction "${dockerfile}" "${stage}" CMD)"
  [ -n "${cmd_line}" ] || die_usage "stage '${stage}' has no CMD"

  local work
  work="$(mktemp -d)"
  local -a argv=()
  if [ -n "${entry_line}" ]; then
    exec_form_argv ENTRYPOINT "${entry_line}" > "${work}/entry"
    mapfile -d '' -t argv < "${work}/entry"
  fi
  local -a cmd_argv=()
  exec_form_argv CMD "${cmd_line}" > "${work}/cmd"
  mapfile -d '' -t cmd_argv < "${work}/cmd"
  argv+=("${cmd_argv[@]}")

  local url="http://127.0.0.1:${port}/"
  # serve moves to a random port when its own is taken, so whatever already
  # answers here would be reported as the start command's success.
  if curl -s -o /dev/null "${url}" 2>/dev/null; then
    rm -rf "${work}"
    die_usage "${url} is already answering before the start command ran"
  fi

  log "stage '${stage}' start command:$(printf ' %q' "${argv[@]}")"
  # setsid: its own process group, so teardown also reaches a child the
  # command forked instead of exec'ing (a CMD without `exec`).
  setsid "${argv[@]}" > "${work}/log" 2>&1 &
  local pid="$!"
  # shellcheck disable=SC2064  # expand now: pid and work are fixed here.
  trap "kill -TERM -- -${pid} 2>/dev/null || true; wait ${pid} 2>/dev/null || true; rm -rf '${work}'" EXIT

  local deadline=$((SECONDS + timeout_s))
  while [ "${SECONDS}" -lt "${deadline}" ]; do
    if ! kill -0 "${pid}" 2>/dev/null; then
      local exit_rc=0
      wait "${pid}" || exit_rc=$?
      err "the start command exited (status ${exit_rc}) before serving; its output:"
      cat "${work}/log" >&2
      exit 1
    fi
    if curl -fsS -o "${work}/body" "${url}" 2>/dev/null; then
      if cmp -s "${work}/body" "${index}"; then
        log "serves /app/${mode}/dist on port ${port}"
        exit 0
      fi
      err "the page served on port ${port} is not ${index}; its output:"
      cat "${work}/log" >&2
      exit 1
    fi
    sleep 0.25
  done
  err "nothing answered 200 on ${url} within ${timeout_s}s; its output:"
  cat "${work}/log" >&2
  exit 1
}

main "$@"
