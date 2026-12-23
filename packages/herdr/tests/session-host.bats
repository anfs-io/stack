#!/usr/bin/env bats
# home/.local/lib/agm.d/herdr/session-host: agm's session host contract (agm help hosts) on a real
# herdr-core, one core for the file in a scratch HC_SESSION, its socket and state in the test's temp
# directories (never the person's core), started with a variable of its own (LEAKME) to prove the
# session's environment is only the file's, and stopped at the end. The agent is a stub that
# reports its state through OSC 7501 as Claude Code, opencode and pi do: no real harness runs.
# Without hc on PATH the tests skip, but the generation check (a stub hc) runs.
# Run: timeout 300 bats packages/herdr/tests/session-host.bats </dev/null

not() { ! "$@"; }

setup_file() {
  export SH_ADAPTER="$BATS_TEST_DIRNAME/../home/.local/lib/agm.d/herdr/session-host"
  HC_REAL=$(command -v hc 2>/dev/null || true)
  export HC_REAL
  [[ -n "$HC_REAL" ]] && "$HC_REAL" --version 2>/dev/null | grep -q '^hc ' || { HC_REAL=""; return 0; }
  export HOME="$BATS_FILE_TMPDIR/home"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.local/state" XDG_DATA_HOME="$HOME/.local/share" XDG_CACHE_HOME="$HOME/.cache"
  mkdir -p "$XDG_CONFIG_HOME/herdr-core" "$XDG_STATE_HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME"
  # the socket's path must be short (macOS: 103 bytes): in the run's temp directory
  export HC_SOCK="$BATS_RUN_TMPDIR/hc.sock"
  printf 'socket = "%s"\n' "$HC_SOCK" > "$XDG_CONFIG_HOME/herdr-core/config.toml"
  export HC_SESSION="agmbats$$" AGM_HC_SESSION="agmbats$$" HC="$HC_REAL"
  # the stub agent: says what it sees, reports its state, logs each line it gets
  export STUB="$BATS_FILE_TMPDIR/stub-agent"
  cat > "$STUB" <<'EOF'
#!/bin/bash
st() { printf '\033]7501;app=stub:state=%s%s\007' "$1" "${2:+:kind=$2}"; }
echo "stub up FOO=${FOO:-none} AGM=${AGM_AGENT_DIR:-none} LEAKME=${LEAKME:-none} TERM=${TERM:-none} PWD=$PWD"
st idle
while IFS= read -r line; do
  st working; echo "got: $line"; printf '%s\n' "$line" >> "$STUB_LOG"
  case $line in block*) st blocked permission ;; quit*) exit 0 ;; slow*) sleep 3; st idle ;; *) sleep 0.3; st idle ;; esac
done
EOF
  chmod +x "$STUB"
  LEAKME=core-only timeout 30 "$HC" server start </dev/null >/dev/null
}

teardown_file() {
  [[ -n "${HC_REAL:-}" ]] || return 0
  timeout 30 "$HC" server stop </dev/null >/dev/null 2>&1 || true
}

setup() {
  [[ -n "${HC_REAL:-}" || "$BATS_TEST_DESCRIPTION" == *generation* || "$BATS_TEST_DESCRIPTION" == check:* ]] || skip "hc (herdr-core) is not installed"
  ID="sid$BATS_TEST_NUMBER-k3f9"
  LB=(--label org=acme --label space=mkt --label harness=stub --label role=coordinator)
  export STUB_LOG="$BATS_TEST_TMPDIR/got"
  : > "$STUB_LOG"
  ENVF="$BATS_TEST_TMPDIR/session.env"
  printf 'PATH=/usr/bin:/bin\nHOME=%s\nFOO=from-file\nAGM_AGENT_DIR=/agent/dir\nSTUB_LOG=%s\nTERM=dumb\n' "$HOME" "$STUB_LOG" > "$ENVF"
}

teardown() { [[ -z "${HC_REAL:-}" ]] || "$SH_ADAPTER" stop "$ID" >/dev/null 2>&1 || true; }

sh() { timeout 30 "$SH_ADAPTER" "$@"; }
# wait_for <command...>: until it succeeds, at most 10 s
wait_for() { local i; for i in $(seq 50); do "$@" && return 0; sleep 0.2; done; "$@"; }
status_is() { [[ "$(sh status "$ID" | head -n 1)" == "$1" ]]; }
got() { grep -qx "$1" "$STUB_LOG"; }
screen_has() { sh logs "$ID" | grep -q "$1"; }

