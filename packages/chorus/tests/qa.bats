#!/usr/bin/env bats
# chorus ask, answer, wait and questions (anfs-nvjor; FORMAT.md 2.10): questions beside an item in
# items/<id>.qa.yml, one commit per ask and answer, the events that wake a wait, lint's check. The
# fixture is project acme's, its source ~/docs (a space: ~/space.yml), its code ~/code.
# Run: bats packages/chorus/tests/qa.bats </dev/null

load helper

setup() {
  chorus_setup
  export TZ=UTC CHORUS_NOW=1797292800   # 2026-12-15 08:00 UTC
  repo code
  git init -q -b main "$HOME/docs"
  file docs/units/alpha.md "---\ntype: unit\nid: alpha\nobjective: The first unit\nstate: active\n---\n\n# Alpha\n"
  file docs/items/acme-k3q7-build-the-one.md "---\ntype: item\nid: acme-k3q7\ntitle: Build the one\nkind: plan\nstate: ready\nunit: alpha\ncreated: 2026-12-01\n---\n\n# One\n"
  file docs/items/acme-x9z2-two.md "---\ntype: item\nid: acme-x9z2\ntitle: Two\nkind: idea\nstate: draft\nunit: alpha\ncreated: 2026-12-02\n---\n\n# Two\n"
  project acme "source: {type: chorus, path: ~/docs}\nrepos: [~/code]\nprefix: acme\n"
  cd "$HOME/docs"
  chorus units sync >/dev/null
  git add -A && git commit -qm init
}

QA=items/acme-k3q7.qa.yml
last_msg() { git log -1 --format=%B; }
last_files() { git show --name-only --format= HEAD | tr '\n' ' '; }
yqv() { yq -r "$1" "$QA"; }

ask_three() {
  printf '%s\n' "- {prompt: Ship it?, type: bool}" "- {prompt: Which store?, type: select, options: [sqlite, files]}" \
    "- {prompt: Which hosts?, type: multi, options: [mac, linux, pi]}" > "$BATS_TEST_TMPDIR/q.yml"
  chorus ask acme-k3q7 --from "$BATS_TEST_TMPDIR/q.yml" >/dev/null
}

@test "ask: a round in items/<id>.qa.yml, the ids numbered on, one commit of the file with the trailer; lint clean" {
  export CHORUS_AGENT=claude-code CHORUS_SESSION=s-1
  run chorus ask acme-k3q7 --question "Ship it?" --type bool
  [ "$status" -eq 0 ]
  [[ "$output" == *"asked Q1 (round 1)"* ]]
  [ "$(yqv .type)" = qa ]
  [ "$(yqv .item)" = acme-k3q7 ]
  [ "$(yqv '.rounds[0].asked_by.harness')" = claude-code ]
  [ "$(yqv '.rounds[0].asked_by.session')" = s-1 ]
  [ "$(yqv '.rounds[0].questions[0].state')" = open ]
  [ "$(yqv '.rounds[0].questions[0] | has("value")')" = false ]
  [[ "$(last_msg)" == "acme-k3q7: asked Q1 (round 1)"*"Chorus-Item: acme-k3q7"* ]]
  [ "$(last_files)" = "$QA " ]
  # the item itself is not changed
  [ -z "$(git status --porcelain)" ]
  ask_three
  [ "$(yqv '[.rounds[1].questions[].id] | join(",")')" = "Q2,Q3,Q4" ]
  [ "$(yqv '.rounds[1].round')" = 2 ]
  run chorus lint
  [ "$status" -eq 0 ]
}

@test "ask --json: id, round, questions, commit; a bad question is refused (64), nothing written" {
  run chorus --json ask acme-k3q7 --question "Which?" --type select --options "a, b"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.result.questions | join(",")' <<< "$output")" = Q1 ]
  [ "$(jq -r '.result.round' <<< "$output")" = 1 ]
  [ "$(yqv '.rounds[0].questions[0].options | join(",")')" = "a,b" ]
  run chorus ask acme-k3q7 --question "Which?" --type select --options a
  [ "$status" -eq 64 ]
  [[ "$output" == *"needs options"* ]]
  run chorus ask acme-k3q7 --question "Ok?" --type bool --options a,b
  [ "$status" -eq 64 ]
  run chorus ask acme-k3q7 --question "Ok?" --type maybe
  [ "$status" -eq 64 ]
  run chorus ask acme-nope --question "Ok?"
  [ "$status" -eq 1 ]
  [ "$(yqv '.rounds | length')" = 1 ]
}

