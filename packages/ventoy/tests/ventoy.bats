#!/usr/bin/env bats
# ventoy — offline: a temp HOME (the ISO store with it), the disk is a directory (VENTOY_DISK),
# nothing is mounted, and a download is a stubbed `curl`.
# The Linux disks, and finding the Ventoy one, are read from stubbed `uname` and `lsblk`.
#
#   bats packages/ventoy/tests/ventoy.bats

unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

# a check that something did not happen (a bare `! cmd` counts only as the last line)
not() { ! "$@"; }

# Every path under HOME (the stick and the store in it) with each file's checksum: -n leaves it
snapshot() {
  (cd "$HOME" && find . -path ./.local/lib -prune -o -print | LC_ALL=C sort | while IFS= read -r f; do
    if [[ -f "$f" && ! -L "$f" ]]; then printf '%s %s\n' "$f" "$(cksum < "$f")"; else printf '%s\n' "$f"; fi
  done)
}

setup() {
  VENTOY="$BATS_TEST_DIRNAME/../home/.local/bin/ventoy"
  local lib="${ANFS_TEST_LIB:-${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}}"
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" && -f "$lib/iso.sh" ]] || skip "anfs's libraries are not installed at $lib"
  mkdir -p "$BATS_TEST_TMPDIR/home/.local/lib" "$BATS_TEST_TMPDIR/bin"
  ln -s "$(cd "$lib" && pwd -P)" "$BATS_TEST_TMPDIR/home/.local/lib/anfs"
  export ANFS_LIB="$(cd -P "$BATS_TEST_TMPDIR/home/.local/lib/anfs" && pwd)"
  HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset VENTOY_HOME VENTOY_DISK VENTOY_ARCH ANFS_DEBUG ANFS_JSON
  unset ANFS_CONFIG_HOME ANFS_DATA_HOME ANFS_CACHE_HOME ANFS_STATE_HOME ANFS_ISO_HOME
  unset VENTOY_CONFIG_HOME VENTOY_DATA_HOME VENTOY_STATE_HOME VENTOY_CACHE_HOME
  export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  export ANFS_LOG=off ANFS_TABLE=tsv
  STICK="$HOME/stick"
  STORE="$XDG_CACHE_HOME/anfs/isos"
  mkdir -p "$STICK" "$STORE" "$XDG_CONFIG_HOME/anfs"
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

@test "help lists the commands, and an unknown one is a usage error; sync, info and disk update are gone" {
  run "$VENTOY" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"list, ls "* && "$output" == *"store  The ISOs ventoy copies"* ]]
  run "$VENTOY" help store
  [[ "$output" == *"VENTOY_ARCH"* ]]
  [[ "$output" != *"VENTOY_ISO_DIR"* && "$output" != *" sync "* && "$output" != *"info "* ]]
  run "$VENTOY" bogus
  [ "$status" -eq 64 ]
  for old in sync info; do
    run "$VENTOY" "$old"
    [ "$status" -eq 64 ]
  done
  run "$VENTOY" disk update
  [ "$status" -eq 64 ]
}

@test "an unknown option is refused with the command's usage line" {
  run "$VENTOY" rm --bogus
  [ "$status" -eq 64 ]
  [[ "$output" == *"usage: ventoy remove [-n] [-y] <place>..."* ]]
}

@test "ls is the disk: each ISO's release against the newest known; unlisted, unchecked, current, outdated" {
  cat > "$XDG_CONFIG_HOME/anfs/isos.yml" <<'EOF'
---
- id: debian
  url: https://example.invalid/debian.iso
  filename: debian-13.iso
- id: alp
  arch: {amd64: x86_64}
  find: [{from: "https://example.invalid/", match: 'alp-([0-9.]+)-{arch}\.iso'}]
  file: alp-{version}-{arch}.iso
  url: https://example.invalid/{file}
- id: fed
  arch: {amd64: x86_64}
  find: [{from: "https://example.invalid/", match: 'fed-([0-9]+)-{arch}\.iso'}]
  file: fed-{version}-{arch}.iso
  url: https://example.invalid/{file}
EOF
  # what iso catalog update found: alp's newest is 3.2.0; fed has not been looked up
  mkdir -p "$XDG_CACHE_HOME/anfs"
  printf 'alp\tamd64\t3.2.0\talp-3.2.0-x86_64.iso\t\t\t2026-11-19\n' > "$XDG_CACHE_HOME/anfs/iso-releases.tsv"
  mkdir -p "$STICK/sub"
  printf a > "$STICK/debian-13.iso"; printf b > "$STICK/alp-3.1.0-x86_64.iso"
  printf c > "$STICK/sub/alp-3.2.0-x86_64.iso"; printf d > "$STICK/fed-44-x86_64.iso"; printf e > "$STICK/mine.iso"
  run "$VENTOY" ls disk:
  [ "$status" -eq 0 ]
  # 3.2.0 is on the disk too: 3.1.0 is replaced (disk prune's), not merely outdated
  [[ "$output" == *"alp"$'\t'"replaced"$'\t'"amd64"$'\t'"3.1.0"$'\t'"alp-3.1.0-x86_64.iso"* ]]
  [[ "$output" == *"debian"$'\t'"current"$'\t'"amd64"$'\t'"-"$'\t'"debian-13.iso"* ]]
  [[ "$output" == *"fed"$'\t'"unchecked"$'\t'"amd64"$'\t'"44"$'\t'"fed-44-x86_64.iso"* ]]
  [[ "$output" == *"-"$'\t'"unlisted"$'\t'"-"$'\t'"-"$'\t'"mine.iso"* ]]
  [[ "$output" == *"alp"$'\t'"current"$'\t'"amd64"$'\t'"3.2.0"$'\t'"sub/alp-3.2.0-x86_64.iso"* ]]
  # some of them: the list flags (a place takes no glob)
  run "$VENTOY" ls disk: --file='sub/*'
  [ "${#lines[@]}" -eq 1 ]
  run "$VENTOY" ls disk: --iso=alp --status=^replaced --columns=file
  [ "$output" = "sub/alp-3.2.0-x86_64.iso" ]
  rm "$STICK/sub/alp-3.2.0-x86_64.iso"
  run "$VENTOY" ls disk: --file='alp*'
  [[ "$output" == *"alp"$'\t'"outdated"$'\t'"amd64"$'\t'"3.1.0"$'\t'"alp-3.1.0-x86_64.iso"* ]]
  run env -u ANFS_TABLE "$VENTOY" ls disk: --file=mine.iso --json
  [[ "$output" == *'"iso":null,"status":"unlisted","architecture":null,"version":null,"file":"mine.iso","size":"1","newest":null}'* ]]
  run "$VENTOY" ls 'disk:alp*'
  [ "$status" -eq 64 ]
  [[ "$output" == *"--file='alp*'"* ]]
  run "$VENTOY" ls "$STICK"
  [ "$status" -eq 64 ]
}

