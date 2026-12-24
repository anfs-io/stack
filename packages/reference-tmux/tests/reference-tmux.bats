#!/usr/bin/env bats
# anfs/reference-tmux over anfs/tmux (anfs-k0ski): its conf.d file gives the C-a prefix, the keys and
# the plugins' declarations; a later file of yours wins; removed, tmux is anfs/tmux's (stock) again.
# A tmux server of its own on a private socket in the temp HOME; no plugin is cloned.
#   bats packages/reference-tmux/tests </dev/null

setup() {
  command -v tmux >/dev/null || skip "no tmux"
  STACK="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
  T="$BATS_TEST_TMPDIR/t"
  mkdir -p "$T/home/.config/tmux/conf.d"
  T=$(cd -P "$T" && pwd -P)
  ln -s "$STACK/packages/tmux/home/.config/tmux/tmux.conf" "$T/home/.config/tmux/tmux.conf"
  REF="$STACK/packages/reference-tmux/home/.config/tmux/conf.d/20-reference.conf"
  SOCK="$T/s"
}

teardown() { t kill-server 2>/dev/null || true; }

t() {
  env -i PATH="$PATH" HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" TERM=xterm-256color \
    timeout 10 tmux -S "$SOCK" "$@" </dev/null
}
start() { t -f "$T/home/.config/tmux/tmux.conf" new-session -d -s ref; }

@test "the reference's file: the C-a prefix, vi copy mode, windows from 1, its keys and plugins" {
  ln -s "$REF" "$T/home/.config/tmux/conf.d/20-reference.conf"
  start
  [ "$(t show -gv prefix)" = C-a ]
  [ "$(t show -gwv mode-keys)" = vi ]
  [ "$(t show -gv base-index)" = 1 ]
  t list-keys -T prefix '|' | grep -q split-window
  [ "$(t show -gv @continuum-restore)" = on ]
  # the plugins are tpm's to read from the file (anfs/tmux's own test: tpm finds a conf.d file's)
  grep -qx "set -g @plugin 'tmux-plugins/tmux-resurrect'" "$REF"
}

@test "a later file of yours wins; the reference removed, tmux is stock again" {
  ln -s "$REF" "$T/home/.config/tmux/conf.d/20-reference.conf"
  printf 'set -g prefix C-s\n' > "$T/home/.config/tmux/conf.d/30-me.conf"
  start
  [ "$(t show -gv prefix)" = C-s ]
  t kill-server
  rm "$T/home/.config/tmux/conf.d/20-reference.conf" "$T/home/.config/tmux/conf.d/30-me.conf"
  start
  [ "$(t show -gv prefix)" = C-b ]
  [ "$(t show -gwv mode-keys)" = emacs ]
}
