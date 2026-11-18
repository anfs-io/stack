#!/usr/bin/env bats
# ventoy — offline: a temp HOME (the ISO store with it), the disk is a directory (VENTOY_DISK),
# nothing is mounted, and a download is a stubbed `curl`.
# The Linux disks, and finding the Ventoy one, are read from stubbed `uname` and `lsblk`.
#
#   bats packages/ventoy/tests/ventoy.bats

unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

setup() {
  VENTOY="$BATS_TEST_DIRNAME/../home/.local/bin/ventoy"
  local lib="${ANFS_TEST_LIB:-$HOME/.local/lib/anfs}"
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" && -f "$lib/iso.sh" ]] || skip "anfs's libraries are not installed at $lib"
  mkdir -p "$BATS_TEST_TMPDIR/home/.local/lib" "$BATS_TEST_TMPDIR/bin"
  ln -s "$(cd "$lib" && pwd -P)" "$BATS_TEST_TMPDIR/home/.local/lib/anfs"
  HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset VENTOY_HOME VENTOY_ISO_DIR VENTOY_DISK ANFS_DEBUG ANFS_JSON
  unset ANFS_CONFIG_HOME ANFS_DATA_HOME ANFS_CACHE_HOME ANFS_STATE_HOME ANFS_ISO_HOME
  unset VENTOY_CONFIG_HOME VENTOY_DATA_HOME VENTOY_STATE_HOME VENTOY_CACHE_HOME
  export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  export ANFS_LOG=off ANFS_TABLE=tsv
  ISOS="$XDG_CACHE_HOME/ventoy/isos"
  STICK="$HOME/stick"
  STORE="$XDG_CACHE_HOME/anfs/isos"
  mkdir -p "$ISOS" "$STICK" "$STORE" "$XDG_CONFIG_HOME/anfs"
  export VENTOY_DISK="$STICK"
  cat > "$XDG_CONFIG_HOME/anfs/isos.yml" <<'EOF'
---
- id: debian
  url: https://example.invalid/debian.iso
  filename: debian-13.iso
- id: arch
  url: https://example.invalid/arch.iso
EOF
  cd "$HOME"
}

# curl: writes "from <url>" where -o says (the downloader's only use of it here)
curl_stub() {
  cat > "$BATS_TEST_TMPDIR/bin/curl" <<'EOF'
#!/usr/bin/env bash
out="" url=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    -w|--retry|-C) shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
echo "from $url" > "$out"
printf 200
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/curl"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "help lists the commands, and an unknown one is a usage error" {
  run "$VENTOY" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"list, ls "* && "$output" != *"list, ls [target]"* ]]
  [[ "$output" == *"VENTOY_ISO_DIR"* ]]
  run "$VENTOY" bogus
  [ "$status" -eq 64 ]
}

@test "an unknown option is refused with the command's usage line" {
  run "$VENTOY" sync --bogus
  [ "$status" -eq 64 ]
  [[ "$output" == *"usage: ventoy sync [-n] [-y] [--empty]"* ]]
}

@test "list: what is on the disk, what differs, what is not copied" {
  printf 'aaaa' > "$ISOS/same.iso";  printf 'aaaa' > "$STICK/same.iso"
  printf 'aaaa' > "$ISOS/diff.iso";  printf 'aa'   > "$STICK/diff.iso"
  printf 'aaaa' > "$ISOS/new.iso"
  printf 'aaaa' > "$STICK/extra.iso"
  run "$VENTOY" ls
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\t'"differs"$'\t'"diff.iso"* ]]
  [[ "$output" == *$'\t'"only on disk"$'\t'"extra.iso"* ]]
  [[ "$output" == *$'\t'"on disk"$'\t'"same.iso"* ]]
  [[ "$output" == *$'\t'"not copied"$'\t'"new.iso"* ]]
  run "$VENTOY" ls "$STICK"
  [ "$status" -eq 64 ]
  run env -u ANFS_TABLE "$VENTOY" list --json
  [[ "$output" == *'"status":"not copied","iso":"new.iso"}'* ]]
}

