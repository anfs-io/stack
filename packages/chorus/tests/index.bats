#!/usr/bin/env bats
# chorus index (anfs-adru2): the source's SQLite index in chorus's cache. chorus list reads it and
# prints what it printed from the files; a read finds a stale index and brings it current first;
# what an incremental refresh makes is what a rebuild makes. The fixture is project acme's: its
# source ~/docs, its code repo ~/code.
# Run: bats packages/chorus/tests/index.bats </dev/null

load helper

# item <id-slug> <front matter lines, \n-escaped> [body]: items/<id-slug>.md in ~/docs
item() { file "docs/items/$1.md" "---\ntype: item\n$2---\n\n${3:-}"; }
commit_docs() { git -C "$HOME/docs" add -A && git -C "$HOME/docs" commit -qm "${1:-docs}"; }
code_commit() { git -C "$HOME/code" commit -q --allow-empty -m "$(printf '%s\n\nChorus-Item: %s' "$1" "$2")"; }
# The store's index: named by its id (.anfs/id, anfs-49apq)
IDX() { printf '%s/.cache/chorus/%s.sqlite3' "$HOME" "$(cat "$HOME/docs/.anfs/id")"; }
DB() { sqlite3 "$(IDX)" "$@"; }
event() { mkdir -p "$HOME/.local/state/anfs/events/host"; printf '%s' "$2" >> "$HOME/.local/state/anfs/events/host/$1"; }

# Every table as rows, in an order that is the data's (not the rowids'), positions as ranks: what
# a rebuild and an incremental refresh must agree on
dump() {
  DB <<'SQL'
.mode list
SELECT 'items', path, id, title, kind, state, unit, after, needs, aka, created, closed, priority, assignee, tags, repos, after_json, aka_json, tags_json, repos_json, needs_line, tasks_done, tasks_total, body, ids, blob, "commit" FROM items ORDER BY path;
SELECT 'units', path, id, state, objective, tags, body, blob, "commit" FROM units ORDER BY path;
SELECT 'features', unit, n, uord, ref, item, priority, feature, path, line FROM features ORDER BY unit, n;
SELECT 'docs', path, item, type, title, description, body, blob, "commit" FROM docs ORDER BY path;
SELECT 'attachments', * FROM attachments ORDER BY path;
SELECT 'questions', path, k, item, round, qid, prompt, type, options, state, value, note, asked_by, session, asked_at, answered_by, answered_at, blob, "commit" FROM questions ORDER BY path, k;
SELECT 'repos', path, ord, label, common, counts, def, def_sha, refs FROM repos ORDER BY path;
SELECT 'commits', repo, sha, short, merged, pos, time, author, subject FROM commits ORDER BY repo, merged, pos;
SELECT 'commit_items', * FROM commit_items ORDER BY repo, sha, k;
SELECT 'branches', * FROM branches ORDER BY repo, name;
SELECT 'branch_ids', * FROM branch_ids ORDER BY repo, name, k;
SELECT 'event_files', * FROM event_files ORDER BY file;
SELECT 'events', * FROM events ORDER BY file, off;
SELECT 'fts', (SELECT count(*) FROM items_fts), (SELECT count(*) FROM docs_fts), (SELECT count(*) FROM questions_fts), (SELECT count(*) FROM commits_fts), (SELECT count(*) FROM units_fts);
SELECT 'meta', key, value FROM meta WHERE key NOT IN ('gen', 'built', 'build_at', 'build_kind', 'build_ms') ORDER BY key;
SQL
}

# chorus list from the index and from the files (CHORUS_INDEX=off) print the same: --json, the
# table, a filtered list
same_as_files() {
  local a b
  a=$(chorus ls --json) b=$(CHORUS_INDEX=off chorus ls --json)
  [ "$a" = "$b" ] || { diff <(jq . <<< "$a") <(jq . <<< "$b") >&2; return 1; }
  a=$(chorus ls) b=$(CHORUS_INDEX=off chorus ls)
  [ "$a" = "$b" ]
  a=$(chorus ls --state ^done --sort=-id --json) b=$(CHORUS_INDEX=off chorus ls --state ^done --sort=-id --json)
  [ "$a" = "$b" ]
}

