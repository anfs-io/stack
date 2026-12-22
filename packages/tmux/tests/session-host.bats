#!/usr/bin/env bats
# home/.local/lib/agm.d/tmux/session-host: agm's session host contract (agm help hosts) on a real
# tmux, a private server for the file (tmux -L, its socket under the run's temp directory, a temp
# HOME), killed at the end. The agent is a stub; no real harness runs. Without tmux they skip.
# Run: timeout 300 bats packages/tmux/tests/session-host.bats </dev/null

not() { ! "$@"; }

setup_file() {
  export SH_ADAPTER="$BATS_TEST_DIRNAME/../home/.local/lib/agm.d/tmux/session-host"
  command -v tmux >/dev/null 2>&1 || return 0
  export HOME="$BATS_FILE_TMPDIR/home"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.local/state" XDG_DATA_HOME="$HOME/.local/share" XDG_CACHE_HOME="$HOME/.cache"
  mkdir -p "$XDG_CONFIG_HOME" "$XDG_STATE_HOME"
  export TMUX_TMPDIR="$BATS_RUN_TMPDIR" AGM_TMUX_SOCKET="agmbats$$"
  unset TMUX TMUX_PANE
  export STUB="$BATS_FILE_TMPDIR/stub-agent"
  cat > "$STUB" <<'STUBEOF'
#!/bin/bash
echo "stub up FOO=${FOO:-none} AGM=${AGM_AGENT_DIR:-none} LEAKME=${LEAKME:-none} TERM=${TERM:-none} PWD=$PWD"
while IFS= read -r line; do echo "got: $line"; printf '%s\n' "$line" >> "$STUB_LOG"; [[ $line != quit* ]] || exit 3; done
STUBEOF
  chmod +x "$STUB"
  # the server, started with a variable of its own (LEAKME) that no session may see
  LEAKME=server-only timeout 10 tmux -L "$AGM_TMUX_SOCKET" -f /dev/null new-session -d -s keeper </dev/null
}

teardown_file() {
  command -v tmux >/dev/null 2>&1 || return 0
  timeout 10 tmux -L "$AGM_TMUX_SOCKET" kill-server </dev/null 2>/dev/null || true
}

setup() {
  command -v tmux >/dev/null 2>&1 || skip "tmux is not installed"
  ID="t$BATS_TEST_NUMBER/coordinator"
  export STUB_LOG="$BATS_TEST_TMPDIR/got"
  : > "$STUB_LOG"
  ENVF="$BATS_TEST_TMPDIR/session.env"
  printf 'PATH=/usr/bin:/bin\nHOME=%s\nFOO=from-file\nAGM_AGENT_DIR=/agent/dir\nSTUB_LOG=%s\nTERM=dumb\n' "$HOME" "$STUB_LOG" > "$ENVF"
}

teardown() { command -v tmux >/dev/null 2>&1 && "$SH_ADAPTER" stop "$ID" >/dev/null 2>&1 || true; }

sh() { timeout 30 "$SH_ADAPTER" "$@"; }
wait_for() { local i; for i in $(seq 50); do "$@" && return 0; sleep 0.2; done; "$@"; }
got() { grep -qx "$1" "$STUB_LOG"; }
screen_has() { sh logs "$ID" | grep -q "$1"; }
status_is() { [[ "$(sh status "$ID")" == "$1" ]]; }

@test "start: a session on agm's own server, @agm_id its id, in DIR; list; status unknown while it runs" {
  run sh start "$ID" --cwd "$BATS_TEST_TMPDIR" --env-file "$ENVF" -- "$STUB" </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = agm-t1-coordinator ]
  run sh list
  [ "$output" = "$ID" ]
  run sh status "$ID"
  [ "$status" -eq 0 ]
  [ "$output" = unknown ]
  wait_for screen_has "PWD=$BATS_TEST_TMPDIR"
  run sh start "$ID" --env-file "$ENVF" -- "$STUB" </dev/null
  [ "$status" -eq 1 ]
}

@test "the environment is the file's: not the server's (LEAKME), the terminal's own TERM" {
  sh start "$ID" --env-file "$ENVF" -- "$STUB" </dev/null
  wait_for screen_has "stub up"
  run sh logs "$ID"
  [[ "$output" == *"FOO=from-file AGM=/agent/dir LEAKME=none"* ]]
  [[ "$output" != *"TERM=dumb"* ]]
  # the control: the server's own session has it
  timeout 10 tmux -L "$AGM_TMUX_SOCKET" show-environment -g LEAKME | grep -q server-only
}

@test "deliver: pasted and entered (0); multi-line text arrives whole" {
  sh start "$ID" --env-file "$ENVF" -- "$STUB" </dev/null
  wait_for screen_has "stub up"
  run sh deliver "$ID" <<< "hello there"
  [ "$status" -eq 0 ]
  wait_for got "hello there"
  run sh deliver "$ID" <<< $'line one\nline two'
  [ "$status" -eq 0 ]
  wait_for got "line two"
  got "line one"
}

@test "the program ends: status exited (1), deliver 1; start again works; stop and list" {
  sh start "$ID" --env-file "$ENVF" -- "$STUB" </dev/null
  wait_for screen_has "stub up"
  sh deliver "$ID" <<< "quit"
  wait_for not status_is unknown
  run sh status "$ID"
  [ "$status" -eq 1 ]
  [ "$output" = exited ]
  run sh deliver "$ID" <<< "x"
  [ "$status" -eq 1 ]
  run sh start "$ID" --env-file "$ENVF" -- "$STUB" </dev/null
  [ "$status" -eq 0 ]
  wait_for status_is unknown
  sh stop "$ID"
  run sh list
  [ -z "$output" ]
  run sh stop "$ID"
  [ "$status" -eq 0 ]
}

@test "no events (69): agm polls" {
  run sh events "$ID"
  [ "$status" -eq 69 ]
}