@test "answer: each type checked and written as its value, who and when; one commit each; a note; discuss; withdraw" {
  ask_three
  run chorus answer acme-k3q7 Q1 yes --note "behind a flag"
  [ "$status" -eq 0 ]
  [ "$(yqv '.rounds[0].questions[0].value')" = true ]
  [ "$(yqv '.rounds[0].questions[0].state')" = answered ]
  [ "$(yqv '.rounds[0].questions[0].note')" = "behind a flag" ]
  [ "$(yqv '.rounds[0].questions[0].answered_by')" = human:tester ]
  [[ "$(yqv '.rounds[0].questions[0].answered_at')" == 2026-12-15T00:00:00* ]]
  [[ "$(last_msg)" == "acme-k3q7: Q1 answered: true"*"Chorus-Item: acme-k3q7"* ]]
  run chorus answer acme-k3q7 Q2 postgres
  [ "$status" -eq 64 ]
  [[ "$output" == *"one of: sqlite, files"* ]]
  run chorus answer acme-k3q7 q2 files
  [ "$status" -eq 0 ]
  [ "$(yqv '.rounds[0].questions[1].value')" = files ]
  run chorus answer acme-k3q7 Q3 "pi, mac"
  [ "$status" -eq 0 ]
  # in the options' order
  [ "$(yqv '.rounds[0].questions[2].value | join(",")')" = "mac,pi" ]
  run chorus answer acme-k3q7 Q3 bsd
  [ "$status" -eq 64 ]
  run chorus answer acme-k3q7 Q1 maybe
  [ "$status" -eq 64 ]
  run chorus answer acme-k3q7 Q9 yes
  [ "$status" -eq 1 ]
  # a note alone changes only the note; - takes it out
  run chorus answer acme-k3q7 Q2 --note "for now"
  [ "$(yqv '.rounds[0].questions[1].note')" = "for now" ]
  [ "$(yqv '.rounds[0].questions[1].state')" = answered ]
  chorus answer acme-k3q7 Q2 --note -
  [ "$(yqv '.rounds[0].questions[1] | has("note")')" = false ]
  run chorus answer acme-k3q7 Q3 --discuss --note "talk first"
  [ "$(yqv '.rounds[0].questions[2].state')" = discuss ]
  [ "$(yqv '.rounds[0].questions[2].value | join(",")')" = "mac,pi" ]
  run chorus answer acme-k3q7 Q3 --withdraw
  [ "$(yqv '.rounds[0].questions[2].state')" = withdrawn ]
  [ "$(git log --format=%s -- "$QA" | wc -l | tr -d ' ')" = 8 ]
  [ "$(last_files)" = "$QA " ]
  run chorus lint
  [ "$status" -eq 0 ]
}

@test "answer: text keeps its lines; the same answer again changes nothing; --no-commit writes only" {
  chorus ask acme-k3q7 --question "Why?" >/dev/null
  run chorus answer acme-k3q7 Q1 "$(printf 'one: two\nthree')"
  [ "$status" -eq 0 ]
  [ "$(yqv '.rounds[0].questions[0].value')" = "$(printf 'one: two\nthree')" ]
  n=$(git rev-list --count HEAD)
  run chorus answer acme-k3q7 Q1 "$(printf 'one: two\nthree')" --by human:tester
  [[ "$output" == *"nothing changed"* ]]
  [ "$(git rev-list --count HEAD)" = "$n" ]
  run chorus answer acme-k3q7 Q1 --no-commit -- "-starts with a dash"
  [ "$status" -eq 0 ]
  [ "$(git rev-list --count HEAD)" = "$n" ]
  [ "$(yqv '.rounds[0].questions[0].value')" = "-starts with a dash" ]
}

