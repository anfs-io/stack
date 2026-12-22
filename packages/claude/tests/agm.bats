#!/usr/bin/env bats
# lib/agm.d/claude/adapter: agm's harness contract (agm help harnesses) for Claude Code. A stub
# claude on PATH records its arguments and stdin and answers as claude -p --output-format json
# does; no real claude runs, nothing is spent. The HOME, AGM_AGENT_DIR and the space are the
# test's (claude_setup).
# Run: timeout 300 bats packages/claude/tests/agm.bats </dev/null

load helper

setup() {
  claude_setup
  mkdir -p "$HOME/.local/lib/agm.d"
  ln -s "$PKG/home/.local/lib/agm.d/claude" "$HOME/.local/lib/agm.d/claude"
  A="$HOME/.local/lib/agm.d/claude/adapter"
  export AGM_AGENT_DIR="$BATS_TEST_TMPDIR/agent"
  SPACE="$HOME/spaces/acme"
  mkdir -p "$AGM_AGENT_DIR" "$SPACE"
  printf 'You coordinate.\n' > "$BATS_TEST_TMPDIR/instructions.md"
  cat > "$AGM_AGENT_DIR/agent.json" <<JSON
{"space": "acme", "role": "coordinator", "dir": "$SPACE", "harness": "claude", "model": "opus",
 "instructions": "$BATS_TEST_TMPDIR/instructions.md", "tools": ["Read", "Bash(git status:*)"],
 "disallowed_tools": ["WebFetch"], "budget_usd": 5,
 "mcp_servers": [{"name": "grafana", "command": ["mcp-grafana", "-t", "x"]},
                 {"name": "docs", "url": "https://docs.example/mcp", "headers": ["tok", "it's"]}]}
JSON
  AJ="$AGM_AGENT_DIR/agent.json"
  export STUBLOG="$BATS_TEST_TMPDIR/claude"
  mkdir -p "$STUBLOG"
  cat > "$BATS_TEST_TMPDIR/bin/claude" <<'STUB'
#!/bin/bash
printf '%s\n' "$@" > "$STUBLOG/args"
cat > "$STUBLOG/stdin"
printf 'ANFS_COORDINATOR=%s\n' "${ANFS_COORDINATOR:-}" > "$STUBLOG/env"
[[ "${STUB_FAIL:-}" != 1 ]] || { echo '{"result":"no","is_error":true,"total_cost_usd":0.01}'; exit 1; }
echo '{"type":"result","result":"the answer","total_cost_usd":0.12,"session_id":"s","is_error":false}'
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/claude"
}

arg_after() { awk -v k="$1" 'p { print; exit } $0 == k { p = 1 }' "${2:-$STUBLOG/args}"; }

@test "interactive: claude with its model, instructions, tools, exactly its MCP servers, a new conversation" {
  run "$A" interactive "$AJ"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" > "$BATS_TEST_TMPDIR/argv"
  [ "${lines[0]}" = /usr/bin/env ]
  [[ "$output" == *$'ANFS_COORDINATOR=off\n'* ]]
  [[ "$output" == *$'\nclaude\n'* ]]
  [ "$(arg_after --model "$BATS_TEST_TMPDIR/argv")" = opus ]
  [ "$(arg_after --append-system-prompt-file "$BATS_TEST_TMPDIR/argv")" = "$BATS_TEST_TMPDIR/instructions.md" ]
  [ "$(arg_after --allowedTools "$BATS_TEST_TMPDIR/argv")" = "Read,Bash(git status:*)" ]
  [ "$(arg_after --disallowedTools "$BATS_TEST_TMPDIR/argv")" = WebFetch ]
  [[ "$output" == *$'\n--strict-mcp-config\n'* ]]
  mcp=$(arg_after --mcp-config "$BATS_TEST_TMPDIR/argv")
  [ "$(jq -r '.mcpServers.grafana | [.type, .command, (.args | join(" "))] | join("|")' <<< "$mcp")" = "stdio|mcp-grafana|-t x" ]
  [ "$(jq -r '.mcpServers.docs | [.type, .url, .headersHelper] | join("|")' <<< "$mcp")" = "http|https://docs.example/mcp|'tok' 'it'\\''s'" ]
  id=$(arg_after --session-id "$BATS_TEST_TMPDIR/argv")
  [[ "$id" =~ ^[0-9a-f-]{36}$ ]]
  [ "$(cat "$AGM_AGENT_DIR/session")" = "$id" ]
  [ "$(arg_after --name "$BATS_TEST_TMPDIR/argv")" = "agm: acme/coordinator" ]
  sl=$(arg_after --settings "$BATS_TEST_TMPDIR/argv")
  [[ "$(jq -r .statusLine.command <<< "$sl")" == *"/agm.d/claude/adapter' statusline" ]]
}

