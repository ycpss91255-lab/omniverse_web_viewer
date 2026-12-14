#!/usr/bin/env bats

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

teardown() {
  local stub
  for stub in entrypoint Xvfb; do
    if [ -s "${BATS_TEST_TMPDIR}/${stub}.pid" ]; then
      kill "$(<"${BATS_TEST_TMPDIR}/${stub}.pid")" 2>/dev/null || true
    fi
  done
}

@test "tier_b_runner: headed Playwright runs first under Xvfb, then headless runs" {
  local stub_dir="${BATS_TEST_TMPDIR}/bin"
  local transcript="${BATS_TEST_TMPDIR}/transcript"
  mkdir -p "${stub_dir}"
  : > "${transcript}"

  cat > "${stub_dir}/entrypoint" <<'STUB'
#!/usr/bin/env bash
printf 'entrypoint %s\n' "$*" >> "${RUNNER_STUB_DIR}/transcript"
printf '%s\n' "$$" > "${RUNNER_STUB_DIR}/entrypoint.pid"
exec sleep 300 >/dev/null 2>&1 3>&-
STUB

  cat > "${stub_dir}/curl" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB

  cat > "${stub_dir}/Xvfb" <<'STUB'
#!/usr/bin/env bash
printf 'Xvfb %s\n' "$*" >> "${RUNNER_STUB_DIR}/transcript"
printf '%s\n' "$$" > "${RUNNER_STUB_DIR}/Xvfb.pid"
while [ "$#" -gt 0 ]; do
  if [ "$1" = -displayfd ]; then
    fd="${2:?}"
    printf '99\n' >&"${fd}" || exit 1
    exec {fd}>&-
    exec sleep 300 >/dev/null 2>&1 3>&-
  fi
  shift
done
exit 1
STUB

  cat > "${stub_dir}/npx" <<'STUB'
#!/usr/bin/env bash
for arg; do
  case "${arg}" in
    --project=*) project="${arg#--project=}" ;;
  esac
done
printf 'npx start project=%s DISPLAY=%s\n' "${project:?}" "${DISPLAY-}" >> "${RUNNER_STUB_DIR}/transcript"
printf 'npx end project=%s\n' "${project}" >> "${RUNNER_STUB_DIR}/transcript"
STUB

  chmod +x "${stub_dir}/"{entrypoint,curl,Xvfb,npx}
  run env PATH="${stub_dir}:${PATH}" RUNNER_STUB_DIR="${BATS_TEST_TMPDIR}" \
    SIGNALING_SERVER=127.0.0.1 SIGNALING_PORT=49100 SERVE_PORT=5999 \
    OWV_ARTIFACT_DIR="${BATS_TEST_TMPDIR}/art" OWV_ENTRYPOINT="${stub_dir}/entrypoint" \
    bash /tierb/test/e2e/run-tier-b.sh
  assert_success

  run grep -E '^(Xvfb|npx)' "${transcript}"
  assert_success
  [ "${#lines[@]}" -eq 5 ]
  [[ "${lines[0]}" == "Xvfb "* ]]
  [[ " ${lines[0]} " == *" -displayfd "* ]]
  [[ " ${lines[0]} " == *" -nolisten tcp "* ]]
  [ "${lines[1]}" = "npx start project=chromium-tier-b-headed DISPLAY=:99" ]
  [ "${lines[2]}" = "npx end project=chromium-tier-b-headed" ]
  [[ "${lines[3]}" == "npx start project=chromium-tier-b DISPLAY="* ]]
  [ "${lines[4]}" = "npx end project=chromium-tier-b" ]

  local stub
  for stub in entrypoint Xvfb; do
    [ -s "${BATS_TEST_TMPDIR}/${stub}.pid" ]
    run kill -0 "$(<"${BATS_TEST_TMPDIR}/${stub}.pid")"
    assert_failure
  done
}

@test "tier_b_runner: TERM during the headed run stops Xvfb, serve and Playwright and skips headless" {
  local stub_dir="${BATS_TEST_TMPDIR}/bin"
  local transcript="${BATS_TEST_TMPDIR}/transcript"
  mkdir -p "${stub_dir}"
  : > "${transcript}"

  cat > "${stub_dir}/entrypoint" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$$" > "${RUNNER_STUB_DIR}/entrypoint.pid"
exec sleep 300 >/dev/null 2>&1 3>&-
STUB

  cat > "${stub_dir}/curl" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB

  cat > "${stub_dir}/Xvfb" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$$" > "${RUNNER_STUB_DIR}/Xvfb.pid"
while [ "$#" -gt 0 ]; do
  if [ "$1" = -displayfd ]; then
    fd="${2:?}"
    printf '99\n' >&"${fd}" || exit 1
    exec {fd}>&-
    exec sleep 300 >/dev/null 2>&1 3>&-
  fi
  shift
done
exit 1
STUB

  cat > "${stub_dir}/npx" <<'STUB'
#!/usr/bin/env bash
for arg; do
  case "${arg}" in
    --project=*) project="${arg#--project=}" ;;
  esac