@test "start: a terminal named <name>, labelled, in DIR, outliving its parent; list and status (idle, as the program says)" {
  run sh start "$ID" --cwd "$BATS_TEST_TMPDIR" --env-file "$ENVF" "${LB[@]}" -- "$STUB" </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^t[0-9]+$ ]]
  run sh list
  [[ "$output" == "$ID"$'\t'*$'\t'[0-9]*$'\t'*org=acme*$'\t'*space=mkt* ]] || { echo "$output"; false; }
  wait_for status_is idle
  run timeout 10 "$HC" get "$ID" --json </dev/null
  [ "$status" -eq 0 ]
  [ "$(yq -p json -o json -I0 '[.labels.org, .labels.space, .labels.harness, .labels.role, .die_with_parent, .keep]' <<< "$output")" = '["acme","mkt","stub","coordinator",false,false]' ]
  wait_for screen_has "PWD=$BATS_TEST_TMPDIR"
  # a second start while it runs is refused; a start without org, or with a name hc refuses, too
  run sh start "$ID" --env-file "$ENVF" "${LB[@]}" -- "$STUB" </dev/null
  [ "$status" -eq 1 ]
  run sh start other-1 -- "$STUB" </dev/null
  [ "$status" -eq 64 ]
  run sh start "Bad/Name" "${LB[@]}" -- "$STUB" </dev/null
  [ "$status" -eq 64 ]
}

@test "a terminal of the same name that is not agm's (no org label) is not taken for agm's" {
  timeout 10 "$HC" run --bg --name "$ID" -- sleep 20 </dev/null >/dev/null
  run sh status "$ID"
  [ "$status" -eq 1 ]
  run sh list
  [[ "$output" != *"$ID"* ]]
  timeout 10 "$HC" kill "$ID" </dev/null >/dev/null
}

@test "no --env-file: the core's environment (an ad-hoc session); --keep: kept" {
  sh start "$ID" "${LB[@]}" --keep -- /bin/sh -c 'echo "adhoc LEAKME=$LEAKME"; sleep 20' </dev/null
  wait_for screen_has "adhoc LEAKME=core-only"
  [ "$(timeout 10 "$HC" get "$ID" --json </dev/null | yq -p json -oy -r '.keep')" = true ]
}

@test "the calling terminal's core is never used: HC_TERMINAL_SOCKET is dropped, AGM_HC_SESSION's core is" {
  HC_TERMINAL_SOCKET=/nonexistent/hc.sock HC_TERMINAL_ID=t99 sh start "$ID" "${LB[@]}" -- sleep 20 </dev/null
  run timeout 10 "$HC" get "$ID" --json </dev/null
  [ "$status" -eq 0 ]
}

@test "the environment is the file's: not the core's (LEAKME), the terminal's own TERM" {
  sh start "$ID" --env-file "$ENVF" "${LB[@]}" -- "$STUB" </dev/null
  wait_for screen_has "stub up"
  run sh logs "$ID"
  [[ "$output" == *"FOO=from-file AGM=/agent/dir LEAKME=none"* ]]
  [[ "$output" != *"TERM=dumb"* ]]
  [[ "$output" != *"TERM=none"* ]]
  # the control: a terminal started without the adapter has the core's
  addr=$(timeout 10 "$HC" run --bg -- /bin/sh -c 'echo "core LEAKME=$LEAKME"; sleep 20' </dev/null | yq -p json -oy -r '.address')
  sleep 1
  timeout 10 "$HC" read "$addr" </dev/null | grep -q "core LEAKME=core-only"
  timeout 10 "$HC" kill "$addr" </dev/null >/dev/null
}

