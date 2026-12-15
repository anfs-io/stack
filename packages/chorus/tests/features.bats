#!/usr/bin/env bats
# chorus: a unit's feature catalog (FORMAT.md 2.7), tags with a meaning (2.8), the project's other
# settings (2.6: planned, priorities, adr) and chorus verify. The fixture is project acme's: a unit
# crm whose ## Features section holds a catalog as a product's FEATURES.md has it (P, Feature,
# What, Item, and a column of its own), a table that is not a catalog, and a code repo.
# Run: bats packages/chorus/tests/features.bats </dev/null

load helper

# item <id-slug> <front matter lines, \n-escaped> [body]: items/<id-slug>.md in ~/docs
item() { file "docs/items/$1.md" "---\ntype: item\n$2---\n\n${3:-}"; }

CATALOG='## Features\n\n### Records\n\n| P | Feature | What | Item | Where |\n|---|---|---|---|---|\n| P1 ✓ | Contacts | people | [acme-k3q7](../items/acme-k3q7-contacts.md) | crm |\n| P2 | Filters, sort \\| search | lists | | partitia |\n| Deferred | Merge | dupes | | |\n\n### Pipeline\n\n| P | Feature | What | Item | Area |\n|---|---|---|---|---|\n| P3 | Deal outcome | won or lost | | pipeline |\n\n## Survey\n\n| P | Feature |\n|---|---|\n| P1 | Not a row: not under ## Features |\n'

setup() {
  chorus_setup
  git init -q -b main "$HOME/docs"
  file docs/units/crm.md "---\ntype: unit\nid: crm\nobjective: CRM\nstate: active\ntags: [area/records, area/pipeline]\n---\n\n# crm\n\n$CATALOG"
  item acme-k3q7-contacts "id: acme-k3q7\ntitle: Contacts\nkind: plan\nstate: done\nunit: crm\npriority: 1\n" "# Contacts\n"
  git -C "$HOME/docs" add -A && git -C "$HOME/docs" commit -qm init
  repo code
  project acme "source: {type: chorus, path: ~/docs}\nrepos: [~/code]\nprefix: acme\n"
  cd "$HOME/docs"
  chorus units sync >/dev/null
  git -C "$HOME/docs" add -A && git -C "$HOME/docs" commit -qm sync
}

@test "features: the catalog's rows in build order; P, state, item, area; other tables are not read" {
  run chorus features crm
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 4 ]
  [ "${lines[0]}" = $'1\tcrm\t1\tdone\t-\tacme-k3q7\tContacts\tRecords' ]
  [ "${lines[1]}" = $'2\tcrm\t2\t-\t-\t-\tFilters, sort | search\tRecords' ]
  [ "${lines[2]}" = $'3\tcrm\t-\tdeferred\t-\t-\tMerge\tRecords' ]
  [ "${lines[3]}" = $'4\tcrm\t3\t-\t-\t-\tDeal outcome\tpipeline' ]
  run chorus features --json
  [ "$(jf "$output" 'map(.slug) | join(" ")')" = "crm#contacts crm#filters-sort-search crm#merge crm#deal-outcome" ]
  [ "$(jf "$output" '.[0] | "\(.done) \(.deferred) \(.p) \(.what) \(.line)"')" = "true false P1 ✓ people 17" ]
  [ "$(jf "$output" '.[2] | "\(.done) \(.deferred) \(.priority)"')" = "false true null" ]
  run chorus features nope
  [ "$status" -eq 1 ]
}

@test "features: a sibling units/<unit>.features.md, read whole; a unit with none" {
  file docs/units/ops.md "---\ntype: unit\nid: ops\nobjective: Ops\nstate: idea\n---\n\n# ops\n"
  file docs/units/ops.features.md "---\ntype: note\ntitle: ops features\n---\n\n# Ops features\n\n## Backups\n\n| Priority | Feature | Slug |\n|---|---|---|\n| 0 | Nightly | nightly |\n"
  run chorus features ops
  [ "$output" = $'1\tops\t0\t-\t-\t-\tNightly\tBackups' ]
  file docs/units/empty.md "---\ntype: unit\nid: empty\nobjective: none\nstate: idea\n---\n"
  run chorus features empty
  [ "$status" -eq 0 ]
  [[ "$output" == *"no feature catalog"* ]]
  run chorus --json features empty
  [ "$output" = "[]" ]
}

