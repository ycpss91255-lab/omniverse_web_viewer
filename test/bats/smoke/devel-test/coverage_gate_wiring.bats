#!/usr/bin/env bats
#
# Structural lock on the WIRING of the two line-coverage gates (#85).
#
# python_coverage_gate.bats proves the rcfile and the .pth hook work when
# something uses them. Nothing there proves the build USES them: delete the
# `coverage report` from devel-test's last RUN, or drop the
# COVERAGE_PROCESS_START= prefix from its bats call, and every one of those
# cases stays green while the gate is gone. The JS gate is the same: it is two
# flags in stream-core's `test` script plus the `npm -w stream-core test` call
# in the build stages, and no test read either. So this file reads them --
# /lint/Dockerfile (the Dockerfile devel-test already carries for hadolint) and
# /coverage/stream-core.package.json -- the way release_gate_workflow.bats
# reads the workflow.
#
# Every property is proved twice: the shipped files must hold it, and a copy
# with that ONE property removed must be refused, naming it. `_mutate`
# hard-fails when its sed changes nothing, so a mutation that stops applying
# because the file was reworded fails instead of passing vacuously. The
# accepting cases rewrite the shipped files into a second, equally valid
# spelling, so the checker is not just a byte match of today's text.

DOCKERFILE="/lint/Dockerfile"
PKG="/coverage/stream-core.package.json"
PY_RC="/coverage/python.coveragerc"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
  TMP="$(mktemp -d)"
}

teardown() {
  rm -rf "${TMP}"
}

# _instructions FILE STAGE -- print each instruction of build stage STAGE on
# one line: continuations joined, comment lines dropped, whitespace collapsed.
_instructions() {
  awk -v stage="$2" '
    /^FROM[[:space:]]/ && !cont { in_stage = ($NF == stage); next }
    !in_stage { next }
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*$/ && !cont { next }
    {
      buf = cont ? buf " " $0 : $0
      if ($0 ~ /\\[[:space:]]*$/) {
        sub(/\\[[:space:]]*$/, "", buf)
        cont = 1
        next
      }
      cont = 0
      gsub(/[[:space:]]+/, " ", buf)
      sub(/^ /, "", buf)
      print buf
      buf = ""
    }' "$1"
}

# _py_gate_ok DOCKERFILE -- devel-test installs the hook and the rcfile, and
# one RUN measures the bats run and then fails on `coverage report`.
_py_gate_ok() {
  local instrs cov rc run_re
  instrs="$(_instructions "$1" devel-test)"
  if [ -z "${instrs}" ]; then
    echo "py-gate: no devel-test stage in $1" >&2
    return 1
  fi
  if ! grep -qE '^COPY [^ ]*test/coverage-gate/owv_coverage\.pth /usr/lib/python3/dist-packages/[^ ]*\.pth$' <<<"${instrs}"; then
    echo "py-gate: startup hook .pth is not installed into dist-packages" >&2
    return 1
  fi
  if ! grep -qE "^COPY [^ ]*test/coverage-gate/python\.coveragerc ${PY_RC//./\\.}$" <<<"${instrs}"; then
    echo "py-gate: rcfile is not installed at ${PY_RC}" >&2
    return 1
  fi
  cov='(python3 -m coverage|coverage)'
  rc="--rcfile[= ]${PY_RC//./\\.}"
  run_re="^RUN (.* && )?COVERAGE_PROCESS_START=${PY_RC//./\\.} bats /smoke_test/? && ${cov} combine (-q )?${rc}( -q)? && ${cov} report ${rc}$"
  if ! grep -qE "${run_re}" <<<"${instrs}"; then
    echo "py-gate: no RUN measures 'bats /smoke_test/' under COVERAGE_PROCESS_START and ends in an unmasked 'coverage report'" >&2
    return 1
  fi
}

