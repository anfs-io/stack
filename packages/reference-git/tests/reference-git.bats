#!/usr/bin/env bats
# anfs/reference-git over anfs/git (anfs-k0ski): its config.d file is what git sees, through anfs/git's
# include of config.d.index; a later file of yours, and your own ~/.config/git/config, win; removed,
# git has none of its values. anfs/git's install functions write the include and the index.
#   bats packages/reference-git/tests </dev/null

setup() {
  STACK="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
  T="$BATS_TEST_TMPDIR/t"
  mkdir -p "$T/home/.config/git/config.d"
  T=$(cd -P "$T" && pwd -P)
  ln -s "$STACK/packages/reference-git/home/.config/git/config.d/20-reference.conf" "$T/home/.config/git/config.d/20-reference.conf"
}

e() {
  env -i PATH="$PATH" HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" XDG_STATE_HOME="$T/home/.local/state" \
    GIT_CONFIG_NOSYSTEM=1 "$@" </dev/null
}
# anfs/git's post_install's two steps, or the index alone (its ppm callback, after a change)
include() { e bash -c 'user_message() { :; }; source "$1"; git_config_d_index; _git_include_add' _ "$STACK/packages/git/install.sh"; }
reindex() { e bash -c 'user_message() { :; }; source "$1"; git_config_d_index' _ "$STACK/packages/git/install.sh"; }
g() { e git config --global --includes "$@"; }

@test "the reference's settings are git's: rebase on pull, rerere, main first, the identity" {
  include
  [ "$(g pull.rebase)" = true ]
  [ "$(g rerere.enabled)" = true ]
  [ "$(g init.defaultBranch)" = main ]
  [ -n "$(g user.email)" ]
}

@test "a later file of yours wins over it, and your own config over both" {
  printf '[pull]\n\trebase = false\n[user]\n\temail = me@example.test\n' > "$T/home/.config/git/config.d/30-me.conf"
  include
  [ "$(g pull.rebase)" = false ]
  [ "$(g user.email)" = me@example.test ]
  e git config --global user.email mine@example.test
  [ "$(g --get-all user.email | tail -n 1)" = mine@example.test ]
}

@test "removed: git has none of its values" {
  include
  rm "$T/home/.config/git/config.d/20-reference.conf"
  reindex
  run g pull.rebase
  [ "$status" -eq 1 ]
  run g rerere.enabled
  [ "$status" -eq 1 ]
}