@test "show: a unit lists its catalog; a row by its slug; a row with an item shows the item" {
  run chorus show crm
  [[ "$output" == *"Features:"*"1. P1 Contacts  (acme-k3q7, done)"*"3. Merge  (deferred)"* ]]
  run chorus --json show crm
  [ "$(jf "$output" '.features | length')" = 4 ]
  [ "$(jf "$output" '.features[1] | "\(.slug) \(.priority) \(.item)"')" = "crm#filters-sort-search 2 null" ]
  run chorus show 'crm#merge'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Id: crm#merge"*"Kind: feature"*"State: deferred"*"area/records"*"deferred"* ]]
  run chorus show 'crm#contacts'
  [[ "$output" == *"Id: acme-k3q7"* ]]
  run chorus show 'crm#nothing'
  [ "$status" -eq 1 ]
}

@test "progress: Chorus-Item: <unit>#<slug> counts for the row, or for the item it names" {
  git -C "$HOME/code" commit -q --allow-empty -m "merge dupes" -m "Chorus-Item: crm#merge"
  git -C "$HOME/code" commit -q --allow-empty -m "contacts" -m "Chorus-Item: crm#contacts"
  git -C "$HOME/code" checkout -q -b topic
  git -C "$HOME/code" commit -q --allow-empty -m "deal" -m "Chorus-Item: crm#deal-outcome"
  run chorus features crm
  [[ "${lines[0]}" == $'1\tcrm\t1\tdone\tmerged\tacme-k3q7'* ]]
  [[ "${lines[2]}" == $'3\tcrm\t-\tdeferred\tmerged\t'* ]]
  [[ "${lines[3]}" == $'4\tcrm\t3\t-\tactive\t'* ]]
  run chorus --json show acme-k3q7
  [ "$(jf "$output" '.merged')" = 1 ]
  run chorus --json show 'crm#merge'
  [ "$(jf "$output" '.commit_log[0].subject')" = "merge dupes" ]
}

@test "promote <unit>#<slug>: a plan item from the row, the row's Item cell names it; one commit" {
  run chorus promote 'crm#filters-sort-search'
  [ "$status" -eq 0 ]
  f=$(ls items/acme-*-filters-sort-search.md)
  id=$(basename "$f" | cut -d- -f1-2)
  grep -q '^kind: plan$' "$f"
  grep -q '^priority: 2$' "$f"
  grep -q '^tags: \[area/records\]$' "$f"
  grep -q '^aka: \["crm#filters-sort-search"\]$' "$f"
  grep -q '^lists$' "$f"
  grep -qF "| P2 | Filters, sort \\| search | lists | [$id](../$f) | partitia |" units/crm.md
  [ "$(git log -1 --format=%s)" = "$id: promoted from crm#filters-sort-search" ]
  [ -z "$(git status --porcelain)" ]
  run chorus show 'crm#filters-sort-search'
  [[ "$output" == *"Id: $id"* ]]
  run chorus lint
  [ "$status" -eq 0 ]
  # a row with an item already, a Deferred row (tagged), a row whose table has no Item column
  run chorus promote 'crm#contacts'
  [ "$status" -eq 1 ]
  [[ "$output" == *"acme-k3q7 already"* ]]
  chorus promote 'crm#merge'
  grep -q '^tags: \[area/records, deferred\]$' items/acme-*-merge.md
  file docs/units/ops.md "---\ntype: unit\nid: ops\nobjective: Ops\nstate: idea\n---\n\n## Features\n\n| P | Feature |\n|---|---|\n| P1 | Nightly |\n"
  run chorus promote 'ops#nightly' --no-commit
  [ "$status" -eq 1 ]
  [[ "$output" == *"no Item column"* ]]
}

