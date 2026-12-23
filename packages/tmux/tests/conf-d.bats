#!/usr/bin/env bats
# conf.d (anfs-k0ski): anfs/tmux's tmux.conf alone is stock tmux (and tpm); a package's file in
# ~/.config/tmux/conf.d changes it; that file gone, tmux is stock again. Each case starts a tmux
# server of its own on a private socket in the temp HOME (never the person's), reads its options
# and keys, and kills that server. No tpm is cloned: its `run` line fails quietly, as before an
# install.
#
#   bats packages/tmux/tests/conf-d.bats

setup() {
  command -v tmux >/dev/null || skip "no tmux"
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$BATS_TEST_TMPDIR/t"
  mkdir -p "$T/home/.config/tmux/conf.d"
  T=$(cd -P "$T" && pwd -P)
  ln -s "$PKG/home/.config/tmux/tmux.conf" "$T/home/.config/tmux/tmux.conf"
  SOCK="$T/tmux.sock"
}

teardown() { [[ -z "${SOCK:-}" ]] || t kill-server 2>/dev/null || true; }

t() {
  env -i PATH="$PATH" HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" TERM=xterm-256color \
    timeout 10 tmux -S "$SOCK" "$@" </dev/null
}

# A server from the package's tmux.conf, or with no config at all (stock)
start() { t -f "${1:-$T/home/.config/tmux/tmux.conf}" new-session -d -s k0ski; }

@test "anfs/tmux alone: the same options and keys as tmux with no config, and tpm's" {
  start /dev/null
  t show -g | grep -v -e '^@' > "$T/stock"
  t list-keys > "$T/stock-keys"
  t kill-server
  start
  t show -g | grep -v -e '^@' > "$T/framework"
  t list-keys > "$T/framework-keys"
  diff "$T/stock" "$T/framework"
  diff "$T/stock-keys" "$T/framework-keys"
  [ "$(t show -gv prefix)" = C-b ]
  [ "$(t show -gv @plugin)" = tmux-plugins/tpm ]
  [ "$(t show-environment -g TMUX_PLUGIN_MANAGER_PATH)" = 'TMUX_PLUGIN_MANAGER_PATH=$HOME/.local/share/tmux/plugins' ]
}

@test "a package's conf.d file changes tmux; gone, tmux is stock again" {
  mkdir -p "$T/pkg"
  printf 'set -g prefix C-a\nset -g base-index 1\nset -g @plugin tmux-plugins/tmux-sensible\n' > "$T/pkg/20-test.conf"
  ln -s "$T/pkg/20-test.conf" "$T/home/.config/tmux/conf.d/20-test.conf"
  start
  [ "$(t show -gv prefix)" = C-a ]
  [ "$(t show -gv base-index)" = 1 ]
  t kill-server
  rm "$T/home/.config/tmux/conf.d/20-test.conf"
  start
  [ "$(t show -gv prefix)" = C-b ]
  [ "$(t show -gv base-index)" = 0 ]
}

@test "files in conf.d are read in name order" {
  printf 'set -g history-limit 1111\n' > "$T/home/.config/tmux/conf.d/10-a.conf"
  printf 'set -g history-limit 2222\n' > "$T/home/.config/tmux/conf.d/20-b.conf"
  start
  [ "$(t show -gv history-limit)" = 2222 ]
}

@test "tpm finds the plugins a conf.d file declares (its own reading of the config)" {
  # tpm's plugin_functions.sh reads tmux.conf and the files it sources (globs expanded), as here
  printf "set -g @plugin 'tmux-plugins/tmux-sensible'\n" > "$T/home/.config/tmux/conf.d/20-a.conf"
  run bash -c 'conf=$1
    sed -E -n -e "s/^[[:space:]]*source(-file)?[[:space:]]+(-q+[[:space:]]+)?['"'"'\"]?([^'"'"'\"]+)['"'"'\"]?/\3/p" "$conf" |
      while read -r f; do f=${f/#\$HOME/$2}; cat $f; done' _ "$T/home/.config/tmux/tmux.conf" "$T/home"
  [[ "$output" == *"@plugin 'tmux-plugins/tmux-sensible'"* ]]
}
