#!/usr/bin/env bats

ENTRYPOINT_CMD="$(awk '
  /^FROM / { in_devel = ($NF == "devel") }
  in_devel && /^ENTRYPOINT / { print; exit }
' /lint/Dockerfile | sed -E 's/^ENTRYPOINT \["([^"]+)".*/\1/')"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

teardown() {
  sudo rm -rf /etc/host.yaml 2>/dev/null || true
}

@test "a mounted /etc/host.yaml fails startup and points to SIGNALING_SERVER (owv#321)" {
  local fixture
  for fixture in file directory; do
    sudo rm -rf /etc/host.yaml
    if [[ "${fixture}" == file ]]; then
      printf 'network:\n  public_ip: "192.0.2.20"\n' | sudo tee /etc/host.yaml >/dev/null
    else
      sudo mkdir /etc/host.yaml
    fi

    SIGNALING_SERVER=192.0.2.10 run "${ENTRYPOINT_CMD}" true
    assert_failure
    assert_output --partial "SIGNALING_SERVER"
    assert_output --partial "/etc/host.yaml"
  done
}