done
printf 'npx start project=%s\n' "${project:?}" >> "${RUNNER_STUB_DIR}/transcript"
printf '%s\n' "$$" > "${RUNNER_STUB_DIR}/npx.pid"
exec sleep 300 >/dev/null 2>&1 3>&-
STUB

  chmod +x "${stub_dir}/"{entrypoint,curl,Xvfb,npx}
  env PATH="${stub_dir}:${PATH}" RUNNER_STUB_DIR="${BATS_TEST_TMPDIR}" \
    SIGNALING_SERVER=127.0.0.1 SIGNALING_PORT=49100 SERVE_PORT=5999 \
    OWV_ARTIFACT_DIR="${BATS_TEST_TMPDIR}/art" OWV_ENTRYPOINT="${stub_dir}/entrypoint" \
    bash /tierb/test/e2e/run-tier-b.sh >/dev/null 2>&1 3>&- &
  local runner_pid="$!"

  local attempt
  for attempt in $(seq 1 100); do
    grep -q 'npx start project=chromium-tier-b-headed' "${transcript}" && break
    sleep 0.1
  done
  grep -q 'npx start project=chromium-tier-b-headed' "${transcript}"

  kill -TERM "${runner_pid}"
  local runner_rc=0
  wait "${runner_pid}" || runner_rc=$?
  [ "${runner_rc}" -ne 0 ]

  sleep 0.5
  local stub
  for stub in entrypoint Xvfb npx; do
    [ -s "${BATS_TEST_TMPDIR}/${stub}.pid" ]
    run kill -0 "$(<"${BATS_TEST_TMPDIR}/${stub}.pid")"
    assert_failure
  done

  run grep -c 'npx start project=chromium-tier-b$' "${transcript}"
  [ "${output}" = "0" ]
}

@test "tier_b_runner: Xvfb dying during the headed run does not hang and the headless gate still runs" {
  local stub_dir="${BATS_TEST_TMPDIR}/bin"
  local transcript="${BATS_TEST_TMPDIR}/transcript"
  mkdir -p "${stub_dir}"
  : > "${transcript}"

  cat > "${stub_dir}/entrypoint" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$$" > "${RUNNER_STUB_DIR}/entrypoint.pid"
exec sleep 300 >/dev/null 2>&1 3>&-
STUB

  cat > "${stub_dir}/curl" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB

  cat > "${stub_dir}/Xvfb" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$$" > "${RUNNER_STUB_DIR}/Xvfb.pid"
while [ "$#" -gt 0 ]; do
  if [ "$1" = -displayfd ]; then
    fd="${2:?}"
    printf '99\n' >&"${fd}" || exit 1
    exec {fd}>&-
    exec sleep 300 >/dev/null 2>&1 3>&-
  fi
  shift
done
exit 1
STUB

  cat > "${stub_dir}/npx" <<'STUB'
#!/usr/bin/env bash
for arg; do
  case "${arg}" in
    --project=*) project="${arg#--project=}" ;;
  esac
done
printf 'npx start project=%s\n' "${project:?}" >> "${RUNNER_STUB_DIR}/transcript"
if [ "${project}" = chromium-tier-b-headed ]; then
  printf '%s\n' "$$" > "${RUNNER_STUB_DIR}/npx.pid"
  exec sleep 300 >/dev/null 2>&1 3>&-
fi
exit 0
STUB

  chmod +x "${stub_dir}/"{entrypoint,curl,Xvfb,npx}
  env PATH="${stub_dir}:${PATH}" RUNNER_STUB_DIR="${BATS_TEST_TMPDIR}" \
    SIGNALING_SERVER=127.0.0.1 SIGNALING_PORT=49100 SERVE_PORT=5999 \
    OWV_ARTIFACT_DIR="${BATS_TEST_TMPDIR}/art" OWV_ENTRYPOINT="${stub_dir}/entrypoint" \
    bash /tierb/test/e2e/run-tier-b.sh >/dev/null 2>&1 3>&- &
  local runner_pid="$!"

  local attempt
  for attempt in $(seq 1 100); do
    grep -q 'npx start project=chromium-tier-b-headed' "${transcript}" && break
    sleep 0.1
  done
  grep -q 'npx start project=chromium-tier-b-headed' "${transcript}"

  kill -KILL "$(<"${BATS_TEST_TMPDIR}/Xvfb.pid")"

  for attempt in $(seq 1 150); do
    kill -0 "${runner_pid}" 2>/dev/null || break
    sleep 0.1
  done
  if kill -0 "${runner_pid}" 2>/dev/null; then
    kill -KILL "${runner_pid}" 2>/dev/null || true
    kill -KILL "$(<"${BATS_TEST_TMPDIR}/npx.pid")" 2>/dev/null || true
    kill -KILL "$(<"${BATS_TEST_TMPDIR}/entrypoint.pid")" 2>/dev/null || true
    false
  fi
  local runner_rc=0
  wait "${runner_pid}" || runner_rc=$?
  [ "${runner_rc}" -eq 0 ]

  run grep -c 'npx start project=chromium-tier-b$' "${transcript}"
  [ "${output}" = "1" ]
  run kill -0 "$(<"${BATS_TEST_TMPDIR}/npx.pid")"
  assert_failure
}

