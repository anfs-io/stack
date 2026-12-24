#!/usr/bin/env bats
# pikvm — offline: a temp HOME, and `ssh` is a stub that plays the PiKVM. Its root filesystem
# mode is the file $FS, its drive ("<connected> <image>") the file $MSD, what msd auth says the
# file $USC, its boot id $BOOT and its kvmd version $KVMD; pikvm-update does what $UPDATE says
# (uptodate, reboot, broken, cancel, fail); every remote command is a line of $ARGV.
#
#   bats packages/pikvm/tests/pikvm.bats

# not <command> [args...]: succeeds when the command fails. A bare `! command` fails a test only as
# its last line (bash's errexit ignores a negated command); a call to not fails it anywhere.
not() { ! "$@"; }

unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

setup() {
  PIKVM="$BATS_TEST_DIRNAME/../home/.local/bin/pikvm"
  local lib="${ANFS_TEST_LIB:-${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}}"
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" ]] || skip "anfs's libraries are not installed at $lib"
  mkdir -p "$BATS_TEST_TMPDIR/home/.local/lib" "$BATS_TEST_TMPDIR/home/.ssh" "$BATS_TEST_TMPDIR/bin"
  ln -s "$(cd "$lib" && pwd -P)" "$BATS_TEST_TMPDIR/home/.local/lib/anfs"
  export ANFS_LIB="$(cd -P "$BATS_TEST_TMPDIR/home/.local/lib/anfs" && pwd)"
  HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset PIKVM_HOST PIKVM_SSH_OPTS PIKVM_MSD_IMAGE ANFS_DEBUG ANFS_JSON
  export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  export ANFS_LOG=off ANFS_TABLE=tsv
  export ARGV="$BATS_TEST_TMPDIR/argv" FS="$BATS_TEST_TMPDIR/fs" MSD="$BATS_TEST_TMPDIR/msd"
  export USC="$BATS_TEST_TMPDIR/usc" BOOT="$BATS_TEST_TMPDIR/boot" KVMD="$BATS_TEST_TMPDIR/kvmd"
  export PIKVM_POLL_SECONDS=0 PIKVM_REBOOT_TIMEOUT=5
  echo ro > "$FS"
  echo "0 -" > "$MSD"
  echo root > "$USC"
  echo boot-1 > "$BOOT"
  echo 3.306-1 > "$KVMD"
  : > "$ARGV"

  cat > "$BATS_TEST_TMPDIR/bin/ssh" <<'EOF'
#!/usr/bin/env bash
master=0 ctl=0
while [[ $# -gt 0 && "$1" == -* ]]; do
  case "$1" in
    -fNM) master=1; shift ;;
    -O) ctl=1; shift 2 ;;
    -o|-p|-i) shift 2 ;;
    *) shift ;;
  esac
done
host="$1"; shift
if [[ $master == 1 ]]; then echo "connect $host" >> "$ARGV"; exit "${SSH_RC:-0}"; fi
[[ $ctl == 0 ]] || exit 0
cmd="$*"
case "$cmd" in
  python3*) echo "$host: api ${cmd##*\' }" >> "$ARGV" ;;
  *) echo "$host: $cmd" >> "$ARGV" ;;
esac
case "$cmd" in
  "bash -s -- "*) cat > /dev/null ;;