@test "ls store: each file's release, and whether the disk has it" {
  echo debian > "$STORE/debian-13.iso"; echo sum > "$STORE/debian-13.iso.sha256"
  echo arch > "$STORE/arch.iso"; echo stray > "$STORE/stray.iso"; : > "$STORE/x.iso.part"
  echo debian > "$STICK/debian-13.iso"
  run "$VENTOY" ls store:
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [[ "$output" == *"arch"$'\t'"not on disk"$'\t'"amd64"$'\t'"-"$'\t'"arch.iso"* ]]
  [[ "$output" == *"debian"$'\t'"on disk"$'\t'"amd64"$'\t'"-"$'\t'"debian-13.iso"* ]]
  [[ "$output" == *"-"$'\t'"not on disk"$'\t'"-"$'\t'"-"$'\t'"stray.iso"* ]]
  run "$VENTOY" ls store: --iso='deb*'
  [ "${#lines[@]}" -eq 1 ]
  run "$VENTOY" ls --status='not on disk' --sort=file --columns=file
  [ "$output" = $'arch.iso\nstray.iso' ]
  run env -u ANFS_TABLE "$VENTOY" ls store: --file=arch.iso --json
  [[ "$output" == *'"iso":"local/arch","status":"not on disk","architecture":"amd64","version":null,"file":"arch.iso","size":"5","newest":null}'* ]]
  # completion: the places, the disk's ISOs (a directory: no mount), the store's files, the ids
  run "$VENTOY" __complete ls ""
  [[ "$output" == *"disk:"*"store:"* ]]
  run "$VENTOY" __complete rm ""
  [[ "$output" == *$'\n'"disk:debian-13.iso"$'\n'* ]]
  [[ "$output" == *$'\n'"store:debian-13.iso"$'\n'* && "$output" != *"store:x.iso.part"* ]]
  [[ "$output" == *$'\n'"store:debian"$'\n'* && "$output" == *$'\n'"store:arch"* ]]
  [ "$(grep -c '^store:arch.iso$' <<<"$output")" -eq 1 ]
}

@test "rm disk:<glob> asks first and deletes from the disk only" {
  echo a > "$STORE/a.iso"
  echo a > "$STICK/a.iso"; echo b > "$STICK/b.iso"
  run "$VENTOY" rm disk:a.iso </dev/null
  [ "$status" -eq 77 ]
  [ -f "$STICK/a.iso" ]
  run "$VENTOY" rm -y 'disk:a*'
  [ "$status" -eq 0 ]
  [ ! -e "$STICK/a.iso" ] && [ -f "$STORE/a.iso" ] && [ -f "$STICK/b.iso" ]
  run "$VENTOY" rm -y disk:gone.iso
  [ "$status" -eq 1 ]
  [[ "$output" == *"no ISO on the disk matches disk:gone.iso"* ]]
  run "$VENTOY" rm -y a.iso
  [ "$status" -eq 64 ]
  [[ "$output" == *"'a.iso' names no place"* ]]
  run "$VENTOY" rm -y disk:
  [ "$status" -eq 64 ]
  run "$VENTOY" rm -y disk:../a.iso
  [ "$status" -eq 1 ]
}

@test "rm store:<id|glob> deletes from the store with its sum; the disk keeps its copy" {
  echo debian > "$STORE/debian-13.iso"; echo sum > "$STORE/debian-13.iso.sha256"
  echo stray > "$STORE/stray.iso"; echo debian > "$STICK/debian-13.iso"
  run "$VENTOY" rm -y store:debian
  [ "$status" -eq 0 ]
  [ ! -e "$STORE/debian-13.iso" ] && [ ! -e "$STORE/debian-13.iso.sha256" ] && [ -f "$STICK/debian-13.iso" ]
  run "$VENTOY" rm -y 'store:str*'
  [ "$status" -eq 0 ]
  [ ! -e "$STORE/stray.iso" ]
  run "$VENTOY" rm -y store:arch
  [ "$status" -eq 1 ]
  [[ "$output" == *"arch is not in the store"* ]]
}

