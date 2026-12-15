#!/usr/bin/env bats

E2E="/tierb/test/e2e"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

derive_headed_artifacts() (
  set -o pipefail
  grep -hoE 'headed-tier-b-[[:alnum:]_.-]+\.(png|json)|\$\{prefix\}tier-b-[[:alnum:]_.-]+\.json' \
    "${E2E}"/tier-b-{picture,status,mode}-evidence.mjs |
    sed 's/^${prefix}/headed-/' |
    sort -u
)

load_headed_artifacts() {
  local names
  if ! names=$(derive_headed_artifacts); then
    printf '%s: could not derive headed artifact names\n' \
      "${E2E}/tier-b-{picture,status,mode}-evidence.mjs" >&2
    return 1
  fi
  mapfile -t headed_artifacts <<< "${names}"
  if [ "${#headed_artifacts[@]}" -lt 5 ]; then
    printf '%s: expected at least five headed artifact names, found %s\n' \
      "${E2E}/tier-b-{picture,status,mode}-evidence.mjs" "${#headed_artifacts[@]}" >&2
    return 1
  fi
}

assert_headed_artifacts() {
  local file=$1 paragraph=$2 name missing=0
  for name in "${headed_artifacts[@]}"; do
    if ! grep -Fqw -- "${name}" <<< "${paragraph}"; then
      printf '%s: Tier B evidence paragraph is missing %s\n' "${file}" "${name}" >&2
      missing=1
    fi
  done
  return "${missing}"
}

@test "tier_b_docs_sync: READMEs document headed evidence" {
  load_headed_artifacts
  local file paragraph missing=0
  for file in /doc/README{,.zh-TW,.zh-CN,.ja}.md; do
    if ! paragraph=$(grep -F 'tier-b-visual-e2e' "${file}" | grep -F 'tier-b-frame.png') ||
      [[ "${paragraph}" == *$'\n'* ]]; then
      printf '%s: expected one line containing tier-b-visual-e2e and tier-b-frame.png\n' "${file}" >&2
      missing=1
      continue
    fi
    assert_headed_artifacts "${file}" "${paragraph}" || missing=1
    if ! grep -Eiq '(^|[^[:alnum:]_-])headed([^[:alnum:]_-]|$)|Xvfb' <<< "${paragraph}"; then
      printf '%s: Tier B evidence paragraph is missing headed or Xvfb\n' "${file}" >&2
      missing=1
    fi
  done
  [ "${missing}" -eq 0 ]
}

@test "tier_b_docs_sync: TEST.md documents headed evidence" {
  load_headed_artifacts
  local file=/doc/TEST.md paragraph missing=0
  if ! paragraph=$(grep '^- Playwright e2e, tier B:' "${file}") ||
    [[ "${paragraph}" == *$'\n'* ]]; then
    printf '%s: expected one line starting with "- Playwright e2e, tier B:"\n' "${file}" >&2
    return 1
  fi
  assert_headed_artifacts "${file}" "${paragraph}" || missing=1
  if ! grep -Fq 'Xvfb' <<< "${paragraph}"; then
    printf '%s: Tier B section is missing Xvfb\n' "${file}" >&2
    missing=1
  fi
  [ "${missing}" -eq 0 ]
}

@test "tier_b_docs_sync: the runner executes the headed project under Xvfb before the headless project" {
  local runner="${E2E}/run-tier-b.sh" xvfb_line headed_line headless_line header expected_header
  xvfb_line=$(grep -nm1 '^Xvfb ' "${runner}" | cut -d: -f1)
  headed_line=$(grep -nm1 'playwright test --project=chromium-tier-b-headed$' "${runner}" | cut -d: -f1)
  headless_line=$(grep -nm1 'playwright test --project=chromium-tier-b$' "${runner}" | cut -d: -f1)
  [ -n "${xvfb_line}" ]
  [ -n "${headed_line}" ]
  [ -n "${headless_line}" ]
  [ "${xvfb_line}" -lt "${headed_line}" ]
  [ "${headed_line}" -lt "${headless_line}" ]

  header=$(sed -n '11,14p' /ci/tier_b_visual_e2e.sh)
  expected_header=$(cat <<'EOF'
# entrypoint and drives headless Chromium at it (test/e2e/run-tier-b.sh ->
# tier-b-visual.spec.ts), asserting a connected RTCPeerConnection, a remote
# track, videoWidth > 0 and a sampled NON-BLACK frame.
#
EOF
)
  [ "${header}" = "${expected_header}" ]
}
