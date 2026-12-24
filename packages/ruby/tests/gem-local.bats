#!/usr/bin/env bats
# gem-local — offline: a temp HOME, no bundler (build is not run).
#
#   bats packages/ruby/tests/gem-local.bats

unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

setup() {
  GL="$BATS_TEST_DIRNAME/../home/.local/bin/gem-local"
  local lib="${ANFS_TEST_LIB:-${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}}"
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" ]] || skip "anfs's libraries are not installed at $lib"
  mkdir -p "$BATS_TEST_TMPDIR/home/.local/lib"
  ln -s "$(cd "$lib" && pwd -P)" "$BATS_TEST_TMPDIR/home/.local/lib/anfs"
  export ANFS_LIB="$(cd -P "$BATS_TEST_TMPDIR/home/.local/lib/anfs" && pwd)"
  # Canonical, so the paths gem-local resolves compare equal (/var is a symlink on macOS)
  HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset RUBY_LOCAL_GEMS_HOME RUBY_LOCAL_GEMS_CONFIG ANFS_DEBUG ANFS_JSON
  export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  export ANFS_LOG=off ANFS_TABLE=tsv
  CONFIG="$XDG_CONFIG_HOME/ruby/local-gems"
  GEMS="$XDG_DATA_HOME/gems"
  mkdir -p "$HOME/repo/alpha" "$GEMS"
  touch "$HOME/repo/alpha/alpha.gemspec"
  cd "$HOME"
}

@test "help lists the commands, and an unknown one is a usage error" {
  run "$GL" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Commands:"*"  source "* ]]
  run "$GL" source -h
  [[ "$output" == *"list"*"add"*"remove"* ]]
  run "$GL" bogus
  [ "$status" -eq 64 ]
}

@test "an unknown option is refused with the command's usage line" {
  run "$GL" list --bogus
  [ "$status" -eq 64 ]
  [[ "$output" == *"unknown option '--bogus'"* ]]
  [[ "$output" == *"usage: gem-local list"* ]]
}

@test "source add writes the path with ~, once" {
  run "$GL" source add repo
  [ "$status" -eq 0 ]
  [ "$(cat "$CONFIG")" = "~/repo" ]
  run "$GL" source add "$HOME/repo"
  [[ "$output" == *"Already configured"* ]]
  [ "$(wc -l < "$CONFIG" | tr -d ' ')" = 1 ]
}

@test "source list: rows piped, objects with --json, STATUS ok or missing" {
  printf '%s\n' "~/repo" "~/gone" > "$(mkdir -p "${CONFIG%/*}" && echo "$CONFIG")"
  run "$GL" source list
  [ "${lines[0]}" = "~/repo"$'\t'"ok" ]
  [ "${lines[1]}" = "~/gone"$'\t'"missing" ]
  run env -u ANFS_TABLE "$GL" source ls --json
  [ "$output" = "[{\"path\":\"$HOME/repo\",\"status\":\"ok\"},{\"path\":\"$HOME/gone\",\"status\":\"missing\"}]" ]
  run "$GL" source ls --status=missing
  [ "$output" = "~/gone"$'\t'"missing" ]
}

@test "source remove takes rm, and a dir that is gone" {
  mkdir -p "${CONFIG%/*}"
  printf '%s\n' "# mine" "~/repo" "~/gone" > "$CONFIG"
  run "$GL" source rm "~/gone"
  [ "$status" -eq 0 ]
  run "$GL" source remove repo
  [ "$status" -eq 0 ]
  [ "$(cat "$CONFIG")" = "# mine" ]
}

@test "list, path and completion read the links" {
  ln -s "$HOME/repo/alpha" "$GEMS/alpha"
  ln -s "$HOME/repo/beta" "$GEMS/beta"
  run "$GL" ls
  [ "${lines[0]}" = "alpha"$'\t'"ok"$'\t'"~/repo/alpha" ]
  [ "${lines[1]}" = "beta"$'\t'"missing"$'\t'"~/repo/beta" ]
  run "$GL" path alpha
  [ "$output" = "$HOME/repo/alpha" ]
  run "$GL" path beta
  [ "$status" -eq 1 ]
  run "$GL" __complete path ""
  [ "$output" = "alpha"$'\n'"beta" ]
  # the list flags: a pattern over GEM, a filter, --columns
  run "$GL" ls 'al*'
  [ "$output" = "alpha"$'\t'"ok"$'\t'"~/repo/alpha" ]
  run "$GL" ls --status=missing --columns=gem
  [ "$output" = beta ]
  run "$GL" ls --status=nope
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "no gems: a hint on stderr, and [] with --json" {
  run "$GL" list
  [ "$status" -eq 0 ]
  [[ "$output" == *"no gems linked"* ]]
  run env -u ANFS_TABLE "$GL" list --json
  [ "$output" = "[]" ]
}

@test "build links a repo's gems, never the gemspecs under vendor/, node_modules/ or .git/" {
  mkdir -p "$HOME/repo/vendor/bundle/ruby/4.0.0/specifications" "$HOME/repo/node_modules/x" "$HOME/repo/.git/y" "$HOME/fake"
  touch "$HOME/repo/vendor/bundle/ruby/4.0.0/specifications/ast-2.4.3.gemspec" "$HOME/repo/node_modules/x/x.gemspec" "$HOME/repo/.git/y/y.gemspec"
  printf '#!/bin/sh\nexit 0\n' > "$HOME/fake/bundle"; chmod +x "$HOME/fake/bundle"
  run env PATH="$HOME/fake:$PATH" bash -c 'command -v bundle'
  [ "$output" = "$HOME/fake/bundle" ]
  "$GL" source add "$HOME/repo"
  run env PATH="$HOME/fake:$PATH" "$GL" build
  [ "$status" -eq 0 ]
  [ -L "$GEMS/alpha" ]
  [ ! -L "$GEMS/ast-2.4.3" ]
  [ ! -L "$GEMS/x" ]
  [ ! -L "$GEMS/y" ]
}