@test "tier_b_runner: waits OWV_HEADED_SETTLE_SECONDS after the headed run before starting headless" {
  local stub_dir="${BATS_TEST_TMPDIR}/bin"
  mkdir -p "${stub_dir}"

  cat > "${stub_dir}/entrypoint" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$$" > "${RUNNER_STUB_DIR}/entrypoint.pid"
exec sleep 300 >/dev/null 2>&1 3>&-
STUB

  cat > "${stub_dir}/curl" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB

  cat > "${stub_dir}/Xvfb" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$$" > "${RUNNER_STUB_DIR}/Xvfb.pid"
while [ "$#" -gt 0 ]; do
  if [ "$1" = -displayfd ]; then
    fd="${2:?}"
    printf '99\n' >&"${fd}" || exit 1
    exec {fd}>&-
    exec sleep 300 >/dev/null 2>&1 3>&-
  fi
  shift
done
exit 1
STUB

  cat > "${stub_dir}/npx" <<'STUB'
#!/usr/bin/env bash
for arg; do
  case "${arg}" in
    --project=*) project="${arg#--project=}" ;;
  esac
done
case "${project:?}" in
  chromium-tier-b-headed) date +%s%N > "${RUNNER_STUB_DIR}/headed.end" ;;
  chromium-tier-b) date +%s%N > "${RUNNER_STUB_DIR}/headless.start" ;;
esac
STUB

  chmod +x "${stub_dir}/"{entrypoint,curl,Xvfb,npx}
  run env PATH="${stub_dir}:${PATH}" RUNNER_STUB_DIR="${BATS_TEST_TMPDIR}" \
    SIGNALING_SERVER=127.0.0.1 SIGNALING_PORT=49100 SERVE_PORT=5999 \
    OWV_HEADED_SETTLE_SECONDS=2 \
    OWV_ARTIFACT_DIR="${BATS_TEST_TMPDIR}/art" OWV_ENTRYPOINT="${stub_dir}/entrypoint" \
    bash /tierb/test/e2e/run-tier-b.sh
  assert_success

  local gap_ms=$(( ($(<"${BATS_TEST_TMPDIR}/headless.start") - $(<"${BATS_TEST_TMPDIR}/headed.end")) / 1000000 ))
  [ "${gap_ms}" -ge 2000 ]
  [ "${gap_ms}" -lt 6000 ]
}

@test "tier_b_runner: OWV_XVFB_SCREEN sets the Xvfb screen and is handed to the headed Playwright run" {
  local stub_dir="${BATS_TEST_TMPDIR}/bin"
  local transcript="${BATS_TEST_TMPDIR}/transcript"
  mkdir -p "${stub_dir}"
  : > "${transcript}"

  cat > "${stub_dir}/entrypoint" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$$" > "${RUNNER_STUB_DIR}/entrypoint.pid"
exec sleep 300 >/dev/null 2>&1 3>&-
STUB

  cat > "${stub_dir}/curl" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB

  cat > "${stub_dir}/Xvfb" <<'STUB'
#!/usr/bin/env bash
printf 'Xvfb %s\n' "$*" >> "${RUNNER_STUB_DIR}/transcript"
printf '%s\n' "$$" > "${RUNNER_STUB_DIR}/Xvfb.pid"
while [ "$#" -gt 0 ]; do
  if [ "$1" = -displayfd ]; then
    fd="${2:?}"
    printf '99\n' >&"${fd}" || exit 1
    exec {fd}>&-
    exec sleep 300 >/dev/null 2>&1 3>&-
  fi
  shift
done
exit 1
STUB

  cat > "${stub_dir}/npx" <<'STUB'
#!/usr/bin/env bash
for arg; do
  case "${arg}" in
    --project=*) project="${arg#--project=}" ;;
  esac
done
printf 'npx project=%s OWV_XVFB_SCREEN=%s\n' "${project:?}" "${OWV_XVFB_SCREEN-}" >> "${RUNNER_STUB_DIR}/transcript"
STUB

  chmod +x "${stub_dir}/"{entrypoint,curl,Xvfb,npx}
  run env PATH="${stub_dir}:${PATH}" RUNNER_STUB_DIR="${BATS_TEST_TMPDIR}" \
    SIGNALING_SERVER=127.0.0.1 SIGNALING_PORT=49100 SERVE_PORT=5999 \
    OWV_HEADED_SETTLE_SECONDS=0 OWV_XVFB_SCREEN=1024x768 \
    OWV_ARTIFACT_DIR="${BATS_TEST_TMPDIR}/art" OWV_ENTRYPOINT="${stub_dir}/entrypoint" \
    bash /tierb/test/e2e/run-tier-b.sh
  assert_success

  run grep -E '^Xvfb ' "${transcript}"
  assert_success
  [[ "${output}" == *" -screen 0 1024x768x24"* ]]

  run grep -F 'project=chromium-tier-b-headed' "${transcript}"
  assert_success
  [ "${output}" = "npx project=chromium-tier-b-headed OWV_XVFB_SCREEN=1024x768" ]
}
