#!/usr/bin/env bats
# chorus search (anfs-k5trr): the work it does, counted (snippets made only for the rows kept; the
# one-phrase note linear in the output), the filters in SQL, an item's id and aka indexed, title:
# and body:, the parse's errors, the events' OR and NOT (anfs-r06oj), --grep and the fallback with
# no index (rg), chorus index stats, and a source no store owns (anfs-3smkn). The sources are plain
# git directories under ~ (no store has them: --source), the events the host scope's.
# Run: bats packages/chorus/tests/search.bats </dev/null

load helper
bats_require_minimum_version 1.5.0
setup() { chorus_setup; }

# <dir> <n> <title>: a source of n items in ~/<dir>, every other one a bug, each titled <title> <k>
many() {
  local d="$HOME/$1" n="$2" t="$3" k kind
  mkdir -p "$d/items"
  printf 'prefix: tst\n' > "$d/chorus.yml"
  for (( k = 1; k <= n; k++ )); do
    kind=plan
    (( k % 2 )) || kind=bug
    printf -- '---\ntype: item\nid: tst-%04d\ntitle: %s %d\nkind: %s\nstate: ready\nunit: brand\n---\n\n# %s %d\n\nThe brand kit, number %d.\n' \
      "$k" "$t" "$k" "$kind" "$t" "$k" "$k" > "$d/items/tst-$(printf '%04d' "$k")-item.md"
  done
  git init -q "$d"
  git -C "$d" add -A
  git -C "$d" commit -qm items
}

# A small source: ~/s, an item with an aka, a unit, a note, a question
small() {
  local d="$HOME/s"
  file s/chorus.yml 'prefix: tst\n'
  file s/items/tst-a1b2-brand-kit.md '---\ntype: item\nid: tst-a1b2\ntitle: The brand kit\nkind: plan\nstate: ready\nunit: brand\naka: [tst-old1]\n---\n\n# The brand kit\n\nThe logo and its backlog. Code: `_sr_cmd` and a->>b.\n'
  file s/items/tst-c3d4-backlog.md '---\ntype: item\nid: tst-c3d4\ntitle: The backlog\nkind: bug\nstate: draft\nunit: brand\n---\n\n# The backlog\n\nIt names tst-a1b2, the kit.\n'
  file s/units/brand.md '---\ntype: unit\nid: brand\nobjective: One brand\nstate: active\n---\n\n# brand\n\nThe kit lives here.\n'
  file s/notes/voice.md '---\ntype: note\ntitle: Our voice\n---\n\n# Our voice\n\nPlain words; the brand speaks like a person.\n'
  file s/items/tst-a1b2.qa.yml "type: qa\nitem: tst-a1b2\nrounds:\n  - round: 1\n    questions:\n      - id: Q1\n        prompt: 'Q1: which logo?'\n        type: text\n        state: open\n      - id: Q2\n        prompt: 'Q2: which typeface for the kit?'\n        type: text\n        state: open\n"
  git init -q "$d"
  git -C "$d" add -A
  git -C "$d" commit -qm docs
}

@test "work: snippets only for the rows kept; filters in SQL before the limit; the one-phrase note linear" {
  many m 300 "Kit backlog beads"
  run --separate-stderr chorus -d search --here --source "$HOME/m" --type item --limit 5 kit
  [ "$status" -eq 0 ] && [ "${#lines[@]}" -eq 5 ]
  [[ "$stderr" == *"search: 5 rows kept, 5 snippets made"* ]]
  run --separate-stderr chorus -d search --here --source "$HOME/m" --type item --limit 0 kit
  [ "${#lines[@]}" -eq 300 ]
  [[ "$stderr" == *"search: 300 rows kept, 300 snippets made"* ]]
  # a filter is SQL: only what passes is ranked and snipped, the limit counted after it
  run --separate-stderr chorus -d search --here --source "$HOME/m" --type item --kind bug --limit 3 kit
  [ "${#lines[@]}" -eq 3 ] && [[ "$stderr" == *"search: 3 rows kept, 3 snippets made"* ]]
  [ "$(printf '%s\n' "${lines[@]}" | cut -f1 | sed 's/^tst-0*//' | awk '$1 % 2' | wc -l | tr -d ' ')" = 0 ]
  run --separate-stderr chorus -d search --here --source "$HOME/m" --type item --kind '^bug' --state 'rea*' --limit 0 kit
  [ "${#lines[@]}" -eq 150 ] && [[ "$stderr" == *"search: 150 rows kept, 150 snippets made"* ]]
  # a glob SQL cannot say ([...]) is filtered in bash too: the same rows
  run chorus search --here --source "$HOME/m" --type item --kind 'b[u]g' --limit 0 kit
  [ "${#lines[@]}" -eq 150 ]
  # one quoted phrase that finds 300 rows: no note, and no pass over the output that grows with
  # its square (anfs-tbopc: 25 s at 768 rows)
  run --separate-stderr timeout 30 "$CHORUS" search --here --source "$HOME/m" --type item --limit 0 'kit backlog beads'
  [ "$status" -eq 0 ] && [ "${#lines[@]}" -eq 300 ] && [ -z "$stderr" ]
  run --separate-stderr chorus search --here --source "$HOME/m" 'beads backlog kit'
  [ -z "$output" ] && [[ "$stderr" == *'nothing has "beads backlog kit" as one phrase'* ]]
}

