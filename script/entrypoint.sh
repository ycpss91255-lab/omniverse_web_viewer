#!/usr/bin/env bash
#
# omniverse_web_viewer container bringup -- the repo-owned half of the
# entrypoint. Resolves the runtime stream config and renders it into the
# served bundle.
#
# THIS FILE IS NOT THE CONTAINER ENTRYPOINT (#77, base#945). base's
# orchestrator is, at /usr/local/lib/base/entrypoint.sh (see the Dockerfile's
# ENTRYPOINT), and it SOURCES this file -- which the Dockerfile installs at
# /entrypoint.sh -- between opening the host log tee and arming the watchdog:
#
#   logging.sh  ->  THIS FILE  ->  watchdog.sh  ->  exec "$@"
#
# Two rules follow from being sourced rather than executed:
#
#   1. NO exec. The orchestrator owns the final `exec "$@"`, which is what
#      hands PID 1 to the CMD (and so lets SIGTERM reach `serve`). An exec
#      here would replace the shell mid-source and the watchdog would never
#      arm.
#   2. NO base plumbing. Sourcing /usr/local/lib/base/logging.sh or
#      watchdog.sh is the orchestrator's job; it ships from .base/ and
#      updates with every subtree pull, while this file is ours.
#
# Everything this file exits with (`exit 1` on a bad value) exits the
# orchestrator's shell too, so a refused config still fails the container
# before the CMD starts, exactly as it did when this file was the ENTRYPOINT.
#
# Strict mode: the orchestrator already runs under `set -euo pipefail`; it is
# restated here so the file means the same thing when run on its own or read
# by a linter, and every check below relies on it.
set -euo pipefail

if [[ -e /etc/host.yaml || -L /etc/host.yaml ]]; then
  echo "entrypoint: /etc/host.yaml is unsupported. Remove it or its mount and use SIGNALING_SERVER." >&2
  exit 1
fi

# Resolve final values (built-in defaults). MEDIA_PORT has NO default:
# unset = the library negotiates media via SDP (D1 back-compat).
SIGNALING_SERVER="${SIGNALING_SERVER:-127.0.0.1}"
SIGNALING_PORT="${SIGNALING_PORT:-49100}"
SIGNALING_PROTOCOL="${SIGNALING_PROTOCOL-ws}"

# Validate before substituting. Each value lands in a browser-executed
# JS bundle via sed, so a bad value must fail the container fast rather
# than bake malformed JS or inject sed/JS metacharacters. The charset /
# enum whitelists below also guarantee no sed replacement metacharacter
# (| & \ newline) can survive -- validation IS the escaping.
if [[ ! "${SIGNALING_SERVER}" =~ ^[A-Za-z0-9.-]+$ ]]; then
  echo "entrypoint: invalid signaling server '${SIGNALING_SERVER}'" \
       "(allowed: hostname / IPv4 chars A-Za-z0-9.-)" >&2
  exit 1
fi
if [[ "${SIGNALING_PROTOCOL}" != ws && "${SIGNALING_PROTOCOL}" != wss ]]; then
  echo "entrypoint: invalid SIGNALING_PROTOCOL '${SIGNALING_PROTOCOL}' (allowed: ws or wss)" >&2
  exit 1
fi
#
# reject_bad_port <name> <value>: exit 1 unless <value> is an integer 1..65535
# written WITHOUT a leading zero. Both halves of that rule earn their place:
#   - the range, because `0` and `99999` are not ports. They reach the browser
#     otherwise -- stream-only throws a visible readout rather than
#     silently never connecting;
#   - the leading zero, because the port sed below replaces the QUOTED sentinel
#     `"__OWV_PORT__"`, so the value lands in the bundle as a BARE numeric
#     token. `SIGNALING_PORT=049100` renders `signalingPort:049100`, which is
#     `SyntaxError: Decimals with leading zeros are not allowed in strict mode`
#     -- the whole ES module fails to parse and the viewer is a black page,
#     while the entrypoint exits 0, `serve` answers HTTP 200 and every gate
#     stays green. `[ x -lt y ]` parses base 10, so a range test alone does not
#     catch it.
reject_bad_port() {
  local name="$1" value="$2"
  if [[ ! "${value}" =~ ^(0|[1-9][0-9]*)$ ]] || \
     [ "${value}" -lt 1 ] || [ "${value}" -gt 65535 ]; then
    echo "entrypoint: invalid ${name} '${value}'" \
         "(must be an integer 1..65535, written without a leading zero)" >&2
    exit 1
  fi
}

reject_bad_port "signaling port" "${SIGNALING_PORT}"
# MEDIA_PORT is OPTIONAL (D1): unset -> rendered as the literal `null`
# (the stream-only app omits mediaPort and the library SDP-negotiates).
# When set it must be an integer 1..65535, same rule as the signaling port --
# it is substituted for the same kind of quoted sentinel and reaches the
# bundle as the same kind of bare numeric token.
if [ -n "${MEDIA_PORT:-}" ]; then
  reject_bad_port "media port" "${MEDIA_PORT}"
  media_value="${MEDIA_PORT}"