esac
case "$cmd" in
  "bash -s -- status")
    printf 'hostname\tkvm1\nmodel\tRaspberry Pi Compute Module 4 Rev 1.1\nplatform\tv4mini-hdmi-rpi4\n'
    printf 'kvmd\t%s\nkvmd_state\tactive\nustreamer\t5.50-1\nupdater\t0.10-1\n' "$(cat "$KVMD")"
    printf 'msd_auth\t%s\nuptime\t2 hours, 3 minutes\ntemp\t49.2\nroot\t%s\n' "$(cat "$USC")" "$(cat "$FS")"
    printf 'root_used\t2.0G\nroot_free\t3.6G\nmsd_used\t\nmsd_free\t\naddress\teth0 10.0.0.2/24\n' ;;
  "bash -s -- usc") cat "$USC" ;;
  "bash -s -- msd-setup")
    [[ "$(cat "$FS")" == rw ]] || exit 1
    [[ "$(cat "$USC")" != "no root" ]] || echo root > "$USC" ;;
  "cat /proc/sys/kernel/random/boot_id") cat "$BOOT" ;;
  "pacman -Q kvmd") echo "kvmd $(cat "$KVMD")" ;;
  "pacman -Sy"*)
    [[ "$(cat "$FS")" == rw ]] || exit 1
    printf '%b' "${UPDATES:-}" ;;
  pikvm-update)
    case "${UPDATE:-uptodate}" in
      uptodate) echo "Your PiKVM is already up-to-date" ;;
      reboot) echo "Reboot required. We will make it after 30 seconds."
        echo 4.238-1 > "$KVMD"; echo boot-2 > "$BOOT"; exit 255 ;;
      broken) echo rw > "$FS"; echo "!!! DO NOT REBOOT !!!"; exit 1 ;;
      cancel) echo rw > "$FS"; echo "Reboot required. We will make it after 30 seconds."; exit 130 ;;
      fail) echo rw > "$FS"; echo "error: failed to commit transaction"; exit 1 ;;
    esac ;;
  hostname) echo kvm1 ;;
  "findmnt -no OPTIONS /") echo "$(cat "$FS"),relatime" ;;
  rw|ro) [[ "$cmd" != "${FAIL_MODE:-}" ]] || exit 1; echo "$cmd" > "$FS" ;;
  *" state GET msd") cat "$MSD" ;;
  *" fields GET msd")
    read -r c i < "$MSD"
    [[ $c == 1 ]] && c=true || c=false
    printf 'true\tfalse\t%s\t%s\tfalse\tfalse\n' "$i" "$c" ;;
  *" images GET msd") printf '64.0G\tventoy/ventoy.img\n1.2G\tdebian.iso\n' ;;
  *"msd/set_params image="*) i="${cmd##*image=}"; echo "${i%% *}" > "$MSD.sel" ;;
  *"connected=1") echo "1 $(cat "$MSD.sel")" > "$MSD" ;;
  *"connected=0") read -r _ i < "$MSD"; echo "0 $i" > "$MSD" ;;
  "false") exit 3 ;;
esac
EOF
  cat > "$BATS_TEST_TMPDIR/bin/ssh-copy-id" <<'EOF'
#!/usr/bin/env bash
echo "ssh-copy-id fs=$(cat "$FS"): $*" | sed 's|ControlPath=[^ ]*|ControlPath=CTL|' >> "$ARGV"
EOF
  cat > "$BATS_TEST_TMPDIR/bin/ssh-add" <<'EOF'
#!/usr/bin/env bash
exit "${AGENT_RC:-0}"
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin"/*
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  cd "$HOME"
}

@test "help lists the commands and needs no connection; an unknown one is a usage error" {
  run "$PIKVM" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"copy-id"* && "$output" == *"msd"* && "$output" == *"PIKVM_MSD_IMAGE"* ]]
  run "$PIKVM" msd
  [ "$status" -eq 0 ]
  [[ "$output" == *"connect "*"Present an image"* ]]
  run "$PIKVM" bogus
  [ "$status" -eq 64 ]
  run "$PIKVM" status --bogus
  [ "$status" -eq 64 ]
  [ ! -s "$ARGV" ]
}

@test "status: one connection, one remote call, the default host" {
  run "$PIKVM" status
  [ "$status" -eq 0 ]
  # lib/anfs/detail.sh, on stdout (it was anfs_info's stderr: piped, nothing)
  [ "$output" = "Name: root@pikvm
Hostname: kvm1
Model: Raspberry Pi Compute Module 4 Rev 1.1 (v4mini-hdmi-rpi4)
Kvmd: 3.306-1 (active)
Ustreamer: 5.50-1
Updater: 0.10-1
Msd auth: root (msd works)
Uptime: 2 hours, 3 minutes
Temp: 49.2°C
Root: ro (2.0G used, 3.6G free)
Msd storage: none mounted

Addresses:
  - eth0 10.0.0.2/24" ]
  [ "$(sed -n 1p "$ARGV")" = "connect root@pikvm" ]
  [ "$(grep -c '^connect' "$ARGV")" -eq 1 ]
  [ "$(grep -c 'root@pikvm: ' "$ARGV")" -eq 1 ]
  [ "$("$PIKVM" status 2>/dev/null | head -1)" = "Name: root@pikvm" ]
}

@test "status --json: every key, and what msd auth says when root is missing or kvmd is old" {
  run "$PIKVM" status --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"host":"root@pikvm","hostname":"kvm1","model":"Raspberry Pi Compute Module 4 Rev 1.1","platform":"v4mini-hdmi-rpi4","kvmd":"3.306-1","kvmd_state":"active","ustreamer":"5.50-1","updater":"0.10-1","msd_auth":"root","uptime":"2 hours, 3 minutes","temp":"49.2","root":"ro","root_used":"2.0G","root_free":"3.6G","msd_used":null,"msd_free":null,"address":"eth0 10.0.0.2/24","addresses":["eth0 10.0.0.2/24"]}' ]
  echo "no root" > "$USC"
  run "$PIKVM" status
  [ "${lines[6]}" = "Msd auth: root not allowed: pikvm msd setup" ]
  echo unsupported > "$USC"
  run "$PIKVM" status
  [ "${lines[6]}" = "Msd auth: kvmd has no auth.usc (too old): pikvm update" ]
}

