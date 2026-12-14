#!/usr/bin/env bats
#
# The operator-facing claims that MISCONFIGURE THE PRODUCT when they are wrong.
#
# Not a doc-sync tool and not a spell check. The four READMEs each carried one
# instruction -- the primary override in Quick Start -- written in a grammar
# `setup.sh` does not accept:
#
#     [environment]
#     SIGNALING_SERVER = <host-ip>          <- dropped, no warning, exit 0
#     env_1 = SIGNALING_SERVER=<host-ip>    <- what setup.sh collects
#
# Reproduced on a scratch copy of this repo before this spec was written:
# with the README's form, `./script/setup.sh apply` exits 0 with zero warnings
# and the generated compose.yaml contains no SIGNALING_SERVER at all; with the
# env_N form, compose.yaml carries it. An operator who followed the primary
# instruction got a viewer dialling 127.0.0.1, HTTP 200, and no picture --
# indistinguishable from a broken producer. It shipped for four versions
# because nothing in this repo reads a README.
#
# For setup.toml, every KEY in the READMEs'
# `[environment]` example must be one setup.sh actually collects, and the keys
# the example names must exist in the shipped setup.toml. A README that drifts
# from the file it tells you to edit is a red test.
# The suite also guards the isaac viewer workflow across all four READMEs
# (owv#284).

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
  DOC_DIR="/doc"
  READMES=(
    "${DOC_DIR}/README.md"
    "${DOC_DIR}/README.zh-TW.md"
    "${DOC_DIR}/README.zh-CN.md"
    "${DOC_DIR}/README.ja.md"
  )
  SETUP_CONF="${DOC_DIR}/setup.toml"
}

# _environment_block <file>: the lines between `[environment]` and the end of
# that fenced block, assignments only.
_environment_block() {
  awk '
    /^\[environment\]$/ { inblock = 1; next }
    inblock && /^```/   { exit }
    inblock && /=/      { print }
  ' "$1"
}

# why: The operator-facing claims that MISCONFIGURE THE PRODUCT when they
# are wrong. Not a doc-sync tool and not a spell check: the four READMEs
# each told the user to write `SIGNALING_SERVER = <host-ip>` under
# `[environment]` in `setup.toml`, and the grammar is `env_N =
# KEY=VALUE` -- base's `setup.sh` collects only keys beginning `env_`, and
# one that does not is dropped with no warning and exit 0. Reproduced on a
# scratch copy before this spec was written: with the README's form
# `./script/setup.sh apply` exits 0 with zero warnings and the generated
# `compose.yaml` contains no `SIGNALING_SERVER` at all; with the `env_N`
# form it carries it. An operator following the primary override instruction
# got a viewer dialling `127.0.0.1`, HTTP 200, and no picture --
# indistinguishable from a broken producer. It shipped for four versions
# because nothing in this repo reads a README. The `devel-test` stage
# `COPY`s the four READMEs and `setup.toml` to `/doc/`, below the lint RUNs
# for the same layer-invalidation reason the workflow COPY gives.


# why: The spec is worthless if its inputs are missing
@test "readme: the docs and setup.toml are both in the image" {
  for f in "${READMES[@]}"; do
    [ -f "${f}" ] || { echo "missing: ${f}" >&2; return 1; }
  done
  [ -f "${SETUP_CONF}" ]
}

# why: Every key in the fenced `[environment]` example must be `env_N`;
# asserts the block was non-empty, so an example that disappears is not a
# silent pass
@test "readme: the [environment] example uses the grammar setup.sh collects" {
  local f line key found=0
  for f in "${READMES[@]}"; do
    while IFS= read -r line; do
      found=1
      key="${line%%=*}"
      key="${key// /}"
      case "${key}" in
        env_[0-9]*)
          # TOML: the value must be a quoted string, or setup.toml fails to parse.
          case "${line#*=}" in
            [[:space:]]\"*\") ;;
            *)
              echo "${f}: '${line}' -- setup.toml values are TOML strings, quote the value" >&2
              return 1
              ;;
          esac
          ;;
        *)
          echo "${f}: '${line}' -- setup.sh collects only env_N keys, so this" >&2
          echo "  is dropped with no warning and the operator gets 127.0.0.1" >&2
          return 1
          ;;
      esac
    done < <(_environment_block "${f}")
  done
  # The block must not be empty, or this case proves nothing.
  [ "${found}" -eq 1 ]
}

