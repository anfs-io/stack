#!/usr/bin/env bats
# chorus store (anfs-49apq): a docs store is a space's repository of role docs (wsm's space.yml
# role:), found through wsm, not a chorus.yml; it governs the code repositories of its tree (the
# spaces whose docs resolve to it: wsm role ls) and what its space's policy.governs names; its
# guard is policy.guard; its prefix and report.repos are its own chorus.yml; its id is .anfs/id
# and names its index. The old chorus.yml keys (name, level, repos) are read for a while, linted.
# Run: bats packages/chorus/tests/stores.bats </dev/null

load helper
bats_require_minimum_version 1.5.0
setup() { chorus_setup; }

# The space acme at ~/spaces/acme: docs (role docs, an item, its id committed), runtime (code),
# events (reference); a child space acme/sub with code (its docs resolve to acme's); sources core
# and stack. <space.yml's policy, \n-escaped> [chorus.yml]
acme() {
  repo core && src core core
  repo stack && src stack stack
  repo spaces/acme/docs && wsm_repo acme/docs spaces/acme/docs docs
  repo spaces/acme/runtime && wsm_repo acme/runtime spaces/acme/runtime
  repo spaces/acme/events && wsm_repo acme/events spaces/acme/events reference
  repo spaces/acme/sub/code && wsm_repo acme/sub/code spaces/acme/sub/code code acme/sub
  wsm_role acme acme/docs
  wsm_role acme/sub acme/docs acme
  file spaces/acme/docs/items/ac-7k3q-first.md '---\ntype: item\nid: ac-7k3q\ntitle: First\nkind: plan\nstate: ready\n---\n'
  file spaces/acme/docs/.anfs/id 'k7m2q4x9za\n'
  file spaces/acme/docs/chorus.yml "${2:-prefix: ac\nreport:\n  repos: [stack]\n}"
  git -C spaces/acme/docs add -A && git -C spaces/acme/docs commit -q -m items
  file spaces/acme/space.yml "repositories: []\n${1:-policy:\n  guard: warn\n  governs: [core]\n}"
  rm -f .cache/chorus/projects.tsv
}

@test "a space's role: docs is its store: the tree's code repos and policy.governs, guard from policy, prefix its label" {
  acme
  run chorus store list
  [ "$status" -eq 0 ]
  [ "$output" = "ac"$'\t'"acme"$'\t'"warn"$'\t'"~/spaces/acme/docs"$'\t'"~/spaces/acme/runtime ~/spaces/acme/sub/code ~/core" ]
  run chorus store ls --json
  [ "$(jf "$output" '.[0] | [.store, .space, .id, .source_id, .prefix, .project] | join(",")')" = "ac,acme,k7m2q4x9za,acme/docs,ac,false" ]
  [ "$(jf "$output" '.[0].ids | join(",")')" = "acme/runtime,acme/sub/code,core" ]
  [ "$(jf "$output" '.[0].file')" = "$HOME/spaces/acme/space.yml" ]
  [ "$(jf "$output" '.[0].deprecated | length')" = 0 ]
  run chorus store show ac --json
  [ "$(jf "$output" '[.store, .id, .space, .level, .level_from] | join(",")')" = "ac,k7m2q4x9za,acme,warn,file" ]
  [ "$(jf "$output" '.report_repos[0].id')" = stack ]
  # the guard: the tree and governs are governed, the store itself and a reference repo not
  run chorus check spaces/acme/sub/code/f
  [ "$status" -eq 0 ] && [[ "$output" == "chorus: warning: ~/spaces/acme/sub/code/f is on the default branch (main) of a repo project ac governs"* ]]
  run chorus check --json core/f
  [ "$(jf "$output" .verdict)" = warn ] && [ "$(jf "$output" .project)" = ac ]
  run chorus check --json spaces/acme/events/f
  [ "$(jf "$output" .verdict)" = "not governed" ]
  run chorus check --json spaces/acme/docs/x.md
  [ "$(jf "$output" .verdict)" = "not governed" ]
  # the brief names the store and its space
  run chorus brief spaces/acme/runtime
  [ "${lines[0]}" = "chorus: this is ac, the docs store of space acme, which chorus manages (level warn)." ]
  # the prefix is the store's: a new item's id; the index is named by the store's id
  run chorus new item --repo acme/docs Second one
  [[ "$output" == *"items/ac-"* ]]
  run chorus list --repo acme/docs
  [[ "$output" == *"ac-7k3q"* ]]
  [ -f .cache/chorus/k7m2q4x9za.sqlite3 ]
  run chorus lint --repo acme/docs
  [ "$status" -eq 0 ]
}

