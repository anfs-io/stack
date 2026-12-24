#!/usr/bin/env bats
# anfs/nfs's hooks: the root-owned files it writes (/etc/exports on Linux; /etc/auto_nfs and a line
# in /etc/auto_master on macOS) kept as the machine had them and put back by the remove, through
# _system_sudo (core's lib/ppm/platform.sh, the real one) and `sudo -n` only. sudo, systemctl,
# exportfs and automount are fakes that log their calls; the /etc files are under a temp dir, in
# a temp HOME with every XDG directory inside. Nothing reaches root or a real service.
# Run: bats packages/nfs/tests/nfs.bats </dev/null

bats_require_minimum_version 1.5.0

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)"
  # core's: ANFS_TEST_LIB's checkout (its distro/lib/anfs), else the installed source anfs/kernel
  if [[ -n "${ANFS_TEST_LIB:-}" ]]; then PLATFORM_SH="$ANFS_TEST_LIB/../ppm/platform.sh"
  else PLATFORM_SH="${XDG_DATA_HOME:-$HOME/.local/share}/anfs/sources/anfs/kernel/distro/lib/ppm/platform.sh"; fi
  [[ -f "$PLATFORM_SH" ]] || skip "core's ppm is not at $PLATFORM_SH"
  T=$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)
  mkdir -p "$T/home/.config/nfs" "$T/state" "$T/stub" "$T/etc"
  CALLS="$T/calls"
  : > "$CALLS"
  # sudo: refuses (exit 1, logged) when $T/deny exists, and any call without -n (exit 99)
  cat > "$T/stub/sudo" <<EOF
#!/bin/bash
echo "sudo \$*" >> "$CALLS"
[[ ! -e "$T/deny" ]] || exit 1
[[ "\$1" == -n ]] || { echo "BARE sudo \$*" >> "$CALLS"; exit 99; }
shift
exec "\$@"
EOF
  # systemctl: is-enabled answers from $T/enabled
  cat > "$T/stub/systemctl" <<EOF
#!/bin/bash
echo "systemctl \$*" >> "$CALLS"
[[ "\$1" != is-enabled ]] || [[ -e "$T/enabled" ]]
EOF
  for f in exportfs automount; do
    printf '#!/bin/bash\necho "%s $*" >> "%s"\n' "$f" "$CALLS" > "$T/stub/$f"
  done
  chmod +x "$T/stub/"*
  EXPORTS="$T/etc/exports" AUTO_NFS="$T/etc/auto_nfs" MASTER="$T/etc/auto_master"
  RECORD="$T/state/nfs/record"
}

# hook <function>...: bash with core's platform.sh and install.sh sourced, the /etc files under $T,
# the fakes first on PATH (checked: the sudo found is the fake), no terminal (ANFS_RPC)
hook() {
  env -i PATH="$T/stub:/usr/bin:/bin" HOME="$T/home" XDG_STATE_HOME="$T/state" \
    XDG_CONFIG_HOME="$T/home/.config" ANFS_RPC=1 T="$T" "$BASH" -c '
      [[ "$(command -v sudo)" == "$T/stub/sudo" ]] || { echo "not the fake sudo: $(command -v sudo)"; exit 98; }
      user_message() { printf "msg %b\n" "$*"; }
      ppm_fail() { printf "fail %b\n" "$*"; }
      source "$1"; source "$2/install.sh"; shift 2
      NFS_EXPORTS="$T/etc/exports" NFS_AUTO_NFS="$T/etc/auto_nfs" NFS_AUTO_MASTER="$T/etc/auto_master"
      for f; do "$f" || exit; done' _ "$PLATFORM_SH" "$PKG" "$@" </dev/null
}

no_bare_sudo() { ! grep -q '^BARE' "$CALLS"; }

