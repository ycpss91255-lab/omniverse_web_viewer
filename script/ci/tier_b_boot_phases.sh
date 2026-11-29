# shellcheck shell=bash
#
# tier_b_boot_phases.sh -- Tier B boot phase timing (#147). SOURCED, not run:
# by script/ci/tier_b_visual_e2e.sh, and by tier_b_boot_phases.bats.
#
# The driver used to wait for one span -- producer start -> scene ready --
# under one budget. That span mixes the container starting, Kit loading, the
# GPU driver compiling the RTX pipeline on a cold cache (106-119 s measured by
# isaac on the same official image, isaac#529), the stream server coming up
# and the scene being built. These helpers split it at points the producer's
# own output marks, so the driver can give each phase its own budget and say
# where a slow or failed boot spent its time -- above all, how much of it was
# Kit's own boot (where a cold cache costs) and how much the scene.
#
# The points, and where each comes from:
#   launch         the driver's clock just before `docker run` of the producer
#   container      `docker inspect` .State.StartedAt of the producer
#   kit_start      the scene's START_MARKER line, which main() prints before
#                  it imports anything of Isaac Sim (tier_b_producer.py)
#   stream_server  the first line carrying one of TBP_STREAM_SERVER_MARKERS,
#                  Kit's own: `Started primary stream server` on Kit 110 /
#                  Isaac Sim 6.x (isaac script/ci/stream_smoke.sh, isaac#291),
#                  `Streaming server started.` on Kit 107 (measured on this
#                  repo's earlier producer, the driver's READY_MARKER note).
#                  Isaac reads it from Kit's log FILE; whether 6.2.0.1 also
#                  prints it to the console docker captures is not
#                  established, so it is optional: `n/a` when absent, and it
#                  never decides a wait
#   app_ready      the scene's APP_READY_MARKER line, printed as soon as
#                  SimulationApp() returns: the end of Kit's own boot
#   scene_ready    the first line containing the driver's READY_MARKER
#   first_frame    the acceptance spec's `[tier-b] first frame at <ISO>` line
#
# Every time is integer epoch MILLISECONDS. All of them come from one host's
# clock (the docker daemon, the driver and the browser container share it).

# The stream server's start line, per Kit generation (see the header).
TBP_STREAM_SERVER_MARKERS=(
  'Started primary stream server'
  'Streaming server started.'
)

# What test/e2e/tier-b-visual.spec.ts prints, followed by toISOString(), once
# it has sampled its first frame with a picture in it. tier_b_boot_phases.bats
# checks that the spec prints exactly this.
TBP_FIRST_FRAME_PREFIX='[tier-b] first frame at '

# tbp_now_ms -- the current time, epoch ms.
tbp_now_ms() {
  date -u +%s%3N
}

# tbp_to_ms TIMESTAMP -- epoch ms of an RFC 3339 UTC timestamp, the form both
# `docker logs --timestamps` (Go's RFC3339Nano: up to nine fraction digits,
# trailing zeros trimmed, none at all on a whole second) and JavaScript's
# toISOString() (three digits) print. Anything else -- no zone, another zone,
# not a time at all -- returns 1, so it can never be read as some instant.
tbp_to_ms() {
  local ts="${1:-}"
  [[ "${ts}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z$ ]] \
    || return 1
  date -u -d "${ts}" +%s%3N 2>/dev/null
}

# tbp_line_ms LOG MARKER -- epoch ms of the first line of a `docker logs
# --timestamps` capture that contains MARKER (a fixed string). Returns 1 when
# there is no such line or its timestamp is unreadable.
tbp_line_ms() {
  local log="$1" marker="$2" line
  [ -s "${log}" ] || return 1
  line="$(grep -m1 -F -- "${marker}" "${log}")" || return 1
  tbp_to_ms "${line%% *}"
}

# tbp_stream_server_ms LOG -- epoch ms of the first line of a `docker logs
# --timestamps` capture that carries any of TBP_STREAM_SERVER_MARKERS.
tbp_stream_server_ms() {
  local log="$1" line marker
  local -a patterns=()
  [ -s "${log}" ] || return 1
  for marker in "${TBP_STREAM_SERVER_MARKERS[@]}"; do
    patterns+=(-e "${marker}")
  done
  line="$(grep -m1 -F "${patterns[@]}" -- "${log}")" || return 1
  tbp_to_ms "${line%% *}"
}

# tbp_first_frame_ms LOG -- epoch ms the acceptance spec reported for its
# first picture, read from the viewer container's output.
tbp_first_frame_ms() {
  local log="$1" line
  line="$(grep -m1 -F -- "${TBP_FIRST_FRAME_PREFIX}" "${log}" 2>/dev/null)" || return 1
  line="${line#*"${TBP_FIRST_FRAME_PREFIX}"}"
  tbp_to_ms "${line%%[[:space:]]*}"
}

# tbp_overdue SINCE_MS NOW_MS LIMIT_S -- 0 once LIMIT_S whole seconds have
# passed since SINCE_MS (the boundary itself counts as used up). LIMIT_S must
# already be a plain decimal (the driver normalises its budgets).
tbp_overdue() {
  [ $(($2 - $1)) -ge $(($3 * 1000)) ]
}

# tbp_secs MS -- a duration as seconds with one decimal ("98.6s"); an empty
# MS is "n/a".
tbp_secs() {
  local ms="${1:-}" sign=""
  if [ -z "${ms}" ]; then
    printf 'n/a'
    return 0
  fi
  if [ "${ms}" -lt 0 ]; then
    sign="-"
    ms=$((-ms))
  fi
  printf '%s%d.%ds' "${sign}" $((ms / 1000)) $(((ms % 1000) / 100))
}

# tbp_summary LAUNCH CONTAINER KIT_START STREAM_SERVER APP_READY SCENE_READY
#             FIRST_FRAME
#
# The one-line summary. Each phase is the time from the last point that WAS
# seen to its own point, so a point the log never showed is `n/a` and the next
# phase spans it -- the durations always add up to `total`, which runs from
# LAUNCH to the last point seen. Any argument may be empty.
tbp_summary() {
  local -a names=(container kit_start stream_server app_ready scene_ready
    first_frame)
  local -a points=("${2:-}" "${3:-}" "${4:-}" "${5:-}" "${6:-}" "${7:-}")
  local launch="${1:-}" prev="${1:-}" last="" out="" i point
  for i in "${!names[@]}"; do
    point="${points[${i}]}"
    if [ -n "${point}" ] && [ -n "${prev}" ]; then
      out+=" ${names[${i}]}=$(tbp_secs $((point - prev)))"
    else
      out+=" ${names[${i}]}=n/a"
    fi
    if [ -n "${point}" ]; then
      prev="${point}"
      last="${point}"
    fi
  done
  if [ -n "${launch}" ] && [ -n "${last}" ]; then
    out+=" total=$(tbp_secs $((last - launch)))"
  else
    out+=" total=n/a"
  fi
  printf 'boot phases:%s\n' "${out}"
}
