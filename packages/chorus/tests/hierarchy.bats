#!/usr/bin/env bats
# The hierarchy (anfs-hw0r8; anfs-ici0c "Information flows vertically"): a reader in a store reads
# the stores above it too, its parent spaces' docs up to the top. chorus store list|show name the
# store above each one; the brief says what is above; list --up, show (an id of a store above, or
# --up) and search (anfs-yntw1: FTS5 over each store's own index, ATTACHed, nearest first) read up
# the tree. A temp tree of nested spaces: org (its docs), org/tech (its own docs, a code repo),
# org/tech/mobile (no docs: it reads tech's, then org's).
# Run: bats packages/chorus/tests/hierarchy.bats </dev/null

load helper
bats_require_minimum_version 1.5.0
setup() { chorus_setup; }

# <store dir, ~-relative> <prefix> <id> <files: path content ...>: a docs store's clone, committed
store() {
  local d="$1" p="$2" id="$3"
  shift 3
  repo "$d"
  file "$d/chorus.yml" "prefix: $p\n"
  file "$d/.anfs/id" "$id\n"
  while [[ $# -ge 2 ]]; do file "$d/$1" "$2"; shift 2; done
  git -C "$d" add -A && git -C "$d" commit -q -m docs
}

tree() {
  store spaces/org/docs org a1b2c3d4e5 \
    items/org-br4n-brand-guideline.md '---\ntype: item\nid: org-br4n\ntitle: Brand guideline\nkind: plan\nstate: ready\nunit: brand\n---\n\n# Brand guideline\n\nThe logo, its colours and the typeface every department uses.\n' \
    units/brand.md '---\ntype: unit\nid: brand\nobjective: One brand everywhere\nstate: active\n---\n\n# brand\n' \
    notes/voice.md '---\ntype: note\ntitle: Our voice\n---\n\n# Our voice\n\nPlain words; the brand speaks like a person.\n'
  store spaces/org/tech/docs tech f6g7h8i9j0 \
    items/tech-r41l-rails-app.md '---\ntype: item\nid: tech-r41l\ntitle: The Rails app\nkind: plan\nstate: draft\nunit: app\n---\n\n# The Rails app\n\nIt follows the brand guideline (org-br4n) for its pages.\n' \
    units/app.md '---\ntype: unit\nid: app\nobjective: The application\nstate: active\n---\n\n# app\n'
  repo spaces/org/tech/rails
  repo spaces/org/tech/mobile/app
  wsm_repo org/docs spaces/org/docs docs org
  wsm_repo org/tech/docs spaces/org/tech/docs docs org/tech
  wsm_repo org/tech/rails spaces/org/tech/rails code org/tech
  wsm_repo org/tech/mobile/app spaces/org/tech/mobile/app code org/tech/mobile
  wsm_role org org/docs own
  wsm_role org/tech org/tech/docs own org
  wsm_role org/tech/mobile org/tech/docs org/tech org/tech
  file spaces/org/space.yml 'repositories: []\npolicy: {guard: block}\n'
  file spaces/org/tech/space.yml 'repositories: []\npolicy: {guard: block}\n'
  file spaces/org/tech/mobile/space.yml 'repositories: []\n'
  git -C spaces/org/tech/rails commit -q --allow-empty -m "rails: the brand pages" -m "Chorus-Item: tech-r41l"
  rm -f .cache/chorus/projects.tsv .cache/chorus/stores.tsv
}

@test "store list and show: the store above each, nearest first; the top has none" {
  tree
  run chorus store list --json
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '[.[] | .store + "<" + (.up // "-") + ":" + (.above | join(" "))] | join(",")')" = "org<-:,tech<org:org" ]
  run chorus store show tech --json
  [ "$(jf "$output" '[.above[] | .store + " " + .space + " " + .id] | join(",")')" = "org org a1b2c3d4e5" ]
  run chorus store show tech
  [[ "$output" == *$'Above:\n  - org'* ]]
  # each code repo is governed by its nearest store, as before
  run chorus check --json spaces/org/tech/mobile/app/f
  [ "$(jf "$output" .project)" = tech ] && [ "$(jf "$output" .verdict)" = block ]
}

@test "brief: what is above, read with it; nothing more at the top" {
  tree
  run chorus brief spaces/org/tech/mobile/app
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "chorus: this is tech, the docs store of space org/tech, which chorus manages (level block)." ]
  [[ "$output" == *"- Above it, and read with it: org (space org). What they say holds here too: chorus list --up"* ]]
  run chorus brief spaces/org/docs
  [[ "$output" != *"Above it"* ]]
}

