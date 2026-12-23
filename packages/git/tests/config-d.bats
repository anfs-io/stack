#!/usr/bin/env bats
# config.d (anfs-k0ski): install.sh's post_install puts one include first in your own
# ~/.config/git/config, of config.d.index, and writes the index (one include per
# config.d/*.conf); ppm's callback writes it again after a run; post_remove takes back only what the
# install added. anfs/git alone is stock git; a package's file in config.d changes it; that file
# gone, git is stock again. A temp HOME with every XDG_* inside; no system config.
#
#   bats packages/git/tests/config-d.bats

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$BATS_TEST_TMPDIR/t"
  mkdir -p "$T/home"
  T=$(cd -P "$T" && pwd -P)
  CONF="$T/home/.config/git"
  CONFIG="$CONF/config"
  RECORD="$T/home/.local/state/git/include"
}

# hook <function>...: bash with install.sh sourced, the temp HOME
hook() {
  env -i PATH="$PATH" HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" XDG_STATE_HOME="$T/home/.local/state" \
    XDG_DATA_HOME="$T/home/.local/share" XDG_CACHE_HOME="$T/home/.cache" bash -c '
      user_message() { echo "msg: $*"; }
      source "$1/install.sh"; shift
      for f; do "$f" || exit; done' _ "$PKG" "$@" </dev/null
}

# git as you would run it, outside any repo, with the temp HOME and no system file
g() {
  (cd "$T" && env -i PATH="$PATH" HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" GIT_CONFIG_NOSYSTEM=1 git "$@" </dev/null)
}

# a package's file in config.d (a link, as ppm places it)
content() {
  mkdir -p "$T/pkg" "$CONF/config.d"
  printf '[pull]\n\trebase = true\n[user]\n\tname = From A Package\n' > "$T/pkg/20-test.conf"
  ln -s "$T/pkg/20-test.conf" "$CONF/config.d/20-test.conf"
}

@test "no config: the install makes it with the include and records it; the index lists config.d" {
  run hook post_install
  [ "$status" -eq 0 ]
  [ "$(cat "$CONFIG")" = "$(printf '[include]\n\tpath = config.d.index')" ]
  [ "$(cat "$RECORD")" = "created
added" ]
  [ -d "$CONF/config.d" ]
  # stock git: nothing set but the include
  [ "$(g config -l)" = "include.path=config.d.index" ]
}

@test "a package's file in config.d changes git; gone, git is stock again (the index after each ppm run)" {
  hook post_install
  content
  hook git_ppm_changed
  [ "$(g config pull.rebase)" = true ]
  [ "$(g config user.name)" = "From A Package" ]
  # what your own file says wins over a package's
  g config --global user.name "Your Own"
  [ "$(g config user.name)" = "Your Own" ]
  rm "$CONF/config.d/20-test.conf"
  hook git_ppm_changed
  run g config pull.rebase
  [ "$status" -eq 1 ]
  ! grep -q 20-test "$CONF/config.d.index"
}

@test "removed: the include, the file it made (empty), the index and an empty config.d go" {
  hook post_install
  hook post_remove
  [ ! -e "$CONFIG" ]
  [ ! -e "$CONF/config.d.index" ]
  [ ! -e "$CONF/config.d" ]
  [ ! -e "$T/home/.local/state/git" ]
}

@test "a config of yours: the include goes first, your lines stay, and only the include is taken back" {
  mkdir -p "$CONF"
  printf '[user]\n\tname = Me\n\temail = me@example.com\n' > "$CONFIG"
  chmod 600 "$CONFIG"
  cp "$CONFIG" "$T/mine"
  hook post_install
  [ "$(cat "$RECORD")" = added ]
  [ "$(head -n 2 "$CONFIG")" = "$(printf '[include]\n\tpath = config.d.index')" ]
  [ "$(tail -n +3 "$CONFIG")" = "$(cat "$T/mine")" ]
  # twice: still one include
  hook post_install
  [ "$(grep -c 'config.d.index' "$CONFIG")" -eq 1 ]
  hook post_remove
  cmp "$CONFIG" "$T/mine"
  [ "$(stat -f %Lp "$CONFIG" 2>/dev/null || stat -c %a "$CONFIG")" = 600 ]
}

@test "made by the install, then written by git config --global: the file stays, the include goes" {
  hook post_install
  g config --global user.email me@example.com
  hook post_remove
  [ -f "$CONFIG" ]
  [ "$(g config -l)" = "user.email=me@example.com" ]
}

@test "the include there already (yours): the remove leaves it" {
  mkdir -p "$CONF"
  printf '[include]\n\tpath = config.d.index\n' > "$CONFIG"
  hook post_install
  [ "$(cat "$RECORD")" = "" ]
  hook post_remove
  [ "$(cat "$CONFIG")" = "$(printf '[include]\n\tpath = config.d.index')" ]
}

@test "a config that links to nothing is never written through" {
  mkdir -p "$CONF"
  ln -s "$T/nowhere/config" "$CONFIG"
  run hook post_install
  [ "$status" -eq 0 ]
  [[ "$output" == *"link to nothing"* ]]
  [ ! -e "$T/nowhere" ]
}

@test "the identity a package gives is the one the setup step finds (--includes)" {
  hook post_install
  content
  hook git_ppm_changed
  [ "$(g config --global --includes user.name)" = "From A Package" ]
  grep -q 'git config --global --includes user.name' "$PKG/install.sh"
}