# why: The README cannot name a variable the shipped `setup.toml` does not
# set
@test "readme: every variable the example names exists in setup.toml" {
  local line var
  while IFS= read -r line; do
    var="${line#*=}"          # env_1 = "SIGNALING_SERVER=<host-ip>"
    var="${var%%=*}"          # "SIGNALING_SERVER
    var="${var// /}"
    var="${var//\"/}"
    grep -qE "^env_[0-9]+ *= *\"${var}=" "${SETUP_CONF}" || {
      echo "README names ${var} but setup.toml has no env_N for it" >&2
      return 1
    }
  done < <(_environment_block "${READMES[0]}")
}

# why: The other direction: the file the README points at must itself hold
# the grammar
@test "readme: setup.toml's own [environment] keys are all env_N" {
  run bash -c "sed -n '/^\[environment\]/,/^\[/p' '${SETUP_CONF}' \
                 | grep -E '^[A-Za-z][A-Za-z0-9_]* *=' \
                 | grep -vE '^env_[0-9]+ *='"
  assert_failure
}

# why: Operators should be able to copy the shipped host example without
# picking up the removed viewer mode selector in YAML or in a comment.
@test "shipped host.yaml.example offers no ui_mode selector (owv#154)" {
  local example=/doc/host.yaml.example
  [ -f "${example}" ]

  python3 -c '
import sys
import yaml

with open(sys.argv[1], encoding="utf-8") as source:
    config = yaml.safe_load(source)

viewer = config.get("viewer") if isinstance(config, dict) else None
if isinstance(viewer, dict) and "ui_mode" in viewer:
    sys.exit("host.yaml.example contains viewer.ui_mode")
' "${example}"

  run grep -nF 'VIEWER_UI_MODE' "${example}"
  assert_equal "${status}" 1
}

_readme_workflow_heading() {
  case "${1##*/}" in
    README.md) printf '%s\n' '## Use with isaac' '## Troubleshooting' ;;
    README.zh-TW.md) printf '%s\n' '## 搭配 isaac 使用' '## 疑難排解' ;;
    README.zh-CN.md) printf '%s\n' '## 搭配 isaac 使用' '## 故障排查' ;;
    README.ja.md) printf '%s\n' '## isaac と組み合わせて使う' '## トラブルシューティング' ;;
  esac
}

_readme_limits_heading() {
  case "${1##*/}" in
    README.md) printf '%s\n' '## Known limitations' ;;
    README.zh-TW.md) printf '%s\n' '## 已知限制' ;;
    README.zh-CN.md) printf '%s\n' '## 已知限制' ;;
    README.ja.md) printf '%s\n' '## 既知の制限事項' ;;
  esac
}

_readme_section() {
  awk -v heading="$2" -v mode="$3" '
    /^## / { inside = 0 }
    {
      line = $0
      sub(/[[:space:]]+$/, "", line)
      if (line == heading) {
        inside = 1
        count++
        if (mode == "outside") print ""
        next
      }
      if (inside) lines++
      if ((mode == "body" && inside) || (mode == "outside" && !inside)) print
    }
    END {
      if (mode == "count") print count + 0
      if (mode == "lines") print lines + 0
    }
  ' "$1"
}

