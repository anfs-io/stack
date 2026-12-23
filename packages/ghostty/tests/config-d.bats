#!/usr/bin/env bats
# config.d (anfs-k0ski): install.sh writes config.d.index (one optional config-file per
# config.d/*.conf, in name order), ppm's callback writes it again after a run, and post_remove takes
# it away. anfs/ghostty's config alone is Ghostty's defaults and its ssh integration; a package's
# file in config.d changes Ghostty; gone, the defaults again (`ghostty +show-config`, when Ghostty is
# installed). A temp HOME with every XDG_* inside.
#
#   bats packages/ghostty/tests/config-d.bats

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$BATS_TEST_TMPDIR/t"
  mkdir -p "$T/home/.config/ghostty"
  T=$(cd -P "$T" && pwd -P)
  CONF="$T/home/.config/ghostty"
  ln -s "$PKG/home/.config/ghostty/config" "$CONF/config"
  GHOSTTY=/Applications/Ghostty.app/Contents/MacOS/ghostty
  [ -x "$GHOSTTY" ] || GHOSTTY=$(command -v ghostty || true)
}

hook() {
  env -i PATH="$PATH" HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" XDG_STATE_HOME="$T/home/.local/state" \
    bash -c 'source "$1/install.sh"; shift; for f; do "$f" || exit; done' _ "$PKG" "$@" </dev/null
}

# What differs from Ghostty's defaults, with the temp HOME
shown() {
  [ -n "$GHOSTTY" ] || skip "no Ghostty"
  (cd "$T" && env -i PATH="$PATH" HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" \
    timeout 20 "$GHOSTTY" +show-config </dev/null 2>/dev/null | grep -v '^config-file = ')
}

@test "the index: one optional config-file per conf.d file, in name order, and only .conf" {
  mkdir -p "$CONF/config.d"
  : > "$CONF/config.d/20-b.conf"; : > "$CONF/config.d/10-a.conf"; : > "$CONF/config.d/notes.txt"
  hook post_install
  [ "$(grep -v '^#' "$CONF/config.d.index")" = "$(printf 'config-file = ?config.d/10-a.conf\nconfig-file = ?config.d/20-b.conf')" ]
}

@test "anfs/ghostty alone: the defaults and the ssh integration; a conf.d file changes Ghostty; gone, the defaults again" {
  hook post_install
  [[ "$(shown)" == *"shell-integration-features = "*ssh-env,ssh-terminfo* ]]
  [[ "$(shown)" != *"macos-option-as-alt"* ]]
  mkdir -p "$T/pkg"
  printf 'macos-option-as-alt = true\n' > "$T/pkg/20-test.conf"
  ln -s "$T/pkg/20-test.conf" "$CONF/config.d/20-test.conf"
  hook ghostty_ppm_changed
  [[ "$(shown)" == *"macos-option-as-alt = true"* ]]
  rm "$CONF/config.d/20-test.conf"
  hook ghostty_ppm_changed
  [[ "$(shown)" != *"macos-option-as-alt"* ]]
}

@test "removed: the index and an empty config.d go; a file of yours in config.d keeps it" {
  hook post_install
  hook post_remove
  [ ! -e "$CONF/config.d.index" ]
  [ ! -e "$CONF/config.d" ]
  hook post_install
  : > "$CONF/config.d/mine.conf"
  hook post_remove
  [ -f "$CONF/config.d/mine.conf" ]
}