@test "cp is copy, and the disk commands are a group" {
  echo debian > "$STORE/debian-13.iso"
  run "$VENTOY" cp store:debian disk:
  [ "$status" -eq 0 ]
  [ "$(cat "$STICK/debian-13.iso")" = debian ]
  for old in disks prepare update status path; do
    run "$VENTOY" "$old"
    [ "$status" -eq 64 ]
  done
  run "$VENTOY" disk
  [[ "$output" == *"Usage: ventoy disk <COMMAND>"*"list"*"prepare"*"status"*"prune"*"path"* ]]
  run "$VENTOY" disk path
  [ "$output" = "$STICK" ]
}

@test "isos, get and the iso group are gone: the catalog and the store are the iso tool's" {
  run "$VENTOY" isos
  [ "$status" -eq 64 ]
  run "$VENTOY" get debian
  [ "$status" -eq 64 ]
  run "$VENTOY" iso ls
  [ "$status" -eq 64 ]
  run "$VENTOY" __complete copy ""
  [[ "$output" == *$'\n'"store:debian"$'\n'* && "$output" == *$'\n'"store:arch"* ]]
  local iso="$(cd -P "$HOME/.local/lib/anfs" && pwd)/../../../packages/anfs/home/.local/bin/iso"
  [[ -x "$iso" ]] || skip "no iso beside the libraries"
  touch "$STORE/debian-13.iso" "$STORE/stray.iso"
  echo sum > "$STORE/debian-13.iso.sha256"
  run "$iso" catalog ls
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "local/debian"$'\t'"present"$'\t'"amd64"$'\t'"-"$'\t'"debian-13.iso"$'\t'0* ]]
  [ "${lines[1]}" = "local/arch"$'\t'"missing"$'\t'"amd64"$'\t'"-"$'\t'"arch.iso"$'\t'"-" ]
  run "$iso" ls
  [[ "${lines[0]}" == "local/debian"$'\t'"verified"$'\t'"amd64"$'\t'"-"$'\t'"debian-13.iso"$'\t'0* ]]
  [[ "${lines[1]}" == "-"$'\t'"unlisted"$'\t'"-"$'\t'"-"$'\t'"stray.iso"$'\t'0* ]]
  run "$iso" src ls
  [[ "${lines[0]}" == "local"$'\t'*"isos.yml"$'\t'"2"$'\t'"ok" ]]
}

@test "cp needs a place for every source and a destination last, and downloads nothing" {
  run "$VENTOY" cp debian
  [ "$status" -eq 64 ]
  run "$VENTOY" cp
  [ "$status" -eq 64 ]
  run "$VENTOY" cp debian disk:
  [ "$status" -eq 64 ]
  [[ "$output" == *"'debian' names no place"*"ventoy cp store:debian disk:"* ]]
  run "$VENTOY" cp store:nope disk:
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing in the store matches store:nope"* ]]
  run "$VENTOY" cp store:arch disk:
  [ "$status" -eq 1 ]
  [[ "$output" == *"arch is not in the store (download it with: iso pull arch)"* ]]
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

@test "cp store:<id> disk: copies the file, only what was named, once" {
  echo debian > "$STORE/debian-13.iso"; echo other > "$STORE/other.iso"
  run "$VENTOY" cp store:debian disk:
  [ "$status" -eq 0 ]
  [ ! -L "$STICK/debian-13.iso" ] && [ "$(cat "$STICK/debian-13.iso")" = debian ]
  [ ! -e "$STICK/other.iso" ]
  run "$VENTOY" cp store:debian disk:
  [[ "$output" == *"Skipping debian-13.iso"* ]]
}

@test "cp 'store:<glob>' disk: takes the store's files by name or id, and one no entry names too" {
  echo debian > "$STORE/debian-13.iso"; echo stray > "$STORE/stray.iso"; : > "$STORE/x.iso.part"
  run "$VENTOY" cp 'store:*' disk:
  [ "$status" -eq 0 ]
  [ -f "$STICK/debian-13.iso" ] && [ -f "$STICK/stray.iso" ] && [ ! -e "$STICK/x.iso.part" ]
  run "$VENTOY" cp 'store:deb*' "$HOME"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/debian-13.iso")" = debian ] && [ ! -L "$HOME/debian-13.iso" ]
}

sha256() {
  if command -v sha256sum >/dev/null; then printf '%s' "$1" | sha256sum | cut -d' ' -f1
  else printf '%s' "$1" | shasum -a 256 | cut -d' ' -f1
  fi
}

@test "copy disk: store: brings what the catalog names into the store, checked" {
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
  [[ "$output" == *"arch: arch.iso is not its file"* ]]
  [ ! -e "$STORE/arch.iso" ] && [ ! -e "$STORE/arch.iso.part" ]
  [[ "$output" == *"other.iso: skipped, no catalog entry names other.iso"* ]]
  [ ! -e "$STORE/other.iso" ]
  run "$VENTOY" copy 'disk:deb*' store:
  [ "$status" -eq 0 ]
  [[ "$output" == *"debian: debian-13.iso is in the store already"* ]]
}

@test "copy -a disk: store: adds what the catalog does not name as an entry of your own" {
  command -v yq >/dev/null && yq --version 2>&1 | grep -q mikefarah || skip "no mikefarah yq"
  printf other > "$STICK/other.iso"
  run "$VENTOY" copy -a 'disk:other*' store:
  [ "$status" -eq 0 ]
  [ "$(cat "$STORE/other.iso")" = other ]
  grep -q 'id: other' "$XDG_CONFIG_HOME/anfs/isos.yml"
}