setup() {
  chorus_setup
  command -v sqlite3 >/dev/null || skip "no sqlite3"
  git init -q -b main "$HOME/docs"
  repo code
  file docs/units/alpha.md "---\ntype: unit\nid: alpha\nobjective: The first unit\nstate: active\n---\n\n# Alpha\n\n## Features\n\n| P | Feature | Item |\n|---|---|---|\n| P1 | Login | acme-k3q7 |\n| P2 | Search the store | |\n"
  item acme-k3q7-build-the-one "id: acme-k3q7\ntitle: Build the one\nkind: plan\nstate: ready\nunit: alpha\naka: [alpha/01]\ncreated: 2026-12-01\npriority: 1\n" "# One\n\nThe sqlite index of a source.\n\n## Tasks\n\n- [x] a\n- [ ] b\n"
  item acme-x9z2-two "id: acme-x9z2\ntitle: \"Two: quoted\"\nkind: bug\nstate: draft\nunit: alpha\nafter: [acme-k3q7]\nneeds: person\n" "**Needs the person:** a key.\n"
  file docs/items/acme-k3q7-build-the-one.research.md "---\ntype: research\ndescription: What we found\n---\n\n# Found\n\nText.\n"
  file docs/notes/plan.md "# A note\n\nOn indexes.\n"
  file docs/.anfs/id "acme2store\n"
  commit_docs init
  project acme "source: {type: chorus, path: ~/docs}\nrepos: [~/code]\nprefix: acme\n"
  code_commit "the first" acme-k3q7
  code_commit "a row's" "alpha#search-the-store"
  event 2026-12.jsonl '{"id":"e1","type":"io.anfs.package.installed","time":"2026-12-01T00:00:00Z","source":"/anfs/host","subject":"x","data":{"a":1}}
{"id":"e2","type":"io.anfs.package.failed","time":"2026-12-02T00:00:00Z","source":"/anfs/host"}
'
  cd "$HOME/docs"
}

@test "index: chorus list reads it, and prints what it printed from the files" {
  same_as_files
  [ -f "$(IDX)" ]
  run chorus index --path
  [ "$output" = "$(IDX)" ]
  [ "$(DB "SELECT count(*) FROM items")" = 2 ]
  # progress from the code repo: the item's id, and a catalog row's slug (no item: its own)
  [ "$(jf "$(chorus ls --json)" '.[] | select(.id == "acme-k3q7") | "\(.progress) \(.merged) \(.tasks_done)/\(.tasks_total) \(.priority)"')" = "merged 1 1/2 1" ]
  [ "$(DB "SELECT ref FROM commit_items WHERE kind = 'row'")" = "alpha#search-the-store" ]
  # a branch named for an item, unmerged commits: active
  git -C "$HOME/code" checkout -qb acme-x9z2-fix
  code_commit "fixing" acme-x9z2
  git -C "$HOME/code" checkout -q main
  same_as_files
  [ "$(jf "$(chorus ls --json)" '.[] | select(.id == "acme-x9z2") | "\(.progress) \(.unmerged) \(.branches | join(","))"')" = "active 1 code:acme-x9z2-fix" ]
  # CHORUS_INDEX=off: no index is read or made
  rm -f "$(IDX)"
  CHORUS_INDEX=off chorus ls >/dev/null
  [ ! -f "$(IDX)" ]
}