@test "the host comes from -H, else PIKVM_HOST" {
  PIKVM_HOST=admin@kvm2 run "$PIKVM" status
  [ "$(sed -n 1p "$ARGV")" = "connect admin@kvm2" ]
  PIKVM_HOST=admin@kvm2 run "$PIKVM" status -H kvm3
  grep -qx "connect kvm3" "$ARGV"
}

@test "PIKVM_HOST from pikvm.local.env, over pikvm.env; the environment wins" {
  mkdir -p "$XDG_CONFIG_HOME/pikvm"
  printf '#PIKVM_HOST=root@pikvm\nPIKVM_HOST=shipped@kvm\n' > "$XDG_CONFIG_HOME/pikvm/pikvm.env"
  printf 'PIKVM_HOST=local@kvm\n' > "$XDG_CONFIG_HOME/pikvm/pikvm.local.env"
  run "$PIKVM" status
  [ "$(sed -n 1p "$ARGV")" = "connect local@kvm" ]
  : > "$ARGV"
  rm "$XDG_CONFIG_HOME/pikvm/pikvm.local.env"
  run "$PIKVM" status
  [ "$(sed -n 1p "$ARGV")" = "connect shipped@kvm" ]
  : > "$ARGV"
  PIKVM_HOST=env@kvm run "$PIKVM" status
  [ "$(sed -n 1p "$ARGV")" = "connect env@kvm" ]
}

@test "a PiKVM that cannot be reached fails before anything runs" {
  SSH_RC=255 run "$PIKVM" status
  [ "$status" -eq 1 ]
  [[ "$output" == *"cannot connect to root@pikvm"* ]]
  not grep -q "status" "$ARGV"
}

@test "run: the command goes over as typed, its exit status comes back" {
  run "$PIKVM" run -- ls -la /etc/kvmd
  [ "$status" -eq 0 ]
  grep -qx "root@pikvm: ls -la /etc/kvmd" "$ARGV"
  not grep -qx "root@pikvm: rw" "$ARGV"
  run "$PIKVM" run false
  [ "$status" -eq 3 ]
  run "$PIKVM" run
  [ "$status" -eq 64 ]
}

@test "run -w: read/write for the command, read-only again after, also when it fails" {
  run "$PIKVM" run -w false
  [ "$status" -eq 3 ]
  [ "$(grep -n -x 'root@pikvm: \(rw\|false\|ro\)' "$ARGV" | cut -d' ' -f2 | tr '\n' ' ')" = "rw false ro " ]
  [ "$(cat "$FS")" = ro ]
}

@test "run -w leaves a filesystem that was read/write already as it was" {
  echo rw > "$FS"
  run "$PIKVM" run -w -- touch /etc/x
  [ "$status" -eq 0 ]
  not grep -qx "root@pikvm: ro" "$ARGV"
  [ "$(cat "$FS")" = rw ]
}

@test "run -w: failing to go back to read-only is an error" {
  FAIL_MODE=ro run "$PIKVM" run -w -- touch /etc/x
  [ "$status" -eq 1 ]
  [[ "$output" == *"failed to switch root@pikvm back to read-only"* ]]
}

