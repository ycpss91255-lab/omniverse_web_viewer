#!/usr/bin/env bats
#
# owv#156: the usd-viewer upstream submodule (`src/`) and `overlay/` are gone,
# so the Dockerfile must not COPY from either, and must not run an unpinned
# (lockfile-less) `npm install`.
#
# The Dockerfile is the only repo file devel-test can see (at /lint/Dockerfile);
# the git tree (gitlink, .gitmodules, overlay/) is checked by the CI step
# script/ci/check_no_gitlink_overlay.sh (owv#221).
# The path prefixes below are the literal ones from the issue acceptance
# criteria, not derived from the Dockerfile.

DOCKERFILE="/lint/Dockerfile"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
  WORK_DIR="$(mktemp -d)"
}

teardown() {
  rm -rf "${WORK_DIR}"
}

# Join backslash continuations, drop comments. Reads $1, writes stdout.
_logical_lines() {
  sed -e ':a' -e '/\\$/{N;s/\\\n/ /;ba' -e '}' "$1" | grep -vE '^[[:space:]]*#'
}

# Print each non-`--from` COPY/ADD source that is `src`, `src/...`,
# `overlay/...` or a whole-context source (`.`, `./`, `*`; exempt only in the
# `ctx-listing` stage). Quotes, JSON arrays, flags and a leading `./` are
# normalized first; `${VAR}` sources cannot be resolved statically and are not
# flagged. Reads a Dockerfile path in $1.
_forbidden_copy_sources() {
  _logical_lines "$1" | awk '
    toupper($1) == "FROM" {
      stage = ""
      for (i = 2; i < NF; i++) if (toupper($i) == "AS") stage = $(i + 1)
      next
    }
    toupper($1) == "COPY" || toupper($1) == "ADD" {
      if ($0 ~ /--from=/) next
      # owv#191: JSON-array form; POSIX class so mawk works too.
      line = $0
      gsub(/[][",]/, " ", line)
      nf = split(line, t, " ")
      n = 0
      for (i = 2; i <= nf; i++) if (t[i] !~ /^--/) a[++n] = t[i]
      for (i = 1; i < n; i++) {
        source = a[i]
        sub(/^(\.\/)+/, "", source)
        if (source == "src" || source ~ /^src\// || source ~ /^overlay\//) print a[i]
        # owv#191: whole-context sources contain src/ and overlay/; only the
        # non-shipping ctx-listing stage may copy them.
        else if ((source == "" || source == "." || source == "*") \
                 && stage != "ctx-listing") print a[i]
      }
    }'
}

# Print every `npm install|i|add` command that is NOT `-g|--global <name>@<x.y.z>`.
_unpinned_npm_install() {
  # owv#191: collapse blank runs and trail a space so `npm i` at end of line
  # matches while `npm init` does not; `i`/`add` are aliases of `install`.
  _logical_lines "$1" | tr -s ' \t' '  ' | sed -E 's/$/ /' \
    | grep -oE 'npm (install|i|add) [^&;|]*' \
    | grep -vE '^npm (install|i|add) +(-g|--global) +[^ ]+@[0-9]+\.[0-9]+\.[0-9]+ *$' || true
}

@test "Dockerfile has no COPY from src/ or overlay/ and no unpinned npm install" {
  # Matcher self-check: fixtures show both matchers bite and accept legal forms.
  printf '%s\n' 'COPY src/package.json src/.npmrc /app/' \
    'COPY overlay/stream.config.json /app/x' \
    'RUN npm install' > "${WORK_DIR}/bad.Dockerfile"
  printf '%s\n' 'COPY --from=b /app/dist /app/dist' \
    'COPY package.json /app/' \
    'RUN npm install -g serve@14.2.6 && \' '    npm install --global foo@1.2.3' \
    > "${WORK_DIR}/good.Dockerfile"
  [ "$(_forbidden_copy_sources "${WORK_DIR}/bad.Dockerfile" | wc -l)" -eq 3 ]
  [ -z "$(_forbidden_copy_sources "${WORK_DIR}/good.Dockerfile")" ]
  [ "$(_unpinned_npm_install "${WORK_DIR}/bad.Dockerfile" | wc -l)" -eq 1 ]
  [ -z "$(_unpinned_npm_install "${WORK_DIR}/good.Dockerfile")" ]

  # owv#191: ADD and a leading `./` are equivalent spellings; one match each
  # (hand-counted literals, one per fixture line).
  printf '%s\n' 'ADD src/a /app/' > "${WORK_DIR}/add_src.Dockerfile"
  printf '%s\n' 'ADD overlay/a /app/' > "${WORK_DIR}/add_overlay.Dockerfile"
  printf '%s\n' 'COPY ./src/a /app/' > "${WORK_DIR}/dot_src.Dockerfile"
  [ "$(_forbidden_copy_sources "${WORK_DIR}/add_src.Dockerfile" | wc -l)" -eq 1 ]
  [ "$(_forbidden_copy_sources "${WORK_DIR}/add_overlay.Dockerfile" | wc -l)" -eq 1 ]
  [ "$(_forbidden_copy_sources "${WORK_DIR}/dot_src.Dockerfile" | wc -l)" -eq 1 ]

  # owv#191: instruction keywords are case-insensitive in Docker; lowercase
  # `copy`/`add` and a lowercase `from ... as ctx-listing` must behave the same.
  printf '%s\n' 'copy ./src/a /app/' > "${WORK_DIR}/lower_copy.Dockerfile"
  printf '%s\n' 'add overlay/a /app/' > "${WORK_DIR}/lower_add.Dockerfile"
  printf '%s\n' 'from busybox as ctx-listing' 'copy . /ctx' \
    > "${WORK_DIR}/lower_stage.Dockerfile"
  printf '%s\n' 'from x as b' 'copy . /z' > "${WORK_DIR}/lower_normal.Dockerfile"
  [ "$(_forbidden_copy_sources "${WORK_DIR}/lower_copy.Dockerfile" | wc -l)" -eq 1 ]
  [ "$(_forbidden_copy_sources "${WORK_DIR}/lower_add.Dockerfile" | wc -l)" -eq 1 ]
  [ -z "$(_forbidden_copy_sources "${WORK_DIR}/lower_stage.Dockerfile")" ]
  [ "$(_forbidden_copy_sources "${WORK_DIR}/lower_normal.Dockerfile" | wc -l)" -eq 1 ]

  # owv#191: JSON-array form is an equivalent spelling; legal array form passes.
  printf '%s\n' 'COPY ["src/", "/app/"]' > "${WORK_DIR}/json_src.Dockerfile"
  printf '%s\n' 'COPY ["package.json", "/app/"]' > "${WORK_DIR}/json_ok.Dockerfile"
  [ "$(_forbidden_copy_sources "${WORK_DIR}/json_src.Dockerfile" | wc -l)" -eq 1 ]
  [ -z "$(_forbidden_copy_sources "${WORK_DIR}/json_ok.Dockerfile")" ]

  # owv#191: whole-context `COPY . /app` contains src/ and overlay/; the only
  # exemption is the documented non-shipping `ctx-listing` stage, keyed by
  # stage name. `--from=` copies are never flagged.
  printf '%s\n' 'COPY . /app' > "${WORK_DIR}/ctx_all.Dockerfile"
  printf '%s\n' 'FROM x AS b' 'COPY --from=b . /x' > "${WORK_DIR}/ctx_from.Dockerfile"
  printf '%s\n' 'FROM busybox AS ctx-listing' 'COPY . /ctx' \
    > "${WORK_DIR}/ctx_listing.Dockerfile"
  printf '%s\n' 'FROM x AS b' 'COPY . /z' > "${WORK_DIR}/ctx_normal.Dockerfile"
  [ "$(_forbidden_copy_sources "${WORK_DIR}/ctx_all.Dockerfile" | wc -l)" -eq 1 ]
  [ -z "$(_forbidden_copy_sources "${WORK_DIR}/ctx_from.Dockerfile")" ]
  [ -z "$(_forbidden_copy_sources "${WORK_DIR}/ctx_listing.Dockerfile")" ]
  [ "$(_forbidden_copy_sources "${WORK_DIR}/ctx_normal.Dockerfile" | wc -l)" -eq 1 ]

  # owv#191: npm verb aliases (`i`, `add`) and blank runs are equivalent
  # spellings of an unpinned install; one match per line (hand-counted).
  printf '%s\n' 'RUN npm i' > "${WORK_DIR}/npm_i.Dockerfile"
  printf '%s\n' 'RUN npm  install' > "${WORK_DIR}/npm_sp.Dockerfile"
  printf '%s\n' 'RUN npm add x' > "${WORK_DIR}/npm_add.Dockerfile"
  printf '%s\n' 'RUN npm ci' 'RUN npm install --global foo@1.2.3' \
    > "${WORK_DIR}/npm_ok.Dockerfile"
  [ "$(_unpinned_npm_install "${WORK_DIR}/npm_i.Dockerfile" | wc -l)" -eq 1 ]
  [ "$(_unpinned_npm_install "${WORK_DIR}/npm_sp.Dockerfile" | wc -l)" -eq 1 ]
  [ "$(_unpinned_npm_install "${WORK_DIR}/npm_add.Dockerfile" | wc -l)" -eq 1 ]
  [ -z "$(_unpinned_npm_install "${WORK_DIR}/npm_ok.Dockerfile")" ]

  run _forbidden_copy_sources "${DOCKERFILE}"
  [ -z "${output}" ] || { echo "forbidden COPY sources: ${output}" >&2; false; }

  run _unpinned_npm_install "${DOCKERFILE}"
  [ -z "${output}" ] || { echo "unpinned npm install: ${output}" >&2; false; }
}

# File-level check of the build context (top-level entries, listed by the
# ctx-listing stage): the gitlink checkout `src`, `overlay/` and `.gitmodules`
# must be gone. Spellings differ (file vs dir), so match by exact entry name.
@test "build context has no src submodule checkout, overlay/ or .gitmodules" {
  local listing="/lint/ctx-top-level.txt"
  [ -s "${listing}" ]
  # Self-check: the listing is a real top-level listing (anchors present).
  grep -qx "Dockerfile" "${listing}"
  grep -qx "packages" "${listing}"
  run grep -xE 'src|overlay|\.gitmodules' "${listing}"
  [ -z "${output}" ] || { echo "leftover context entries: ${output}" >&2; false; }
}
