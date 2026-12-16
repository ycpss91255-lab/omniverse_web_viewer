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
reject_bad_port() {
  local name="$1" value="$2"
  if [[ ! "${value}" =~ ^(0|[1-9][0-9]*)$ ]] || [[ ${#value} -gt 5 ]] || \
     [ "${value}" -lt 1 ] || [ "${value}" -gt 65535 ]; then
    echo "entrypoint: invalid ${name} '${value}'" \
         "(must be an integer 1..65535, written without a leading zero)" >&2
    exit 1
  fi
}

reject_bad_port "SIGNALING_PORT" "${SIGNALING_PORT}"
# MEDIA_PORT is OPTIONAL (D1): unset -> rendered as the literal `null`
# (the stream-only app omits mediaPort and the library SDP-negotiates).
# When set it must be an integer 1..65535, same rule as the signaling port --
# it is substituted for the same kind of quoted sentinel and reaches the
# bundle as the same kind of bare numeric token.
if [ -n "${MEDIA_PORT:-}" ]; then
  reject_bad_port "MEDIA_PORT" "${MEDIA_PORT}"
  media_value="${MEDIA_PORT}"
else
  media_value="null"
fi

if [ -n "${SERVE_PORT:-}" ]; then
  case "${SERVE_PORT}" in
    tcp://*)
      serve_endpoint="${SERVE_PORT#tcp://}"
      serve_host="${serve_endpoint%:*}"
      if [ "${serve_host}" = "${serve_endpoint}" ] || \
         [[ ! "${serve_host}" =~ ^[A-Za-z0-9.-]+$ ]]; then
        echo "entrypoint: invalid serve endpoint '${SERVE_PORT}'" \
             "(expected tcp://<host>:<port>, host from A-Za-z0-9.-)" >&2
        exit 1
      fi
      reject_bad_port "SERVE_PORT" "${serve_endpoint##*:}"
      ;;
    unix:* | pipe:*)
      echo "entrypoint: unsupported serve endpoint '${SERVE_PORT}'" \
           "(supported: <port> or tcp://<host>:<port>; a UNIX socket cannot be" \
           "reached by the browser or by any of this repo's HTTP gates, and a" \
           "Windows named pipe cannot exist in a linux/amd64 image)" >&2
      exit 1
      ;;
    *)
      reject_bad_port "SERVE_PORT" "${SERVE_PORT}"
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
