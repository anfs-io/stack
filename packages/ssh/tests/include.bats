#!/usr/bin/env bats
# The Include line in your own ~/.ssh/config: install.sh's post_install adds it and records what it
# found; post_remove takes back only what it added (the line; the file when it made it and nothing
# else is in it), and never another file in ~/.ssh. ppm's add_to_file/remove_from_file are core's
# own (lib/ppm/core.sh); a temp HOME with every XDG_* inside.
#
#   bats packages/ssh/tests/include.bats

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  # core's: ANFS_TEST_LIB's checkout (its distro/lib/anfs), else the installed source anfs/kernel
  if [[ -n "${ANFS_TEST_LIB:-}" ]]; then CORE_SH="$ANFS_TEST_LIB/../ppm/core.sh"
  else CORE_SH="${XDG_DATA_HOME:-$HOME/.local/share}/anfs/sources/anfs/kernel/distro/lib/ppm/core.sh"; fi
  [[ -f "$CORE_SH" ]] || skip "core's ppm is not at $CORE_SH"
  T="$BATS_TEST_TMPDIR/t"
  mkdir -p "$T/home" "$T/config" "$T/state" "$T/data" "$T/cache"
  CONFIG="$T/home/.ssh/config"
  RECORD="$T/state/ssh/include"
  LINE='Include config.d/*.conf'
}

# hook <function>...: bash with core.sh and install.sh sourced, the temp HOME, no authorized_keys URL
hook() {
  env -i PATH="$PATH" HOME="$T/home" XDG_CONFIG_HOME="$T/config" XDG_STATE_HOME="$T/state" \
    XDG_DATA_HOME="$T/data" XDG_CACHE_HOME="$T/cache" bash -c '
      os() { case "$(uname -s)" in Darwin) echo macos ;; *) echo linux ;; esac; }
      source "$1"; source "$2/install.sh"; shift 2
      for f; do "$f" || exit; done' _ "$CORE_SH" "$PKG" "$@" </dev/null
}

@test "no ~/.ssh/config: install makes it with the line; remove deletes it and the record" {
  run hook post_install
  [ "$status" -eq 0 ]
  [ "$(cat "$CONFIG")" = "$LINE" ]
  [ "$(cat "$RECORD")" = "created
added" ]
  run hook post_remove
  [ "$status" -eq 0 ]
  [ ! -e "$CONFIG" ]
  [ ! -e "$T/state/ssh" ]
  [ -d "$T/home/.ssh" ]
}

@test "a config of yours: the line goes first, your lines and the file stay" {
  mkdir -p "$T/home/.ssh"
  printf 'Host a\n  User me\n\n' > "$CONFIG"
  chmod 600 "$CONFIG"
  cp "$CONFIG" "$T/mine"
  hook post_install
  [ "$(cat "$RECORD")" = added ]
  [ "$(head -n 1 "$CONFIG")" = "$LINE" ]
  [ "$(tail -n +2 "$CONFIG")" = "$(cat "$T/mine")" ]
  hook post_remove
  cmp "$CONFIG" "$T/mine"
  [ "$(stat -f %Lp "$CONFIG" 2>/dev/null || stat -c %a "$CONFIG")" = 600 ]
}

@test "made by the install, then written in: only the line goes" {
  hook post_install
  echo 'Host b' >> "$CONFIG"
  hook post_remove
  [ "$(cat "$CONFIG")" = "Host b" ]
}

@test "an empty config of yours stays, empty" {
  mkdir -p "$T/home/.ssh"
  : > "$CONFIG"
  hook post_install post_remove
  [ -f "$CONFIG" ] && [ ! -s "$CONFIG" ]
}

@test "the line was yours already: remove leaves it" {
  mkdir -p "$T/home/.ssh"
  printf '%s\nHost c\n' "$LINE" > "$CONFIG"
  hook post_install
  [ ! -s "$RECORD" ]
  [ "$(grep -cxF "$LINE" "$CONFIG")" -eq 1 ]
  hook post_remove
  [ "$(cat "$CONFIG")" = "$LINE
Host c" ]
  [ ! -e "$RECORD" ]
}

@test "an install over an install keeps the first record; one line, then none" {
  hook post_install post_install
  [ "$(grep -cxF "$LINE" "$CONFIG")" -eq 1 ]
  [ "$(cat "$RECORD")" = "created
added" ]
  hook post_remove
  [ ! -e "$CONFIG" ]
}

@test "no record (installed before there was one): remove leaves the line" {
  mkdir -p "$T/home/.ssh"
  echo "$LINE" > "$CONFIG"
  hook post_remove
  [ "$(cat "$CONFIG")" = "$LINE" ]
}

@test "no other file in ~/.ssh is touched" {
  mkdir -p "$T/home/.ssh/config.d"
  echo key > "$T/home/.ssh/id_ed25519"
  echo pub > "$T/home/.ssh/authorized_keys"
  echo frag > "$T/home/.ssh/config.d/05-x.conf"
  echo host > "$T/home/.ssh/known_hosts"
  before=$(cd "$T/home/.ssh" && find . -type f ! -name config -exec ls -l {} + | sort)
  sums=$(cd "$T/home/.ssh" && find . -type f ! -name config -exec cksum {} + | sort)
  hook post_install post_remove
  [ "$(cd "$T/home/.ssh" && find . -type f ! -name config -exec ls -l {} + | sort)" = "$before" ]
  [ "$(cd "$T/home/.ssh" && find . -type f ! -name config -exec cksum {} + | sort)" = "$sums" ]
  [ ! -e "$CONFIG" ]
}