@test "rw and ro switch the filesystem and stay there" {
  run "$PIKVM" rw
  [ "$status" -eq 0 ]
  [ "$(cat "$FS")" = rw ]
  run "$PIKVM" ro --json
  [ "$output" = '{"result":{"host":"root@pikvm","root":"ro"}}' ]
  [ "$(cat "$FS")" = ro ]
}

@test "copy-id: the agent's keys over the shared connection, inside rw/ro" {
  run "$PIKVM" copy-id
  [ "$status" -eq 0 ]
  grep -qx "ssh-copy-id fs=rw: -o ControlPath=CTL root@pikvm" "$ARGV"
  [ "$(cat "$FS")" = ro ]
}

@test "copy-id: --identity a key file, -f; no agent keys and an unreadable file are refused" {
  echo key > "$HOME/id.pub"
  PIKVM_SSH_OPTS="-p 2222" run "$PIKVM" copy-id -f --identity "$HOME/id.pub"
  [ "$status" -eq 0 ]
  grep -qx "ssh-copy-id fs=rw: -o ControlPath=CTL -p 2222 -i $HOME/id.pub -f root@pikvm" "$ARGV"
  AGENT_RC=1 run "$PIKVM" copy-id
  [ "$status" -eq 1 ]
  [[ "$output" == *"ssh-agent has no keys"* ]]
  run "$PIKVM" copy-id --identity "$HOME/nope.pub"
  [ "$status" -eq 1 ]
  # -i is every tool's --interactive, not --identity
  run "$PIKVM" copy-id -i "$HOME/id.pub" < /dev/null
  [ "$status" -eq 77 ]
  [ "$(cat "$FS")" = ro ]
}

@test "msd status and msd list, and their --json" {
  echo "1 ventoy/ventoy.img" > "$MSD"
  run "$PIKVM" msd status
  [ "$status" -eq 0 ]
  [ "$output" = $'Name: root@pikvm\nOnline: true\nBusy: false\nImage: ventoy/ventoy.img\nConnected: true\nCdrom: false\nRw: false' ]
  run "$PIKVM" msd status --json
  [ "$output" = '{"host":"root@pikvm","online":"true","busy":"false","image":"ventoy/ventoy.img","connected":"true","cdrom":"false","rw":"false"}' ]
  run "$PIKVM" msd ls
  [ "${lines[0]}" = "ventoy/ventoy.img"$'\t'"64.0G" ]
  run env -u ANFS_TABLE "$PIKVM" msd list --json
  [ "$output" = '[{"image":"ventoy/ventoy.img","size":"64.0G"},{"image":"debian.iso","size":"1.2G"}]' ]
  # the list flags: a pattern over IMAGE, --sort, --columns
  run "$PIKVM" msd ls 'ventoy*'
  [ "$output" = "ventoy/ventoy.img"$'\t'"64.0G" ]
  run "$PIKVM" msd ls --sort=size --columns=image
  [ "$output" = $'debian.iso\nventoy/ventoy.img' ]
}

@test "msd connect: the default image as a read-only flash drive; again is a no-op" {
  run "$PIKVM" msd connect
  [ "$status" -eq 0 ]
  [ "$output" = "Connected ventoy/ventoy.img (flash, read-only)" ]
  grep -qx "root@pikvm: api none POST msd/set_params image=ventoy/ventoy.img cdrom=0 rw=0" "$ARGV"
  [ "$(cat "$MSD")" = "1 ventoy/ventoy.img" ]
  run "$PIKVM" msd connect
  [ "$output" = "Already connected: ventoy/ventoy.img" ]
}

@test "msd connect --rw: read/write, connected again when it is connected read-only" {
  echo "1 ventoy/ventoy.img" > "$MSD"
  run "$PIKVM" msd connect --rw
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Disconnected ventoy/ventoy.img" ]
  [ "${lines[1]}" = "Connected ventoy/ventoy.img (flash, read/write)" ]
  grep -qx "root@pikvm: api none POST msd/set_params image=ventoy/ventoy.img cdrom=0 rw=1" "$ARGV"
}

@test "msd connect another image disconnects the current one first" {
  echo "1 ventoy/ventoy.img" > "$MSD"
  run "$PIKVM" msd connect debian.iso
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Disconnected ventoy/ventoy.img" ]
  [ "${lines[1]}" = "Connected debian.iso (flash, read-only)" ]
  run "$PIKVM" msd disconnect --json
  [ "$output" = '{"result":{"host":"root@pikvm","image":"debian.iso","connected":"false"}}' ]
  run "$PIKVM" msd disconnect
  [ "$output" = "Not connected" ]
}