@test "sync -n says what would change and changes nothing" {
  printf 'aaaa' > "$ISOS/new.iso"
  printf 'aaaa' > "$STICK/extra.iso"
  run "$VENTOY" sync -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"remove"*"extra.iso"* ]]
  [[ "$output" == *"copy"*"new.iso"* ]]
  [ -f "$STICK/extra.iso" ] && [ ! -f "$STICK/new.iso" ]
}

@test "sync asks: refused without a terminal, done with -y" {
  printf 'aaaa' > "$ISOS/new.iso"
  printf 'aaaa' > "$STICK/extra.iso"
  run "$VENTOY" sync </dev/null
  [ "$status" -eq 77 ]
  [[ "$output" == *"pass -y"* ]]
  [ -f "$STICK/extra.iso" ]
  run "$VENTOY" sync -y </dev/null
  [ "$status" -eq 0 ]
  [ ! -f "$STICK/extra.iso" ] && [ -f "$STICK/new.iso" ]
}

@test "sync with nothing selected removes nothing, unless --empty" {
  printf 'aaaa' > "$STICK/a.iso"
  run "$VENTOY" sync -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing is selected"*"--empty"* ]]
  [ -f "$STICK/a.iso" ]
  rmdir "$ISOS"
  run "$VENTOY" sync -y
  [ "$status" -eq 1 ]
  [ -f "$STICK/a.iso" ]
  run "$VENTOY" sync -y --empty
  [ "$status" -eq 0 ]
  [ ! -f "$STICK/a.iso" ]
}

@test "rm disk:<glob> asks first, deletes from the disk and deselects, so sync does not put it back" {
  echo a > "$STORE/a.iso"; ln -s "$STORE/a.iso" "$ISOS/a.iso"
  echo a > "$STICK/a.iso"; echo b > "$STICK/b.iso"
  run "$VENTOY" rm disk:a.iso </dev/null
  [ "$status" -eq 77 ]
  [ -f "$STICK/a.iso" ] && [ -L "$ISOS/a.iso" ]
  run "$VENTOY" rm -y 'disk:a*'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Deselected a.iso"* ]]
  [ ! -e "$STICK/a.iso" ] && [ ! -e "$ISOS/a.iso" ] && [ -f "$STORE/a.iso" ] && [ -f "$STICK/b.iso" ]
  run "$VENTOY" rm -y disk:gone.iso
  [ "$status" -eq 1 ]
  [[ "$output" == *"no ISO on the disk matches disk:gone.iso"* ]]
}

@test "rm: a file of its own in the selection stays; places are required; nothing off the disk" {
  echo a > "$STICK/a.iso"; echo a > "$ISOS/a.iso"
  run "$VENTOY" rm -y disk:a.iso
  [ "$status" -eq 0 ]
  [[ "$output" == *"a.iso stays selected"* ]]
  [ -f "$ISOS/a.iso" ]
  run "$VENTOY" rm -y a.iso
  [ "$status" -eq 64 ]
  [[ "$output" == *"'a.iso' names no place"* ]]
  run "$VENTOY" rm -y disk:
  [ "$status" -eq 64 ]
  run "$VENTOY" rm -y disk:../a.iso
  [ "$status" -eq 1 ]
  run "$VENTOY" rm -y disk:a.iso -t "$STICK"
  [ "$status" -eq 64 ]
}

@test "rm store:<id|glob> deletes from the store with its sum, and deselects" {
  echo debian > "$STORE/debian-13.iso"; echo sum > "$STORE/debian-13.iso.sha256"
  echo stray > "$STORE/stray.iso"
  ln -s "$STORE/debian-13.iso" "$ISOS/debian-13.iso"
  run "$VENTOY" rm -y store:debian
  [ "$status" -eq 0 ]
  [ ! -e "$STORE/debian-13.iso" ] && [ ! -e "$STORE/debian-13.iso.sha256" ] && [ ! -L "$ISOS/debian-13.iso" ]
  [[ "$output" == *"next ventoy sync"* ]]
  run "$VENTOY" rm -y 'store:str*'
  [ "$status" -eq 0 ]
  [ ! -e "$STORE/stray.iso" ]
  run "$VENTOY" rm -y store:arch
  [ "$status" -eq 1 ]
  [[ "$output" == *"arch is not in the store"* ]]
}

