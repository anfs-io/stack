#!/usr/bin/env bats
# chorus store (anfs-49apq): a docs store is a space's repository of role docs (wsm's space.yml
# role:), found through wsm, not a chorus.yml; it governs the code repositories of its tree (the
# spaces whose docs resolve to it: wsm role ls) and what its space's policy.governs names; its
# guard is policy.guard; its prefix is its own chorus.yml (and an old report.repos); its id is .anfs/id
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
  rm -f .cache/chorus/projects.tsv .cache/dsm/stores.tsv
}

# The same space in space.yml's new shape (anfs-pvkbg): no role:, its stores in stores:, the guard
# in guard: (level, except), the source core one of its repositories ({source: core}, anfs-mtsyn:
# wsm lists it, not linked here); wsm ls says each space's space.yml (wsm 0.23's file). <guard:,
# \n-escaped> [chorus.yml: an unmigrated store's]
acme_v2() {
  repo core && src core core
  repo stack && src stack stack
  repo spaces/acme/docs && wsm_repo acme/docs spaces/acme/docs
  repo spaces/acme/runtime && wsm_repo acme/runtime spaces/acme/runtime
  repo spaces/acme/events && wsm_repo acme/events spaces/acme/events
  repo spaces/acme/sub/code && wsm_repo acme/sub/code spaces/acme/sub/code code acme/sub
  jq '. + [{repository: "acme/core", status: "not linked", space: "acme", path: "core", dir: null, role: "code", name: "core", source: "core"}]' \
    "$STUB/wsm.json" > "$STUB/wsm.tmp" && mv "$STUB/wsm.tmp" "$STUB/wsm.json"
  file spaces/acme/docs/items/ac-7k3q-first.md '---\ntype: item\nid: ac-7k3q\ntitle: First\nkind: plan\nstate: ready\n---\n'
  file spaces/acme/docs/.anfs/id 'k7m2q4x9za\n'
  # dsm's settings (as dsm migrate leaves them); or [chorus.yml]: a store from before
  # dsm (chorus 0.33), its settings there, not migrated
  local stores="stores: {docs: docs}"
  if [[ -n "${2:-}" ]]; then
    file spaces/acme/docs/chorus.yml "$2"
    stores="stores: {docs: docs}"
  else
    file spaces/acme/docs/.anfs/store.yml 'prefix: ac\n'
  fi
  git -C spaces/acme/docs add -A && git -C spaces/acme/docs commit -q -m items
  file spaces/acme/space.yml "repositories: [{source: core}]\n$stores\n${1:-guard: {level: warn, except: [events]}\n}"
  file spaces/acme/sub/space.yml "repositories: []\n"
  printf '[]\n' > "$STUB/spaces.json"
  jq --arg h "$HOME" '. + [{space: "acme", dir: ($h + "/spaces/acme"), file: ($h + "/spaces/acme/space.yml")},
    {space: "acme/sub", dir: ($h + "/spaces/acme/sub"), file: ($h + "/spaces/acme/sub/space.yml")}]' "$STUB/spaces.json" > "$STUB/s" && mv "$STUB/s" "$STUB/spaces.json"
  rm -f .cache/chorus/projects.tsv .cache/dsm/stores.tsv
}