@test "interactive after a restart: the conversation resumed while its transcript is there" {
  echo 0b9c3c1e-0000-4000-8000-000000000001 > "$AGM_AGENT_DIR/session"
  run "$A" interactive "$AJ"
  [[ "$output" == *--session-id* ]]   # no transcript: a new one
  [[ "$output" != *0b9c3c1e-0000-4000-8000-000000000001* ]]
  id=$(cat "$AGM_AGENT_DIR/session")
  proj="$HOME/.claude/projects/$(printf '%s' "$SPACE" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$proj"
  : > "$proj/$id.jsonl"
  run "$A" interactive "$AJ"
  printf '%s\n' "$output" > "$BATS_TEST_TMPDIR/argv"
  [ "$(arg_after --resume "$BATS_TEST_TMPDIR/argv")" = "$id" ]
  [[ "$output" != *--session-id* ]]
}

@test "turn: the prompt on stdin, the answer on stdout, the cost into spend.jsonl, the budget left as a cap" {
  printf '{"time":"%s","usd":1.5}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$AGM_AGENT_DIR/spend.jsonl"
  printf '{"time":"2020-01-01T00:00:00Z","usd":100}\n' >> "$AGM_AGENT_DIR/spend.jsonl"
  run "$A" turn "$AJ" <<< "event: report.created"
  [ "$status" -eq 0 ]
  [ "$output" = "the answer" ]
  [ "$(cat "$STUBLOG/stdin")" = "event: report.created" ]
  [ "$(head -n2 "$STUBLOG/args" | tr '\n' ' ')" = "-p --output-format " ]
  [ "$(arg_after --max-budget-usd)" = 3.5000 ]
  [ "$(cat "$STUBLOG/env")" = ANFS_COORDINATOR=off ]
  [[ "$(tail -n1 "$AGM_AGENT_DIR/spend.jsonl")" =~ ^\{\"time\":\"[0-9T:Z-]+\",\"usd\":0.12\}$ ]]
}

@test "turn: a spent budget runs nothing; claude's failure fails it, its cost still counted" {
  printf '{"time":"%s","usd":5}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$AGM_AGENT_DIR/spend.jsonl"
  run "$A" turn "$AJ" <<< "x"
  [ "$status" -eq 1 ]
  [[ "$output" == *"budget_usd is spent"* ]]
  [ ! -e "$STUBLOG/args" ]
  : > "$AGM_AGENT_DIR/spend.jsonl"
  STUB_FAIL=1 run "$A" turn "$AJ" <<< "x"
  [ "$status" -eq 1 ]
  grep -q '"usd":0.01' "$AGM_AGENT_DIR/spend.jsonl"
}

@test "statusline: what the session's cost rose by, appended once; a new session counts from 0" {
  slin() { printf '{"session_id":"%s","cost":{"total_cost_usd":%s}}' "$1" "$2"; }
  run "$A" statusline <<< "$(slin a 0.5)"
  [ "$status" -eq 0 ]
  [[ "$output" == 'agm: '*'$0.50' ]]
  "$A" statusline <<< "$(slin a 0.5)" >/dev/null
  "$A" statusline <<< "$(slin a 0.75)" >/dev/null
  "$A" statusline <<< "$(slin b 0.25)" >/dev/null
  run awk -F'"usd":' '{ sub(/}$/, "", $2); print $2 }' "$AGM_AGENT_DIR/spend.jsonl"
  [ "$output" = $'0.500000\n0.250000\n0.250000' ]
  # outside agm (no AGM_AGENT_DIR): nothing written, nothing printed
  AGM_AGENT_DIR= run "$A" statusline <<< "$(slin a 9)"
  [ -z "$output" ]
}

@test "attach: claude --resume <its conversation>; none yet is an error" {
  run "$A" attach "$AJ"
  [ "$status" -eq 1 ]
  echo abc > "$AGM_AGENT_DIR/session"
  run "$A" attach "$AJ"
  [ "$output" = $'claude\n--resume\nabc' ]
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

@test "a command it does not have: 69" {
  run "$A" frobnicate
  [ "$status" -eq 69 ]
}
