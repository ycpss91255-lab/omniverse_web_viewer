#!/usr/bin/env bash
# Checks that TCP listener owners descend directly from the expected init.

serve_parentage() {
  local port="${1:-}" init_pid="${2:-1}"
  local port_hex table inode fd target pid key value rest ppid
  local init_comm='' owner_comm argv0 parent_comm
  local -A inodes=() owners=()

  if [[ ! "${port}" =~ ^[0-9]{1,5}$ ]] || (( 10#${port} > 65535 )); then
    printf 'invalid port: %s\n' "${port}" >&2
    return 1
  fi
  if [[ ! "${init_pid}" =~ ^[1-9][0-9]*$ ]]; then
    printf 'invalid init pid: %s\n' "${init_pid}" >&2
    return 1
  fi
  printf -v port_hex '%04X' "$((10#${port}))"
  for table in /proc/net/tcp /proc/net/tcp6; do
    [[ -r "${table}" ]] || continue
    while IFS= read -r inode; do
      inodes["${inode}"]=1
    done < <(awk -v port="${port_hex}" '
      $4 == "0A" && substr($2, length($2) - 4) == ":" port { print $10 }
    ' "${table}")
  done

  if (( ${#inodes[@]} > 0 )); then
    for fd in /proc/[0-9]*/fd/*; do
      pid="${fd#/proc/}"
      pid="${pid%%/*}"
      [[ -z "${owners[${pid}]+x}" ]] || continue
      target=$(readlink -- "${fd}" 2>/dev/null) || continue
      [[ "${target}" =~ ^socket:\[([0-9]+)\]$ ]] || continue
      inode="${BASH_REMATCH[1]}"
      [[ -n "${inodes[${inode}]+x}" ]] || continue
      ppid=''
      while IFS=$' \t' read -r key value rest; do
        if [[ "${key}" == PPid: ]]; then
          ppid="${value}"
          break
        fi
      done 2>/dev/null < "/proc/${pid}/status" || continue
      [[ -n "${ppid}" ]] && owners["${pid}"]="${ppid}"
    done
  fi

  if (( ${#owners[@]} == 0 )); then
    printf 'nothing listens on %s\n' "${port}" >&2
    return 1
  fi

  IFS= read -r init_comm 2>/dev/null < "/proc/${init_pid}/comm" || true
  local result=0
  for pid in "${!owners[@]}"; do
    ppid="${owners[${pid}]}"
    [[ -z "${owners[${ppid}]+x}" ]] || continue
    if [[ "${ppid}" == "${init_pid}" &&
          ( "${init_comm}" == docker-init || "${init_comm}" == tini ) ]]; then
      continue
    fi
    owner_comm=''
    argv0=''
    parent_comm=''
    IFS= read -r owner_comm 2>/dev/null < "/proc/${pid}/comm" || true
    IFS= read -r -d '' argv0 2>/dev/null < "/proc/${pid}/cmdline" || true
    IFS= read -r parent_comm 2>/dev/null < "/proc/${ppid}/comm" || true
    printf 'listener pid=%s comm=%q argv0=%q PPid=%s parent comm=%q\n' \
      "${pid}" "${owner_comm}" "${argv0}" "${ppid}" "${parent_comm}" >&2
    result=1
  done
  return "${result}"
}

if [[ -z "${BASH_SOURCE[0]:-}" || "${BASH_SOURCE[0]}" == "${0}" ]]; then
  serve_parentage "$@"
fi
