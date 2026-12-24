#!/usr/bin/env bats
# bosun end to end as a space's coordinator (anfs-z4jh4): a space whose parent's space.yml
# chooses bosun as its coordinator's harness (agm's cascade); agm session create starts it headless
# on a session host that runs it as a real process here (its stdin what agm session send
# delivers); it takes the coordinator (agm session ls: HARNESS bosun, COORDINATOR yes); a note
# sent to the space wakes it (agm __listen); the fake Messages API's scripted replies make it read
# a file, run a command, try an edit the guard refuses (the space's repository on its default
# branch), and answer with agm message send; release and stop work. Core's real agm and wsm, the
# real anthropic gem against the fake API (never api.anthropic.com), no real harness or host.
# Run: timeout 600 bats packages/bosun/tests/coordinator.bats </dev/null

load helper

setup() {
  bosun_setup
  stub_ppm
  stub_host
  mksource acme
  APPREPO=$(mkbare app)
  # the organisation's root space chooses bosun for its spaces' coordinators, and guards their
  # repositories' default branches; the team space states only its window
  space_def acme <<'YML'
id: acmeroot22
agm:
  coordinator: {harness: bosun}
  hooks: {start: {read: [CONTEXT.md]}, before-edit: {guard: block}}
YML
  space_def acme team <<YML
id: acmeteam22
repositories:
  - url: $APPREPO
agm:
  coordinator: {window: 1s}
YML
  wsm install acme >/dev/null
  wsm install acme/team >/dev/null
  TEAM="$SPACES/acme/team"
  [ -d "$TEAM/app/.git" ] || { echo "no clone of app"; false; }
  printf 'The release is on Friday.\n' > "$TEAM/notes.md"
  printf 'The team ships the app on a release train.\n' > "$TEAM/CONTEXT.md"
}

teardown() { bosun_teardown; }

# The session agm started (its host name)
the_session() { local d; for d in "$T"/fx/sessions/*/; do d="${d%/}"; echo "${d##*/}"; done | head -n 1; }

@test "the cascade: the team space's coordinator harness is bosun, from its parent; wsm recorded it" {
  run agm --json session show acme/team
  [ "$(jq -r '[.harness, .harness_from] | join(" ")' <<< "$output")" = "bosun acme" ] || { echo "$output"; false; }
  [ "$(cat "$ANFS_STATE_HOME/leases/acmeteam22/coordinator.policy")" = "bosun hooks" ]
  run agm harness show bosun
  [[ "$output" == *$'Contracts:\n  - coordinate'* ]] || { echo "$output"; false; }
}