@test "msd with: disconnected around a local command, reconnected even when it fails" {
  echo "1 ventoy/ventoy.img" > "$MSD"
  run "$PIKVM" msd with -- sh -c 'cat "$MSD"; exit 7'
  [ "$status" -eq 7 ]
  [ "${lines[1]}" = "0 ventoy/ventoy.img" ]
  [ "$(cat "$MSD")" = "1 ventoy/ventoy.img" ]
}

@test "msd with: a drive that was not connected stays that way" {
  run "$PIKVM" msd with -- true
  [ "$status" -eq 0 ]
  [ "$(cat "$MSD")" = "0 -" ]
  run "$PIKVM" msd with
  [ "$status" -eq 64 ]
}

@test "completion: commands, msd's sub-commands, ssh hosts for -H" {
  printf 'Host kvm1 kvm2\nHost *\n  User root\n' > "$HOME/.ssh/config"
  run "$PIKVM" __complete ""
  [[ "$output" == *"copy-id"* && "$output" == *"msd"* ]]
  run "$PIKVM" __complete msd ""
  [[ "$output" == *"connect"* && "$output" == *"with"* ]]
  run "$PIKVM" __complete status -H ""
  [ "$output" = "kvm1"$'\n'"kvm2" ]
}

@test "completion, help and config never connect (anfs_complete runs completion from every shell)" {
  SSH_RC=255
  export SSH_RC
  run "$PIKVM" completion zsh
  [ "$status" -eq 0 ]
  [[ "$output" == *"pikvm"* ]]
  run "$PIKVM" help status
  [ "$status" -eq 0 ]
  if [[ -f "$HOME/.local/lib/anfs/config.sh" ]]; then
    mkdir -p "$XDG_CONFIG_HOME/pikvm"
    cp "$BATS_TEST_DIRNAME/../home/.config/pikvm/pikvm.env" "$XDG_CONFIG_HOME/pikvm/"
    run "$PIKVM" config list
    [ "$status" -eq 0 ]
    run "$PIKVM" config show PIKVM_HOST
    [ "$status" -eq 0 ]
  fi
  [ ! -s "$ARGV" ]
  run "$PIKVM" status
  [ "$status" -eq 1 ]
  grep -qx "connect root@pikvm" "$ARGV"
}

@test "pikvm config: list, set and get on a temp home (core's lib/anfs/config.sh)" {
  [[ -f "$HOME/.local/lib/anfs/config.sh" ]] || skip "this core's lib/anfs has no config.sh"
  mkdir -p "$XDG_CONFIG_HOME/pikvm"
  cp "$BATS_TEST_DIRNAME/../home/.config/pikvm/pikvm.env" "$XDG_CONFIG_HOME/pikvm/"
  run "$PIKVM" config list
  [ "$status" -eq 0 ]
  [[ "$output" == *"PIKVM_HOST"$'\t'"root@pikvm"$'\t'"default"* ]]
  run "$PIKVM" config set PIKVM_HOST=root@kvm2
  [ "$status" -eq 0 ]
  grep -qx "PIKVM_HOST=root@kvm2" "$XDG_CONFIG_HOME/pikvm/pikvm.local.env"
  run "$PIKVM" config show PIKVM_HOST
  [ "$output" = "root@kvm2" ]
}

@test "update --check: read/write for the package lists only, the packages as a table" {
  UPDATES='kvmd 3.306-1 -> 4.238-1\nustreamer 5.50-1 -> 6.67-1\n' run "$PIKVM" update --check
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "kvmd"$'\t'"3.306-1"$'\t'"4.238-1" ]
  [[ "$output" == *"2 packages to update on root@pikvm (kvmd 3.306-1 -> 4.238-1)"* ]]
  [ "$(cat "$FS")" = ro ]
  not grep -qx "root@pikvm: pikvm-update" "$ARGV"
  UPDATES='kvmd 3.306-1 -> 4.238-1\n' run env -u ANFS_TABLE "$PIKVM" update --check --json
  [ "$output" = '[{"package":"kvmd","from":"3.306-1","to":"4.238-1"}]' ]
  run "$PIKVM" update --check
  [ "$output" = "root@pikvm is up to date" ]
}