@test "lint features: no such item, an item on two rows, ✓ and done, priority, deferred, slugs, areas" {
  run chorus lint
  [ "$status" -eq 0 ]
  item acme-n0d3-two "id: acme-n0d3\ntitle: Two\nkind: plan\nstate: ready\nunit: crm\npriority: 3\n"
  local c="## Features\n\n| P | Feature | Item | Area | Slug |\n|---|---|---|---|---|\n"
  c+="| P1 | Gone | acme-zzzz | | |\n| P1 | A | acme-k3q7 | | |\n| P1 ✓ | B | acme-n0d3 | | |\n| Deferred | C | acme-n0d3 | | |\n"
  c+="| P2 | Dup | | | same |\n| P2 | Dup2 | | | same |\n| P2 | Bad slug | | | Bad_Slug |\n| P2 | Elsewhere | | billing | |\n| P9 | Odd | | | |\n"
  file docs/units/crm.md "---\ntype: unit\nid: crm\nobjective: CRM\nstate: active\ntags: [area/records]\n---\n\n# crm\n\n$c"
  run chorus lint
  [ "$status" -eq 1 ]
  [[ "$output" == *$'features\terror\tacme-zzzz: no such item'* ]]
  [[ "$output" == *$'features\twarning\tacme-k3q7 is done: its row\'s P shows ✓'* ]]
  [[ "$output" == *$'features\twarning\tthe row shows ✓, and acme-n0d3 is ready'* ]]
  [[ "$output" == *$'features\twarning\tthe row is P1, acme-n0d3\'s priority 3'* ]]
  [[ "$output" == *$'features\terror\tacme-n0d3 is row crm#b\'s item too'* ]]
  [[ "$output" == *$'features\twarning\tthe row is Deferred, and acme-n0d3 has no tag deferred'* ]]
  [[ "$output" == *$'features\terror\tcrm#same again'* ]]
  [[ "$output" == *$'features\terror\tslug \'Bad_Slug\''* ]]
  [[ "$output" == *$'features\twarning\tarea billing: units/crm.md declares no area/billing'* ]]
  [[ "$output" == *$'features\twarning\tP \'P9\''* ]]
}

@test "lint tags: an area/ its unit does not declare; deferred on an item that is not a draft" {
  item acme-t4g1-tagged "id: acme-t4g1\ntitle: Tagged\nkind: idea\nstate: ready\nunit: crm\ntags: [area/billing, area/records, deferred, ref/twenty]\n"
  run chorus lint
  [ "$status" -eq 2 ]
  [[ "$output" == *$'tags\twarning\ttag area/billing: units/crm.md does not declare it'* ]]
  [[ "$output" == *$'tags\twarning\ttag deferred on a ready item'* ]]
  [[ "$output" != *"area/records:"* && "$output" != *"ref/twenty"* ]]
}

@test "chorus.yml: planned, priorities, adr shown by project show; wrong ones and ADR names linted" {
  printf 'planned: [mail, "a b"]\npriorities:\n  1: a small team misses it in week one\n  7: nope\nadr: {dir: adrs, pattern: "[0-9][0-9][0-9][0-9]-*.md"}\n' >> chorus.yml
  mkdir -p adrs
  touch adrs/0002-sessions.md adrs/sessions.md adrs/README.md
  run chorus project show acme
  [[ "$output" == *"Planned:"*"- mail"*"Priorities:"*"P1: a small team misses it in week one"*"ADR directory: $HOME/docs/adrs"* || "$output" == *"ADR directory: ~/docs/adrs"* ]]
  run chorus --json project show acme
  [ "$(jf "$output" '.priorities["1"]')" = "a small team misses it in week one" ]
  [ "$(jf "$output" '.adr.pattern')" = "[0-9][0-9][0-9][0-9]-*.md" ]
  run chorus lint
  [ "$status" -eq 1 ]
  [[ "$output" == *$'project\terror\tplanned: a b: not a repo name'* ]]
  [[ "$output" == *$'project\terror\tpriorities: 7: a priority is 0-4'* ]]
  [[ "$output" == *$'adrs/sessions.md\t0\tadr\twarning'* ]]
  [[ "$output" != *"0002-sessions"* && "$output" != *"README"* ]]
  # a planned repo anfs knows now
  printf 'planned: [code]\n' > "$BATS_TEST_TMPDIR/p.yml"
  sed -i.bak '/^planned:/d; /^priorities:/,/^  7:/d' chorus.yml && rm -f chorus.yml.bak
  cat "$BATS_TEST_TMPDIR/p.yml" >> chorus.yml
  run chorus lint
  [[ "$output" == *$'project\twarning\tplanned: code is a repo anfs knows now'* ]]
  [[ "$output" != *"priorities"* ]]
}

@test "verify: the person's review, a {by, at} entry each time; refused for an agent (77)" {
  run chorus verify acme-k3q7
  [ "$status" -eq 0 ]
  grep -q '^verified:$' items/acme-k3q7-contacts.md
  grep -qE '^  - \{by: human:tester, at: "20[0-9-]+T[0-9:]+[+-][0-9:]+"\}$' items/acme-k3q7-contacts.md
  chorus verify acme-k3q7 --by human:rob
  [ "$(grep -c '^  - {by: ' items/acme-k3q7-contacts.md)" -eq 2 ]
  [ "$(git log -1 --format=%s)" = "acme-k3q7: verified by human:rob" ]
  run chorus lint
  [ "$status" -eq 0 ]
  CHORUS_AGENT=claude-code run chorus verify acme-k3q7
  [ "$status" -eq 77 ]
}