@test "copy disk: <dir> copies into a directory" {
  mkdir -p "$STICK/sub" "$HOME/out"
  printf aaaa > "$STICK/a.iso"; printf bbbb > "$STICK/sub/b.iso"
  run "$VENTOY" copy disk: "$HOME/out"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/out/a.iso")" = aaaa ] && [ "$(cat "$HOME/out/b.iso")" = bbbb ]
  [ ! -e "$HOME/out/a.iso.part" ]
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
        *NAME,MOUNTPOINT*) echo "$d"; [[ "$mnt" == - || -e "$HOME/unmounted" ]] && echo "${d}1" || echo "${d}1 $mnt"; echo "${d}2" ;;
        *TYPE*) echo disk ;;
        *MOUNTPOINT*) [[ "$mnt" == - || -e "$HOME/unmounted" ]] || echo "$mnt" ;;
      esac ;;
  esac
done < "$HOME/disks.txt"
STUB
  # each logs its line; an unmount leaves $HOME/unmounted (lsblk then says nothing is mounted)
  for cmd in mount umount udisksctl; do
    printf '#!/bin/sh\necho "%s $*" >> "$HOME/mount.log"\ncase "%s $1" in *umount*|*unmount*) touch "$HOME/unmounted" ;; *mount*) rm -f "$HOME/unmounted" ;; esac\n' "$cmd" "$cmd" > "$BATS_TEST_TMPDIR/bin/$cmd"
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
  run "$VENTOY" ls disk:
  [ "$status" -eq 0 ]
  [[ "$output" == "-"$'\t'"unlisted"$'\t'"-"$'\t'"-"$'\t'"a.iso"* && "${#lines[@]}" -eq 1 ]]
  [ ! -e "$HOME/mount.log" ]
  run "$VENTOY" disk status
  [ "$status" -eq 0 ]
  [[ "$output" == "Name: /dev/sdb
From: found
Size: 57.3G
Model: SanDisk Ultra Fit
Mounted: ~/media/Ventoy
Pinned: "*"
State: unknown (not prepared by ventoy: ventoy disk prepare reads it, and updates it to "*" if older)" ]]
}

@test "the disk is found and mounted for the command when it is not mounted, then unmounted" {
  disk_stubs
  echo "/dev/sdb usb yes -" > "$HOME/disks.txt"
  run "$VENTOY" ls disk:
  [ "$status" -eq 0 ]
  grep -q "^mount -o ro,uid=$(id -u),gid=$(id -g) /dev/sdb1 " "$HOME/mount.log"
  grep -q "^umount " "$HOME/mount.log"
}

@test "no Ventoy disk, or more than one: VENTOY_DISK has to say" {
  disk_stubs
  echo "/dev/sdc usb no -" > "$HOME/disks.txt"
  run "$VENTOY" ls disk:
  [ "$status" -eq 69 ]
  [[ "$output" == *"no Ventoy disk plugged in"* ]]
  printf '%s\n' "/dev/sdb usb yes -" "/dev/sdc usb yes -" > "$HOME/disks.txt"
  run "$VENTOY" ls disk:
  [ "$status" -eq 1 ]
  [[ "$output" == *"2 Ventoy disks plugged in (/dev/sdb /dev/sdc)"*"VENTOY_DISK"* ]]
  VENTOY_DISK="$STICK" run "$VENTOY" ls disk:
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
  VENTOY_DISK="$HOME/v.img" run "$VENTOY" list disk:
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
  ATTACHED=/dev/loop7 VENTOY_DISK="$HOME/v.img" run "$VENTOY" list disk:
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
  [[ "$output" == *"alp"$'\t'*$'\t'"amd64"$'\t'"3.1.0"$'\t'"alp-3.1.0-x86_64.iso"* ]]
  [[ "$output" == *"alp"$'\t'*$'\t'"amd64"$'\t'"3.2.0"$'\t'"alp-3.2.0-x86_64.iso"* ]]
  # the id is the newest of VENTOY_ARCH's in the store; cp keeps the disk's older one beside it,
  # and says disk prune deletes it; which deletes only that one (never arm64's, the only one of it)
  rm -f "$STICK"/*.iso
  printf old > "$STICK/alp-3.1.0-x86_64.iso"
  run "$VENTOY" copy store:alp disk:
  [ "$status" -eq 0 ]
  [[ "$output" == *"1 older release on the disk, replaced by a newer one there: ventoy disk prune deletes it"* ]]
  [ -f "$STICK/alp-3.2.0-x86_64.iso" ] && [ -f "$STICK/alp-3.1.0-x86_64.iso" ]
  VENTOY_ARCH=arm64 run "$VENTOY" copy store:alp disk:
  [ -f "$STICK/alp-3.1.0-aarch64.iso" ]
  run "$VENTOY" disk prune </dev/null
  [ "$status" -eq 77 ]
  [[ "$output" == *"alp-3.1.0-x86_64.iso (replaced by alp-3.2.0-x86_64.iso)"* ]]
  [ -f "$STICK/alp-3.1.0-x86_64.iso" ]
  run "$VENTOY" disk prune -y
  [ "$status" -eq 0 ]
  [ ! -e "$STICK/alp-3.1.0-x86_64.iso" ] && [ -f "$STICK/alp-3.2.0-x86_64.iso" ] && [ -f "$STICK/alp-3.1.0-aarch64.iso" ]
  run "$VENTOY" disk prune -y
  [[ "$output" == *"Nothing to prune"* ]]
  # an @version asks for that release; the newer stays
  run "$VENTOY" copy store:alp@3.1 disk:
  [ -f "$STICK/alp-3.1.0-x86_64.iso" ] && [ -f "$STICK/alp-3.2.0-x86_64.iso" ]
}

# A real block device for the -b checks (every command that would touch it is a stub), into D;
# a Ventoy release of our own (VENTOY_HOME) whose Ventoy2Disk.sh logs, says $ON_DISK for -l, and
# fails with $V2D_RC
prepare_stubs() {
  D=""
  local d
  for d in /dev/loop0 /dev/sda /dev/vda /dev/mmcblk0 /dev/nvme0n1; do [[ -b "$d" ]] && { D="$d"; break; }; done
  [[ -n "$D" ]] || skip "no block device to stand in"
  disk_stubs
  export VENTOY_HOME="$HOME/vt" ON_DISK=1.1.17
  mkdir -p "$VENTOY_HOME/ventoy"
  echo 1.1.18 > "$VENTOY_HOME/ventoy/version"
  printf '#!/bin/sh\n[ "$1" = -l ] && { echo "Ventoy Version in Disk: $ON_DISK"; exit 0; }\necho "Ventoy2Disk $*" >> "$HOME/mount.log"\nexit ${V2D_RC:-0}\n' > "$VENTOY_HOME/Ventoy2Disk.sh"
}

@test "disk prepare on a Ventoy disk updates it: unmounted for it, mounted again where it was, also when it fails" {
  prepare_stubs
  local d="$D" mnt="$HOME/mnt/My Ventoy"
  echo "$d usb yes $mnt" > "$HOME/disks.txt"
  run "$VENTOY" disk prepare </dev/null
  [ "$status" -eq 77 ]
  [[ "$output" == *"updates Ventoy on $d from 1.1.17 to 1.1.18"*"pass -y"* ]]
  [ ! -e "$HOME/mount.log" ]
  run "$VENTOY" disk prepare -y
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/mount.log")" = "umount ${d}1
Ventoy2Disk -u $d
mount ${d}1 $mnt" ]
  [[ "$output" == *"Mounted ${d}1 on $mnt again"*"Updated Ventoy on $d to 1.1.18"* ]]
  # the record, on the data partition
  grep -q '"ventoy": "1.1.18", "prepared": "'"$(date +%Y-%m-%d)"'"' "$mnt/ventoy/anfs.json"
  # a desktop's automount goes through udisks, and comes back even when the update fails
  rm "$HOME/mount.log"
  echo "$d usb yes /media/me/Ventoy" > "$HOME/disks.txt"
  V2D_RC=1 run "$VENTOY" disk prepare -y
  [ "$status" -ne 0 ]
  [ "$(cat "$HOME/mount.log")" = "udisksctl unmount -b ${d}1
Ventoy2Disk -u $d
udisksctl mount -b ${d}1" ]
  # udisks has not recreated the partition yet: tried again until it has
  rm "$HOME/mount.log"
  printf '#!/bin/sh\necho "udisksctl $*" >> "$HOME/mount.log"\n[ "$1" != unmount ] || { touch "$HOME/unmounted"; exit 0; }\n[ -e "$HOME/back" ] || { touch "$HOME/back"; exit 1; }\nrm -f "$HOME/unmounted"\n' > "$BATS_TEST_TMPDIR/bin/udisksctl"
  run "$VENTOY" disk prepare -y
  [ "$status" -eq 0 ]
  [ "$(grep -c '^udisksctl mount' "$HOME/mount.log")" -eq 2 ]
  [[ "$output" == *"Mounted ${d}1 on /media/me/Ventoy again"* ]]
}

@test "disk prepare: nothing to do when the disk has the pinned release; never a downgrade; the record kept right" {
  prepare_stubs
  local d="$D" mnt="$HOME/mnt/v"
  echo "$d usb yes $mnt" > "$HOME/disks.txt"
  ON_DISK=1.1.18 run "$VENTOY" disk prepare
  [ "$status" -eq 0 ]
  [[ "$output" == *"has Ventoy 1.1.18, the release pinned here: nothing to update"* ]]
  [ ! -e "$HOME/mount.log" ]
  # prepared elsewhere: the record is written now
  grep -q '"ventoy": "1.1.18"' "$mnt/ventoy/anfs.json"
  ON_DISK=1.1.20 run "$VENTOY" disk prepare -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"newer than the 1.1.18 pinned here; not downgrading it"* ]]
  [ ! -e "$HOME/mount.log" ]
}

@test "disk status: the disk, and the Ventoy its record says against the pin; cp offers the update" {
  prepare_stubs
  local d="$D" mnt="$HOME/mnt/v"
  mkdir -p "$mnt/ventoy"
  echo "$d usb yes $mnt" > "$HOME/disks.txt"
  printf '{"ventoy": "1.1.17", "prepared": "2026-11-01", "by": "anfs/ventoy"}\n' > "$mnt/ventoy/anfs.json"
  run "$VENTOY" disk status
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nVentoy: 1.1.17\nPrepared: 2026-11-01\nPinned: 1.1.18\nState: outdated (1.1.18 is pinned here: ventoy disk prepare updates it, ISOs kept)' ]]
  run env -u ANFS_TABLE "$VENTOY" disk status --json
  [[ "$output" == *'"ventoy":"1.1.17","prepared":"2026-11-01","pinned":"1.1.18","state":"outdated"}'* ]]
  # the documented keys (stack AGENTS.md), and from; null for what is not there
  [ "$(yq -p json -o json -I0 'keys' <<< "$output")" = '["disk","from","size","name","mounted","ventoy","prepared","pinned","state"]' ]
  # cp to the disk says so (no terminal: no question), and copies
  unset VENTOY_HOME
  mkdir -p "$HOME/.local/lib/ventoy"
  cp "$BATS_TEST_DIRNAME/../home/.local/lib/ventoy/pins.yml" "$HOME/.local/lib/ventoy/"
  echo debian > "$STORE/debian-13.iso"
  run "$VENTOY" cp store:debian disk: </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"The disk has Ventoy 1.1.17; 1.1.18 is pinned here: ventoy disk prepare updates it"* ]]
  [ -f "$mnt/debian-13.iso" ]
  printf '{"ventoy": "1.1.18", "prepared": "2026-11-20"}\n' > "$mnt/ventoy/anfs.json"
  run "$VENTOY" disk status
  [[ "$output" == *$'\nVentoy: 1.1.18\nPrepared: 2026-11-20\nPinned: 1.1.18\nState: current (the release pinned here)' ]]
}

@test "the pinned release is fetched the first time a disk command needs it, checked, and kept" {
  prepare_stubs
  unset VENTOY_HOME
  export ANFS_PIN_PLATFORM=linux-arm64  # uname is a stub that only says Linux
  local d="$D" mnt="$HOME/mnt/v"
  echo "$d usb yes $mnt" > "$HOME/disks.txt"
  # a release tarball, served by curl, its sum pinned
  mkdir -p "$BATS_TEST_TMPDIR/rel/ventoy-1.1.18/ventoy" "$BATS_TEST_TMPDIR/web" "$HOME/.local/lib/ventoy"
  echo 1.1.18 > "$BATS_TEST_TMPDIR/rel/ventoy-1.1.18/ventoy/version"
  cp "$HOME/vt/Ventoy2Disk.sh" "$BATS_TEST_TMPDIR/rel/ventoy-1.1.18/"
  tar -czf "$BATS_TEST_TMPDIR/web/ventoy-1.1.18-linux.tar.gz" -C "$BATS_TEST_TMPDIR/rel" ventoy-1.1.18
  sed "s/: d86ff9de[0-9a-f]*/: $(sha256sum "$BATS_TEST_TMPDIR/web/ventoy-1.1.18-linux.tar.gz" | cut -d' ' -f1)/" \
    "$BATS_TEST_DIRNAME/../home/.local/lib/ventoy/pins.yml" > "$HOME/.local/lib/ventoy/pins.yml"
  printf '#!/bin/sh\nfor a; do case "$a" in https://*) u="$a" ;; esac; done\nprev=""; for a; do [ "$prev" = -o ] && o="$a"; prev="$a"; done\necho "$u" >> "$HOME/fetched"\ncp "%s/${u##*/}" "$o"\n' "$BATS_TEST_TMPDIR/web" > "$BATS_TEST_TMPDIR/bin/curl"
  chmod +x "$BATS_TEST_TMPDIR/bin/curl"
  ON_DISK=1.1.18 run "$VENTOY" disk prepare
  [ "$status" -eq 0 ]
  [[ "$output" == *"Fetching Ventoy 1.1.18 (the release anfs/ventoy pins)"*"nothing to update"* ]]
  [ "$(cat "$HOME/fetched")" = "https://github.com/ventoy/Ventoy/releases/download/v1.1.18/ventoy-1.1.18-linux.tar.gz" ]
  [ -f "$XDG_DATA_HOME/ventoy/v1.1.18/ventoy-1.1.18/Ventoy2Disk.sh" ]
  ON_DISK=1.1.18 run "$VENTOY" disk prepare
  [[ "$output" != *"Fetching"* ]]
  [ "$(wc -l < "$HOME/fetched")" -eq 1 ]
}

@test "plugin sync: adds and updates what differs, leaves what is the same, and lists each" {
  mkdir -p "$HOME/build/script" "$STICK/ventoy/script"
  echo '{"auto_install": []}' > "$HOME/build/ventoy.json"
  echo "new" > "$HOME/build/script/pve2.cfg"
  echo "same" > "$HOME/build/script/pve3.cfg"
  echo "old" > "$STICK/ventoy/script/pve2.cfg"
  echo "same" > "$STICK/ventoy/script/pve3.cfg"
  run "$VENTOY" plugin sync "$HOME/build"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'script/pve2.cfg\tupdated'* ]]
  [[ "$output" == *$'script/pve3.cfg\tsame'* ]]
  [[ "$output" == *$'ventoy.json\tadded'* ]]
  [ "$(cat "$STICK/ventoy/script/pve2.cfg")" = new ]
  [ "$(cat "$STICK/ventoy/ventoy.json")" = '{"auto_install": []}' ]
}

