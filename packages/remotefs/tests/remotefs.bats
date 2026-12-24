#!/usr/bin/env bats
# remotefs — offline: a temp HOME, and every program it drives is a stub on PATH. `sshfs` records
# its arguments and adds the mountpoint to $MOUNTED, which is what the stubbed mount table
# (findmnt on Linux, mount on macOS) reads; `ssh` and `df` answer as $SSH_RC and $DF_RC say.
#
#   bats packages/remotefs/tests/remotefs.bats

# not <command> [args...]: succeeds when the command fails. A bare `! command` fails a test only as
# its last line (bash's errexit ignores a negated command); a call to not fails it anywhere.
not() { ! "$@"; }

unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

setup() {
  RFS="$BATS_TEST_DIRNAME/../home/.local/bin/remotefs"
  local lib="${ANFS_TEST_LIB:-${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}}"
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" ]] || skip "anfs's libraries are not installed at $lib"
  command -v yq >/dev/null || skip "yq is not installed"
  BIN="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$BATS_TEST_TMPDIR/home/.local/lib" "$BIN"
  ln -s "$(cd "$lib" && pwd -P)" "$BATS_TEST_TMPDIR/home/.local/lib/anfs"
  export ANFS_LIB="$(cd -P "$BATS_TEST_TMPDIR/home/.local/lib/anfs" && pwd)"
  HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset REMOTEFS_CONFIG REMOTEFS_MOUNT_HOME REMOTEFS_DEFAULT_OPTIONS REMOTEFS_SSHFS ANFS_DEBUG ANFS_JSON
  unset REMOTEFS_CONFIG_HOME REMOTEFS_DATA_HOME REMOTEFS_STATE_HOME REMOTEFS_CACHE_HOME
  export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  export ANFS_LOG=off ANFS_TABLE=tsv REMOTEFS_MOUNT_TIMEOUT=2 REMOTEFS_STAT_TIMEOUT=1
  export MOUNTED="$BATS_TEST_TMPDIR/mounted" ARGV="$BATS_TEST_TMPDIR/argv" OS=Linux
  : > "$MOUNTED"; : > "$ARGV"
  CONFIG="$XDG_CONFIG_HOME/remotefs/mounts.yml"

  stub uname 'echo "$OS"'
  stub ssh 'echo "ssh $*" >> "$ARGV"; [ "${SSH_RC:-0}" = 0 ] || echo "Permission denied (publickey)." >&2; exit "${SSH_RC:-0}"'
  stub df 'exit "${DF_RC:-0}"'
  stub sshfs 'echo "sshfs $*" >> "$ARGV"
[ -z "${SSHFS_HANG:-}" ] || exec sleep 30
[ "${SSHFS_RC:-0}" = 0 ] || exit "$SSHFS_RC"
echo "$2" >> "$MOUNTED"'
  stub findmnt 'grep -qxF "$3" "$MOUNTED"'
  stub mount 'while read -r p; do echo "fuse-t:/x on $p (nfs, nodev)"; done < "$MOUNTED"'
  local un='[ "${UMOUNT_RC:-0}" = 0 ] || { echo "umount: $p: Resource busy" >&2; exit "$UMOUNT_RC"; }
echo "$0 $*" >> "$ARGV"
grep -vxF "$p" "$MOUNTED" > "$MOUNTED.tmp"; mv "$MOUNTED.tmp" "$MOUNTED"'
  stub fusermount3 'for p; do :; done'"
$un"
  stub umount 'for p; do :; done'"
$un"
  PATH="$BIN:$PATH"
  cd "$HOME"
}

# A stub on PATH: <name> <sh body>
stub() {
  printf '#!/bin/sh\n%s\n' "$2" > "$BIN/$1"
  chmod +x "$BIN/$1"
}