@test "space.yml's new shape: stores.docs names the store; the guard covers its tree (a source: entry too) but except" {
  acme_v2
  run chorus store list
  [ "$status" -eq 0 ]
  [ "$output" = "ac"$'\t'"acme"$'\t'"warn"$'\t'"~/spaces/acme/docs"$'\t'"~/spaces/acme/runtime ~/spaces/acme/sub/code ~/core" ]
  run chorus store ls --json
  [ "$(jf "$output" '.[0] | [.store, .space, .id, .source_id, .prefix, .project] | join(",")')" = "ac,acme,k7m2q4x9za,acme/docs,ac,false" ]
  [ "$(jf "$output" '.[0].ids | join(",")')" = "acme/runtime,acme/sub/code,acme/core" ]
  [ "$(jf "$output" '.[0].deprecated | length')" = 0 ]
  run chorus check --json spaces/acme/sub/code/f
  [ "$(jf "$output" .verdict)" = warn ] && [ "$(jf "$output" .project)" = ac ]
  run chorus check --json core/f
  [ "$(jf "$output" .verdict)" = warn ]
  # except: not guarded; its commits still count for the store's items (the store's repos)
  run chorus check --json spaces/acme/events/f
  [ "$(jf "$output" .verdict)" = "not governed" ]
  run chorus check --json spaces/acme/docs/x.md
  [ "$(jf "$output" .verdict)" = "not governed" ]
  git -C spaces/acme/events commit -q --allow-empty -m "work"$'\n\n'"Dsm-Item: ac-7k3q"
  run chorus show ac-7k3q --repo acme/docs --json
  [[ "$(jf "$output" '.commits | length')" -ge 1 ]]
  run chorus brief spaces/acme/runtime
  [ "${lines[0]}" = "chorus: this is ac, the docs store of space acme, which chorus manages (level warn)." ]
  run chorus lint --repo acme/docs
  [ "$status" -eq 0 ]
  # --space: the store the space reads (its own, else up the tree) and its register, from the finder's cache
  run chorus store show --space acme/sub --json
  [ "$(jf "$output" '[.store, .for_space, .register, .source.id] | join(",")')" = "ac,acme/sub,acme/docs,acme/docs" ]
  [ "$(jf "$output" '.repos | map(.id) | join(",")')" = "acme/runtime,acme/sub/code,acme/core" ]
  run chorus list --space acme/sub
  [[ "$output" == *"ac-7k3q"* ]]
  # a repository of the tree not cloned here: left out, and except may name it (as a child space's)
  wsm_repo acme/sub/gone - code acme/sub
  file spaces/acme/space.yml 'repositories: []\nstores: {docs: docs}\nguard: {level: warn, except: [events, acme/sub/gone]}\n'
  run chorus lint --repo acme/docs
  [ "$status" -eq 0 ]
  run chorus store ls --json
  [ "$(jf "$output" '.[0].ids | join(",")')" = "acme/runtime,acme/sub/code,acme/core" ]
  # a name except gives that is no repo of the tree: a lint warning
  file spaces/acme/space.yml 'repositories: []\nstores: {docs: docs}\nguard: {except: [nope]}\n'
  run chorus lint --repo acme/docs
  [ "$status" -eq 2 ] && [[ "$output" == *"nope: guard.except: no repository"* ]]
  # a level that is no level: the guard is skipped, the store is still read
  file spaces/acme/space.yml 'repositories: []\nstores: {docs: docs}\nguard: {level: strict}\n'
  run chorus check --json spaces/acme/runtime/f
  [ "$(jf "$output" .verdict)" = "not governed" ]
  run chorus list --repo acme/docs
  [[ "$output" == *"ac-7k3q"* ]]
}

@test "the old shape (role: docs, policy:) is read for a while, deprecated: the tree's code repos, guard from policy; policy.governs read by nothing" {
  acme
  run chorus store list
  [ "$status" -eq 0 ]
  [ "$output" = "ac"$'\t'"acme"$'\t'"warn"$'\t'"~/spaces/acme/docs"$'\t'"~/spaces/acme/runtime ~/spaces/acme/sub/code" ]
  run chorus store ls --json
  [ "$(jf "$output" '.[0] | [.store, .space, .id, .source_id, .prefix, .project] | join(",")')" = "ac,acme,k7m2q4x9za,acme/docs,ac,false" ]
  [ "$(jf "$output" '.[0].ids | join(",")')" = "acme/runtime,acme/sub/code" ]
  [ "$(jf "$output" '.[0].file')" = "$HOME/spaces/acme/space.yml" ]
  [ "$(jf "$output" '.[0].deprecated | join(",")')" = "unmigrated,roles,policy,governs" ]
  run chorus store show ac --json
  [ "$(jf "$output" '[.store, .id, .space, .level, .level_from] | join(",")')" = "ac,k7m2q4x9za,acme,warn,file" ]
  [ "$(jf "$output" 'has("report_repos")')" = false ]
  [ "$(jf "$output" '[.unresolved[] | select(.id == "report.repos") | .severity] | join(",")')" = warning ]
  # the guard: the tree and governs are governed, the store itself and a reference repo not
  run chorus check spaces/acme/sub/code/f
  [ "$status" -eq 0 ] && [[ "$output" == "chorus: warning: ~/spaces/acme/sub/code/f is on the default branch (main) of a repo the store ac governs"* ]]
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
  [ -f .cache/dsm/k7m2q4x9za.sqlite3 ]
  run chorus lint --repo acme/docs
  [ "$status" -eq 1 ]
  [[ "$output" == *"policy.guard is deprecated"* && "$output" == *"policy.governs is read by nothing now"* && "$output" == *"role: is deprecated"* ]]
  [[ "$output" == *"migrate"$'\t'"error"$'\t'"the store is not migrated to dsm"* ]]
}