@test "plugin sync: removes what the directory does not have, asking first; -y does not ask; the record is never touched" {
  mkdir -p "$HOME/build" "$STICK/ventoy/script"
  echo '{}' > "$HOME/build/ventoy.json"
  echo "gone" > "$STICK/ventoy/script/old.cfg"
  echo '{"ventoy": "1.1.0"}' > "$STICK/ventoy/anfs.json"
  # no terminal and no -y: refused, nothing changed
  run "$VENTOY" plugin sync "$HOME/build"
  [ "$status" -eq 77 ]
  [ -f "$STICK/ventoy/script/old.cfg" ] && [ ! -f "$STICK/ventoy/ventoy.json" ]
  run "$VENTOY" plugin sync -y "$HOME/build"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'script/old.cfg\tremoved'* ]]
  [ ! -e "$STICK/ventoy/script" ]                      # emptied, so gone
  [ -f "$STICK/ventoy/anfs.json" ] && [ -f "$STICK/ventoy/ventoy.json" ]
  [[ "$output" != *anfs.json* ]]
}

@test "plugin sync -n says what would change and changes nothing; --json is the rows" {
  mkdir -p "$HOME/build" "$STICK/ventoy"
  echo '{}' > "$HOME/build/ventoy.json"
  echo "x" > "$STICK/ventoy/stale.cfg"
  run "$VENTOY" plugin sync -n "$HOME/build"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'ventoy.json\twould add'* && "$output" == *$'stale.cfg\twould remove'* ]]
  [ -f "$STICK/ventoy/stale.cfg" ] && [ ! -f "$STICK/ventoy/ventoy.json" ]
  run env -u ANFS_TABLE "$VENTOY" plugin sync -n --json "$HOME/build"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json '.[] | select(.file == "ventoy.json") | .status')" = "would add" ]
}