@test "help lists the commands, and an unknown one is a usage error" {
  run "$RFS" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Commands:"* ]]
  [[ "$output" == *"mount, up "*"Mount what is not mounted yet"* ]]
  # a summary is one line; the rest is the command's own --help
  [[ "$output" == *"add  "*"Define a mount"$'\n'* ]]
  [[ "$output" == *"cd  "*"Change to a mountpoint, mounting it first"$'\n'* ]]
  run "$RFS" mount -h
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage: remotefs mount [FLAGS] [LABEL…]"* ]]
  [[ "$output" == *"-a, --all"* ]]
  run "$RFS" bogus
  [ "$status" -eq 64 ]
}

@test "add: the label is the host, the mountpoint is <label> in XDG data (remotefs/mnt)" {
  run "$RFS" add web1
  [ "$status" -eq 0 ]
  [[ "$output" == *"Added web1: web1: at ~/.local/share/remotefs/mnt/web1"* ]]
  run "$RFS" list
  [ "$output" = "web1"$'\t'"web1:"$'\t'"~/.local/share/remotefs/mnt/web1"$'\t'"unmounted" ]
  run env -u ANFS_TABLE "$RFS" ls --json
  [ "$output" = "[{\"label\":\"web1\",\"remote\":\"web1:\",\"mountpoint\":\"$HOME/.local/share/remotefs/mnt/web1\",\"state\":\"unmounted\"}]" ]
}

@test "list takes the list flags: a pattern over LABEL, a filter, --columns" {
  "$RFS" add web1 >/dev/null
  "$RFS" add db1 db1:/srv >/dev/null
  run "$RFS" ls 'web*'
  [ "$output" = "web1"$'\t'"web1:"$'\t'"~/.local/share/remotefs/mnt/web1"$'\t'"unmounted" ]
  run "$RFS" ls --remote='*:/srv' --columns=label,state
  [ "$output" = "db1"$'\t'"unmounted" ]
  run "$RFS" ls --state=mounted
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run "$RFS" ls --sort=label --columns=label
  [ "$output" = $'db1\nweb1' ]
}

@test "~/mnt, the old default, while it is a directory and the XDG place is not there; else XDG" {
  mkdir "$HOME/mnt"
  run env -u ANFS_TABLE "$RFS" path
  [ "$output" = "$HOME/mnt" ]
  mkdir -p "$XDG_DATA_HOME/remotefs/mnt"
  run env -u ANFS_TABLE "$RFS" path
  [ "$output" = "$XDG_DATA_HOME/remotefs/mnt" ]
}

@test "REMOTEFS_MOUNT_HOME=~/remote in remotefs.local.env: the loader expands the ~" {
  mkdir -p "$XDG_CONFIG_HOME/remotefs"
  printf 'REMOTEFS_MOUNT_HOME=~/remote\n' > "$XDG_CONFIG_HOME/remotefs/remotefs.local.env"
  run "$RFS" add web1
  [ "$status" -eq 0 ]
  run env -u ANFS_TABLE "$RFS" ls --json
  [[ "$output" == *"\"mountpoint\":\"$HOME/remote/web1\""* ]]
}

