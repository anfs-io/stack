#!/usr/bin/env bats
# lib/agm.d/claude/adapter: agm's harness contract (agm help harnesses) for Claude Code: mcp,
# hooks, guard. A stub claude on PATH records any call; no real claude runs, nothing is spent.
# The HOME and the space are the test's (claude_setup).
# Run: timeout 300 bats packages/claude/tests/agm.bats </dev/null

load helper

setup() {
  claude_setup
  mkdir -p "$HOME/.local/lib/agm.d"
  ln -s "$PKG/home/.local/lib/agm.d/claude" "$HOME/.local/lib/agm.d/claude"
  A="$HOME/.local/lib/agm.d/claude/adapter"
  SPACE="$HOME/spaces/acme"
  mkdir -p "$SPACE"
  export STUBLOG="$BATS_TEST_TMPDIR/claude"
  mkdir -p "$STUBLOG"
  printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "$STUBLOG/args"\n' > "$BATS_TEST_TMPDIR/bin/claude"
  chmod +x "$BATS_TEST_TMPDIR/bin/claude"
}

@test "mcp list: the servers in a space's .mcp.json" {
  run "$A" mcp list "$SPACE"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf '{"mcpServers":{"grafana":{},"mine":{}}}\n' > "$SPACE/.mcp.json"
  run "$A" mcp list "$SPACE"
  [ "$output" = $'grafana\nmine' ]
}

@test "hooks: check says missing (1) until sync writes them, then ok (0)" {
  run "$A" hooks check
  [ "$status" -eq 1 ]
  [[ "$output" == *missing* ]]
  run "$A" hooks sync
  [ "$status" -eq 0 ]
  run "$A" hooks check
  [ "$status" -eq 0 ]
  [[ "$output" == *ok* ]]
}

@test "a command it does not have: 69; the retired ones too (interactive, turn, attach, statusline)" {
  local c
  for c in frobnicate interactive turn attach statusline; do
    run "$A" "$c"
    [ "$status" -eq 69 ] || { echo "$c: $status"; false; }
  done
  [ ! -e "$STUBLOG/args" ]
}