@test "plugin sync refuses an invalid ventoy.json, the record in the source, and a missing directory" {
  mkdir -p "$HOME/build"
  echo '{"auto_install": [' > "$HOME/build/ventoy.json"
  run "$VENTOY" plugin sync -y "$HOME/build"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not valid JSON; nothing changed"* ]]
  [ ! -e "$STICK/ventoy/ventoy.json" ]
  echo '{}' > "$HOME/build/ventoy.json"
  echo '{}' > "$HOME/build/anfs.json"
  run "$VENTOY" plugin sync -y "$HOME/build"
  [ "$status" -eq 1 ]
  [[ "$output" == *"disk prepare's record"* ]]
  run "$VENTOY" plugin sync -y "$HOME/nowhere"
  [ "$status" -eq 1 ]
}

@test "plugin list: the files under ventoy/, without the record" {
  mkdir -p "$STICK/ventoy/script"
  echo '{}' > "$STICK/ventoy/ventoy.json"
  echo x > "$STICK/ventoy/script/pve2.cfg"
  echo '{}' > "$STICK/ventoy/anfs.json"
  run "$VENTOY" plugin ls
  [ "$status" -eq 0 ]
  [[ "$output" == *"script/pve2.cfg"* && "$output" == *"ventoy.json"* && "$output" != *anfs.json* ]]
  run "$VENTOY" plugin ls 'script/*' --columns=file
  [ "$output" = script/pve2.cfg ]
}

