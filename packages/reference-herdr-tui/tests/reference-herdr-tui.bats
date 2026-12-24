#!/usr/bin/env bats
# anfs/reference-herdr-tui (anfs-k0ski): its config.toml parses, with the ctrl+a prefix and the
# system's notifications; its aliases load in bash and zsh.
#   bats packages/reference-herdr-tui/tests </dev/null

setup() { PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"; }

@test "config.toml: the prefix, detach, notifications, no pane history" {
  local py=""
  for p in /opt/homebrew/bin/python3 /usr/local/bin/python3 /usr/bin/python3; do
    [ -x "$p" ] && "$p" -c 'import tomllib' 2>/dev/null && { py=$p; break; }
  done
  [ -n "$py" ] || skip "no python3 with tomllib (3.11+)"
  run "$py" -c 'import sys, tomllib; c = tomllib.load(open(sys.argv[1], "rb")); print(c["keys"]["prefix"], c["keys"]["detach"], c["ui"]["toast"]["delivery"], c["experimental"]["pane_history"])' "$PKG/home/.config/herdr/config.toml"
  [ "$status" -eq 0 ]
  [ "$output" = "ctrl+a prefix+d system False" ]
}

@test "the aliases, in bash and zsh" {
  for sh in bash zsh; do
    command -v "$sh" >/dev/null || continue
    run env -i PATH=/usr/bin:/bin "$sh" -c ". '$PKG/home/.config/sh/20-tools/reference-herdr-tui.sh'; alias hr hrr"
    [ "$status" -eq 0 ]
    [[ "$output" == *"herdr"* && "$output" == *"reload-config"* ]]
  done
}
