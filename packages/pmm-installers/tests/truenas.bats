#!/usr/bin/env bats
# anfs/pmm-installers: the truenas kind (pmm's installer seam, anfs-3oay; anfs-j00a): its verbs,
# and its run against a fake of TrueNAS's installer API (tests/fake-installer.py: a WebSocket
# JSON-RPC server on 127.0.0.1), in a temp HOME with every XDG directory inside it. No VM, no
# network: ANFS_INSTALL_FORWARD is a stub that prints the fake's port.
# Run: bats packages/pmm-installers/tests/truenas.bats </dev/null

bats_require_minimum_version 1.5.0

unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)"
  local lib="${ANFS_TEST_LIB:-${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}}"
  [[ -f "$lib/bash.sh" ]] || skip "anfs's libraries are not at $lib"
  T=$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)
  mkdir -p "$T/home/.local/lib/pmm.d" "$T/home/.config/pmm/installers" "$T/fake" "$T/state" "$T/bin" "$T/py"
  # a python3 that runs in the temp HOME: a version manager's shim reads the person's config there
  local py
  for py in $(type -ap python3); do
    [[ "$py" != */shims/* ]] && "$py" -c '' 2>/dev/null && break
    py=""
  done
  [[ -n "$py" ]] || skip "no python3 outside a shim"
  ln -s "$py" "$T/py/python3"
  export PATH="$T/py:$PATH"
  ln -s "$(cd -P "$lib" && pwd -P)" "$T/home/.local/lib/anfs"
  export ANFS_LIB="$(cd -P "$T/home/.local/lib/anfs" && pwd)"
  ln -s "$PKG/home/.local/lib/pmm.d/pmm-installers" "$T/home/.local/lib/pmm.d/pmm-installers"
  ln -s "$PKG/home/.config/pmm/installers/truenas" "$T/home/.config/pmm/installers/truenas"
  KIND="$T/home/.config/pmm/installers/truenas"
  unset "${!ANFS_INSTALL_@}" "${!ANFS_IMAGE_@}" "${!FAKE_@}"
  export HOME="$T/home"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  export ANFS_LOG=off ANFS_EVENT_LOG=off
  # what pmm gives run (pmm's install.sh); the forward is the fake's port
  printf '#!/usr/bin/env bash\n[ "$1" = 8080 ] || exit 64\ncat %q\n' "$T/fake/port" > "$T/bin/forward"
  chmod +x "$T/bin/forward"
  export ANFS_INSTALL_FORWARD="$T/bin/forward" ANFS_INSTALL_STATE="$T/state" ANFS_INSTALL_TIMEOUT=120
  export ANFS_INSTALL_SERIAL_LOG="$T/install.log" ANFS_INSTALL_KIND=truenas ANFS_INSTALL_ARCH=amd64
}

teardown() {
  [[ -z "${FAKE_PID:-}" ]] || kill "$FAKE_PID" 2>/dev/null || true
}

fake() {
  python3 -I "$BATS_TEST_DIRNAME/fake-installer.py" "$T/fake" &
  FAKE_PID=$!
  for _ in $(seq 50); do [[ -f "$T/fake/port" ]] && return 0; sleep 0.1; done
  return 1
}

@test "check: nothing printed when python3 and the client are there; fingerprint: the kind and the client" {
  run "$KIND" check
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run "$KIND" fingerprint
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$KIND" ]
  [ "${lines[1]}" = "$HOME/.local/lib/pmm.d/pmm-installers/truenas.py" ]
  [ "${#lines[@]}" -eq 2 ]
  rm "$HOME/.local/lib/pmm.d/pmm-installers"
  run "$KIND" check
  [ "$status" -ne 0 ]
  [[ "$output" == *"truenas.py is missing"* ]]
  run "$KIND" nope
  [ "$status" -ne 0 ]
}

@test "run: adopt, authenticate, install on the system disk (BIOS: set_pmbr), DHCP, progress in the log, reboot" {
  fake
  run "$KIND" run
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(paste -sd' ' - < "$T/fake/calls")" = "is_adopted adopt authenticate system_info list_disks list_network_interfaces install reboot" ]
  p="$T/fake/install.json"
  [ "$(yq -p json -o json -I0 '.[0].disks' "$p")" = '["vda"]' ]
  [ "$(yq -p json -r '.[0].set_pmbr' "$p")" = true ]
  [ "$(yq -p json -r '.[0].authentication.username' "$p")" = truenas_admin ]
  [ "$(yq -p json -o json -I0 '.[0].post_install.network_interfaces' "$p")" = '[{"name":"enp0s2","ipv4_dhcp":true}]' ]
  # the password: generated, 0600, what install got, and never in the output
  pw=$(cat "$T/state/admin-password")
  [ "${#pw}" -ge 24 ]
  [ "$(yq -p json -r '.[0].authentication.password' "$p")" = "$pw" ]
  [ "$(stat -f %Lp "$T/state/admin-password" 2>/dev/null || stat -c %a "$T/state/admin-password")" = 600 ]
  [[ "$output" != *"$pw"* ]]
  # progress, once per line
  [[ "$output" == *" 50%  Installing"* ]]
  [ "$(grep -c ' 50%  Installing' <<< "$output")" -eq 1 ]
  [[ "$output" == *"TrueNAS installer 27.0.1 (BIOS); disk vda, set_pmbr True, truenas_admin, DHCP on enp0s2"* ]]
  [[ "$output" == *"rebooting"* ]]
}

@test "run: EFI is no set_pmbr; a second build keeps the password; the API is waited for" {
  echo 'kept-password-1' > "$T/state/admin-password"
  FAKE_EFI=1 FAKE_REFUSE=1 fake
  run "$KIND" run
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(yq -p json -r '.[0].set_pmbr' "$T/fake/install.json")" = false ]
  [ "$(yq -p json -r '.[0].authentication.password' "$T/fake/install.json")" = kept-password-1 ]
  [[ "$output" == *"kept from an earlier build"* ]]
  [[ "$output" != *kept-password-1* ]]
}

@test "run: an install error fails, scrubbed of the password; two disks and no vda is refused" {
  FAKE_INSTALL_ERROR=1 fake
  run "$KIND" run
  echo "$output"
  [ "$status" -eq 1 ]
  pw=$(cat "$T/state/admin-password")
  [[ "$output" == *"truenas: install: "*"<the admin password>"* ]]
  [[ "$output" != *"$pw"* ]]
  kill "$FAKE_PID"; rm -f "$T/fake/port"
  FAKE_DISKS='[{"name":"sda","removable":false},{"name":"sdb","removable":false}]' fake
  run "$KIND" run
  [ "$status" -eq 1 ]
  [[ "$output" == *"which disk is the system disk? list_disks gives ['sda', 'sdb']"* ]]
}

@test "run: no forward, or no API before the timeout, fails saying so" {
  printf '#!/bin/sh\necho "no QMP" >&2; exit 1\n' > "$T/bin/forward"
  run "$KIND" run
  [ "$status" -eq 1 ]
  [[ "$output" == *"no forward to the guest's 8080: no QMP"* ]]
  # a port nothing listens on
  printf '#!/bin/sh\necho 9\n' > "$T/bin/forward"
  ANFS_INSTALL_TIMEOUT=36 run "$KIND" run
  [ "$status" -eq 1 ]
  [[ "$output" == *"the installer's API did not answer at 127.0.0.1:9"* ]]
}