@test "ls disk: and ls store: list one place, a glob taking some" {
  mkdir -p "$STICK/sub"
  printf aaaa > "$STICK/a.iso"; printf bbbb > "$STICK/sub/b.iso"
  printf aaaa > "$ISOS/new.iso"
  run "$VENTOY" ls disk:
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [[ "${lines[0]}" == *$'\t'"only on disk"$'\t'"a.iso" && "${lines[1]}" == *$'\t'"sub/b.iso" ]]
  run "$VENTOY" ls 'disk:sub/*'
  [ "${#lines[@]}" -eq 1 ] && [[ "$output" == *"sub/b.iso" ]]
  echo debian > "$STORE/debian-13.iso"; echo sum > "$STORE/debian-13.iso.sha256"
  echo arch > "$STORE/arch.iso"; echo stray > "$STORE/stray.iso"; : > "$STORE/x.iso.part"
  ln -s "$STORE/debian-13.iso" "$ISOS/debian-13.iso"
  run "$VENTOY" ls store:
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [[ "$output" == *$'\t'"not selected"$'\t'"arch"$'\t'"arch.iso"* ]]
  [[ "$output" == *$'\t'"selected"$'\t'"debian"$'\t'"debian-13.iso"* ]]
  [[ "$output" == *$'\t'"not selected"$'\t'"-"$'\t'"stray.iso"* ]]
  run "$VENTOY" ls 'store:deb*'
  [ "${#lines[@]}" -eq 1 ]
  run env -u ANFS_TABLE "$VENTOY" ls store:arch.iso --json
  [[ "$output" == *'"status":"not selected","id":"arch","iso":"arch.iso"}'* ]]
  run "$VENTOY" ls bogus
  [ "$status" -eq 64 ]
  run "$VENTOY" __complete ls ""
  [[ "$output" == *"disk:"*"store:"* ]]
  # the disk's ISOs (a directory: no mount), the store's files, and ids not pulled yet, once each
  run "$VENTOY" __complete rm ""
  [[ "$output" == *$'\n'"disk:a.iso"$'\n'"disk:sub/b.iso"$'\n'* ]]
  [[ "$output" == *$'\n'"store:debian-13.iso"$'\n'* && "$output" != *"store:x.iso.part"* ]]
  [[ "$output" == *$'\n'"store:debian"$'\n'* && "$output" == *$'\n'"store:arch"* ]]
  [ "$(grep -c '^store:arch.iso$' <<<"$output")" -eq 1 ]
}

@test "cp is copy, and the disk commands are a group: disks, prepare, path are gone" {
  echo debian > "$STORE/debian-13.iso"
  run "$VENTOY" cp store:debian disk:
  [ "$status" -eq 0 ]
  [ "$(cat "$STICK/debian-13.iso")" = debian ]
  for old in disks prepare update status path; do
    run "$VENTOY" "$old"
    [ "$status" -eq 64 ]
  done
  run "$VENTOY" disk
  [[ "$output" == *"Usage: ventoy disk <list|prepare|update|status|path>"* ]]
  run "$VENTOY" disk path
  [ "$output" = "$STICK" ]
}

@test "info: the release, the disk, the selection, the store and each catalogue file" {
  echo debian > "$STORE/debian-13.iso"
  ln -s "$STORE/debian-13.iso" "$ISOS/debian-13.iso"
  run "$VENTOY" info
  [ "$status" -eq 0 ]
  [[ "$output" == *"Ventoy:     not installed"* ]]
  [[ "$output" == *"Disk:       $STICK (VENTOY_DISK)"* ]]
  [[ "$output" == *"Selection:  ~/.cache/ventoy/isos: 1 ISO, what sync puts on the disk"* ]]
  [[ "$output" == *"debian-13.iso"* ]]
  [[ "$output" == *"Store:      ~/.cache/anfs/isos: 1 ISO, "* ]]
  [[ "$output" == *"Catalogue:  ~/.config/anfs/isos.yml: 2 entries, yours"* ]]
}