@test "index: what it holds, each row stamped; FTS5 with snippets" {
  run chorus index
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 items, 2 documents, 0 questions, 4 commits, 2 events"* ]]
  # an item's stamp: its blob as git hashes it, the commit that last changed it
  [ "$(DB "SELECT blob FROM items WHERE id = 'acme-x9z2'")" = "$(git hash-object items/acme-x9z2-two.md)" ]
  [ "$(DB "SELECT \"commit\" FROM items WHERE id = 'acme-x9z2'")" = "$(git rev-parse HEAD)" ]
  # an attachment: its item, its type; a document's title its heading when it has none
  [ "$(DB "SELECT item || ' ' || type FROM attachments")" = "acme-k3q7 research" ]
  [ "$(DB "SELECT title FROM docs WHERE path = 'notes/plan.md'")" = "A note" ]
  [[ "$(DB "SELECT snippet(items_fts, 1, '[', ']', '…', 4) FROM items_fts WHERE items_fts MATCH 'sqlite'")" == *"The [sqlite] index"* ]]
  [ "$(DB "SELECT severity FROM events WHERE id = 'e2'")" = error ]
  [ "$(DB "SELECT data ->> '\$.a' FROM events WHERE id = 'e1'")" = 1 ]
  # a file not yet committed: its commit is none
  item acme-n3w1-new "id: acme-n3w1\ntitle: New\nkind: idea\nstate: draft\n"
  chorus index >/dev/null
  [ "$(DB "SELECT coalesce(\"commit\", 'none') FROM items WHERE id = 'acme-n3w1'")" = none ]
  # the Q&A sidecars' questions (FORMAT.md 2.10)
  file docs/items/acme-k3q7.qa.yml "type: qa\nitem: acme-k3q7\nrounds:\n  - round: 1\n    asked_by: {harness: claude-code, session: s1}\n    asked_at: \"2026-12-19T14:00:00+08:00\"\n    questions:\n      - id: Q1\n        prompt: Ship the index?\n        type: bool\n        state: answered\n        value: true\n        answered_by: human:rj\n        answered_at: \"2026-12-19T15:00:00+08:00\"\n      - id: Q2\n        prompt: Which store?\n        type: select\n        options: [sqlite, duckdb]\n        state: open\n"
  run chorus index
  [[ "$output" == *"2 questions"* ]]
  [ "$(DB "SELECT group_concat(qid || ':' || state || ':' || coalesce(value, '-') || ':' || asked_by, ' ') FROM questions")" = "Q1:answered:1:claude-code Q2:open:-:claude-code" ]
  [ "$(DB "SELECT type FROM attachments WHERE path = 'items/acme-k3q7.qa.yml'")" = qa ]
  [ "$(DB "SELECT qid FROM questions_fts JOIN questions ON questions.n = questions_fts.rowid WHERE questions_fts MATCH 'store'")" = Q2 ]
}

@test "index: a stale index is found before a read, and brought current first" {
  chorus index >/dev/null
  run chorus index --check
  [ "$status" -eq 0 ]
  [[ "$output" == *current ]]
  # a commit in the source: stale; the next list has the new title without chorus index
  sed -i.bak 's/^title: Build the one/title: Build it now/' items/acme-k3q7-build-the-one.md && rm -f items/*.bak
  commit_docs retitle
  run chorus index --check
  [ "$status" -eq 1 ]
  [[ "$output" == *stale ]]
  [[ "$(chorus ls)" == *"Build it now"* ]]
  run chorus index --check
  [ "$status" -eq 0 ]
  # an edit not committed, then another edit of the same file
  sed -i.bak 's/^state: ready/state: done/' items/acme-k3q7-build-the-one.md && rm -f items/*.bak
  [ "$(chorus ls --json | jq -r '.[0].state')" = done ]
  sed -i.bak 's/^state: done/state: dropped/' items/acme-k3q7-build-the-one.md && rm -f items/*.bak
  [ "$(chorus ls --json | jq -r '.[0].state')" = dropped ]
  # and changed back: the file is as committed again
  git checkout -q -- items/acme-k3q7-build-the-one.md
  [ "$(chorus ls --json | jq -r '.[0].state')" = ready ]
  # a commit in a code repo, a branch, the event log growing
  code_commit "more" acme-x9z2
  run chorus index --check
  [ "$status" -eq 1 ]
  [ "$(jf "$(chorus ls --json)" '.[] | select(.id == "acme-x9z2") | .merged')" = 1 ]
  git -C "$HOME/code" branch acme-k3q7-next
  [ "$(jf "$(chorus ls --json)" '.[] | select(.id == "acme-k3q7") | .progress')" = active ]
  event 2026-12.jsonl '{"id":"e3","type":"io.anfs.package.installed","time":"2026-12-03T00:00:00Z"}
'
  run chorus index --check
  [ "$status" -eq 1 ]
  chorus ls >/dev/null
  [ "$(DB "SELECT count(*) FROM events")" = 3 ]
  run chorus index
  [[ "$output" == *"current"* ]]
}

@test "index: a rebuild makes what the incremental refreshes made" {
  chorus index >/dev/null
  # the source: an item added, one edited, one removed (each committed or not); a unit's catalog
  item acme-n3w1-new "id: acme-n3w1\ntitle: New\nkind: idea\nstate: draft\naka: [alpha#login-two]\n"
  chorus ls >/dev/null
  commit_docs new
  sed -i.bak 's/^needs: person/needs: [person, ops]/' items/acme-x9z2-two.md && rm -f items/*.bak
  chorus ls >/dev/null
  git rm -q items/acme-k3q7-build-the-one.research.md
  printf '| P3 | Login two | |\n' >> units/alpha.md
  chorus ls >/dev/null
  commit_docs more
  file docs/items/acme-x9z2.qa.yml "type: qa\nitem: acme-x9z2\nrounds:\n  - round: 1\n    questions:\n      - id: Q1\n        prompt: Which key?\n        type: text\n        state: open\n"
  chorus ls >/dev/null
  # the code repo: commits on main, one naming an old name, a branch; then main rewritten
  code_commit "via aka" "alpha#login-two"
  git -C "$HOME/code" checkout -qb acme-n3w1-try
  code_commit "trying" acme-n3w1
  git -C "$HOME/code" checkout -q main
  chorus ls >/dev/null
  git -C "$HOME/code" commit -q --amend --allow-empty -m "$(printf 'via aka, again\n\nChorus-Item: alpha#login-two')"
  code_commit "after the rewrite" acme-x9z2
  chorus ls >/dev/null
  # the branch merged
  git -C "$HOME/code" merge -q --no-ff -m merge acme-n3w1-try
  git -C "$HOME/code" branch -qD acme-n3w1-try
  chorus ls >/dev/null
  # the event log: a line, then half of one (a writer mid-line), then its end; another month
  event 2026-12.jsonl '{"id":"e3","type":"io.anfs.run.working","time":"2026-12-03T00:00:00Z"}
{"id":"e4","type":"io.anfs.run.f'
  chorus ls >/dev/null
  [ "$(DB "SELECT count(*) FROM events")" = 3 ]
  event 2026-12.jsonl 'ailed","time":"2026-12-04T00:00:00Z"}
'
  event 2026-11.bus.jsonl '{"id":"e0","type":"io.anfs.bus.x","time":"2026-11-30T00:00:00Z"}
'
  same_as_files
  [ "$(DB "SELECT severity FROM events WHERE id = 'e4'")" = error ]
  incremental=$(dump)
  run chorus index --rebuild
  [ "$status" -eq 0 ]
  rebuilt=$(dump)
  [ "$incremental" = "$rebuilt" ] || { diff <(printf '%s\n' "$incremental") <(printf '%s\n' "$rebuilt") >&2; false; }
  same_as_files
  # and deleting it loses nothing: the next read builds it again
  rm -f "$(IDX)"
  same_as_files
  [ "$(dump)" = "$rebuilt" ]
}

@test "index: reads at once, each refreshing: one wins, the others are thrown away or redone; the index is whole" {
  chorus index >/dev/null
  item acme-n3w1-new "id: acme-n3w1\ntitle: New\nkind: idea\nstate: draft\n"
  code_commit "more" acme-n3w1
  local pids=() p
  for p in 1 2 3 4; do chorus ls --json > "$BATS_TEST_TMPDIR/ls$p" & pids+=($!); done
  for p in "${pids[@]}"; do wait "$p"; done
  for p in 2 3 4; do cmp "$BATS_TEST_TMPDIR/ls1" "$BATS_TEST_TMPDIR/ls$p"; done
  [ "$(jf "$(cat "$BATS_TEST_TMPDIR/ls1")" '.[] | select(.id == "acme-n3w1") | .merged')" = 1 ]
  run chorus index --check
  [ "$status" -eq 0 ]
  incremental=$(dump)
  chorus index --rebuild >/dev/null
  [ "$incremental" = "$(dump)" ]
}

@test "index: a source that is not a git work tree is read from its files; chorus index says why" {
  rm -rf "$HOME/docs/.git"
  run chorus ls
  [ "$status" -eq 0 ]
  [[ "$output" == *acme-k3q7* ]]
  [ ! -f "$(IDX)" ]
  run chorus index
  [ "$status" -eq 1 ]
  [[ "$output" == *"not the top of a git work tree"* ]]
}
