#!/usr/bin/env bash

set -euo pipefail
export LC_ALL=C

main() {
  local release_tag="${GITHUB_REF_NAME:-}"
  local repository="${GITHUB_REPOSITORY:-}"

  if [[ -z "${release_tag}" || -z "${repository}" ]]; then
    printf 'GITHUB_REF_NAME and GITHUB_REPOSITORY must both be set and nonempty.\n' >&2
    return 1
  fi

  if [[ ! "${release_tag}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf 'Skipping release tree check for %s.\n' "${release_tag}"
    return 0
  fi

  local tags tag rc_tag='' rc_number='' number
  local tied_tags=''
  local rc_pattern="^${release_tag//./[.]}-rc([0-9]+)$"
  if ! tags="$(git for-each-ref --format='%(refname:strip=2)' refs/tags)"; then
    printf 'Could not enumerate local tags.\n' >&2
    return 1
  fi

  shopt -s extglob
  while IFS= read -r tag; do
    if [[ "${tag}" =~ ${rc_pattern} ]]; then
      number="${BASH_REMATCH[1]}"
      number="${number##+(0)}"
      number="${number:-0}"
      if (( ${#number} > ${#rc_number} )) ||
        { (( ${#number} == ${#rc_number} )) && [[ "${number}" > "${rc_number}" ]]; }; then
        rc_tag="${tag}"
        rc_number="${number}"
        tied_tags=''
      elif [[ "${number}" == "${rc_number}" ]]; then
        tied_tags+=", ${tag}"
      fi
    fi
  done <<< "${tags}"

  if [[ -n "${tied_tags}" ]]; then
    printf 'Ambiguous release candidate numbering for %s: %s%s.\n' \
      "${release_tag}" "${rc_tag}" "${tied_tags}" >&2
    return 1
  fi

  if [[ -z "${rc_tag}" ]]; then
    printf 'No local release candidate tag found for %s.\n' "${release_tag}" >&2
    return 1
  fi

  local release_tree rc_tree rc_commit head_tree
  if ! release_tree="$(git rev-parse --verify "refs/tags/${release_tag}^{tree}")" ||
    ! rc_tree="$(git rev-parse --verify "refs/tags/${rc_tag}^{tree}")" ||
    ! rc_commit="$(git rev-parse --verify "refs/tags/${rc_tag}^{commit}")"; then
    printf 'Could not resolve release tree or candidate commit for %s and %s.\n' \
      "${release_tag}" "${rc_tag}" >&2
    return 1
  fi

  if ! head_tree="$(git rev-parse --verify 'HEAD^{tree}')"; then
    printf 'Could not resolve the checked-out tree.\n' >&2
    return 1
  fi

  if [[ "${release_tree}" != "${head_tree}" ]]; then
    printf 'Release tree for %s differs from the checked-out tree.\n' "${release_tag}" >&2
    return 1
  fi

  if [[ "${release_tree}" != "${rc_tree}" ]]; then
    printf 'Release tree for %s differs from %s.\n' "${release_tag}" "${rc_tag}" >&2
    return 1
  fi

  local runs
  if ! runs="$(gh run list --repo "${repository}" --workflow main.yaml --event push \
    --branch "${rc_tag}" --limit 1 --json headBranch,headSha,status,conclusion)"; then
    printf 'Could not query workflow runs for %s.\n' "${rc_tag}" >&2
    return 1
  fi

  if ! python3 -I -c '
import json
import sys


def reject_constant(value):
    raise ValueError(value)


try:
    runs = json.load(sys.stdin, parse_constant=reject_constant)
except ValueError:
    sys.exit(1)

expected = {
    "headBranch": sys.argv[1],
    "headSha": sys.argv[2],
    "status": "completed",
    "conclusion": "success",
}
valid = (
    isinstance(runs, list)
    and len(runs) == 1
    and isinstance(runs[0], dict)
    and all(runs[0].get(key) == value for key, value in expected.items())
)
sys.exit(0 if valid else 1)
' "${rc_tag}" "${rc_commit}" <<< "${runs}"; then
    printf 'Expected one completed, successful workflow run for %s at %s.\n' \
      "${rc_tag}" "${rc_commit}" >&2
    return 1
  fi
}

main "$@"