@test "policy: guard block by default; a guard that is not block, warn or off skips the store, said" {
  acme 'policy: {governs: [core]}\n'
  run chorus check --json core/f
  [ "$status" -eq 1 ] && [ "$(jf "$output" .verdict)" = block ]
  file spaces/acme/space.yml 'repositories: []\npolicy: {guard: strict}\n'
  rm -f .cache/chorus/projects.tsv
  run chorus store list
  [[ "$output" == *"space.yml policy.guard: strict is not block, warn or off"* ]]
  run chorus check --json spaces/acme/runtime/f
  [ "$(jf "$output" .verdict)" = "not governed" ]
}

@test "the old chorus.yml keys are read for a while: level, repos, name; lint says each is deprecated" {
  acme 'policy: {}\n' 'name: acme\nprefix: ac\nlevel: warn\nrepos: [core]\n'
  run chorus store ls --json
  # repos: with no policy.governs keeps exactly those repos (the tree is not added)
  [ "$(jf "$output" '.[0].ids | join(",")')" = "core" ]
  [ "$(jf "$output" '.[0].level')" = warn ]
  [ "$(jf "$output" '.[0].deprecated | join(",")')" = "level,name,repos" ]
  run chorus check --json spaces/acme/runtime/f
  [ "$(jf "$output" .verdict)" = "not governed" ]
  run chorus lint --repo acme/docs
  [ "$status" -eq 2 ]
  [[ "$output" == *"chorus.yml"*"warning"*"level:"*"policy.guard"* ]]
  [[ "$output" == *"chorus.yml"*"warning"*"repos:"*"policy.governs"* ]]
  # policy.governs present: repos: is ignored, said
  file spaces/acme/space.yml 'repositories: []\npolicy: {governs: [stack]}\n'
  rm -f .cache/chorus/projects.tsv
  run chorus store ls --json
  [ "$(jf "$output" '.[0].ids | join(",")')" = "acme/runtime,acme/sub/code,stack" ]
  [[ "$(jf "$output" '.[0].deprecated | join(",")')" == *repos-ignored* ]]
}

@test "a store with no .anfs/id: lint warns, its index keeps its label" {
  acme
  git -C spaces/acme/docs rm -q .anfs/id && git -C spaces/acme/docs commit -q -m "no id"
  rm -f .cache/chorus/projects.tsv
  run chorus store ls --json
  [ "$(jf "$output" '.[0].id')" = null ]
  run chorus lint --repo acme/docs
  [ "$status" -eq 2 ] && [[ "$output" == *"the store has no id: wsm repo id --new acme/docs"* ]]
  run chorus list --repo acme/docs
  [ -f .cache/chorus/ac.sqlite3 ]
}

@test "a chorus.yml with name: in a repo no space calls docs is still a project, deprecated" {
  repo core && src core core
  repo old && src old old
  printf 'name: legacy\nrepos: [core]\n' > old/chorus.yml
  run chorus store ls --json
  [ "$(jf "$output" '.[0] | [.store, .space, .project] | join(",")')" = "legacy,-,true" ]
  run chorus check --json core/f
  [ "$(jf "$output" .verdict)" = block ] && [ "$(jf "$output" .project)" = legacy ]
  run chorus brief core
  [ "${lines[0]}" = "chorus: this is project legacy, which chorus manages (level block)." ]
  run chorus lint old
  [[ "$output" == *"warning"*"deprecated"* ]]
}

@test "chorus project is gone: a pointer to chorus store; the old completion still answers" {
  acme
  run chorus project list
  [ "$status" -eq 64 ]
  [[ "$output" == *"chorus project is gone (chorus 0.26.0)"* && "$output" == *"next: chorus store list"* ]]
  run chorus __complete store show ""
  [[ "$output" == *ac* ]]
}

@test "an older wsm (no role list): a store governs its own space's code repos" {
  acme
  rm -f "$STUB/roles.json" .cache/chorus/projects.tsv
  run chorus store ls --json
  [ "$(jf "$output" '.[0].ids | join(",")')" = "acme/runtime,core" ]
}