@test "questions: every item's, the oldest first, --state filters; --json's values typed" {
  ask_three
  chorus ask acme-x9z2 --question "And two?" >/dev/null
  chorus answer acme-k3q7 Q1 no >/dev/null
  chorus answer acme-k3q7 Q3 mac >/dev/null
  run chorus --json questions
  [ "$status" -eq 0 ]
  [ "$(jq -r 'map(.item + ":" + .id) | join(",")' <<< "$output")" = "acme-k3q7:Q1,acme-k3q7:Q2,acme-k3q7:Q3,acme-x9z2:Q1" ]
  [ "$(jq -c '.[0].value' <<< "$output")" = false ]
  [ "$(jq -c '.[2].value' <<< "$output")" = '["mac"]' ]
  [ "$(jq -r '.[0].title + "|" + .[0].file + "|" + (.[0].round | tostring) + "|" + .[0].unit' <<< "$output")" = "Build the one|$QA|1|alpha" ]
  run chorus --json questions --state open
  [ "$(jq -r 'map(.item + ":" + .id) | join(",")' <<< "$output")" = "acme-k3q7:Q2,acme-x9z2:Q1" ]
  run chorus --json questions acme-x9z2
  [ "$(jq length <<< "$output")" = 1 ]
  run chorus questions acme-k3q7
  [ "$status" -eq 0 ]
  [[ "$output" == *"Q3"*"answered"*"multi"*"mac"*"Which hosts?"* ]]
  run chorus questions --state nope
  [ "$status" -eq 64 ]
}

@test "lint: a sidecar's problems are errors: its type, item, an answer that is none of its options, an id twice" {
  ask_three
  yq -i '.type = "x" | .rounds[0].questions[1].state = "answered" | .rounds[0].questions[1].value = "postgres"
    | .rounds[0].questions[2].id = "Q1" | .rounds[0].questions[0].options = ["a", "b"]' "$QA"
  printf 'type: qa\n' > items/acme-zzzz.qa.yml
  run chorus lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"type: x: a Q&A sidecar has type: qa"* ]]
  [[ "$output" == *"Q2: the answer is none of its options"* ]]
  [[ "$output" == *"Q2: answered, with no answered_by"* ]]
  [[ "$output" == *"Q1: two questions have this id"* ]]
  [[ "$output" == *"options are for select and multi only"* ]]
  [[ "$output" == *"acme-zzzz.qa.yml"* ]]
}

# A space around the source, its events on: what an ask and an answer publish
events_on() {
  file space.yml "id: sp1testabc\n"
  export ANFS_EVENTS=on
  EVDIR="$HOME/.local/state/anfs/events/sp1testabc"
}

@test "events: question.asked and question.answered into the source's space, the item the subject" {
  events_on
  ask_three
  chorus answer acme-k3q7 Q2 sqlite >/dev/null
  log=$(cat "$EVDIR"/*.jsonl)
  [ "$(jq -sr 'map(.type) | join(",")' <<< "$log")" = "io.anfs.question.asked,io.anfs.question.answered" ]
  [ "$(jq -sr '.[1] | .subject + " " + .data.question + " " + .data.state + " " + .data.round' <<< "$log")" = "acme-k3q7 Q2 answered 1" ]
  [ "$(jq -sr '.[0].data.questions' <<< "$log")" = "Q1,Q2,Q3" ]
}

@test "wait: 0 at once when nothing is open; an error when nothing was asked; 1 at the timeout" {
  run timeout 20 "$CHORUS" wait acme-k3q7
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing asked"* ]]
  chorus ask acme-k3q7 --question "Ok?" --type bool >/dev/null
  run timeout 20 "$CHORUS" wait acme-k3q7 --timeout 1
  [ "$status" -eq 1 ]
  [[ "$output" == *"timed out"* ]]
  chorus answer acme-k3q7 Q1 yes >/dev/null
  run timeout 20 "$CHORUS" --json wait acme-k3q7 --timeout 1
  [ "$status" -eq 0 ]
  [ "$(jq -r '.[0].state' <<< "$output")" = answered ]
}

@test "wait: woken by an answer (its event, or the file changing): all waits for every open one, any for one" {
  events_on
  ask_three
  timeout 30 "$CHORUS" wait acme-k3q7 --answered any --timeout 20 > "$BATS_TEST_TMPDIR/any.out" 2>&1 &
  any=$!
  timeout 30 "$CHORUS" wait acme-k3q7 --timeout 20 > "$BATS_TEST_TMPDIR/all.out" 2>&1 &
  all=$!
  sleep 2
  chorus answer acme-k3q7 Q1 yes >/dev/null
  wait "$any"
  kill -0 "$all"
  chorus answer acme-k3q7 Q2 files >/dev/null
  sleep 2
  kill -0 "$all"
  # without its event: the file changed
  ANFS_EVENTS=off chorus answer acme-k3q7 Q3 --withdraw >/dev/null
  wait "$all"
  grep -q "Q3.*withdrawn" "$BATS_TEST_TMPDIR/all.out"
}