@test "deliver: idle takes it (0); working and blocked do not (75), and nothing is typed" {
  sh start "$ID" --env-file "$ENVF" "${LB[@]}" -- "$STUB" </dev/null
  wait_for status_is idle
  run sh deliver "$ID" <<< "hello there"
  [ "$status" -eq 0 ]
  wait_for got "hello there"
  wait_for status_is idle
  sh deliver "$ID" <<< "slow one"
  wait_for status_is running
  run sh deliver "$ID" <<< "while working"
  [ "$status" -eq 75 ]
  wait_for status_is idle
  sh deliver "$ID" <<< "block me"
  wait_for status_is blocked
  # why, on a second line: the program's kind (anfsd's agent.waiting)
  run sh status "$ID"
  [ "$output" = $'blocked\npermission' ] || { echo "$output"; false; }
  run sh deliver "$ID" <<< "into the dialog"
  [ "$status" -eq 75 ]
  sleep 1
  not got "while working"
  not got "into the dialog"
}

@test "a program that never reports its status: unknown, and sent to as it is" {
  sh start "$ID" --env-file "$ENVF" "${LB[@]}" -- /bin/sh -c 'while read -r l; do echo "plain: $l" >> "$STUB_LOG"; done' </dev/null
  run sh status "$ID"
  [ "$status" -eq 0 ]
  [ "$output" = unknown ]
  run sh deliver "$ID" <<< "x"
  [ "$status" -eq 0 ]
  wait_for got "plain: x"
}

@test "events: the status as it changes, then exited" {
  sh start "$ID" --env-file "$ENVF" "${LB[@]}" -- "$STUB" </dev/null
  wait_for status_is idle
  timeout 20 "$SH_ADAPTER" events "$ID" > "$BATS_TEST_TMPDIR/events" </dev/null &
  sleep 1
  sh deliver "$ID" <<< "block"
  wait_for status_is blocked
  sh stop "$ID"
  wait
  run cat "$BATS_TEST_TMPDIR/events"
  [ "${lines[0]}" = idle ]
  [[ "$output" == *$'running\nblocked'* ]]
  [ "${lines[-1]}" = exited ]
}

@test "stop: gone (status exited, 1), out of the list; a second stop is fine" {
  sh start "$ID" --env-file "$ENVF" "${LB[@]}" -- "$STUB" </dev/null
  sh stop "$ID"
  run sh status "$ID"
  [ "$status" -eq 1 ]
  [ "$output" = exited ]
  run sh list
  [[ "$output" != *"$ID"* ]]
  run sh stop "$ID"
  [ "$status" -eq 0 ]
  run sh deliver "$ID" <<< "x"
  [ "$status" -eq 1 ]
}

@test "the core stopped and started: the session is exited, and starting it again works (agm's restart)" {
  sh start "$ID" --env-file "$ENVF" "${LB[@]}" -- "$STUB" </dev/null
  wait_for status_is idle
  timeout 30 "$HC" server stop </dev/null >/dev/null
  LEAKME=core-only timeout 30 "$HC" server start </dev/null >/dev/null
  run sh status "$ID"
  [ "$status" -eq 1 ]
  [ "$output" = exited ]
  run sh start "$ID" --env-file "$ENVF" "${LB[@]}" -- "$STUB" </dev/null
  [ "$status" -eq 0 ]
  wait_for status_is idle
}

@test "a core of another protocol generation is refused; unknown commands are 69" {
  stub="$BATS_TEST_TMPDIR/hc"
  printf '#!/bin/sh\ncat >/dev/null\necho %s\necho %s\n' "'{\"id\":1,\"result\":{\"generation\":2}}'" "'{\"id\":2,\"result\":{\"terminals\":[]}}'" > "$stub"
  chmod +x "$stub"
  run env HC="$stub" "$SH_ADAPTER" list
  [ "$status" -eq 1 ]
  [[ "$output" == *"generation 2"* ]]
  run env HC="$stub" "$SH_ADAPTER" frobnicate x
  [ "$status" -eq 69 ]
  run env HC=/nonexistent/hc "$SH_ADAPTER" list
  [ "$status" -eq 69 ]
}