# --- -n: the plan, nothing changed ---------------------------------------------------------------

@test "rm -n: each ISO deleted from the disk and the store, nothing changed; without -y the plan before the question" {
  echo debian > "$STORE/debian-13.iso"; echo sum > "$STORE/debian-13.iso.sha256"
  echo a > "$STICK/a.iso"; echo b > "$STICK/b.iso"
  local before
  before=$(snapshot)
  run "$VENTOY" rm -n 'disk:a*' store:debian
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "${lines[0]}" = "Plan for ventoy remove disk:a* store:debian; nothing is changed (-n):" ]
  [[ "${lines[1]}" == "  delete   disk:   2      a.iso" ]]
  [[ "${lines[2]}" == "  delete   store:  7      debian-13.iso (with its .sha256 and .id)" ]]
  [ "${lines[3]}" = "Nothing is changed (-n)" ]
  [ "$(snapshot)" = "$before" ]
  run "$VENTOY" rm --dry-run disk:gone.iso
  [ "$status" -eq 1 ]
  [ "$(snapshot)" = "$before" ]
  run "$VENTOY" rm disk:a.iso </dev/null
  [ "$status" -eq 77 ]
  [[ "$output" == "ventoy remove disk:a.iso will:"*"delete   disk:   2      a.iso"* ]]
  [ "$(snapshot)" = "$before" ]
}

@test "disk prune -n: each replaced ISO and what replaces it, nothing deleted" {
  cat > "$XDG_CONFIG_HOME/anfs/isos.yml" <<'EOF'
---
- id: alp
  arch: {amd64: x86_64}
  find: [{from: "https://example.invalid/", match: 'alp-([0-9.]+)-{arch}\.iso'}]
  file: alp-{version}-{arch}.iso
  url: https://example.invalid/{file}
EOF
  printf old > "$STICK/alp-3.1.0-x86_64.iso"; printf new > "$STICK/alp-3.2.0-x86_64.iso"
  local before
  before=$(snapshot)
  run "$VENTOY" disk prune -n
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$output" = "Plan for ventoy disk prune; nothing is changed (-n):
  delete   3      alp-3.1.0-x86_64.iso (replaced by alp-3.2.0-x86_64.iso)
Nothing is changed (-n)" ]
  [ "$(snapshot)" = "$before" ]
  rm "$STICK/alp-3.1.0-x86_64.iso"
  run "$VENTOY" disk prune -n
  [[ "$output" == *"nothing  no ISO on the disk has a newer release of it there"* ]]
}