@test "isos and get are gone: the iso group replaces them" {
  run "$VENTOY" isos
  [ "$status" -eq 64 ]
  run "$VENTOY" get debian
  [ "$status" -eq 64 ]
  run "$VENTOY" iso
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage: ventoy iso <list|update|show|pull|add|remove|path|prune>"* ]]
}

@test "iso ls -c is the catalogue and iso ls the store, the same rows as anfs's" {
  touch "$STORE/debian-13.iso" "$STORE/stray.iso"
  echo sum > "$STORE/debian-13.iso.sha256"
  run "$VENTOY" iso ls -c
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "debian"$'\t'"present"$'\t'"amd64"$'\t'"-"$'\t'"debian-13.iso"$'\t'0* ]]
  [ "${lines[1]}" = "arch"$'\t'"missing"$'\t'"amd64"$'\t'"-"$'\t'"arch.iso"$'\t'"-" ]
  [ "${#lines[@]}" -eq 2 ]
  local catalog="$output"
  run "$VENTOY" iso ls
  [[ "${lines[0]}" == "debian"$'\t'"verified"$'\t'"debian-13.iso"$'\t'0* ]]
  [[ "${lines[1]}" == "-"$'\t'"unlisted"$'\t'"stray.iso"$'\t'0* ]]
  local store="$output" anfs="$HOME/.local/lib/anfs/../../bin/anfs"
  run "$VENTOY" __complete copy ""
  [[ "$output" == *"store:debian"$'\n'"store:arch"* ]]
  run "$VENTOY" __complete iso pull ""
  [ "$output" = "debian"$'\n'"arch" ]
  [[ -x "$anfs" ]] || skip "no anfs beside the libraries to compare with"
  run "$anfs" iso ls -c
  [ "$output" = "$catalog" ]
  run "$anfs" iso ls
  [ "$output" = "$store" ]
}

@test "iso pull downloads into the store, and iso remove deletes from it" {
  curl_stub
  run "$VENTOY" iso pull arch
  [ "$status" -eq 0 ]
  [ "$(cat "$STORE/arch.iso")" = "from https://example.invalid/arch.iso" ]
  [ ! -e "$ISOS/arch.iso" ]
  run "$VENTOY" iso rm -y arch
  [ "$status" -eq 0 ]
  [ ! -e "$STORE/arch.iso" ]
}

@test "cp needs a place for every source and a destination last, and downloads nothing" {
  run "$VENTOY" cp debian
  [ "$status" -eq 64 ]
  run "$VENTOY" cp
  [ "$status" -eq 64 ]
  [[ "$output" == *"ventoy sync"* ]]
  run "$VENTOY" cp debian disk:
  [ "$status" -eq 64 ]
  [[ "$output" == *"'debian' names no place"*"ventoy cp store:debian disk:"* ]]
  run "$VENTOY" cp store:nope disk:
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing in the store matches store:nope"* ]]
  run "$VENTOY" cp store:arch disk:
  [ "$status" -eq 1 ]
  [[ "$output" == *"arch is not in the store (download it with: ventoy iso pull arch)"* ]]
  [ ! -e "$STORE/arch.iso" ]
  run "$VENTOY" cp store:debian 'disk:x*'
  [ "$status" -eq 64 ]
  run "$VENTOY" cp store:debian store:
  [ "$status" -eq 64 ]
  run "$VENTOY" cp disk: store:debian disk:
  [ "$status" -eq 64 ]
  [[ "$output" == *"one place at a time"* ]]
  run "$VENTOY" cp store:debian disk: -t "$STICK"
  [ "$status" -eq 64 ]
}

@test "cp store:<id> disk: selects it with a link, and copies the file" {
  echo debian > "$STORE/debian-13.iso"
  printf 'aaaa' > "$ISOS/other.iso"
  run "$VENTOY" cp store:debian disk:
  [ "$status" -eq 0 ]
  [ "$(readlink "$ISOS/debian-13.iso")" = "$STORE/debian-13.iso" ]
  [ ! -L "$STICK/debian-13.iso" ]
  [ "$(cat "$STICK/debian-13.iso")" = debian ]
  # only what was named
  [ ! -e "$STICK/other.iso" ]
  run "$VENTOY" cp store:debian disk:
  [[ "$output" == *"Skipping debian-13.iso"* ]]
}

