#!/usr/bin/env bats
# References across stores (anfs-ivt4w; anfs-ici0c "References across stores"; FORMAT.md 2.11): a
# reference is {store: <store id>, id: <item id or doc path>} in front matter (refs:), an id in
# prose resolved by its prefix through every store on the machine (qualified, <store id>:<id>,
# when the prefix is several stores'), or a link to an item's file. chorus show lists what an item
# names (refs) and what names it (backlinks, from each store's index ATTACHed); lint checks them.
# A temp machine of four top-level spaces, none above another: alpha and beta reference each
# other; gamma and delta share the prefix dup.
# Run: bats packages/chorus/tests/refs.bats </dev/null

load helper
bats_require_minimum_version 1.5.0
setup() { chorus_setup; }

# <space> <prefix> <store id> <files: path content ...>: a docs store's clone, committed, and wsm's
# record of it (its space's docs)
store() {
  local s="$1" p="$2" id="$3" d="spaces/$1/docs"
  shift 3
  repo "$d"
  file "$d/chorus.yml" "prefix: $p\n"
  file "$d/.anfs/id" "$id\n"
  while [[ $# -ge 2 ]]; do file "$d/$1" "$2"; shift 2; done
  git -C "$d" add -A && git -C "$d" commit -q -m docs
  wsm_repo "$s/docs" "$d" docs "$s"
  wsm_role "$s" "$s/docs" own
  file "spaces/$s/space.yml" 'repositories: []\nstores: {docs: docs}\n'
}

item() { printf -- '---\ntype: item\nid: %s\ntitle: %s\nkind: plan\nstate: ready\n%s---\n\n# %s\n\n%s\n' "$1" "$2" "${4:-}" "$2" "$3"; }

machine() {
  store alpha alp aaaaaaaaa1 \
    items/alp-a1a1-alpha-plan.md "$(item alp-a1a1 'Alpha plan' 'It builds on bet-b2b2, and dup-0001 says how. Not an id: alp-zzzz-ish, x/alp-zzzz, alp-zz.\n\n```\nbet-c0de in a fence\n```' 'refs: [{store: bbbbbbbbb1, id: bet-b1b1}, {store: bbbbbbbbb1, id: notes/guide.md}]\n')" \
    items/alp-a2a2-alpha-follow-up.md "$(item alp-a2a2 'Alpha follow-up' 'After [the plan](alp-a1a1-alpha-plan.md).')"
  store beta bet bbbbbbbbb1 \
    items/bet-b1b1-beta-plan.md "$(item bet-b1b1 'Beta plan' 'Alpha asked for it: alp-a1a1.')" \
    items/bet-b2b2-beta-base.md "$(item bet-b2b2 'Beta base' 'The base.' 'refs:\n  - store: aaaaaaaaa1\n    id: alp-a1a1\n')" \
    notes/guide.md '---\ntype: note\ntitle: The guide\n---\n\n# The guide\n'
  store gamma dup ccccccccc1 items/dup-0001-gamma-one.md "$(item dup-0001 'Gamma one' 'One.')" \
    items/dup-0003-gamma-three.md "$(item dup-0003 'Gamma three' 'Three.')"
  store delta dup ddddddddd1 items/dup-0002-delta-two.md "$(item dup-0002 'Delta two' 'Two.')" \
    items/dup-0003-delta-three.md "$(item dup-0003 'Delta three' 'Three.')"
  rm -f .cache/chorus/projects.tsv .cache/chorus/stores.tsv
}

@test "show: refs out (front matter, prose, links) and backlinks in, across stores; --json" {
  machine
  run chorus show alp-a1a1 --repo alpha/docs --json
  [ "$status" -eq 0 ]
  # out: the front matter's (a flow list of maps), then the body's; a word that only looks like an
  # id, a path and a fence are not references
  [ "$(jf "$output" '[.refs[] | .id + "@" + .store + ":" + .via + ":" + (.resolved | tostring) + ":" + (.ambiguous | tostring)] | join(",")')" = \
    "bet-b1b1@bet:refs:true:false,notes/guide.md@bet:refs:true:false,bet-b2b2@bet:prose:true:false,dup-0001@dup:prose:true:true" ]
  [ "$(jf "$output" '.refs[0] | .title + "|" + .type + "|" + .store_id + "|" + .repo + "|" + .path + "|" + .state')" = \
    "Beta plan|item|bbbbbbbbb1|beta/docs|$HOME/spaces/beta/docs/items/bet-b1b1-beta-plan.md|ready" ]
  [ "$(jf "$output" '.refs[1] | .type + "|" + .title')" = "doc|The guide" ]
  [ "$(jf "$output" '.refs[3] | .store_id + "|" + .title')" = "ccccccccc1|Gamma one" ]
  # in: its own store's link first, then the others' (a bare id, a block map in refs:)
  [ "$(jf "$output" '[.backlinks[] | .id + "@" + .store + ":" + .via] | join(",")')" = \
    "alp-a2a2@alp:link,bet-b1b1@bet:prose,bet-b2b2@bet:refs" ]
  [ "$(jf "$output" '.backlinks[1] | .title + "|" + .type + "|" + .repo')" = "Beta plan|item|beta/docs" ]
  # the other way: beta's base names alpha's plan, and alpha's plan names it
  run chorus show bet-b2b2 --repo beta/docs --json
  [ "$(jf "$output" '[.refs[] | .id + "@" + .store] | join(",")')" = "alp-a1a1@alp" ]
  [ "$(jf "$output" '[.backlinks[] | .id + "@" + .store] | join(",")')" = "alp-a1a1@alp" ]
  # the text, and each link to the ui names its store
  CHORUS_UI_URL=http://ui.test run chorus show alp-a1a1 --repo alpha/docs
  [[ "$output" == *$'References:\n  - bet-b1b1  (bet, refs: Beta plan)'* ]]
  [[ "$output" == *"  - dup-0001  (dup, prose, ambiguous prefix: Gamma one)"* ]]
  [[ "$output" == *$'Backlinks:\n  - alp-a2a2  (alp, link: Alpha follow-up)'* ]]
  CHORUS_UI_URL=http://ui.test run chorus show alp-a1a1 --repo alpha/docs --json
  [ "$(jf "$output" '[.refs[0].url, .backlinks[1].url] | join(",")')" = "http://ui.test/items/bet-b1b1?repo=beta/docs,http://ui.test/items/bet-b1b1?repo=beta/docs" ]
  # without the index: the refs still (read from the file), no backlinks
  CHORUS_INDEX=off run chorus show alp-a1a1 --repo alpha/docs --json
  [ "$(jf "$output" '.refs | length')" = 4 ] && [ "$(jf "$output" '.backlinks | length')" = 0 ]
}

@test "show: any store's id on the machine, by its prefix; qualified; an ambiguous one warns" {
  machine
  cd spaces/alpha/docs
  run chorus show bet-b1b1 --json
  [ "$status" -eq 0 ] && [ "$(jf "$output" .path)" = "$HOME/spaces/beta/docs/items/bet-b1b1-beta-plan.md" ]
  run chorus show dup-0002 --json
  [ "$status" -eq 0 ] && [ "$(jf "$output" .title)" = "Delta two" ]
  run chorus show bbbbbbbbb1:bet-b2b2 --json
  [ "$status" -eq 0 ] && [ "$(jf "$output" .title)" = "Beta base" ]
  run chorus show beta/docs:bet-b2b2 --json
  [ "$status" -eq 0 ] && [ "$(jf "$output" .title)" = "Beta base" ]
  run chorus show ddddddddd1:dup-0003 --json
  [ "$(jf "$output" .title)" = "Delta three" ]
  run --separate-stderr chorus show dup-0003 --json
  [ "$status" -eq 0 ] && [ "$(jf "$output" .title)" = "Gamma three" ]
  [[ "$stderr" == *"dup-0003: its prefix is several stores'; shown from dup, it is also in dup.delta (ddddddddd1)"* ]]
  run chorus show zzzzzzzzz1:bet-b2b2
  [ "$status" -eq 1 ] && [[ "$output" == *"no store zzzzzzzzz1 on this machine"* ]]
  run chorus show bet-zzzz
  [ "$status" -eq 1 ]
}

# anfs-kkeka: a document was shown with its own store's links only; what other stores' refs: name
# (a guideline every department follows) was missing
@test "show of a document: its backlinks from every store, and its own refs" {
  machine
  file spaces/beta/docs/notes/guide.md '---\ntype: note\ntitle: The guide\nrefs: [{store: aaaaaaaaa1, id: alp-a2a2}]\n---\n\n# The guide\n'
  git -C spaces/beta/docs commit -qam "guide: refs"
  run chorus show notes/guide.md --repo beta/docs --json
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '[.backlinks[] | .id + "@" + .store + ":" + .via] | join(",")')" = "alp-a1a1@alp:refs" ]
  [ "$(jf "$output" '[.refs[] | .id + "@" + .store + ":" + (.resolved | tostring)] | join(",")')" = "alp-a2a2@alp:true" ]
  run chorus show notes/guide.md --repo beta/docs
  [[ "$output" == *$'Backlinks:\n  - alp-a1a1  (alp, refs: Alpha plan)'* ]]
}

@test "lint: references resolve; an ambiguous bare id warns; a store not here warns" {
  machine
  run chorus lint spaces/alpha/docs
  [ "$status" -eq 2 ]
  [ "$(grep -c xref <<< "$output")" = 1 ]
  [[ "$output" == *"items/alp-a1a1-alpha-plan.md"*"xref"*"warning"*"dup-0001: the prefix dup is several stores' (dup (ccccccccc1), dup.delta (ddddddddd1)): qualify it"* ]]
  run chorus lint spaces/beta/docs
  [ "$status" -eq 0 ]
  file spaces/beta/docs/items/bet-b3b3-beta-bad.md "$(item bet-b3b3 'Beta bad' 'Qualified: aaaaaaaaa1:alp-nope and zzzzzzzzz1:alp-a1a1; bare alp-nope is a word.' 'refs:\n  - alp-nope\n  - {store: aaaaaaaaa1, id: notes/none.md}\n  - nope-0000\n  - {store: aaaaaaaaa1}\n  - ccccccccc1:dup-0001\n')"
  run chorus lint --json spaces/beta/docs
  [ "$status" -eq 1 ]
  [ "$(jf "$output" '[.[] | select(.rule == "xref") | .severity + ":" + .message] | join("\n")')" = "$(printf '%s\n' \
    "error:refs: alp-nope is no item, unit or document of store alp" \
    "error:refs: notes/none.md is no item, unit or document of store alp" \
    "error:refs: nope-0000: no store on this machine has the prefix nope" \
    "error:refs: {store: aaaaaaaaa1} is no reference: {store: <store id>, id: <item id or path>}, <store id>:<id>, or an id" \
    "error:prose alp-nope is no item, unit or document of store alp" \
    "warning:prose zzzzzzzzz1:alp-a1a1: store zzzzzzzzz1 is not on this machine (chorus store list)")" ]
}

@test "index: links recorded per store, read again when a file changes or the stores' prefixes do" {
  machine
  chorus index spaces/beta/docs >/dev/null
  local db="$HOME/.cache/chorus/bbbbbbbbb1.sqlite3"
  [ "$(sqlite3 "$db" "SELECT path || '|' || via || '|' || store || '|' || target FROM links ORDER BY path, target")" = "$(printf '%s\n' \
    "items/bet-b1b1-beta-plan.md|prose||alp-a1a1" \
    "items/bet-b2b2-beta-base.md|refs|aaaaaaaaa1|alp-a1a1")" ]
  # an edit: its rows again
  file spaces/beta/docs/items/bet-b1b1-beta-plan.md "$(item bet-b1b1 'Beta plan' 'Now see [alpha](../../../alpha/docs/items/alp-a2a2-alpha-follow-up.md).')"
  chorus index spaces/beta/docs >/dev/null
  [ "$(sqlite3 "$db" "SELECT via || '|' || store || '|' || target FROM links WHERE path LIKE '%b1b1%'")" = "link|aaaaaaaaa1|alp-a2a2" ]
  run chorus show alp-a2a2 --repo alpha/docs --json
  [ "$(jf "$output" '[.backlinks[] | .id + "@" + .store + ":" + .via] | join(",")')" = "bet-b1b1@bet:link" ]
  # a rebuild equals the refresh
  local before="$(sqlite3 "$db" 'SELECT * FROM links ORDER BY path, line, target')"
  chorus index --rebuild spaces/beta/docs >/dev/null
  [ "$(sqlite3 "$db" 'SELECT * FROM links ORDER BY path, line, target')" = "$before" ]
  # a new store's prefix: the bare ids of it are links from then on
  file spaces/beta/docs/notes/new.md '---\ntype: note\ntitle: New\n---\n\nAbout eps-e1e1.\n'
  git -C spaces/beta/docs add -A && git -C spaces/beta/docs commit -q -m new
  chorus index spaces/beta/docs >/dev/null
  [ "$(sqlite3 "$db" "SELECT count(*) FROM links WHERE target = 'eps-e1e1'")" = 0 ]
  store epsilon eps eeeeeeeee1 items/eps-e1e1-eps.md "$(item eps-e1e1 'Eps' 'E.')"
  rm -f .cache/chorus/projects.tsv .cache/chorus/stores.tsv
  run chorus show eps-e1e1 --repo epsilon/docs --json
  [ "$(jf "$output" '[.backlinks[] | .id + "@" + .store] | join(",")')" = "notes/new.md@bet" ]
}
