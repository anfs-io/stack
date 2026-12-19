#!/usr/bin/env bats
# chorus skip: the person's way past the guard, for a while, recorded in
# $XDG_STATE_HOME/chorus/skips.jsonl.
# Run: bats packages/chorus/tests/skip.bats </dev/null

load helper
setup() { chorus_setup; governed; }

SKIPS=.local/state/chorus/skips.jsonl

@test "skip <reason>: the current directory's store, an hour by default, recorded with who" {
  cd repo
  CHORUS_NOW=1800000000 run chorus skip "release fix" now
  [ "$status" -eq 0 ]
  [ "$output" = "chorus: changes on the default branches the store anfs governs go through until 2027-01-15T09:00:00Z (recorded; chorus skip end stops it)" ]
  [ "$(cat "$HOME/$SKIPS")" = '{"at":"2027-01-15T08:00:00Z","project":"anfs","until":"2027-01-15T09:00:00Z","reason":"release fix now","by":"tester"}' ]
  # skip new is the same command; --project is --store's old name, read with a warning
  CHORUS_NOW=1800000000 run chorus skip new --project anfs "again"
  [ "$status" -eq 0 ]
  [[ "$output" == *"--project is now --store"* ]]
  [ "$(wc -l < "$HOME/$SKIPS")" -eq 2 ]
}

@test "--for: a duration; at most 24h; not a duration is a usage error" {
  CHORUS_NOW=1800000000 run chorus skip --store anfs --for 1h30m "long one"
  [ "$status" -eq 0 ]
  [[ "$output" == *"until 2027-01-15T09:30:00Z"* ]]
  CHORUS_NOW=1800000000 run chorus skip --store anfs --for 24h "a day"
  [ "$status" -eq 0 ]
  run chorus skip --store anfs --for 25h "too long"
  [ "$status" -eq 64 ] && [[ "$output" == *"--for: at most 24h"* ]]
  run chorus skip --store anfs --for 1d1s "too long"
  [ "$status" -eq 64 ]
  run chorus skip --store anfs --for soon "x"
  [ "$status" -eq 64 ] && [[ "$output" == *"not a duration"* ]]
  run chorus skip --store anfs --for 0m "x"
  [ "$status" -eq 64 ]
  [ "$(wc -l < "$HOME/$SKIPS")" -eq 2 ]
}

@test "the project: named, or the current directory's; none is exit 1" {
  run chorus skip "from home"
  [ "$status" -eq 1 ] && [[ "$output" == *"~ is in no store chorus manages: name one with --store"* ]]
  run chorus skip --store nope "x"
  [ "$status" -eq 1 ] && [[ "$output" == *"nope: no such store"* ]]
  cd docs
  run chorus skip "from the source"
  [ "$status" -eq 0 ]
  run chorus skip new
  [ "$status" -eq 64 ]
}

@test "an agent's skip is refused (CHORUS_AGENT set: 77, nothing recorded); the person's is by the user" {
  CHORUS_AGENT=claude-code run chorus skip --store anfs "the agent did"
  [ "$status" -eq 77 ]
  [[ "$output" == *"the person's to run"* ]]
  [ ! -s "$HOME/$SKIPS" ]
  run chorus skip --store anfs "the person did"
  [ "$status" -eq 0 ]
  run chorus skip list --json
  [ "$(jf "$output" '.[0].by')" = tester ]
}

@test "list: the live ones and the last 20, STORE STATUS UNTIL REASON BY; end ends the live one" {
  local now
  now=$(date +%s)
  CHORUS_NOW=$(( now - 7200 )) chorus skip --store anfs "old" >/dev/null
  chorus skip --store anfs --for 2h 'with "quotes" and \ too' >/dev/null
  run chorus skip list
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [[ "${lines[0]}" == "anfs"$'\t'"expired"$'\t'*$'\t'"old"$'\t'"tester" ]]
  [[ "${lines[1]}" == "anfs"$'\t'"live"$'\t'*$'\t''with "quotes" and \ too'$'\t'"tester" ]]
  run chorus skip ls --json
  [ "$(jf "$output" '.[1].reason')" = 'with "quotes" and \ too' ]
  [ "$(jf "$output" '.[1] | keys_unsorted | join(",")')" = "store,status,until,reason,by,at,project" ]
  cd repo
  run chorus skip end
  [ "$status" -eq 0 ] && [ "$output" = "chorus: the store anfs's skip ended" ]
  grep -q '"end":true' "$HOME/$SKIPS"
  run chorus skip list --status=live
  [ -z "$output" ]
  run chorus skip ls --status=ended
  [[ "$output" == *"with \"quotes\""* ]]
  run chorus skip end
  [ "$status" -eq 1 ] && [[ "$output" == *"has no live skip"* ]]
  # 25 more: the last 20 shown, and a live one older than those still is
  CHORUS_NOW=$(( now - 60 )) chorus skip --store anfs --for 24h "the long one" >/dev/null
  local i
  for i in $(seq 1 25); do CHORUS_NOW=$(( now - 50000 )) chorus skip --store anfs "n$i" >/dev/null; done
  run chorus skip list
  [ "${#lines[@]}" -eq 21 ]
  [[ "$output" == *"the long one"* ]]
}