@test "an item's id and aka are indexed; title: and body: are its fields; the parse's errors" {
  small
  cd "$HOME/s"
  run chorus search --here --json --type item a1b2
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "tst-a1b2,tst-c3d4" ]
  # the id is the ref, never the snippet: the title when nothing else matched
  [ "$(jf "$output" '.[0].snippet')" = "The brand kit" ]
  run chorus search --here --json --type item old1
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "tst-a1b2" ]
  run chorus search --here --json title:backlog
  [ "$(jf "$output" '[.[] | .type + ":" + .ref] | join(",")')" = "item:tst-c3d4" ]
  run chorus search --here --json --type item body:logo
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "tst-a1b2" ]
  run chorus search --here --json --type item title:logo
  [ "$output" = "[]" ]
  # a unit's title is its objective, a question's its prompt
  run chorus search --here --json --type unit,qa title:brand OR title:typeface
  [ "$(jf "$output" '[.[] | .type + ":" + .ref] | sort | join(",")')" = "qa:tst-a1b2#Q2,unit:brand" ]
  # two operators in a row: named, before FTS5 sees them
  run chorus search --here kit NOT NOT logo
  [ "$status" -eq 64 ] && [[ "$output" == *"two operators in a row (NOT NOT)"*"--grep"* ]]
  # no letter or digit: nothing the index holds
  run chorus search --here -- '->>'
  [ "$status" -eq 64 ] && [[ "$output" == *"no word the index holds"*"chorus search --grep"* ]]
  run --separate-stderr chorus search --here --json --type item logo '->>'
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "tst-a1b2" ] && [[ "$stderr" == *"left out: ->>"* ]]
  # a quote typed in a word is dropped (a phrase is the word)
  run chorus search --here --json --type item 'kit"'
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "tst-a1b2,tst-c3d4" ]
}

@test "events: OR and NOT as FTS5 reads them (anfs-r06oj); title: is their type and subject" {
  small
  mkdir -p "$HOME/.local/state/anfs/events/host"
  printf '%s\n' \
    '{"id":"ev-1","time":"2026-12-19T01:00:00Z","type":"io.anfs.container.started","subject":"web","data":{"what":"the container started"}}' \
    '{"id":"ev-2","time":"2026-12-19T02:00:00Z","type":"io.anfs.container.stopped","subject":"web","data":{"what":"the container stopped"}}' \
    '{"id":"ev-3","time":"2026-12-19T03:00:00Z","type":"io.anfs.machine.booted","subject":"vm","data":{"what":"booted"}}' \
    > "$HOME/.local/state/anfs/events/host/2026-12.jsonl"
  cd "$HOME/s"
  run chorus search --here --json --type event container
  [ "$(jf "$output" '[.[].ref] | sort | join(",")')" = "ev-1,ev-2" ]
  run chorus search --here --json --type event container NOT started
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "ev-2" ]
  run chorus search --here --json --type event started OR booted
  [ "$(jf "$output" '[.[].ref] | sort | join(",")')" = "ev-1,ev-3" ]
  run chorus search --here --json --type event booted OR container NOT stopped
  [ "$(jf "$output" '[.[].ref] | sort | join(",")')" = "ev-1,ev-3" ]
  run chorus search --here --json --type event container started
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "ev-1" ]
  run chorus search --here --json --type event title:vm
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "ev-3" ]
  run chorus search --here --json --type event NOT started
  [ "$status" -eq 0 ]
}