@test "cp 'store:<glob>' disk: takes the store's files by name or id, and one no entry names too" {
  echo debian > "$STORE/debian-13.iso"; echo stray > "$STORE/stray.iso"; : > "$STORE/x.iso.part"
  run "$VENTOY" cp 'store:*' disk:
  [ "$status" -eq 0 ]
  [ -f "$STICK/debian-13.iso" ] && [ -f "$STICK/stray.iso" ] && [ ! -e "$STICK/x.iso.part" ]
  [ -L "$ISOS/stray.iso" ]
  run "$VENTOY" cp 'store:deb*' "$HOME"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/debian-13.iso")" = debian ] && [ ! -L "$HOME/debian-13.iso" ]
}

@test "cp store:<id> disk: a newer version replaces the one selected before, unless --keep" {
  echo 13 > "$STORE/debian-13.iso"; echo 14 > "$STORE/debian-14.iso"; echo 15 > "$STORE/debian-15.iso"
  "$VENTOY" cp store:debian disk:
  sed -i.bak 's/debian-13.iso/debian-14.iso/' "$XDG_CONFIG_HOME/anfs/isos.yml"
  run "$VENTOY" cp store:debian disk:
  [ "$status" -eq 0 ]
  [[ "$output" == *"removed older debian-13.iso"* ]]
  [ -L "$ISOS/debian-14.iso" ] && [ ! -e "$ISOS/debian-13.iso" ]
  [ -f "$STORE/debian-13.iso" ]
  sed -i.bak 's/debian-14.iso/debian-15.iso/' "$XDG_CONFIG_HOME/anfs/isos.yml"
  run "$VENTOY" cp -k store:debian disk:
  [ -L "$ISOS/debian-15.iso" ] && [ -L "$ISOS/debian-14.iso" ]
}

sha256() {
  if command -v sha256sum >/dev/null; then printf '%s' "$1" | sha256sum | cut -d' ' -f1
  else printf '%s' "$1" | shasum -a 256 | cut -d' ' -f1
  fi
}

@test "copy disk: store: brings what the catalogue names into the store, checked, and selects it" {
  cat > "$XDG_CONFIG_HOME/anfs/isos.yml" <<EOF
---
- id: debian
  url: https://example.invalid/debian.iso
  filename: debian-13.iso
  checksum: sha256:$(sha256 debian)
- id: arch
  url: https://example.invalid/arch.iso
  checksum: $(sha256 arch)
EOF
  printf debian > "$STICK/debian-13.iso"
  printf 'not arch' > "$STICK/arch.iso"
  printf other > "$STICK/other.iso"
  run "$VENTOY" copy disk: store:
  [ "$status" -eq 1 ]
  [ "$(cat "$STORE/debian-13.iso")" = debian ]
  [ "$(cat "$STORE/debian-13.iso.sha256")" = "$(sha256 debian)" ]
  [ "$(cat "$STORE/debian-13.iso.id")" = debian:amd64 ]
  [ "$(readlink "$ISOS/debian-13.iso")" = "$STORE/debian-13.iso" ]
  [[ "$output" == *"arch: arch.iso is not its file"* ]]
  [ ! -e "$STORE/arch.iso" ] && [ ! -e "$STORE/arch.iso.part" ] && [ ! -e "$ISOS/arch.iso" ]
  [[ "$output" == *"other.iso: skipped, no catalogue entry names other.iso"* ]]
  [ ! -e "$STORE/other.iso" ]
  # what is on the disk and in the store already is only selected again
  run "$VENTOY" copy 'disk:deb*' store:
  [ "$status" -eq 0 ]
  [[ "$output" == *"debian: debian-13.iso is in the store already"* ]]
  run "$VENTOY" sync -n
  [[ "$output" != *"debian-13.iso"* ]]
}