@test "add: a remote, a mountpoint kept with its ~, options, no defaults" {
  run "$RFS" add web1-logs web1:/var/log "$HOME/logs" -o ro -o Port=2222 --no-defaults
  [ "$status" -eq 0 ]
  [ "$(yq -r '.web1-logs.mountpoint' "$CONFIG")" = "~/logs" ]
  run "$RFS" show web1-logs
  [ "$output" = "Name: web1-logs
Remote: web1:/var/log
Mountpoint: ~/logs
State: unmounted
Command: sshfs web1:/var/log ~/logs -o ro -o Port=2222

Options:
  - ro
  - Port=2222" ]
  # --json: the list's keys, then options, command and its words, paths whole
  run "$RFS" show web1-logs --json
  [ "$(yq -p json -o json -I0 'keys' <<< "$output")" = '["label","remote","mountpoint","state","options","command","argv"]' ]
  [ "$(yq -p json -r '.mountpoint' <<< "$output")" = "$HOME/logs" ]
  [ "$(yq -p json -r '.argv[2]' <<< "$output")" = "$HOME/logs" ]
  [ "$(yq -p json -r '.options | join(",")' <<< "$output")" = "ro,Port=2222" ]
}

@test "add refuses a label that exists, one that is not a label, a remote that is not one" {
  "$RFS" add web1
  run "$RFS" add web1
  [ "$status" -eq 73 ]
  run "$RFS" add Web/1
  [ "$status" -eq 64 ]
  run "$RFS" add web2 nocolon
  [ "$status" -eq 64 ]
}

@test "mount: checks ssh first, then sshfs with the reconnect options" {
  "$RFS" add web1 admin@web1:/srv -o Port=2222 -o ro
  run "$RFS" mount web1
  [ "$status" -eq 0 ]
  [[ "$output" == *"web1: mounted admin@web1:/srv at ~/.local/share/remotefs/mnt/web1"* ]]
  [ "$(sed -n 1p "$ARGV")" = "ssh -o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=15 -o ServerAliveCountMax=3 -o Port=2222 admin@web1 true" ]
  [ "$(sed -n 2p "$ARGV")" = "sshfs admin@web1:/srv $HOME/.local/share/remotefs/mnt/web1 -o reconnect -o ServerAliveInterval=15 -o ServerAliveCountMax=3 -o Port=2222 -o ro" ]
  run "$RFS" list
  [[ "$output" == *$'\t'"mounted" ]]
  run "$RFS" up web1
  [[ "$output" == *"already mounted"* ]]
  [ "$(grep -c '^sshfs' "$ARGV")" -eq 1 ]
}

@test "mount: a host that cannot be logged in to never reaches sshfs" {
  "$RFS" add web1
  SSH_RC=255 run "$RFS" mount web1
  [ "$status" -eq 1 ]
  [[ "$output" == *"cannot log in to web1 over ssh: Permission denied"* ]]
  not grep -q '^sshfs' "$ARGV"
  [ ! -d "$HOME/.local/share/remotefs/mnt/web1" ]
}

@test "mount: sshfs failing, or never returning, is an error and leaves no directory" {
  "$RFS" add web1
  SSHFS_RC=1 run "$RFS" mount web1
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not mount web1:"* ]]
  SSHFS_HANG=1 run "$RFS" mount web1
  [ "$status" -eq 1 ]
  [[ "$output" == *"did not finish mounting within 2s"* ]]
  [ ! -d "$HOME/.local/share/remotefs/mnt/web1" ]
}

@test "mount --all: one that fails does not stop the rest" {
  "$RFS" add web1
  "$RFS" add web2
  stub ssh 'case "$*" in *web1*) exit 255 ;; esac'
  run "$RFS" mount --all
  [ "$status" -eq 1 ]
  [[ "$output" == *"web2: mounted"* ]]
  run "$RFS" mount
  [ "$status" -eq 64 ]
}

@test "stale: mounted but not answering; mount says so, umount clears it" {
  "$RFS" add web1
  "$RFS" mount web1
  DF_RC=1 run "$RFS" list
  [[ "$output" == *$'\t'"stale" ]]
  DF_RC=1 run "$RFS" mount web1
  [ "$status" -eq 1 ]
  [[ "$output" == *"not answering"* ]]
  DF_RC=1 run "$RFS" umount web1
  [ "$status" -eq 0 ]
  run "$RFS" list
  [[ "$output" == *$'\t'"unmounted" ]]
}

@test "umount: fusermount3 on Linux, -z with --force, and the default mountpoint goes" {
  "$RFS" add web1
  "$RFS" mount web1
  UMOUNT_RC=1 run "$RFS" umount web1
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not unmount ~/.local/share/remotefs/mnt/web1: Resource busy (-f to force)"* ]]
  run "$RFS" down web1 -f
  [ "$status" -eq 0 ]
  grep -q "fusermount3 -uz $HOME/.local/share/remotefs/mnt/web1" "$ARGV"
  [ ! -d "$HOME/.local/share/remotefs/mnt/web1" ]
  run "$RFS" umount web1
  [ "$status" -eq 1 ]
  [[ "$output" == *"not mounted"* ]]
}

@test "macOS: the volume is named after the label, and umount is umount" {
  export OS=Darwin
  "$RFS" add web1
  run "$RFS" mount web1
  [ "$status" -eq 0 ]
  grep -q -- "-o volname=web1" "$ARGV"
  run "$RFS" list
  [[ "$output" == *$'\t'"mounted" ]]
  run "$RFS" umount --all
  [ "$status" -eq 0 ]
  grep -q "umount $HOME/.local/share/remotefs/mnt/web1" "$ARGV"
}

@test "remove: refused while mounted, unless forced" {
  "$RFS" add web1
  "$RFS" mount web1
  run "$RFS" remove web1
  [ "$status" -eq 1 ]
  [[ "$output" == *"is mounted"* ]]
  run "$RFS" rm -f web1
  [ "$status" -eq 0 ]
  [ ! -s "$MOUNTED" ]
  run "$RFS" path web1
  [ "$status" -eq 1 ]
}

@test "path and completion" {
  "$RFS" add web1
  "$RFS" add web1-logs web1:/var/log
  run "$RFS" path web1-logs
  [ "$output" = "$HOME/.local/share/remotefs/mnt/web1-logs" ]
  run "$RFS" __complete mount ""
  [ "$output" = "web1"$'\n'"web1-logs" ]
}

@test "path with no label is where mounts go" {
  run "$RFS" path
  [ "$output" = "$HOME/.local/share/remotefs/mnt" ]
}

@test "--json: what a command did, a result per label, and nothing else (JSON Lines)" {
  run env -u ANFS_TABLE "$RFS" add web1 --json
  [ "$output" = "{\"result\":{\"label\":\"web1\",\"remote\":\"web1:\",\"mountpoint\":\"$HOME/.local/share/remotefs/mnt/web1\"}}" ]
  "$RFS" add web2
  run "$RFS" mount --all --json
  [ "${lines[0]}" = "{\"result\":{\"label\":\"web1\",\"mountpoint\":\"$HOME/.local/share/remotefs/mnt/web1\",\"state\":\"mounted\"}}" ]
  [ "${lines[1]}" = "{\"result\":{\"label\":\"web2\",\"mountpoint\":\"$HOME/.local/share/remotefs/mnt/web2\",\"state\":\"mounted\"}}" ]
  [ "${#lines[@]}" -eq 2 ]
  run "$RFS" umount web1 --json
  [ "$output" = "{\"result\":{\"label\":\"web1\",\"mountpoint\":\"$HOME/.local/share/remotefs/mnt/web1\",\"state\":\"unmounted\"}}" ]
  run "$RFS" remove web2 -f --json
  [ "$output" = "{\"result\":{\"label\":\"web2\",\"removed\":true}}" ]
}

@test "cd: the shell function mounts and changes directory; the command alone cannot" {
  run "$RFS" cd web1
  [ "$status" -eq 1 ]
  [[ "$output" == *"requires the remotefs shell function"* ]]
  "$RFS" add web1
  ln -s "$RFS" "$BIN/remotefs"
  # The stubbed sshfs mounts nothing, so the mountpoint is the empty directory mount made
  run bash -c "anfs_complete() { :; }; source '$BATS_TEST_DIRNAME/../home/.config/sh/20-tools/remotefs.sh'; remotefs cd web1 && pwd; remotefs cd && pwd"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$HOME/.local/share/remotefs/mnt/web1" ]
  [ "${lines[1]}" = "$HOME/.local/share/remotefs/mnt" ]
  grep -qxF "$HOME/.local/share/remotefs/mnt/web1" "$MOUNTED"
}

@test "remotefs config: list, set and get on a temp home (core's lib/anfs/config.sh)" {
  [[ -f "$HOME/.local/lib/anfs/config.sh" ]] || skip "this core's lib/anfs has no config.sh"
  mkdir -p "$XDG_CONFIG_HOME/remotefs"
  cp "$BATS_TEST_DIRNAME/../home/.config/remotefs/remotefs.env" "$XDG_CONFIG_HOME/remotefs/"
  run "$RFS" config list
  [ "$status" -eq 0 ]
  [[ "$output" == *"REMOTEFS_SSHFS"$'\t'"sshfs"$'\t'"default"* ]]
  run "$RFS" config set REMOTEFS_SSHFS=/opt/sshfs
  [ "$status" -eq 0 ]
  grep -qx "REMOTEFS_SSHFS=/opt/sshfs" "$XDG_CONFIG_HOME/remotefs/remotefs.local.env"
  run "$RFS" config show REMOTEFS_SSHFS
  [ "$output" = "/opt/sshfs" ]
}

# Everything under HOME but the lists' cache, with mounts.yml's contents and the mount table
snapshot() { (cd "$HOME" && find . -path ./.cache -prune -o -print | LC_ALL=C sort; cat "$CONFIG" "$MOUNTED" 2>/dev/null || true); }

@test "-n on add, mount, umount and remove: the plan, nothing changed, no sshfs, ssh or umount run" {
  local before
  before=$(snapshot)
  run "$RFS" add -n web1 -o Port=2222
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$output" = "Plan for remotefs add web1; nothing is changed (-n):
  make     ~/.config/remotefs/mounts.yml (no mounts are defined yet)
  define   web1: web1: at ~/.local/share/remotefs/mnt/web1, options reconnect ServerAliveInterval=15 ServerAliveCountMax=3 Port=2222 (its entry in ~/.config/remotefs/mounts.yml); nothing is mounted
Nothing is changed (-n)" ]
  [ "$(snapshot)" = "$before" ]

  "$RFS" add web1 >/dev/null
  "$RFS" add db1 db1:/srv >/dev/null
  before=$(snapshot)
  : > "$ARGV"
  run "$RFS" mount -n web1
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [[ "$output" == "Plan for remotefs mount web1; nothing is changed (-n):"* ]]
  [[ "$output" == *"make     ~/.local/share/remotefs/mnt/web1 (the mountpoint)"* ]]
  [[ "$output" == *"mount    web1: at ~/.local/share/remotefs/mnt/web1, once ssh logs in to web1 without asking: sshfs web1: ~/.local/share/remotefs/mnt/web1 -o reconnect"* ]]
  [[ "$output" == *"Nothing is changed (-n)" ]]
  [ "$(snapshot)" = "$before" ]
  [ ! -s "$ARGV" ]

  "$RFS" mount web1 >/dev/null
  before=$(snapshot)
  : > "$ARGV"
  run "$RFS" mount --dry-run --all
  [[ "$output" == *"nothing  web1: mounted at ~/.local/share/remotefs/mnt/web1 already"*"mount    db1:/srv at ~/.local/share/remotefs/mnt/db1"* ]]
  run "$RFS" umount -n --all
  [ "$status" -eq 0 ]
  [ "$output" = "Plan for remotefs umount --all; nothing is changed (-n):
  unmount  web1 at ~/.local/share/remotefs/mnt/web1 (fusermount -u)
  delete   ~/.local/share/remotefs/mnt/web1 when empty (remotefs made it)
Nothing is changed (-n)" ]
  run "$RFS" umount -n db1
  [ "$status" -eq 1 ]
  [[ "$output" == *"refuse   db1: not mounted"* ]]
  run "$RFS" remove -n web1 db1
  [ "$status" -eq 1 ]
  [[ "$output" == *"refuse   web1: mounted at ~/.local/share/remotefs/mnt/web1 (unmount it first, or -f)"*"forget   db1: db1:/srv at ~/.local/share/remotefs/mnt/db1"* ]]
  run "$RFS" rm -n -f web1
  [ "$status" -eq 0 ]
  [[ "$output" == *"unmount  web1 at ~/.local/share/remotefs/mnt/web1 (fusermount -uz) (-f: it is mounted)"*"forget   web1: web1: at"* ]]
  [ "$(snapshot)" = "$before" ]
  [ ! -s "$ARGV" ]
}
