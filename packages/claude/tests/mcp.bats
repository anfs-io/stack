#!/usr/bin/env bats
# The MCP adapter (home/.local/lib/wsm.d/claude/mcp): a space's servers, as wsm hands them, into
# its .mcp.json, merged with the person's. HOME and every XDG_* directory in the test's temp dir.

MCP="$BATS_TEST_DIRNAME/../home/.local/lib/wsm.d/claude/mcp"

setup() {
  mkdir -p "$BATS_TEST_TMPDIR/home" "$BATS_TEST_TMPDIR/space"
  HOME="$BATS_TEST_TMPDIR/home"
  export HOME XDG_STATE_HOME="$HOME/.local/state" XDG_CONFIG_HOME="$HOME/.config"
  SPACE="$BATS_TEST_TMPDIR/space"
  LIST='[{"name":"grafana","command":["bash","-c","exec mcp-grafana"]},{"name":"glitchtip","url":"http://localhost:8000/mcp","headers":["bash","-c","exec mcp-headers org='"'"'x'"'"'"]}]'
}

@test "writes stdio and http servers, the headers one quoted shell command" {
  run "$MCP" sync s1 "$SPACE" <<< "$LIST"
  [ "$status" -eq 0 ]
  [ "$output" = .mcp.json ]
  [ "$(yq -p json -o json -r '.mcpServers.grafana.type + " " + .mcpServers.grafana.command + " " + (.mcpServers.grafana.args | join("|"))' "$SPACE/.mcp.json")" = "stdio bash -c|exec mcp-grafana" ]
  [ "$(yq -p json -o json -r '.mcpServers.glitchtip.type + " " + .mcpServers.glitchtip.url' "$SPACE/.mcp.json")" = "http http://localhost:8000/mcp" ]
  h=$(yq -p json -o json -r '.mcpServers.glitchtip.headersHelper' "$SPACE/.mcp.json")
  eval "set -- $h"
  [ "$#" -eq 3 ] && [ "$3" = "exec mcp-headers org='x'" ]
}

@test "keeps the person's servers and keys; an empty list takes ours out, then the file" {
  echo '{"mcpServers":{"mine":{"command":"x"}},"other":1}' > "$SPACE/.mcp.json"
  "$MCP" sync s1 "$SPACE" <<< "$LIST"
  [ "$(yq -p json -o json -r '.mcpServers | keys | join(",")' "$SPACE/.mcp.json")" = "mine,grafana,glitchtip" ]
  "$MCP" sync s1 "$SPACE" <<< '[{"name":"grafana","command":["g"]}]'
  [ "$(yq -p json -o json -r '.mcpServers | keys | join(",")' "$SPACE/.mcp.json")" = "mine,grafana" ]
  "$MCP" sync s1 "$SPACE" <<< '[]'
  [ "$(yq -p json -o json -I0 . "$SPACE/.mcp.json")" = '{"mcpServers":{"mine":{"command":"x"}},"other":1}' ]
  rm "$SPACE/.mcp.json"
  "$MCP" sync s1 "$SPACE" <<< "$LIST"
  run "$MCP" sync s1 "$SPACE" <<< '[]'
  [ "$status" -eq 0 ] && [ -z "$output" ] && [ ! -e "$SPACE/.mcp.json" ]
}

@test "refuses a file that is not a JSON object, a link, or input that is not a list" {
  echo 'not json' > "$SPACE/.mcp.json"
  run "$MCP" sync s1 "$SPACE" <<< "$LIST"
  [ "$status" -eq 1 ] && [ "$(cat "$SPACE/.mcp.json")" = "not json" ]
  rm "$SPACE/.mcp.json"
  ln -s /dev/null "$SPACE/.mcp.json"
  run "$MCP" sync s1 "$SPACE" <<< "$LIST"
  [ "$status" -eq 1 ]
  rm "$SPACE/.mcp.json"
  run "$MCP" sync s1 "$SPACE" <<< '{"a":1}'
  [ "$status" -eq 1 ]
  run "$MCP" sync 'bad id' "$SPACE" <<< "$LIST"
  [ "$status" -eq 1 ]
}