@test "copy -a disk: store: adds what the catalogue does not name as an entry of your own" {
  command -v yq >/dev/null && yq --version 2>&1 | grep -q mikefarah || skip "no mikefarah yq"
  printf other > "$STICK/other.iso"
  run "$VENTOY" copy -a 'disk:other*' store:
  [ "$status" -eq 0 ]
  [ "$(cat "$STORE/other.iso")" = other ]
  [ -L "$ISOS/other.iso" ]
  grep -q 'id: other' "$XDG_CONFIG_HOME/anfs/isos.yml"
}

@test "copy disk: <dir> copies into a directory, selecting nothing" {
  mkdir -p "$STICK/sub" "$HOME/out"
  printf aaaa > "$STICK/a.iso"; printf bbbb > "$STICK/sub/b.iso"
  run "$VENTOY" copy disk: "$HOME/out"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/out/a.iso")" = aaaa ] && [ "$(cat "$HOME/out/b.iso")" = bbbb ]
  [ -z "$(ls "$ISOS")" ] && [ ! -e "$HOME/out/a.iso.part" ]
  run "$VENTOY" copy 'disk:a*' "$HOME/out"
  [[ "$output" == *"Skipping a.iso"* ]]
  run "$VENTOY" copy disk:nope.iso "$HOME/out"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no ISO on the disk matches disk:nope.iso"* ]]
  run "$VENTOY" copy disk: "$HOME/missing"
  [ "$status" -eq 1 ]
  run "$VENTOY" copy disk: disk:
  [ "$status" -eq 64 ]
  run "$VENTOY" copy disk:
  [ "$status" -eq 64 ]
  run "$VENTOY" copy debian disk: "$HOME/out"
  [ "$status" -eq 64 ]
}

# Linux, with sudo running the stubs, and lsblk describing the disks $HOME/disks.txt lists, one
# per line: <device> <transport> <ventoy: yes|no> <where partition 1 is mounted, or ->
disk_stubs() {
  linux_stubs
  : > "$HOME/disks.txt"
  cat > "$BATS_TEST_TMPDIR/bin/lsblk" <<'STUB'
#!/usr/bin/env bash
args="$*" dev="${!#}"
while read -r d tran ventoy mnt; do
  case "$args" in
    *NAME,SIZE,TRAN,VENDOR,MODEL*)
      echo "NAME=\"$d\" SIZE=\"57.3G\" TRAN=\"$tran\" VENDOR=\"SanDisk \" MODEL=\"Ultra Fit\"" ;;
    *)
      [[ "$dev" == "$d" || "$dev" == "${d}1" ]] || continue
      case "$args" in
        *LABEL*) [[ "$ventoy" != yes ]] || printf '\nVentoy\nVTOYEFI\n' ;;
        *NAME,TYPE*) printf '%s disk\n%s1 part\n%s2 part\n' "$d" "$d" "$d" ;;
        *TYPE*) echo disk ;;
        *MOUNTPOINT*) [[ "$mnt" == - ]] || echo "$mnt" ;;
      esac ;;
  esac