@test "copy -n: each ISO copied or skipped, to the disk, the store and a directory; nothing copied" {
  echo debian > "$STORE/debian-13.iso"; echo stray > "$STORE/stray.iso"
  echo stray > "$STICK/stray.iso"; printf other > "$STICK/other.iso"
  mkdir -p "$HOME/out"
  local before
  before=$(snapshot)
  run "$VENTOY" cp -n 'store:*' disk:
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [[ "$output" == "Plan for ventoy copy store:* disk:; nothing is changed (-n):"* ]]
  [[ "$output" == *"copy     store:debian-13.iso -> ~/stick/debian-13.iso (7)"* ]]
  [[ "$output" == *"skip     stray.iso: stray.iso is in ~/stick already"* ]]
  run "$VENTOY" cp -n disk: store:
  [[ "$output" == *"skip     disk:other.iso: no catalog entry names other.iso (--add makes it one of your own)"* ]]
  run "$VENTOY" cp -n -a 'disk:oth*' store:
  [[ "$output" == *"add      disk:other.iso to the store as other, a catalog entry of your own"* ]]
  run "$VENTOY" cp --dry-run 'disk:oth*' "$HOME/out"
  [[ "$output" == *"copy     disk:other.iso -> ~/out/other.iso (5)"* ]]
  [ "$(snapshot)" = "$before" ]
  # the disk not mounted: -n mounts nothing, and says so
  disk_stubs
  echo "/dev/sdz usb yes -" > "$HOME/disks.txt"
  before=$(snapshot)
  run "$VENTOY" cp -n store:debian disk:
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown  the disk's ISOs: it is not mounted, and -n mounts nothing"* ]]
  [ ! -e "$HOME/mount.log" ]
  [ "$(snapshot)" = "$before" ]
}

@test "disk prepare -n: a new image (made, attached, Ventoy installed): nothing made, nothing attached" {
  linux_stubs
  export VENTOY_HOME="$HOME/vt"
  mkdir -p "$VENTOY_HOME/ventoy"
  echo 1.1.18 > "$VENTOY_HOME/ventoy/version"
  printf '#!/bin/sh\necho "Ventoy2Disk $*" >> "$HOME/mount.log"\n' > "$VENTOY_HOME/Ventoy2Disk.sh"
  local before
  before=$(snapshot)
  run "$VENTOY" disk prepare -n "$HOME/v.img" --size 2G -g
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$output" = "Plan for ventoy disk prepare $HOME/v.img; nothing is changed (-n):
  make     $HOME/v.img (a sparse disk image of 2G): it is not there
  attach   it as a loop device (losetup), detached at the end
  erase    the image $HOME/v.img: Ventoy 1.1.18 installed (Ventoy2Disk.sh -i -g); ALL DATA on it is lost
  record   Ventoy 1.1.18 in ventoy/anfs.json on its data partition (for disk status)
Nothing is changed (-n)" ]
  [ "$(snapshot)" = "$before" ]
  [ ! -e "$HOME/losetup.log" ] && [ ! -e "$HOME/mount.log" ]
  # an image there: attached, then updated or installed; only losetup -j asked
  : > "$HOME/w.img"
  before=$(snapshot)
  run "$VENTOY" disk prepare -n "$HOME/w.img"
  [ "$status" -eq 0 ]
  [[ "$output" == *"attach   $HOME/w.img as a loop device (losetup)"*"ventoy disk status $HOME/w.img says which"* ]]
  [ "$(cat "$HOME/losetup.log")" = "losetup -j $HOME/w.img" ]
  rm "$HOME/losetup.log"
  [ "$(snapshot)" = "$before" ]
}

@test "disk prepare -n on a disk: the update (unmounted, mounted again) or the install (erased); nothing run" {
  prepare_stubs
  local d="$D" mnt="$HOME/mnt/v" before
  echo "$d usb yes $mnt" > "$HOME/disks.txt"
  before=$(snapshot)
  run "$VENTOY" disk prepare -n
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [[ "$output" == *"unmount  ${d}1 from $mnt (for the update"*"update   Ventoy on $d from 1.1.17 to 1.1.18 (Ventoy2Disk.sh -u): its ISOs are kept"* ]]
  [ ! -e "$HOME/mount.log" ]
  ON_DISK=1.1.18 run "$VENTOY" disk prepare -n
  [[ "$output" == *"nothing  $d has Ventoy 1.1.18, the release pinned here"* ]]
  ON_DISK=1.1.20 run "$VENTOY" disk prepare -n
  [ "$status" -eq 1 ]
  [[ "$output" == *"refuse   $d has Ventoy 1.1.20, newer than the 1.1.18 pinned here"* ]]
  [ "$(snapshot)" = "$before" ]
  echo "$d usb no -" > "$HOME/disks.txt"
  before=$(snapshot)
  run "$VENTOY" disk prepare -n "$d"
  [[ "$output" == *"erase    $d ("*"): Ventoy 1.1.18 installed (Ventoy2Disk.sh -i); ALL DATA on it is lost"* ]]
  [ ! -e "$HOME/mount.log" ]
  [ "$(snapshot)" = "$before" ]
  # no -y: the plan, then the question
  echo "$d usb yes $mnt" > "$HOME/disks.txt"
  run "$VENTOY" disk prepare </dev/null
  [ "$status" -eq 77 ]
  [[ "$output" == *"ventoy disk prepare $d will:"*"update   Ventoy on $d"* ]]
}
