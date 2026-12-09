#!/usr/bin/env bats
#
# owv#222: check app directory ownership and permissions in the devel-test image.

# Baseline probe on 2026-12-08:
# docker run --rm --entrypoint sh <devel-test image> -ec 'id; stat -c "%n %U:%G %a" /app /app/stream-only /app/stream-only/dist'
readonly APP_DIR_MODE=755

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

# why: /app must be owned by the configured image user and have the probed mode.
@test "/app has the configured image ownership and mode (owv#222)" {
  local expected="$(id -un):$(id -gn) ${APP_DIR_MODE}"

  run stat -c '%U:%G %a' /app
  assert_equal "/app: ${output}" "/app: ${expected}"
}

# why: /app/stream-only must independently match the image ownership and mode.
@test "/app/stream-only has the configured image ownership and mode (owv#222)" {
  local expected="$(id -un):$(id -gn) ${APP_DIR_MODE}"

  run stat -c '%U:%G %a' /app/stream-only
  assert_equal "/app/stream-only: ${output}" "/app/stream-only: ${expected}"
}

# why: The configured non-root user must be able to read the shipped entry page.
@test "configured non-root user can read the stream-only entry page (owv#222)" {
  local path=/app/stream-only/dist/index.html
  local uid
  uid="$(id -u 2>&1)" || {
    assert_equal "${path}: id -u failed: ${uid}" "${path}: nonzero UID"
    return 1
  }

  run test "${uid}" -ne 0
  assert_success || {
    printf '%s: expected nonzero UID, actual UID %s\n' "${path}" "${uid}" >&2
    return 1
  }

  run test -f "${path}"
  assert_success || {
    printf '%s: expected regular file, actual test -f exit status %s\n' "${path}" "${status}" >&2
    return 1
  }

  run test -r "${path}"
  assert_success || {
    printf '%s: expected readable file, actual test -r exit status %s\n' "${path}" "${status}" >&2
    return 1
  }
}