@test "linux: the machine's /etc/exports kept as .pre-ppm, the exports applied; remove puts it back" {
  echo '# the distro' > "$EXPORTS"
  echo '/srv/a  10.0.0.0/8(ro)' > "$T/home/.config/nfs/exports.local"
  run hook install_linux
  [ "$status" -eq 0 ]
  cmp "$EXPORTS" "$T/home/.config/nfs/exports.local"
  [ "$(cat "$EXPORTS.pre-ppm")" = '# the distro' ]
  grep -qx 'exportfs -ra' "$CALLS"
  grep -qx 'systemctl enable nfs-kernel-server' "$CALLS"
  grep -qx 'systemctl start nfs-kernel-server' "$CALLS"
  [ "$(cat "$RECORD")" = "exports-backup
service-enabled" ]
  no_bare_sudo
  run hook remove_linux
  [ "$status" -eq 0 ]
  [ "$(cat "$EXPORTS")" = '# the distro' ]
  [ ! -e "$EXPORTS.pre-ppm" ]
  grep -qx 'systemctl disable --now nfs-kernel-server' "$CALLS"
  [ ! -e "$T/state/nfs" ]
  no_bare_sudo
}

@test "linux: an install over an install keeps the first original" {
  echo '# the distro' > "$EXPORTS"
  echo '/srv/a  *(ro)' > "$T/home/.config/nfs/exports.local"
  hook install_linux
  echo '/srv/b  *(ro)' > "$T/home/.config/nfs/exports.local"
  hook install_linux
  [ "$(cat "$EXPORTS")" = '/srv/b  *(ro)' ]
  [ "$(cat "$EXPORTS.pre-ppm")" = '# the distro' ]
  hook remove_linux
  [ "$(cat "$EXPORTS")" = '# the distro' ]
}

@test "linux: no /etc/exports before goes again; a service enabled before stays enabled" {
  touch "$T/enabled"
  echo '/srv/a  *(ro)' > "$T/home/.config/nfs/exports.local"
  hook install_linux
  [ "$(cat "$RECORD")" = exports-created ]
  ! grep -q 'systemctl enable' "$CALLS"
  hook remove_linux
  [ ! -e "$EXPORTS" ]
  ! grep -q 'systemctl disable' "$CALLS"
  grep -qx 'exportfs -ra' "$CALLS"
}

@test "linux: sudo with nobody to answer: exit 77 (needs a terminal), the commands said, nothing written" {
  touch "$T/deny"
  echo '# the distro' > "$EXPORTS"
  echo '/srv/a  *(ro)' > "$T/home/.config/nfs/exports.local"
  run hook install_linux
  [ "$status" -eq 77 ]
  [[ "$output" == *"sudo cp $T/home/.config/nfs/exports.local $T/etc/exports"* ]]
  [ "$(cat "$EXPORTS")" = '# the distro' ]
  [ ! -e "$EXPORTS.pre-ppm" ]
  [ ! -e "$RECORD" ]
}

@test "linux: no exports.local: it says so and names the example the package ships" {
  run hook install_linux
  [ "$status" -eq 0 ]
  [[ "$output" == *"See $T/home/.config/nfs/exports.example for format."* ]]
  [ -f "$PKG/home/.config/nfs/exports.example" ]
  [ ! -e "$EXPORTS" ]
}

@test "no record (installed before there was one): remove touches nothing" {
  echo 'mine' > "$EXPORTS"
  echo 'mine' > "$AUTO_NFS"
  run hook remove_linux remove_macos
  [ "$status" -eq 0 ]
  [ "$(cat "$EXPORTS")" = mine ]
  [ "$(cat "$AUTO_NFS")" = mine ]
  [ ! -s "$CALLS" ]
}

@test "macos: the map placed, the auto_master line added, mount points made; remove takes back both" {
  printf '#\n/-  -static\n' > "$MASTER"
  cp "$MASTER" "$T/master.orig"
  printf '# mine\n%s  -nfs,ro  s:/srv/a\n' "$T/mnt/a" > "$T/home/.config/nfs/mounts.local"
  run hook install_macos
  [ "$status" -eq 0 ]
  cmp "$AUTO_NFS" "$T/home/.config/nfs/mounts.local"
  [ "$(tail -n 1 "$MASTER")" = '/-  auto_nfs' ]
  [ -d "$T/mnt/a" ]
  grep -qx 'automount -vc' "$CALLS"
  [ "$(cat "$RECORD")" = "auto_nfs-created
master-added" ]
  no_bare_sudo
  run hook remove_macos
  [ "$status" -eq 0 ]
  [ ! -e "$AUTO_NFS" ]
  cmp "$MASTER" "$T/master.orig"
  [ -d "$T/mnt/a" ]
  [ ! -e "$T/state/nfs" ]
  no_bare_sudo
}

@test "macos: an auto_master that names auto_nfs already, and a map of the machine's, are put back as they were" {
  printf '/-  auto_nfs\n' > "$MASTER"
  echo 'theirs' > "$AUTO_NFS"
  printf '%s  -nfs,ro  s:/srv/a\n' "$T/mnt/a" > "$T/home/.config/nfs/mounts.local"
  hook install_macos
  [ "$(cat "$RECORD")" = auto_nfs-backup ]
  [ "$(cat "$MASTER")" = '/-  auto_nfs' ]
  hook remove_macos
  [ "$(cat "$AUTO_NFS")" = theirs ]
  [ "$(cat "$MASTER")" = '/-  auto_nfs' ]
}

@test "macos: no mounts.local: it fails, names the example the package ships, asks for no sudo" {
  run hook install_macos
  [ "$status" -eq 1 ]
  [[ "$output" == *"See $T/home/.config/nfs/mounts.example for format."* ]]
  [ -f "$PKG/home/.config/nfs/mounts.example" ]
  [ ! -s "$CALLS" ]
}