_readme_fence_lines() {
  awk -v want_code="$1" '
    /^[[:space:]]*```/ { in_code = !in_code; next }
    (in_code + 0) == want_code
  '
}

_readme_paragraphs() {
  awk -v split_bullets="$1" '
    /^[[:space:]]*$/ || (split_bullets && /^[-*] /) {
      if (paragraph != "") print paragraph
      paragraph = ""
    }
    NF { paragraph = paragraph " " $0 }
    END { if (paragraph != "") print paragraph }
  '
}

# why: An operator following the isaac workflow, where isaac starts the viewer
# via `just run stream`, could use the wrong address or signaling port unless
# the README points to isaac's `network.public_ip` and `livestream.ports.signal`,
# or miss how to swap the viewer image with `OWV_IMAGE`. All four editions must
# stay in parity (owv#284).
@test "readme: all four editions document the isaac viewer workflow" {
  local f headings heading troubleshooting_heading section code token count
  local rows paragraph troubleshooting failed=0
  local -a missing
  for f in "${READMES[@]}"; do
    missing=()
    headings="$(_readme_workflow_heading "${f}")"
    heading="${headings%%$'\n'*}"
    troubleshooting_heading="${headings##*$'\n'}"
    count="$(_readme_section "${f}" "${heading}" count)"
    section="$(_readme_section "${f}" "${heading}" body)"
    if [[ "${count}" != 1 ]]; then
      missing+=("expected exactly one '${heading}' heading (found ${count})")
    fi

    code="$(_readme_fence_lines 1 <<< "${section}")"
    for token in 'just docker build -t stream' 'just run stream'; do
      if ! grep -qF -- "${token}" <<< "${code}"; then
        missing+=("fenced command '${token}'")
      fi
    done
    if ! grep -F 'OWV_IMAGE=' <<< "${code}" |
      grep -E 'omniverse_web_viewer:[0-9]+\.[0-9]+\.[0-9]+-rc[0-9]+([^[:alnum:]_.-]|$)' >/dev/null; then
      missing+=('fenced OWV_IMAGE= example with a numeric RC tag')
    fi

    for token in 'Viewer:' 'livestream.ports.signal' 'network.public_ip'; do
      if ! grep -qF -- "${token}" <<< "${section}"; then
        missing+=("'${token}' in the isaac section")
      fi
    done
    if ! grep -qE '\]\(https://github\.com/ycpss91255-lab/isaac(/blob/[^/)]+/README\.md)?#stream-viewer\)' <<< "${section}"; then
      missing+=('Markdown link to the isaac stream-viewer docs')
    fi
    if ! _readme_fence_lines 0 <<< "${section}" | _readme_paragraphs 1 |
      grep -F 'OWV_IMAGE' | grep -F 'isaac' >/dev/null; then
      missing+=('a prose paragraph or bullet linking OWV_IMAGE ownership to isaac')
    fi
    if (( $(_readme_section "${f}" "${heading}" lines) > 25 )); then
      missing+=('isaac section must be at most 25 lines')
    fi

    token=SIGNALING_PORT
    rows="$(grep -F "| \`${token}\`" "${f}" | awk -v prefix="| \`${token}\`" 'index($0, prefix) == 1' || true)"
    if [[ -z "${rows}" || "${rows}" == *$'\n'* ]] ||
      ! grep -qF 'livestream.ports.signal' <<< "${rows}"; then
      missing+=('exactly one SIGNALING_PORT table row containing livestream.ports.signal')
    fi

    rows="$(_readme_section "${f}" "${heading}" outside | _readme_paragraphs 0 |
      grep -F 'host.yaml' | grep -F 'network.public_ip' || true)"
    if [[ -z "${rows}" ]]; then
      missing+=('host.yaml paragraph outside the isaac section containing network.public_ip')
    else
      while IFS= read -r paragraph; do
        if ! grep -qF 'livestream.ports.signal' <<< "${paragraph}"; then
          missing+=('livestream.ports.signal in host.yaml paragraph containing network.public_ip')
        fi
      done <<< "${rows}"
    fi

    troubleshooting="$(_readme_section "${f}" "${troubleshooting_heading}" body)"
    for token in 'network.public_ip' 'livestream.ports.signal'; do
      if ! grep -qF -- "${token}" <<< "${troubleshooting}"; then
        missing+=("'${token}' under '${troubleshooting_heading}'")
      fi
    done

    for token in "${missing[@]}"; do
      printf '%s: %s\n' "${f}" "${token}" >&2
      failed=1
    done
  done
  return "${failed}"
}

_tier_b_pinned_isaac_version() {
  local driver="$1" block matches
  block="$(awk '
    /^PRODUCER_IMAGE_DEFAULT=/ { printf "%s", block; exit }
    /^#/ { block = block $0 "\n"; next }
    { block = "" }
  ' "${driver}")" || return 1
  matches="$(grep -oE 'nvcr\.io/nvidia/isaac-sim:[0-9][0-9A-Za-z.-]*' <<< "${block}" || true)"
  if [[ -z "${matches}" ]]; then
    printf 'ERROR: %s: no Isaac Sim version tag above PRODUCER_IMAGE_DEFAULT\n' "${driver}" >&2
    return 1
  fi
  if [[ "${matches}" == *$'\n'* ]]; then
    printf 'ERROR: %s: multiple Isaac Sim version tags above PRODUCER_IMAGE_DEFAULT\n' "${driver}" >&2
    return 1
  fi
  printf '%s\n' "${matches#nvcr.io/nvidia/isaac-sim:}"
}

# why: The README compatibility table once said 5.1.0+ while Tier B pins
# 6.2.0.1 by digest. This case reads the driver pin so the four editions
# cannot drift from it. A deliberate pin bump must update the hand-written
# version/digest baseline and the READMEs together (owv#285).
@test "readme: the Isaac Sim compatibility row states the version Tier B pins (owv#285)" {
  local driver=/ci/tier_b_visual_e2e.sh
  local expected_version=6.2.0.1
  local expected_digest=sha256:72d85e83fe76ac0dbe3cf6e77523c9ee9664db02c2e0fc92be35ee3c16cf3402
  local pinned_version f rows version support token failed=0
  local -a missing

  pinned_version="$(_tier_b_pinned_isaac_version "${driver}")" || return 1
  assert_equal "${pinned_version}" "${expected_version}"
  if ! grep '^PRODUCER_IMAGE_DEFAULT=' "${driver}" |
    grep -F -- "${expected_digest}" >/dev/null; then
    printf '%s: PRODUCER_IMAGE_DEFAULT must contain %s\n' "${driver}" "${expected_digest}" >&2
    return 1
  fi

  for f in "${READMES[@]}"; do
    missing=()
    rows="$(grep -E '^\| *Isaac Sim *\|' "${f}" || true)"
    if [[ -z "${rows}" || "${rows}" == *$'\n'* ]]; then
      missing+=('expected exactly one Isaac Sim compatibility row')
    else
      version="$(awk -F '|' '{ sub(/^[[:space:]]+/, "", $3); sub(/[[:space:]]+$/, "", $3); print $3 }' <<< "${rows}")"
      support="$(awk -F '|' '{ sub(/^[[:space:]]+/, "", $4); sub(/[[:space:]]+$/, "", $4); print $4 }' <<< "${rows}")"
      if [[ "${version}" != "${pinned_version}" ]]; then
        missing+=("Isaac Sim version must be '${pinned_version}' (found '${version}')")
      fi
      if [[ "${support}" != *'Tier B'* || "${support}" != *'digest'* ]]; then
        missing+=("Isaac Sim support cell must contain 'Tier B' and 'digest'")
      fi
    fi

    for token in "${missing[@]}"; do
      printf '%s: %s\n' "${f}" "${token}" >&2
      failed=1
    done
  done
  return "${failed}"
}

# why: Keep the Kit and browser limitations in all four README editions,
# with a version-free heading and an explicit verification basis on each bullet.
@test "readme: Known limitations heading carries no version and each limitation states its basis (owv#285)" {
  local f heading count body bullet bullet_count first_count='' token failed=0
  local kit_found browsers_found matching_bullets
  local -a bullets missing

  for f in "${READMES[@]}"; do
    missing=()
    heading="$(_readme_limits_heading "${f}")"
    count="$(_readme_section "${f}" "${heading}" count)"
    if [[ "${count}" != 1 ]]; then
      missing+=("expected exactly one '${heading}' heading (found ${count})")
    fi

    body="$(_readme_section "${f}" "${heading}" body)"
    mapfile -t bullets < <(printf '%s\n' "${body}" | _readme_paragraphs 1 |
      awk '/^[[:space:]]*- /')
    bullet_count="${#bullets[@]}"
    if [[ "${bullet_count}" != 2 ]]; then
      missing+=("expected exactly two limitation bullets (found ${bullet_count})")
    fi
    if [[ -z "${first_count}" ]]; then
      first_count="${bullet_count}"
    elif [[ "${bullet_count}" != "${first_count}" ]]; then
      missing+=("expected ${first_count} limitation bullets to match ${READMES[0]} (found ${bullet_count})")
    fi

    kit_found=0
    browsers_found=0
    matching_bullets=0
    for bullet in "${bullets[@]}"; do
      if [[ "${bullet}" != *'owv CI unverified'* ]]; then
        missing+=("limitation bullet must contain 'owv CI unverified': ${bullet}")
      fi
      if [[ "${bullet}" == *Kit* ]]; then
        kit_found=1
      fi
      if [[ "${bullet}" == *Firefox* && "${bullet}" == *Chrome/Chromium* ]]; then
        browsers_found=1
      fi
      if [[ "${bullet}" == *Kit* || ( "${bullet}" == *Firefox* && "${bullet}" == *Chrome/Chromium* ) ]]; then
        matching_bullets=$((matching_bullets + 1))
      fi
    done
    if (( !kit_found || !browsers_found || matching_bullets < 2 )); then
      missing+=('expected separate limitation bullets for Kit and for Firefox and Chrome/Chromium')
    fi

    for token in "${missing[@]}"; do
      printf '%s: %s\n' "${f}" "${token}" >&2
      failed=1
    done
  done
  return "${failed}"
}