@test "headless as the coordinator: woken by a note, it reads, runs, is refused by the guard, answers with agm message send; release and stop" {
  cat > "$T/fx/script.json" <<'JSON'
[
 {"content": [{"type": "text", "text": "I will read the notes."},
              {"type": "tool_use", "name": "read_file", "input": {"path": "notes.md"}}], "stop_reason": "tool_use"},
 {"content": [{"type": "tool_use", "name": "bash", "input": {"command": "git -C app branch --show-current > ran.out; echo ran"}}], "stop_reason": "tool_use"},
 {"content": [{"type": "tool_use", "name": "write_file", "input": {"path": "app/RELEASE.md", "content": "Friday\n"}}], "stop_reason": "tool_use"},
 {"content": [{"type": "tool_use", "name": "bash", "input": {"command": "agm message send --to acme 'acme/team: the release is on Friday (notes.md)'"}}], "stop_reason": "tool_use"},
 {"content": [{"type": "text", "text": "Answered acme: the release is on Friday."}], "stop_reason": "end_turn"}
]
JSON
  fake_api "$T/fx/script.json"
  # started headless in the team space's root, by agm, on the session host
  run agm session create bosun --dir "$TEAM"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  S=$(the_session)
  [ -n "$S" ]
  [[ "$(cat "$T/fx/sessions/$S/command")" == */bosun ]]
  # it takes the coordinator: agm session ls says harness bosun, coordinator yes
  wait_for 30 grep -qs "\"session\":\"agm:$S\"" "$ANFS_STATE_HOME/leases/acmeteam22/coordinator.json" ||
    { cat "$T/fx/sessions/$S/out"; false; }
  run agm --json session ls
  [ "$(jq -r --arg s "$S" '.[] | select(.name == $s) | [.space, .harness, .coordinator] | join(" ")' <<< "$output")" = "acme/team bosun yes" ] ||
    { echo "$output"; false; }
  # it never prompted (headless); no request before an input
  grep -q 'headless' "$T/fx/sessions/$S/out" || { cat "$T/fx/sessions/$S/out"; false; }
  [ "$(api_requests)" -eq 0 ]
  # a note to the space wakes it: one turn of five requests
  agm message send --to acme/team 'When is the release? Tell acme.' >/dev/null
  wait_for 90 api_at_least 5 || { cat "$T/fx/sessions/$S/out"; cat "$API_LOG"; false; }
  # the first request: the batch of the space's events, the real gem's beta request
  run jq -c 'select(.path == "/v1/messages")' "$API_LOG"
  local r1="${lines[0]}" r2="${lines[1]}" r3="${lines[2]}" r4="${lines[3]}" r5="${lines[4]}"
  [ "$(jq -r '.headers["anthropic-beta"]' <<< "$r1")" = compact-2026-09-04 ]
  # the key sent (the gem sends it as a bearer token), never logged
  [ "$(jq -r '.headers.authorization or .headers["x-api-key"]' <<< "$r1")" = true ]
  not grep -q test-key "$API_LOG"
  jq -e '.body.stream == true and (.body.model | length > 0)' <<< "$r1" >/dev/null
  [[ "$(jq -r '.body.messages[0].content | if type == "string" then . else map(.text // "") | join("") end' <<< "$r1")" == *"message.sent"* ]] ||
    { jq . <<< "$r1"; false; }
  # its system prompt: headless, the coordinator, and the space's context from agm's start hook
  local sys
  sys=$(jq -r '.body.system | if type == "string" then . else map(.text) | join("") end' <<< "$r1")
  [[ "$sys" == *"No person reads this terminal"* && "$sys" == *"coordinator's lease of the space acme/team"* ]] || { echo "$sys"; false; }
  [[ "$sys" == *"The team ships the app on a release train."* ]] || { echo "$sys"; false; }
  # it read the file: the tool_result has its text
  [[ "$(jq -c '.body.messages[-1]' <<< "$r2")" == *"The release is on Friday."* ]] || { jq . <<< "$r2"; false; }
  # it ran the command, in the space's root, with bosun as the agent
  [ "$(cat "$TEAM/ran.out")" = main ]
  # the guard refused the edit on the default branch: an error tool_result, no file
  [ "$(jq -r '.body.messages[-1].content[0].is_error' <<< "$r4")" = true ] || { jq . <<< "$r4"; false; }
  [[ "$(jq -r '.body.messages[-1].content[0].content | if type == "string" then . else map(.text) | join("") end' <<< "$r4")" == *"Refused by agm's guard"*"default branch"* ]] ||
    { jq . <<< "$r4"; false; }
  [ ! -e "$TEAM/app/RELEASE.md" ]
  # it answered with agm message send: a note in acme's log, from bosun
  wait_for 10 grep -rqs 'the release is on Friday (notes.md)' "$ANFS_STATE_HOME/events" || { cat "$T/fx/sessions/$S/out"; false; }
  run agm --json message ls acme
  [[ "$output" == *"the release is on Friday"* ]] || { echo "$output"; false; }
  [[ "$(jq -r '.[] | select(.kind == "note") | .from' <<< "$output" 2>/dev/null)" == bosun:* ]] || { echo "$output"; false; }
  # release by the person, by its claim: the lease is free; the session goes on, no longer the
  # coordinator, and says it lost the lease
  local claim
  claim=$(agm --json session show acme/team | jq -r .claim)
  [ -n "$claim" ] && [ "$claim" != null ]
  ( cd "$TEAM" && agm session release --claim "$claim" >/dev/null )
  run agm session show acme/team
  [ "$status" -eq 1 ]
  wait_for 20 grep -q 'the lease of acme/team is lost' "$T/fx/sessions/$S/out" || { cat "$T/fx/sessions/$S/out"; false; }
  run agm --json session ls
  [ "$(jq -r --arg s "$S" '.[] | select(.name == $s) | .coordinator' <<< "$output")" = no ]
  # stop: the session ends
  run agm session remove "$S" -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  wait_for 10 not test -f "$T/fx/sessions/$S/pid"
  run agm --json session ls
  [ "$(jq -r --arg s "$S" '[.[] | select(.name == $s)] | length' <<< "$output")" = 0 ]
  # five requests, no more; nothing else reached
  [ "$(api_requests)" -eq 5 ]
  no_reach
}