@test "update asks first; without a terminal it needs -y" {
  run "$PIKVM" update < /dev/null
  [ "$status" -eq 77 ]
  not grep -qx "root@pikvm: pikvm-update" "$ARGV"
}

@test "update: up to date is no reboot" {
  run "$PIKVM" update -y < /dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"root@pikvm is up to date (kvmd 3.306-1)"* ]]
  grep -qx "root@pikvm: pikvm-update" "$ARGV"
}

@test "update: waits for the reboot (a new boot id), then shows the status" {
  UPDATE=reboot run "$PIKVM" update -y < /dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Waiting for root@pikvm to reboot"* ]]
  [[ "$output" == *"Updated root@pikvm: kvmd 3.306-1 -> 4.238-1"* ]]
  [[ "$output" == *"Kvmd: 4.238-1 (active)"* ]]
  [ "$(grep -c '^connect' "$ARGV")" -eq 2 ]
  : > "$ARGV"
  echo boot-1 > "$BOOT"
  echo 3.306-1 > "$KVMD"
  UPDATE=reboot run "$PIKVM" update -y --json < /dev/null
  [ "${lines[-1]}" = '{"result":{"host":"root@pikvm","updated":"true","kvmd":"4.238-1","from":"3.306-1"}}' ]
}

@test "update: a PiKVM that does not come back is an error that says what to do" {
  UPDATE=reboot PIKVM_REBOOT_TIMEOUT=0 run "$PIKVM" update -y < /dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"did not come back within 0s"* ]]
}

@test "update: kvmd's config broken says do not reboot; a cancelled reboot and a failure say rw" {
  UPDATE=broken run "$PIKVM" update -y < /dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"DO NOT REBOOT root@pikvm"* ]]
  [[ "$output" != *"Waiting for"* ]]
  [ "$(cat "$FS")" = rw ]
  UPDATE=cancel run "$PIKVM" update -y < /dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"the reboot was cancelled"* ]]
  [[ "$output" != *"Waiting for"* ]]
  UPDATE=fail run "$PIKVM" update -y < /dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"pikvm-update failed (exit 1)"* ]]
  [[ "$output" != *"Waiting for"* ]]
}

@test "msd setup: adds root inside rw/ro, then checks kvmd answers" {
  echo "no root" > "$USC"
  run "$PIKVM" msd setup
  [ "$status" -eq 0 ]
  [[ "$output" == *"root may use kvmd's socket on root@pikvm (/etc/kvmd/override.d/50-usc-root.yaml)"* ]]
  [ "$(cat "$USC")" = root ]
  [ "$(cat "$FS")" = ro ]
  grep -qx "root@pikvm: api none GET msd" "$ARGV"
  run "$PIKVM" msd setup --json
  [ "$output" = '{"result":{"host":"root@pikvm","msd_auth":"root","changed":"false"}}' ]
}

@test "msd setup: an old kvmd or a broken config is refused, nothing written" {
  echo unsupported > "$USC"
  run "$PIKVM" msd setup
  [ "$status" -eq 1 ]
  [[ "$output" == *"has no auth.usc (too old): pikvm update first"* ]]
  echo unknown > "$USC"
  run "$PIKVM" msd setup
  [ "$status" -eq 1 ]
  [[ "$output" == *"kvmd -m failed"* ]]
  not grep -q "msd-setup" "$ARGV"
  not grep -qx "root@pikvm: rw" "$ARGV"
}

@test "msd reset: kvmd reads its storage again; refused while an image is connected" {
  run "$PIKVM" msd reset
  [ "$status" -eq 0 ]
  [ "$output" = "Reset the drive: kvmd reads its storage again (pikvm msd ls)" ]
  grep -qx "root@pikvm: api none POST msd/reset" "$ARGV"
  run "$PIKVM" msd reset --json
  [ "$output" = '{"result":{"host":"root@pikvm","reset":"true"}}' ]
  : > "$ARGV"
  echo "1 ventoy/ventoy.img" > "$MSD"
  run "$PIKVM" msd reset
  [ "$status" -eq 1 ]
  [[ "$output" == *"ventoy/ventoy.img is connected to the host"* ]]
  not grep -q "msd/reset" "$ARGV"
}