@test "--grep: a regex over the stores' files, each row its file's keys; no index: the files read so" {
  command -v rg >/dev/null || skip "no rg"
  small
  cd "$HOME/s"
  run chorus search --here --json --grep 'lo[g]o|typeface'
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '[.[] | .type + ":" + .ref] | join(",")')" = "item:tst-a1b2,qa:tst-a1b2#Q1" ]
  [ "$(jf "$output" '.[0] | .title + "|" + .kind + "|" + .state + "|" + .unit')" = "The brand kit|plan|ready|brand" ]
  [ "$(jf "$output" '.[0].snippet')" = "The «logo» and its backlog. Code: \`_sr_cmd\` and a->>b." ]
  [ "$(jf "$output" '.[1].title')" = "Q1: which logo?" ]
  # what FTS5 cannot: a code token, punctuation, a substring
  run chorus search --here --grep -- '->>'
  [ "${lines[0]}" = "tst-a1b2"$'\t'"item"$'\t'"-"$'\t'"The logo and its backlog. Code: \`_sr_cmd\` and a«->>»b." ]
  run chorus search --here --json --grep _sr_cmd
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "tst-a1b2" ]
  run chorus search --here --json --grep oice
  [ "$(jf "$output" '[.[] | .type + ":" + .ref + ":" + .title + ":" + .kind] | join(",")')" = "doc:notes/voice.md:Our voice:note" ]
  # the list's filters and the limit
  run chorus search --here --json --grep --kind bug kit
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "tst-c3d4" ]
  run chorus search --here --json --grep --type unit kit
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "brand" ]
  run chorus search --here --json --grep --limit 1 kit
  [ "$(jf "$output" length)" = 1 ]
  CHORUS_UI_URL=http://ui.test run chorus search --here --json --grep --type item backlog
  [ "$(jf "$output" '[.[].url] | join(",")')" = "http://ui.test/items/tst-a1b2,http://ui.test/items/tst-c3d4" ]
  # rg's errors name what it cannot read; --since is the index's
  run chorus search --here --grep 'bad('
  [ "$status" -eq 64 ] && [[ "$output" == *"not one rg reads"* ]]
  run chorus search --here --grep --since 7d kit
  [ "$status" -eq 64 ]
  # no index: each word as written, every one, none after NOT
  run --separate-stderr env CHORUS_INDEX=off "$CHORUS" search --here --json kit backlog
  [ "$status" -eq 0 ] && [[ "$stderr" == *"no index here"* ]]
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "tst-a1b2,tst-c3d4" ]
  run --separate-stderr env CHORUS_INDEX=off "$CHORUS" search --here --json kit NOT logo
  [ "$(jf "$output" '[.[] | .type + ":" + .ref] | join(",")')" = "item:tst-c3d4,unit:brand" ]
  run env CHORUS_INDEX=off "$CHORUS" search --here --since 7d kit
  [ "$status" -eq 69 ]
}

@test "index stats: per store, rows by type, size, when built and how long, current, a sample query; a source no store owns (anfs-3smkn)" {
  small
  # a source no store owns: its index named for its directory
  run chorus index "$HOME/s"
  [ "$status" -eq 0 ]
  run chorus index stats --json "$HOME/s"
  [ "$status" -eq 0 ]
  [ "$(jf "$output" 'length')" = 1 ]
  [ "$(jf "$output" '.[0] | [.exists, .current, .schema, .rows.item, .rows.unit, .rows.doc, .rows.qa, .build_kind] | map(tostring) | join(",")')" = "true,true,5,2,1,1,2,full" ]
  [[ "$(jf "$output" '.[0].db')" == "$HOME/.cache/chorus/s-"*.sqlite3 ]]
  [ "$(jf "$output" '.[0].bytes > 0 and .[0].build_ms >= 0 and .[0].age_s >= 0')" = true ]
  [ "$(jf "$output" '.[0].sample | (.word | length >= 4) and .matches >= 1 and .ms >= 0')" = true ]
  file s/items/tst-e5f6-new.md '---\ntype: item\nid: tst-e5f6\ntitle: New\nkind: idea\nstate: draft\n---\n'
  run chorus index stats "$HOME/s"
  [[ "${lines[0]}" == *" stale" ]] && [[ "${lines[1]}" == "  rows: 2 items, 1 units, 1 documents,"* ]]
  [[ "$output" == *"schema 5; built "*", in "*" ms (full)"* ]] && [[ "$output" == *"sample: \""* ]]
  run chorus search --source "$HOME/s" --json --type item new
  [ "$(jf "$output" '[.[].ref] | join(",")')" = "tst-e5f6" ]
  run chorus index stats --json "$HOME/s"
  [ "$(jf "$output" '.[0] | [.current, .rows.item, .build_kind] | map(tostring) | join(",")')" = "true,3,update" ]
}