else
  media_value="null"
fi

# SERVE_PORT is not rendered into any bundle -- the CMD passes it to `serve -l`
# -- but the same rule applies for the same reason the header states: a bad
# value must fail the container fast. `SERVE_PORT=0` otherwise starts a viewer
# nobody can reach, on a port nobody chose. Only checked when set: the `example`
# stage serves on EXAMPLE_PORT and leaves this unset.
#
# BOTH NETWORK FORMS ARE ACCEPTED, because `serve -l` takes an ENDPOINT, not
# only a port, and that endpoint is the only way to scope the listen ADDRESS:
# `SERVE_PORT=tcp://127.0.0.1:5173` binds loopback only. Validating a bare
# integer alone (as the first version of this check did) silently removed that
# -- the published image could then only listen on every interface, so a viewer
# meant for the local browser is reachable by any LAN peer, and a URL handed to
# its user is a URL handed to the viewer. The port half is validated in both
# forms, which is what the fast-fail was actually for.
#
# `serve --help` (14.2.6) documents FOUR endpoint forms; the other two are
# REFUSED here, deliberately and by name rather than by accident:
#   - `pipe:\\.\pipe\Name` is a WINDOWS named pipe. The published image is
#     linux/amd64 (the only platform CI builds and gates), so this form cannot
#     work in it at all -- accepting it would only move the failure from a
#     named entrypoint error to an obscure one from `serve` after boot.
#   - `unix:/path/to/socket.sock` is a UNIX domain socket, and NOTHING that
#     consumes this container can address one: the browser dials a URL, the
#     runtime-test smoke and both e2e runners curl `http://127.0.0.1:<port>`,
#     and compose delivers `SERVE_PORT` as a port. A socket would also widen
#     the charset this value is allowed to carry, and that charset is load
#     bearing: the CMD is `sh -c "serve -s ... -l ${SERVE_PORT}"`, so the value
#     is expanded BY A SHELL -- validation is the escaping here exactly as it
#     is for the sentinels above.
# If a socket endpoint is ever wanted, it needs its own path containment rule
# and a consumer that can reach it; it is not a one-line widening of this case.
if [ -n "${SERVE_PORT:-}" ]; then
  case "${SERVE_PORT}" in
    tcp://*)
      serve_endpoint="${SERVE_PORT#tcp://}"
      serve_host="${serve_endpoint%:*}"
      # No colon -> `%:*` returns the whole string; that is a host with no port.
      if [ "${serve_host}" = "${serve_endpoint}" ] || \
         [[ ! "${serve_host}" =~ ^[A-Za-z0-9.-]+$ ]]; then
        echo "entrypoint: invalid serve endpoint '${SERVE_PORT}'" \
             "(expected tcp://<host>:<port>, host from A-Za-z0-9.-)" >&2
        exit 1
      fi
      reject_bad_port "serve port" "${serve_endpoint##*:}"
      ;;
    unix:* | pipe:*)
      # Refused with the reason, not with the port message: `unix:/x.sock` is a
      # real `serve -l` form, so "must be an integer 1..65535" would read as a
      # typo report rather than as the deliberate decision it is.
      echo "entrypoint: unsupported serve endpoint '${SERVE_PORT}'" \
           "(supported: <port> or tcp://<host>:<port>; a UNIX socket cannot be" \
           "reached by the browser or by any of this repo's HTTP gates, and a" \
           "Windows named pipe cannot exist in a linux/amd64 image)" >&2
      exit 1
      ;;
    *)
      reject_bad_port "serve port" "${SERVE_PORT}"
      ;;
  esac
fi

# owv#154: stream-only is the only app; the serve-layer selector is gone.
# A leftover VIEWER_UI_MODE / viewer.ui_mode is ignored, never read.
assets_dir="/app/stream-only/dist/assets"

# Render every pristine template -> served *.js for the ACTIVE app only.
# nullglob so a missing template set yields an empty array (caught below)
# instead of the literal glob pattern.
shopt -s nullglob
templates=("${assets_dir}"/*.js.tmpl)
if [ "${#templates[@]}" -eq 0 ]; then
  echo "entrypoint: no ${assets_dir}/*.js.tmpl found;" \
       "cannot render stream config for stream-only" >&2
  exit 1
fi
for tmpl in "${templates[@]}"; do
  out="${tmpl%.tmpl}"
  # Render to a temp file then atomically swap, so a partial sed never
  # leaves a half-written bundle being served. The media sed is a no-op
  # where the sentinel is absent.
  sed \
    -e "s|__OWV_SERVER__|${SIGNALING_SERVER}|g" \
    -e "s|__OWV_SIGNALING_PROTOCOL__|${SIGNALING_PROTOCOL}|g" \
    -e "s|\"__OWV_PORT__\"|${SIGNALING_PORT}|g" \
    -e "s|\"__OWV_MEDIA_PORT__\"|${media_value}|g" \
    "${tmpl}" > "${out}.rendering"
  mv -- "${out}.rendering" "${out}"
done
