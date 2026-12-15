#!/usr/bin/env bats
# chorus migrate: a source from chorus format 1 (units/<unit>/NN-name/plan.md and log.md,
# BACKLOG.md) to format 2 (items/<id>-<slug>.md): a dry run, a series of commits, links by id,
# MIGRATION.md, idempotent; the prefix the project's (acme here, not anfs).
# Run: bats packages/chorus/tests/migrate.bats </dev/null

load helper

setup() {
  chorus_setup
  git init -q -b main "$HOME/docs"
  file docs/README.md "# Docs\n"
  file docs/units/alpha.md "---\nobjective: The first unit\nstatus: plan 01 done, 02 started\n---\n\n# Alpha\n\nPlans: [01](alpha/01-one/plan.md), \`units/alpha/02-two/plan.md\`.\n"
  file docs/units/alpha/01-one/plan.md "---\nstatus: done 2026-12-01\n---\n\n# Plan 01 — Build the one\n\nSee [two](../02-two/plan.md).\n\n## Context\n\nThe one is the first thing alpha builds: a file, read by\nthe tool at its start, and written by the person.\n\n## Implementation\n\n1. Read the file.\n2. Write the file.\n3. Test both.\n"
  file docs/units/alpha/01-one/log.md "# Log\n\n## 2026-12-01\n\nBuilt.\n"
  file docs/units/alpha/01-one/notes.md "# Notes\n"
  file docs/units/alpha/02-two/plan.md "---\nstatus: started\n---\n\n# Plan 02 — The second thing\n\n**Needs the person:** a key.\n"
  file docs/units/alpha/02b-part/plan.md "---\nstatus: idea\n---\n\n# A part of two\n"
  file docs/units/beta.md "---\nobjective: Later\nstatus: deferred\n---\n\n# Beta\n"
  file docs/BACKLOG.md "# Backlog\n\n## alpha\n\n- **Fix the crash** in one: it fails on empty input. A bug.\n- **An idea**: maybe later.\n- ~~**Done thing**~~ done 2026-12-02.\n\n## Other\n\n- **Push the repos**. **Needs the person:** their key.\n"
  file docs/notes/n.md "Read \`units/alpha/01-one/log.md\` and [the plan](../units/alpha/01-one/plan.md).\n"
  git -C "$HOME/docs" add -A
  git -C "$HOME/docs" commit -qm init
  project acme "source: {type: chorus, path: ~/docs}\nrepos: []\nprefix: acme\n"
  cd "$HOME/docs"
}

@test "a dry run says what it would do and changes nothing" {
  run chorus migrate -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"would migrate"*"2 units, 7 items"* ]]
  [[ "$output" == *"3 from plans, 4 from BACKLOG.md"* ]]
  [ -z "$(git status --porcelain)" ]
  [ ! -d items ]
}

@test "the migration: items with acme ids, git mv (history kept), BACKLOG split, states mapped, a commit series" {
  run chorus migrate --commit --trailer "Chorus-Agent: test"
  [ "$status" -eq 0 ]
  [[ "$output" == *"migrated"*"2 units, 7 items"* ]]
  [ -z "$(git status --porcelain)" ]
  [ "$(git log --format=%s | grep -c '^chorus format 2:')" -ge 4 ]
  git log -1 --format=%B | grep -q '^Chorus-Agent: test$'
  run chorus ls --json
  [ "$(jf "$output" 'length')" = 7 ]
  [ "$(jf "$output" 'map(.id | test("^acme-[0-9a-z]{4}$")) | all')" = true ]
  [ "$(jf "$output" 'map(select(.aka == ["alpha/01"]))[0] | "\(.kind) \(.state) \(.unit) \(.title)"')" = "plan done alpha Build the one" ]
  [ "$(jf "$output" 'map(select(.aka == ["alpha/02"]))[0] | "\(.state) \(.needs)"')" = "ready person" ]
  [ "$(jf "$output" 'map(select(.aka == ["alpha/02b"]))[0].state')" = draft ]
  [ "$(jf "$output" 'map(select(.title == "Fix the crash"))[0] | "\(.kind) \(.unit)"')" = "bug alpha" ]
  [ "$(jf "$output" 'map(select(.title == "Done thing"))[0].state')" = done ]
  [ "$(jf "$output" 'map(select(.title == "Push the repos"))[0] | "\(.kind) \(.needs)"')" = "idea person" ]
  one=$(jf "$output" 'map(select(.aka == ["alpha/01"]))[0].id')
  # the plan's file, its log and its attachment moved by git mv: history follows
  [ -f items/$one-one.md ] && [ -f items/$one-one.log.md ] && [ -f items/$one-one.notes.md ]
  [ "$(git log --follow --format=%s -- items/$one-one.md | tail -1)" = init ]
  [ ! -d units/alpha ]
  grep -q '^type: unit$' units/beta.md && grep -q '^state: paused$' units/beta.md
  grep -q "$one" units/alpha.md
  # BACKLOG.md points at items/
  grep -q 'items/' BACKLOG.md
}

@test "links: relative links and backticked paths rewritten to the items; MIGRATION.md maps old to new" {
  chorus migrate --commit >/dev/null
  one=$(chorus ls --json | jq -r 'map(select(.aka == ["alpha/01"]))[0].id')
  two=$(chorus ls --json | jq -r 'map(select(.aka == ["alpha/02"]))[0].id')
  grep -q "items/$one-one.log.md" notes/n.md
  grep -q "(../items/$one-one.md)" notes/n.md
  grep -q "($two-two.md)" items/$one-one.md
  grep -q "items/$two-two.md" units/alpha.md
  grep -q "units/alpha/01-one/plan.md.*$one" MIGRATION.md
  grep -q '^chorus-format: 2' README.md || grep -q 'chorus-format: 2' README.md
  run chorus lint --warn-ok
  [ "$status" -eq 0 ]
}

@test "idempotent: a second run migrates nothing; refused over uncommitted changes with --commit" {
  chorus migrate --commit >/dev/null
  before=$(git rev-parse HEAD)
  run chorus migrate --commit
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to migrate"* ]]
  [ "$(git rev-parse HEAD)" = "$before" ]
  echo x >> BACKLOG.md
  run chorus migrate --commit
  [ "$status" -eq 1 ]
  [[ "$output" == *"not committed"* ]]
}

@test "the prefix: the project's prefix:, else its name; not a git repository is refused" {
  project acme "source: {type: chorus, path: ~/docs}\nrepos: []\n"
  chorus migrate >/dev/null
  [ "$(chorus ls --json | jq -r 'map(.id | startswith("acme-")) | all')" = true ]
  mkdir -p "$HOME/plain/units"
  run chorus migrate "$HOME/plain"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a git repository"* ]]
}