# _js_gate_ok DOCKERFILE PKG -- stream-core's test script enforces >= 90% line
# coverage over src/, both build stages run it unmasked, and runtime is built
# from the stage that runs it.
_js_gate_ok() {
  local script lines stage instrs
  script="$(node -e 'process.stdout.write(String((require(process.argv[1]).scripts || {}).test || ""))' "$2")"
  if [[ ! " ${script} " =~ \ --experimental-test-coverage\  ]]; then
    echo "js-gate: test script does not enable --experimental-test-coverage" >&2
    return 1
  fi
  if [[ ! "${script}" =~ --test-coverage-lines[=\ ]([0-9]+) ]]; then
    echo "js-gate: test script sets no --test-coverage-lines threshold" >&2
    return 1
  fi
  lines="${BASH_REMATCH[1]}"
  if [ "${lines}" -lt 90 ]; then
    echo "js-gate: --test-coverage-lines=${lines} is below 90" >&2
    return 1
  fi
  if [[ ! "${script}" =~ --test-coverage-include[=\ ]\"?src/ ]]; then
    echo "js-gate: coverage is not scoped to src/" >&2
    return 1
  fi
  if [[ "${script}" == *"--test-coverage-exclude"* ]]; then
    echo "js-gate: test script excludes files from the denominator" >&2
    return 1
  fi
  if [[ "${script}" == *"||"* || "${script}" == *";"* ]]; then
    echo "js-gate: test script can mask the node --test exit status" >&2
    return 1
  fi
  for stage in stream-only-build example; do
    instrs="$(_instructions "$1" "${stage}")"
    if ! grep -qE '^RUN (.* && )?npm (-w |--workspace[= ])stream-core (run )?test( && .*)?$' <<<"${instrs}"; then
      echo "js-gate: stage ${stage} does not run the stream-core tests unmasked" >&2
      return 1
    fi
  done
  if ! _instructions "$1" runtime | grep -qE '^COPY --from=stream-only-build '; then
    echo "js-gate: runtime is not built from stream-only-build" >&2
    return 1
  fi
}

# _mutate SRC DST SED_EXPR -- DST is SRC with SED_EXPR applied; fails when the
# expression changed nothing.
_mutate() {
  sed -E "$3" "$1" >"$2"
  if cmp -s "$1" "$2"; then
    echo "_mutate: '$3' changed nothing in $1" >&2
    return 1
  fi
}

# ---------------------------------------------------------------- Python ---

# why: 出貨的 Dockerfile 真的把 Python 關卡接上
@test "wiring: the shipped Dockerfile wires the Python coverage gate" {
  run _py_gate_ok "${DOCKERFILE}"
  assert_success
}

# why: 等價寫法要收（`coverage` 直接叫、`--rcfile <path>`、combine 不加 -q）
@test "wiring: python gate accepts an equivalent spelling of the RUN" {
  _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" \
    's#python3 -m coverage report --rcfile=/coverage/python\.coveragerc#coverage report --rcfile /coverage/python.coveragerc#; s#combine -q --rcfile=#combine --rcfile=#'
  run _py_gate_ok "${TMP}/Dockerfile"
  assert_success
}

# why: bats 沒在 COVERAGE_PROCESS_START 底下跑，子行程量不到，關卡只剩空殼
@test "wiring: python gate refuses a bats run without COVERAGE_PROCESS_START" {
  _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" \
    's#COVERAGE_PROCESS_START=/coverage/python\.coveragerc bats#bats#'
  run _py_gate_ok "${TMP}/Dockerfile"
  assert_failure
  assert_output --partial "COVERAGE_PROCESS_START"
}

# why: 拿掉 `coverage report`，量了也不會讓 build 失敗
@test "wiring: python gate refuses a RUN without coverage report" {
  _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" \
    '/python3 -m coverage report --rcfile=/d; s#(coverage combine -q --rcfile=/coverage/python\.coveragerc) && \\$#\1#'
  run _py_gate_ok "${TMP}/Dockerfile"
  assert_failure
  assert_output --partial "coverage report"
}

# why: `|| true` 把 report 的失敗吃掉
@test "wiring: python gate refuses a masked coverage report" {
  _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" \
    's#(python3 -m coverage report --rcfile=/coverage/python\.coveragerc)$#\1 || true#'
  run _py_gate_ok "${TMP}/Dockerfile"
  assert_failure
  assert_output --partial "coverage report"
}

# why: 命令列覆寫門檻（--fail-under=0）等於拿掉關卡
@test "wiring: python gate refuses a threshold override on the command line" {
  _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" \
    's#(python3 -m coverage report --rcfile=/coverage/python\.coveragerc)$#\1 --fail-under=0#'
  run _py_gate_ok "${TMP}/Dockerfile"
  assert_failure
  assert_output --partial "coverage report"
}

# why: bats 與 combine 之間用 `;`，bats 失敗也會繼續往下
@test "wiring: python gate refuses ';' between the bats run and combine" {
  _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" \
    's#(bats /smoke_test/) && \\$#\1; \\#'
  run _py_gate_ok "${TMP}/Dockerfile"
  assert_failure
  assert_output --partial "bats /smoke_test/"
}

# why: 沒裝 .pth hook，子行程不會啟動 coverage
@test "wiring: python gate refuses a stage without the startup hook" {
  _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" '/owv_coverage\.pth/d'
  run _py_gate_ok "${TMP}/Dockerfile"
  assert_failure
  assert_output --partial "startup hook"
}

# -------------------------------------------------------------------- JS ---

# why: 出貨的 package.json 與 Dockerfile 真的把 JS 關卡接上
@test "wiring: the shipped files wire the JS coverage gate" {
  run _js_gate_ok "${DOCKERFILE}" "${PKG}"
  assert_success
}

# why: 等價寫法要收（`--test-coverage-lines 95`、`npm --workspace=stream-core test`）
@test "wiring: js gate accepts an equivalent spelling of flag and call" {
  _mutate "${PKG}" "${TMP}/package.json" 's#--test-coverage-lines=90#--test-coverage-lines 95#'
  _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" 's#npm -w stream-core test#npm --workspace=stream-core test#'
  run _js_gate_ok "${TMP}/Dockerfile" "${TMP}/package.json"
  assert_success
}

# why: 沒有門檻旗標，coverage 只印表不擋 build
@test "wiring: js gate refuses a test script without --test-coverage-lines" {
  _mutate "${PKG}" "${TMP}/package.json" 's# --test-coverage-lines=[0-9]+##'
  run _js_gate_ok "${DOCKERFILE}" "${TMP}/package.json"
  assert_failure
  assert_output --partial "--test-coverage-lines"
}

# why: 門檻被調低
@test "wiring: js gate refuses a threshold below 90" {
  _mutate "${PKG}" "${TMP}/package.json" 's#--test-coverage-lines=90#--test-coverage-lines=89#'
  run _js_gate_ok "${DOCKERFILE}" "${TMP}/package.json"
  assert_failure
  assert_output --partial "below 90"
}

# why: 沒開 coverage，門檻旗標不會生效
@test "wiring: js gate refuses a test script without --experimental-test-coverage" {
  _mutate "${PKG}" "${TMP}/package.json" 's# --experimental-test-coverage##'
  run _js_gate_ok "${DOCKERFILE}" "${TMP}/package.json"
  assert_failure
  assert_output --partial "--experimental-test-coverage"
}

# why: 用 exclude 把檔案移出分母
@test "wiring: js gate refuses an exclude that shrinks the denominator" {
  _mutate "${PKG}" "${TMP}/package.json" 's#--test-coverage-lines=90#--test-coverage-lines=90 --test-coverage-exclude=\\"src/connectStream.js\\"#'
  run _js_gate_ok "${DOCKERFILE}" "${TMP}/package.json"
  assert_failure
  assert_output --partial "denominator"
}

# why: package script 自己把失敗吃掉
@test "wiring: js gate refuses a test script that masks its exit status" {
  _mutate "${PKG}" "${TMP}/package.json" 's#(\\"test/\*\.test\.js\\")#\1 || true#'
  run _js_gate_ok "${DOCKERFILE}" "${TMP}/package.json"
  assert_failure
  assert_output --partial "mask"
}

# why: stream-only-build 不跑 stream-core 測試，出貨的 bundle 不受關卡管
@test "wiring: js gate refuses stream-only-build without the stream-core tests" {
  _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" '/^    npm -w stream-core test && \\$/{x;s/^/x/;/^x$/{x;d};x}'
  run _js_gate_ok "${TMP}/Dockerfile" "${PKG}"
  assert_failure
  assert_output --partial "stream-only-build"
}

# why: example stage 也跑同一份 stream-core 測試，拿掉一樣要擋
@test "wiring: js gate refuses an example stage without the stream-core tests" {
  _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" '/^    npm -w stream-core test && \\$/{x;s/^/x/;/^xx$/{x;d};x}'
  run _js_gate_ok "${TMP}/Dockerfile" "${PKG}"
  assert_failure
  assert_output --partial "example"
}

# why: `|| true` 把 stream-core 測試的失敗吃掉
@test "wiring: js gate refuses a masked stream-core test call" {
  _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" 's#npm -w stream-core test && #npm -w stream-core test || true \&\& #'
  run _js_gate_ok "${TMP}/Dockerfile" "${PKG}"
  assert_failure
  assert_output --partial "unmasked"
}

_ss_gate_ok() {
  local instrs runs run lines path_re=' ([^ ]*/)?test/static-server\.test\.mjs'
  instrs="$(_instructions "$1" devel-test)"
  if [ -z "${instrs}" ]; then
    echo "ss-gate: no devel-test stage in $1" >&2
    return 1
  fi
  instrs="$(sed -E '/^RUN \[ *"[^"\\, ]+"( *, *"[^"\\, ]+")* *\] *$/ {
    s/^RUN \[ *"/RUN /
    s/" *, *"/ /g
    s/" *\] *$//
  }' <<<"${instrs}")"
  if ! runs="$(grep -E '^RUN (cd /static-server && )?node --test ' <<<"${instrs}" |
    grep -E ' --experimental-test-coverage( |$)' |
    grep -E "${path_re}( |;|$)")"; then
    echo "ss-gate: no RUN executes test/static-server.test.mjs under --experimental-test-coverage" >&2
    return 1
  fi
  if grep -qEv "${path_re} *$" <<<"${runs}"; then
    echo "ss-gate: static server coverage RUN masks its exit status" >&2
    return 1
  fi
  while IFS= read -r run; do
    lines="$(grep -oE ' --test-coverage-lines[= ][^ ]*' <<<"${run}")"
    if grep -qE ' --test-coverage-exclude[= ]' <<<"${run}"; then
      echo "ss-gate: static server coverage RUN excludes files from the coverage denominator" >&2
      return 1
    fi
    if [[ ! "${lines}" =~ ^\ --test-coverage-lines[=\ ]0*(9[0-9]|[1-9][0-9]{2,})$ ]]; then
      echo "ss-gate: static server coverage threshold below 90 (or missing)" >&2
      return 1
    fi
    if ! grep -qE ' --test-coverage-include[= ]script/static-server\.mjs( |$)' <<<"${run}"; then
      echo "ss-gate: static server coverage RUN does not include script/static-server.mjs" >&2
      return 1
    fi
  done <<<"${runs}"
}

_ss_copy_ok() {
  local instrs
  instrs="$(_instructions "$1" devel-test)"
  if ! sed -nE '/^COPY / {
    s/^COPY (--[[:alnum:]-]+=[^ ]+ +)*/COPY /
    /^COPY \[ *"[^"\\, ]+"( *, *"[^"\\, ]+")+ *\] *$/ {
      s/^COPY \[ *"/COPY /
      s/" *, *"/ /g
      s/" *\] *$//
    }
    p
  }' <<<"${instrs}" | awk '
    $NF ~ /^\/static-server\/script(\/|$)/ {
      for (i = 2; i < NF; i++) {
        if ($i != "script/static-server.mjs") exit 1
        count++
      }
    }
    END { if (count != 1) exit 1 }
  '; then
    echo "ss-copy: expected exactly one literal script/static-server.mjs source for /static-server/script/" >&2
    return 1
  fi
}

@test "wiring: static server module is copied by literal path" {
  local copy
  local copy_re='^COPY script/static-server\.mjs /static-server/script/$'
  run _ss_copy_ok "${DOCKERFILE}"
  assert_success

  for copy in \
    'COPY script/static-server.mjs* /static-server/script/' \
    'COPY script/static-server.m?s /static-server/script/' \
    'COPY script/*.mjs /static-server/script/' \
    'COPY ["script/static-server.mjs*", "/static-server/script/"]' \
    'COPY --chown=1000:1000 script/static-server.mjs script/*.mjs /static-server/script/'; do
    _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" "s#${copy_re}#${copy}#"
    run _ss_copy_ok "${TMP}/Dockerfile"
    assert_failure
    assert_output --partial "literal"
  done

  for copy in \
    'COPY ["script/static-server.mjs", "/static-server/script/"]' \
    'COPY --chown=1000:1000 --from=source ["script/static-server.mjs", "/static-server/script/"]'; do
    _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" "s#${copy_re}#${copy}#"
    run _ss_copy_ok "${TMP}/Dockerfile"
    assert_success
  done
}

@test "wiring: static server coverage RUN exists" {
  run _ss_gate_ok "${DOCKERFILE}"
  assert_success
}

@test "wiring: static server coverage refuses masking" {
  local suffix
  local -a suffixes=(' || true' '; true' ' || :' ' | cat')
  for suffix in "${suffixes[@]}"; do
    _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" \
      's#(^RUN node --test .*test/static-server\.test\.mjs)$#\1'"${suffix}"'#'
    run _ss_gate_ok "${TMP}/Dockerfile"
    assert_failure
    assert_output --partial "mask"
  done
}

@test "wiring: static server coverage refuses threshold below 90" {
  local spelling
  local -a spellings=('--test-coverage-lines=89' '--test-coverage-lines 89')
  for spelling in "${spellings[@]}"; do
    _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" \
      's#--test-coverage-lines=90#'"${spelling}"'#'
    run _ss_gate_ok "${TMP}/Dockerfile"
    assert_failure
    assert_output --partial "below 90"
  done
}

@test "wiring: static server coverage requires module include" {
  _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" 's# --test-coverage-include=script/static-server\.mjs##'
  run _ss_gate_ok "${TMP}/Dockerfile"
  assert_failure
  assert_output --partial "script/static-server.mjs"
}

@test "wiring: static server coverage refuses exclude" {
  local spelling
  local -a spellings=(
    '--test-coverage-exclude=script/static-server.mjs'
    '--test-coverage-exclude script/static-server.mjs'
    '--test-coverage-exclude=script/*.mjs'
  )
  for spelling in "${spellings[@]}"; do
    _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" \
      '/^RUN .* test\/static-server\.test\.mjs$/s# --experimental-test-coverage#& '"${spelling}"'#'
    run _ss_gate_ok "${TMP}/Dockerfile"
    assert_failure
    assert_output --partial "denominator"
  done
}

@test "wiring: static server gate accepts equivalent spellings of the RUN" {
  local expr
  local -a exprs=(
    's# --test-coverage-include=# --test-coverage-include #; s# --test-coverage-lines=# --test-coverage-lines #'
    '/^RUN node --test .* test\/static-server\.test\.mjs$/ { s#^RUN[[:space:]]+##; s#[[:space:]]+#", "#g; s#^.*$#RUN ["&"]#; }'
    '/^RUN node --test .* test\/static-server\.test\.mjs$/s# (--test-reporter=spec --test-reporter-destination=stdout) (--test-reporter=/ci/node_test_floor\.mjs --test-reporter-destination=/tmp/owv-floor-reports/static-server\.tap)# \2 \1#'
  )
  for expr in "${exprs[@]}"; do
    _mutate "${DOCKERFILE}" "${TMP}/Dockerfile" "${expr}"
    run _ss_gate_ok "${TMP}/Dockerfile"
    assert_success
  done
}