# anfs-kkeka: a space with no docs and no repos of its own (a department just made) was no store's:
# its directory had no brief, and list and search there failed
@test "a space's directory with nothing of its own in it reads the store its docs resolve to" {
  tree
  run chorus brief spaces/org/tech/mobile
  [ "${lines[0]}" = "chorus: this is tech, the docs store of space org/tech, which chorus manages (level block)." ]
  # org/sales, installed after the cache was made (its parent's directory changed: found again)
  chorus store list >/dev/null
  mkdir -p spaces/org/sales && printf 'repositories: []\n' > spaces/org/sales/space.yml
  jq '. + [{space: "org/sales", role: "docs", repository: "org/docs", from: "org", dir: "", parent: "org"}]' "$STUB/roles.json" > "$STUB/r" && mv "$STUB/r" "$STUB/roles.json"
  wsm_space org/sales spaces/org/sales
  run chorus brief spaces/org/sales
  [ "${lines[0]}" = "chorus: this is org, the docs store of space org, which chorus manages (level block)." ]
  [[ "$output" == *"- Here: the directory of space org/sales, which has no docs store of its own: it reads this one, the nearest up the tree."* ]]
  cd spaces/org/sales
  run chorus list --json
  [ "$status" -eq 0 ] && [ "$(jf "$output" 'map(.id) | join(",")')" = org-br4n ]
  run chorus search typeface --json
  [ "$status" -eq 0 ] && [ "$(jf "$output" '[.[] | .ref] | join(",")')" = org-br4n ]
  # a space's own directory, its own store: said so
  run chorus brief "$HOME/spaces/org/tech"
  [[ "$output" == *"- Here: the directory that holds its source or a repo it governs."* ]]
}

@test "list: its own store by default (store its label); --up the stores above too, STORE after ID" {
  tree
  run chorus list --repo org/tech/docs --json
  [ "$(jf "$output" '[.[] | .id + "@" + .store] | join(",")')" = "tech-r41l@tech" ]
  run chorus list --repo org/tech/docs --up --json
  [ "$(jf "$output" '[.[] | .id + "@" + .store] | join(",")')" = "tech-r41l@tech,org-br4n@org" ]
  # read where a grandchild's code is (it has no store: tech's, then org's)
  cd spaces/org/tech/mobile/app
  run chorus list --up
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "tech-r41l"$'\t'"tech"$'\t'"plan"$'\t'"draft"$'\t'"merged"$'\t'"app"$'\t'"The Rails app" ]
  [ "${lines[1]}" = "org-br4n"$'\t'"org"$'\t'"plan"$'\t'"ready"$'\t'"-"$'\t'"brand"$'\t'"Brand guideline" ]
  run chorus list --up --store org
  [ "${#lines[@]}" -eq 1 ] && [[ "${lines[0]}" == org-br4n* ]]
  # each from its own index, named by its store's id; the files read the same rows
  [ -f "$HOME/.cache/chorus/a1b2c3d4e5.sqlite3" ] && [ -f "$HOME/.cache/chorus/f6g7h8i9j0.sqlite3" ]
  local idx="$(chorus list --up --json)"
  [ "$(CHORUS_INDEX=off chorus list --up --json)" = "$idx" ]
  # the top: --up is its own list
  cd "$HOME"
  [ "$(chorus list --repo org/docs --up --json)" = "$(chorus list --repo org/docs --json)" ]
}

@test "show: an id with a store above's prefix is read there; --up any ref; a miss names the stores" {
  tree
  cd spaces/org/tech/mobile/app
  run chorus show org-br4n --json
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '.title + "|" + .path')" = "Brand guideline|$HOME/spaces/org/docs/items/org-br4n-brand-guideline.md" ]
  run chorus show tech-r41l --json
  [ "$(jf "$output" .title)" = "The Rails app" ]
  # a unit or document of a store above: only with --up
  run chorus show brand
  [ "$status" -eq 1 ]
  run chorus show brand --up --json
  [ "$status" -eq 0 ] && [ "$(jf "$output" .kind)" = unit ]
  run chorus show notes/voice.md --up --json
  [ "$status" -eq 0 ] && [ "$(jf "$output" .title)" = "Our voice" ]
  run chorus show org-zzzz
  [ "$status" -eq 1 ] && [[ "$output" == *"or a store above it"* ]]
  # the url names the store it was read from
  CHORUS_UI_URL=http://ui.test run chorus show org-br4n --url
  [ "$output" = "http://ui.test/items/org-br4n?repo=org/docs" ]
}