@test "stop while it holds the coordinator: it releases (session-end) and exits" {
  printf '[]\n' > "$T/fx/script.json"
  fake_api "$T/fx/script.json"
  agm session create bosun --dir "$TEAM" >/dev/null
  S=$(the_session)
  wait_for 30 grep -qs "\"session\":\"agm:$S\"" "$ANFS_STATE_HOME/leases/acmeteam22/coordinator.json" ||
    { cat "$T/fx/sessions/$S/out"; false; }
  run agm session remove "$S" -y
  [ "$status" -eq 0 ]
  run agm session show acme/team
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  grep -rqs '"type":"io.anfs.lease.released"' "$ANFS_STATE_HOME/events" || { cat "$T/fx/sessions/$S/out"; false; }
  grep -rs '"type":"io.anfs.lease.released"' "$ANFS_STATE_HOME/events" | grep -q 'session-end'
  [ "$(api_requests)" -eq 0 ]
  no_reach
}

@test "outside a coordinator's space: a peer session's delivered input is a turn; it never takes the lease" {
  # the team space chooses none: bosun runs, takes nothing, answers what agm session send delivers
  space_def acme team <<YML
id: acmeteam22
repositories:
  - url: $APPREPO
agm:
  coordinator: {harness: none}
YML
  wsm install acme/team >/dev/null
  printf '[{"content": [{"type": "text", "text": "pong"}], "stop_reason": "end_turn"}]\n' > "$T/fx/script.json"
  fake_api "$T/fx/script.json"
  agm session create bosun --dir "$TEAM" >/dev/null
  S=$(the_session)
  wait_for 20 grep -q headless "$T/fx/sessions/$S/out" || { cat "$T/fx/sessions/$S/out"; false; }
  run agm session send "$S" "ping
over two lines"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  wait_for 30 api_at_least 1 || { cat "$T/fx/sessions/$S/out"; false; }
  wait_for 10 grep -q pong "$T/fx/sessions/$S/out"
  # the two lines delivered are one input (after agm's line saying who sent it)
  [[ "$(jq -r 'select(.path == "/v1/messages") | .body.messages[0].content | if type == "string" then . else map(.text // "") | join("") end' "$API_LOG")" == "[agm message from "*$']\nping\nover two lines' ]] ||
    { cat "$API_LOG"; false; }
  [ "$(api_requests)" -eq 1 ]
  [ ! -e "$ANFS_STATE_HOME/leases/acmeteam22/coordinator.json" ] || not grep -q "agm:$S" "$ANFS_STATE_HOME/leases/acmeteam22/coordinator.json"
  run agm --json session ls
  [ "$(jq -r --arg s "$S" '.[] | select(.name == $s) | [.harness, .coordinator] | join(" ")' <<< "$output")" = "bosun no" ]
  agm session remove "$S" -y >/dev/null
  no_reach
}