# check's system, stubbed: uname says $1, systemctl --user answers unless $2 is none, loginctl
# says Linger=$2
check_on() {
  local d="$BATS_TEST_TMPDIR/sys"
  mkdir -p "$d"
  printf '#!/bin/sh\necho %s\n' "$1" > "$d/uname"
  if [[ "$2" == none ]]; then printf '#!/bin/sh\nexit 1\n' > "$d/systemctl"; else printf '#!/bin/sh\necho PATH=/bin\n' > "$d/systemctl"; fi
  printf '#!/bin/sh\necho "$*" >> "%s/asked"\necho %s\n' "$d" "$2" > "$d/loginctl"
  printf '#!/bin/sh\necho "connect $*" >> "%s/asked"\n' "$d" > "$d/hc"
  chmod +x "$d"/*
  CHECK_PATH="$d:$PATH" CHECK_ASKED="$d/asked"
}

@test "check: linger on or off (Linux), a systemd user manager missing, macOS; never the core" {
  check_on Linux yes
  run env PATH="$CHECK_PATH" HC=hc "$SH_ADAPTER" check
  [ "$status" -eq 0 ] && [[ "$output" == "linger on ($(id -un))"* ]]
  grep -qx "show-user $(id -un) -p Linger --value" "$CHECK_ASKED"
  check_on Linux no
  run env PATH="$CHECK_PATH" HC=hc "$SH_ADAPTER" check
  [ "$status" -eq 1 ] && [[ "$output" == "linger off"*"sudo loginctl enable-linger -- $(id -un)"* ]]
  check_on Linux none
  run env PATH="$CHECK_PATH" HC=hc "$SH_ADAPTER" check
  [ "$status" -eq 1 ] && [[ "$output" == "no systemd user manager"* ]]
  check_on Darwin yes
  run env PATH="$CHECK_PATH" HC=hc "$SH_ADAPTER" check
  [ "$status" -eq 0 ] && [[ "$output" == launchd:* ]]
  # nothing asked the core (hc connect starts one)
  not grep -q '^connect' "$CHECK_ASKED"
}

@test "wait: until it stops working (hc's wait), its word; deliver --wait: until the turn ends" {
  sh start "$ID" --env-file "$ENVF" "${LB[@]}" -- "$STUB" </dev/null
  wait_for status_is idle
  sh deliver "$ID" <<< "slow one"
  wait_for status_is running
  run sh wait "$ID" --timeout 20
  [ "$status" -eq 0 ]
  [ "$output" = idle ]
  run sh deliver "$ID" --wait <<< "slow two"
  [ "$status" -eq 0 ]
  [ "$output" = idle ]
  got "slow two"
}

@test "AGM_SESSION_NAME: the program knows its name, with an env file and without" {
  sh start "$ID" --env-file "$ENVF" "${LB[@]}" -- /bin/sh -c 'echo "me=$AGM_SESSION_NAME"; sleep 20' </dev/null
  wait_for screen_has "me=$ID"
  sh stop "$ID"
  sh start "$ID" "${LB[@]}" -- /bin/sh -c 'echo "me2=$AGM_SESSION_NAME"; sleep 20' </dev/null
  wait_for screen_has "me2=$ID"
}

@test "watch: every change of agm's terminals by the labels given, name, word and directory" {
  timeout 20 "$SH_ADAPTER" watch --label org=acme > "$BATS_TEST_TMPDIR/watch" </dev/null &
  sleep 1
  sh start "$ID" --cwd "$BATS_TEST_TMPDIR" --env-file "$ENVF" "${LB[@]}" -- "$STUB" </dev/null
  wait_for status_is idle
  sh deliver "$ID" <<< "block"
  wait_for status_is blocked
  # another org's is not seen
  sh start other-k3f9 --label org=zzz -- sleep 20 </dev/null
  sh stop "$ID"
  sh stop other-k3f9
  sleep 1
  kill %1 2>/dev/null || true
  wait || true
  run cat "$BATS_TEST_TMPDIR/watch"
  [[ "$output" == *"$ID"$'\t'idle$'\t'"$BATS_TEST_TMPDIR"* ]] || { echo "$output"; false; }
  [[ "$output" == *"$ID"$'\t'blocked* && "$output" == *"$ID"$'\t'exited* ]]
  [[ "$output" != *other-k3f9* ]]
}

@test "watch: never starts a stopped core; waits for it" {
  local other="agmbatsoff$$"
  AGM_HC_SESSION="$other" AGM_HC_POLL=0.2 timeout 2 "$SH_ADAPTER" watch </dev/null || [ "$?" -eq 124 ]
  [ ! -e "$XDG_STATE_HOME/herdr-core/$other/core.lock" ]
  [ ! -e "$XDG_STATE_HOME/herdr-core/$other" ] || [ -z "$(ls -A "$XDG_STATE_HOME/herdr-core/$other")" ]
}