@test "search: every store up the tree, the work first, snippets marked; --here, types, filters, --since" {
  tree
  # an item created long ago, and a question asked of it
  file spaces/org/docs/items/org-0ld1-old-logo.md '---\ntype: item\nid: org-0ld1\ntitle: The old logo\nkind: idea\nstate: done\ncreated: 2001-01-01\nclosed: 2001-02-01\n---\n\nThe brand before.\n'
  git -C spaces/org/docs add -A && git -C spaces/org/docs commit -q -m old
  cd spaces/org/tech/mobile/app
  run chorus search --json brand
  [ "$status" -eq 0 ]
  # every type, from every store's own index; the history (commits) last
  [ "$(jf "$output" '[.[] | .type + ":" + .ref + "@" + .store] | .[:-1] | sort | join(",")')" = "doc:notes/voice.md@org,item:org-0ld1@org,item:org-br4n@org,item:tech-r41l@tech,unit:brand@org" ]
  [[ "$(jf "$output" '.[-1] | .type + ":" + .ref + "@" + .store + ":" + .snippet')" == "commit:rails@"*"@tech:rails: the «brand» pages" ]]
  [ "$(jf "$output" '.[] | select(.ref == "org-br4n") | .snippet + "|" + .store_id + "|" + .title + "|" + .kind + "|" + .unit')" = "«Brand» guideline|a1b2c3d4e5|Brand guideline|plan|brand" ]
  [ "$(jf "$output" '.[] | select(.ref == "tech-r41l") | .snippet')" = "# The Rails app It follows the «brand» guideline (org-br4n) for its pages." ]
  # all the words; a phrase (an id is its tokens in order); a prefix
  run chorus search --json --type item brand guideline
  [ "$(jf "$output" '[.[].ref] | sort | join(",")')" = "org-br4n,tech-r41l" ]
  run chorus search --json --type item typef*
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "org-br4n" ]
  # an item's id is indexed (anfs-k5trr): the item first, then what names it
  run chorus search --json org-br4n
  [ "$(jf "$output" '[.[] | .ref] | join(",")')" = "org-br4n,tech-r41l" ]
  # --here: its own store only
  run chorus search --here --json brand
  [ "$(jf "$output" '[.[].store] | unique | join(",")')" = "tech" ]
  # a key's filter (the list's), applied before the limit
  run chorus search --store org --type unit,doc brand
  [ "$status" -eq 0 ] && [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "brand"$'\t'"unit"$'\t'"org"$'\t'"One «brand» everywhere" ]
  run chorus search --json --limit 1 --store org brand
  [ "$(jf "$output" '[.[] | .store] | join(",")')" = "org" ]
  run chorus search --json --limit 2 brand
  [ "$(jf "$output" length)" = 2 ]
  # --since: what is dated since then (an item created or closed; units and documents have no date)
  run chorus search --json --since 2001-01-15 brand
  [ "$(jf "$output" '[.[] | .type + ":" + .ref] | join(",")')" = "item:org-0ld1,commit:$(jf "$output" '.[-1].ref')" ]
  run chorus search --json --since 2w --type item brand
  [ "$output" = "[]" ]
  run chorus search --since nope brand
  [ "$status" -eq 64 ]
  run chorus search
  [ "$status" -eq 64 ]
  # the event log's lines (no FTS: each word in its type, subject or data)
  file .local/state/anfs/events/host/2026-12.jsonl '{"id":"ev-1","time":"2026-12-19T01:00:00Z","type":"io.anfs.notice.published","subject":"brand-kit","data":{"what":"The new Brand kit"}}\n'
  run chorus search --json --type event brand kit
  [ "$(jf "$output" '[.[] | .ref + "|" + .title + "|" + .date] | join(",")')" = "ev-1|io.anfs.notice.published brand-kit|2026-12-19" ]
  [[ "$(jf "$output" '.[0].snippet')" == *"The new Brand kit"* ]]
  run chorus search --json nothingmatchesthis
  [ "$status" -eq 0 ] && [ "$output" = "[]" ]
  # the ui's link: each row's store
  CHORUS_UI_URL=http://ui.test run chorus search --json --type item brand guideline
  [ "$(jf "$output" '[.[].url] | sort | join(",")')" = "http://ui.test/items/org-br4n?repo=org/docs,http://ui.test/items/tech-r41l?repo=org/tech/docs" ]
  # --grep (anfs-k5trr): the same stores' files, the nearest first, each row's store and link
  if command -v rg >/dev/null; then
    CHORUS_UI_URL=http://ui.test run chorus search --json --grep --type item,unit '[Bb]rand'
    [ "$(jf "$output" '[.[] | .ref + "@" + .store + ":" + .store_id] | join(",")')" = "tech-r41l@tech:f6g7h8i9j0,org-0ld1@org:a1b2c3d4e5,org-br4n@org:a1b2c3d4e5,brand@org:a1b2c3d4e5" ]
    [ "$(jf "$output" '.[0].url')" = "http://ui.test/items/tech-r41l?repo=org/tech/docs" ]
    run chorus search --json --grep --here brand
    [ "$(jf "$output" '[.[].store] | unique | join(",")')" = "tech" ]
  fi
}