done < "$HOME/disks.txt"
STUB
  for cmd in mount umount; do
    printf '#!/bin/sh\necho "%s $*" >> "$HOME/mount.log"\n' "$cmd" > "$BATS_TEST_TMPDIR/bin/$cmd"
  done
  chmod +x "$BATS_TEST_TMPDIR/bin"/*
  unset VENTOY_DISK
}

@test "disks on Linux: usb disks only, from lsblk, and which have Ventoy on them" {
  disk_stubs
  printf '%s\n' "/dev/sda sata no -" "/dev/sdb usb yes /media/Ventoy" "/dev/sdc usb no -" > "$HOME/disks.txt"
  run "$VENTOY" disk list
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "/dev/sdb"$'\t'"57.3G"$'\t'"yes"$'\t'"-"$'\t'"-"$'\t'"/media/Ventoy"$'\t'"SanDisk Ultra Fit" ]
  [ "${lines[1]}" = "/dev/sdc"$'\t'"57.3G"$'\t'"no"$'\t'"-"$'\t'"-"$'\t'"-"$'\t'"SanDisk Ultra Fit" ]
  [ "${#lines[@]}" -eq 2 ]
}

@test "the disk is found: the one Ventoy disk, used where it is mounted already" {
  disk_stubs
  mkdir -p "$HOME/media/Ventoy"
  printf 'aaaa' > "$HOME/media/Ventoy/a.iso"
  printf '%s\n' "/dev/sdb usb yes $HOME/media/Ventoy" "/dev/sdc usb no -" > "$HOME/disks.txt"
  run "$VENTOY" disk path
  [ "$output" = /dev/sdb ]
  run "$VENTOY" ls
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\t'"only on disk"$'\t'"a.iso" && "${#lines[@]}" -eq 1 ]]
  [ ! -e "$HOME/mount.log" ]
  run "$VENTOY" info
  [[ "$output" == *"Disk:       /dev/sdb (found; data partition /dev/sdb1, mounted at $HOME/media/Ventoy)"* ]]
}

@test "the disk is found and mounted for the command when it is not mounted, then unmounted" {
  disk_stubs
  echo "/dev/sdb usb yes -" > "$HOME/disks.txt"
  run "$VENTOY" ls
  [ "$status" -eq 0 ]
  grep -q "^mount -o ro,uid=$(id -u),gid=$(id -g) /dev/sdb1 " "$HOME/mount.log"
  grep -q "^umount " "$HOME/mount.log"
}

@test "no Ventoy disk, or more than one: VENTOY_DISK has to say" {
  disk_stubs
  echo "/dev/sdc usb no -" > "$HOME/disks.txt"
  run "$VENTOY" ls
  [ "$status" -eq 69 ]
  [[ "$output" == *"no Ventoy disk plugged in"* ]]
  printf '%s\n' "/dev/sdb usb yes -" "/dev/sdc usb yes -" > "$HOME/disks.txt"
  run "$VENTOY" ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"2 Ventoy disks plugged in (/dev/sdb /dev/sdc)"*"VENTOY_DISK"* ]]
  VENTOY_DISK="$STICK" run "$VENTOY" ls
  [ "$status" -eq 0 ]
  VENTOY_DISK=/dev/sdc run "$VENTOY" disk path
  [ "$output" = /dev/sdc ]
}

@test "the disk commands need Linux" {
  [[ "$(uname -s)" != Linux ]] || skip "this is Linux"
  run "$VENTOY" disk prepare /dev/nope
  [ "$status" -eq 69 ]
}

@test "a disk image as a target needs Linux" {
  [[ "$(uname -s)" != Linux ]] || skip "this is Linux"
  : > "$HOME/v.img"
  VENTOY_DISK="$HOME/v.img" run "$VENTOY" list
  [ "$status" -eq 69 ]
  [[ "$output" == *"disk images need Linux (losetup)"* ]]
}

# Linux, with sudo running the stubs and losetup saying what $ATTACHED holds
linux_stubs() {
  printf '#!/bin/sh\necho Linux\n' > "$BATS_TEST_TMPDIR/bin/uname"
  printf '#!/bin/sh\nexec "$@"\n' > "$BATS_TEST_TMPDIR/bin/sudo"
  cat > "$BATS_TEST_TMPDIR/bin/losetup" <<'STUB'
#!/bin/sh
echo "losetup $*" >> "$HOME/losetup.log"
[ "$1" = -j ] && [ -n "$ATTACHED" ] && echo "$ATTACHED: []: ($2)"
exit 0
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin"/*
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "prepare --size only sizes a new image" {
  linux_stubs
  : > "$HOME/v.img"
  run "$VENTOY" disk prepare "$HOME/v.img" --size 2G
  [ "$status" -eq 64 ]
  [[ "$output" == *"--size only sizes a new image"* ]]
  [ ! -e "$HOME/losetup.log" ]
}

@test "an image that is attached already is not attached a second time" {
  linux_stubs
  : > "$HOME/v.img"
  ATTACHED=/dev/loop7 VENTOY_DISK="$HOME/v.img" run "$VENTOY" list
  [ "$status" -eq 1 ]
  [[ "$output" == *"is already attached as /dev/loop7"* ]]
  [ "$(cat "$HOME/losetup.log")" = "losetup -j $HOME/v.img" ]
}

@test "ventoy config: list, set and get on a temp home (core's lib/anfs/config.sh)" {
  [[ -f "$HOME/.local/lib/anfs/config.sh" ]] || skip "this core's lib/anfs has no config.sh"
  mkdir -p "$XDG_CONFIG_HOME/ventoy"
  cp "$BATS_TEST_DIRNAME/../home/.config/ventoy/ventoy.env" "$XDG_CONFIG_HOME/ventoy/"
  run "$VENTOY" config list
  [ "$status" -eq 0 ]
  [[ "$output" == *"VENTOY_IMAGE_SIZE"$'\t'"64G"$'\t'"default"* ]]
  run "$VENTOY" config set VENTOY_IMAGE_SIZE=32G
  [ "$status" -eq 0 ]
  grep -qx "VENTOY_IMAGE_SIZE=32G" "$XDG_CONFIG_HOME/ventoy/ventoy.local.env"
  run "$VENTOY" config get VENTOY_IMAGE_SIZE
  [ "$output" = "32G" ]
}

@test "every summary is a line that stands alone, the details after a blank line (core's rule)" {
  local name summary first bad=""
  while IFS=$'\t' read -r -d '' name summary; do
    first="${summary%%$'\n'*}"
    (( ${#first} < 72 )) || bad+="$name: ${#first} characters"$'\n'
    [[ "$summary" != *$'\n'* || "${summary#*$'\n'}" == $'\n'* ]] || bad+="$name: no blank line"$'\n'
  done < <("$VENTOY" __summaries)
  [ -z "$bad" ] || { printf '%s' "$bad"; false; }
}

@test "a product's older release on the disk comes in as that release; store:<id> is its newest there, for VENTOY_ARCH" {
  cat > "$XDG_CONFIG_HOME/anfs/isos.yml" <<EOF
---
- id: alp
  arch: {amd64: x86_64, arm64: aarch64}
  find: [{from: "https://example.invalid/", match: 'alp-([0-9.]+)-{arch}\.iso'}]
  file: alp-{version}-{arch}.iso
  url: https://example.invalid/{file}
  releases:
    3.1.0: {sha256: {amd64: $(sha256 old), arm64: $(sha256 arm)}}
    3.2.0: {sha256: {amd64: $(sha256 new)}}
EOF
  printf old > "$STICK/alp-3.1.0-x86_64.iso"
  printf arm > "$STICK/alp-3.1.0-aarch64.iso"
  printf new > "$STICK/alp-3.2.0-x86_64.iso"
  run "$VENTOY" copy disk: store:
  [ "$status" -eq 0 ]
  [ "$(cat "$STORE/alp-3.1.0-x86_64.iso.id")" = "alp@3.1.0:amd64" ]
  [ "$(cat "$STORE/alp-3.1.0-aarch64.iso.id")" = "alp@3.1.0:arm64" ]
  [ "$(cat "$STORE/alp-3.1.0-x86_64.iso.sha256")" = "$(sha256 old)" ]
  run "$VENTOY" ls store:
  [[ "$output" == *"alp@3.1.0"$'\t'"alp-3.1.0-x86_64.iso"* ]]
  [[ "$output" == *"alp@3.2.0"$'\t'"alp-3.2.0-x86_64.iso"* ]]
  # the id is the newest of VENTOY_ARCH's in the store; @3.1 that one; arm64's when asked
  rm -f "$ISOS"/*
  run "$VENTOY" copy store:alp disk:
  [ "$status" -eq 0 ]
  [ -L "$ISOS/alp-3.2.0-x86_64.iso" ] && [ ! -e "$ISOS/alp-3.1.0-x86_64.iso" ]
  run "$VENTOY" copy store:alp@3.1 disk:
  [ -L "$ISOS/alp-3.1.0-x86_64.iso" ]
  VENTOY_ARCH=arm64 run "$VENTOY" copy store:alp disk:
  [ -L "$ISOS/alp-3.1.0-aarch64.iso" ]
}