@test "policy: guard block by default; a guard that is not block, warn or off skips the store, said" {
  acme 'policy: {governs: [core]}\n'
  run chorus check --json core/f
  [ "$status" -eq 1 ] && [ "$(jf "$output" .verdict)" = block ]
  file spaces/acme/space.yml 'repositories: []\npolicy: {guard: strict}\n'
  rm -f .cache/chorus/projects.tsv .cache/dsm/stores.tsv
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
  [ "$(jf "$output" '.[0].deprecated | join(",")')" = "unmigrated,roles,name,repos,level" ]
  run chorus check --json spaces/acme/runtime/f
  [ "$(jf "$output" .verdict)" = "not governed" ]
  run chorus lint --repo acme/docs
  [ "$status" -eq 1 ]
  [[ "$output" == *"chorus.yml"*"warning"*"level:"*"guard.level"* ]]
  [[ "$output" == *"chorus.yml"*"warning"*"repos:"*"{source: <org>/<label>}"* ]]
  # policy.governs: read by nothing (anfs-mtsyn), said; repos: still exactly the repos
  file spaces/acme/space.yml 'repositories: []\npolicy: {governs: [stack]}\n'
  rm -f .cache/chorus/projects.tsv .cache/dsm/stores.tsv
  run chorus store ls --json
  [ "$(jf "$output" '.[0].ids | join(",")')" = "core" ]
  [[ "$(jf "$output" '.[0].deprecated | join(",")')" == *governs* ]]
  run chorus lint --repo acme/docs
  [[ "$output" == *"policy.governs is read by nothing now"*"wsm migrate"* ]]
  # a space with stores: (stores.also and guard.also read by nothing, said): repos: is ignored, said
  file spaces/acme/space.yml 'repositories: []\nstores: {docs: docs, also: [stack]}\nguard: {also: [stack]}\n'
  rm -f .cache/chorus/projects.tsv .cache/dsm/stores.tsv
  run chorus store ls --json
  [ "$(jf "$output" '.[0].ids | join(",")')" = "acme/runtime,acme/sub/code" ]
  [[ "$(jf "$output" '.[0].deprecated | join(",")')" == *repos-ignored* ]]
  run chorus lint --repo acme/docs
  [[ "$output" == *"stores.also is read by nothing now"* ]]
  [[ "$output" == *"guard.also is read by nothing now: a source the space works on is a repositories entry"*"wsm migrate"* ]]
}

@test "a store with no .anfs/id: lint warns, its index keeps its label" {
  acme
  git -C spaces/acme/docs rm -q .anfs/id && git -C spaces/acme/docs commit -q -m "no id"
  rm -f .cache/chorus/projects.tsv .cache/dsm/stores.tsv
  run chorus store ls --json
  [ "$(jf "$output" '.[0].id')" = null ]
  run chorus lint --repo acme/docs
  [ "$status" -eq 2 ] && [[ "$output" == *"the store has no id: wsm repo id --new acme/docs"* ]]
  run chorus list --repo acme/docs
  [ -f .cache/dsm/ac.sqlite3 ]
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
  rm -f "$STUB/roles.json" .cache/chorus/projects.tsv .cache/dsm/stores.tsv
  run chorus store ls --json
  [ "$(jf "$output" '.[0].ids | join(",")')" = "acme/runtime" ]
}
