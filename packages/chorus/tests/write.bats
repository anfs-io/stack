#!/usr/bin/env bats
# chorus state, promote and set (anfs-zr85): an item changed by a command, one commit each with
# its trailer, its unit's list rewritten, lint left clean. The fixture is project acme's, its
# source ~/docs, its code ~/code.
# Run: bats packages/chorus/tests/write.bats </dev/null

load helper

item() { file "docs/items/$1.md" "---\ntype: item\n$2---\n\n${3:-}"; }

setup() {
  chorus_setup
  export TZ=UTC CHORUS_NOW=1797292800   # 2026-12-15 08:00 UTC
  repo code
  git init -q -b main "$HOME/docs"
  file docs/units/alpha.md "---\ntype: unit\nid: alpha\nobjective: The first unit\nstate: active\n---\n\n# Alpha\n"
  file docs/units/beta.md "---\ntype: unit\nid: beta\nobjective: The second\nstate: idea\n---\n\n# Beta\n"
  item acme-k3q7-build-the-one "id: acme-k3q7\ntitle: Build the one\nkind: plan\nstate: ready\nunit: alpha\naka: [alpha/01]\ncreated: 2026-12-01\ngenerated: {by: claude-code, at: \"2026-12-01T00:00:00+08:00\"}\n" "# One\n\n## Spec\n\nIt.\n\n## Log\n\n### 2026-12-01\n\nStarted.\n"
  item acme-x9z2-two "id: acme-x9z2\ntitle: Two\nkind: idea\nstate: draft\nunit: alpha\ncreated: 2026-12-02\n" "# Two\n\nAn idea, in one paragraph.\n"
  project acme "source: {type: chorus, path: ~/docs}\nrepos: [~/code]\nprefix: acme\n"
  cd "$HOME/docs"
  chorus units sync >/dev/null
  git add -A && git commit -qm init
}

# The last commit's message, its files
last_msg() { git log -1 --format=%B; }
last_files() { git show --name-only --format= HEAD | sort | tr '\n' ' '; }

@test "state done: state, closed, a log line, the unit's list; one commit of those files with the trailer; lint clean" {
  file docs/notes/scratch.md "unrelated, uncommitted\n"
  run chorus state acme-k3q7 done --note "shipped in 1.0"
  [ "$status" -eq 0 ]
  f=items/acme-k3q7-build-the-one.md
  grep -q '^state: done$' "$f"
  # closed: after created, the generated map untouched
  [ "$(sed -n '/^created:/{n;p;}' "$f")" = "closed: 2026-12-15" ]
  grep -q '^generated: {by: claude-code' "$f"
  [ "$(sed -n '/^## Log/,$p' "$f")" = "$(printf '## Log\n\n### 2026-12-15\n\n- state: ready → done (human:tester): shipped in 1.0\n\n### 2026-12-01\n\nStarted.')" ]
  grep -q 'acme-k3q7.*plan, done: Build the one' units/alpha.md
  [[ "$(last_msg)" == "acme-k3q7: done: shipped in 1.0"*"Chorus-Item: acme-k3q7"* ]]
  [ "$(last_files)" = "items/acme-k3q7-build-the-one.md units/alpha.md " ]
  [ -z "$(git status --porcelain -- items units)" ]
  [ "$(git status --porcelain -- notes)" = "?? notes/" ]
  run chorus lint
  [ "$status" -eq 0 ]
  # the same day again: under today's entry
  run chorus state acme-k3q7 ready
  [ "$(sed -n '/^## Log/,/^### 2026-12-01/p' "$f" | grep -c '^- state')" -eq 2 ]
  [ "$(sed -n '/^### 2026-12-15/{n;n;p;}' "$f")" = "- state: done → ready (human:tester)" ]
  not grep -q '^closed:' "$f"
  run chorus lint
  [ "$status" -eq 0 ]
}

@test "state: a log section added when there is none; the agent named; dropped closes; --no-commit commits nothing" {
  export CHORUS_AGENT=claude-code
  before=$(git rev-parse HEAD)
  run chorus state acme-x9z2 dropped --no-commit
  [ "$status" -eq 0 ]
  [ "$(git rev-parse HEAD)" = "$before" ]
  f=items/acme-x9z2-two.md
  grep -q '^closed: 2026-12-15$' "$f"
  [ "$(tail -5 "$f")" = "$(printf '## Log\n\n### 2026-12-15\n\n- state: draft → dropped (claude-code)')" ]
  grep -q 'acme-x9z2.*idea, dropped' units/alpha.md
  # the same state again changes nothing
  run chorus state acme-x9z2 dropped
  [[ "$output" == *"dropped already"* ]]
}

@test "state done is refused while its commits are on a branch not merged, naming it" {
  git -C "$HOME/code" checkout -qb acme-k3q7-work
  git -C "$HOME/code" commit -q --allow-empty -m "$(printf 'work\n\nChorus-Item: acme-k3q7')"
  git -C "$HOME/code" checkout -q main
  before=$(git rev-parse HEAD)
  run chorus state acme-k3q7 done
  [ "$status" -eq 1 ]
  [[ "$output" == *"code:acme-k3q7-work"* ]]
  grep -q '^state: ready$' items/acme-k3q7-build-the-one.md
  [ "$(git rev-parse HEAD)" = "$before" ]
  git -C "$HOME/code" merge -q --ff-only acme-k3q7-work
  git -C "$HOME/code" branch -qd acme-k3q7-work
  run chorus state acme-k3q7 done
  [ "$status" -eq 0 ]
}

@test "state: used wrongly is 64; no such item is 1; --json is the result object" {
  run chorus state acme-k3q7 started
  [ "$status" -eq 64 ]
  run chorus state acme-k3q7
  [ "$status" -eq 64 ]
  run chorus state acme-zzzz done
  [ "$status" -eq 1 ]
  run chorus state alpha done
  [ "$status" -eq 1 ]
  run chorus state alpha/01 done --json
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '.result | "\(.id) \(.field) \(.from) \(.to) \(.units | length)"')" = "acme-k3q7 state ready done 1" ]
  [ "$(jf "$output" .result.commit)" = "$(git rev-parse --short HEAD)" ]
}

@test "promote: kind plan, the sections it lacks below the body, nothing removed, state unchanged; one commit" {
  run chorus promote acme-x9z2
  [ "$status" -eq 0 ]
  f=items/acme-x9z2-two.md
  grep -q '^kind: plan$' "$f"
  grep -q '^state: draft$' "$f"
  grep -q 'An idea, in one paragraph.' "$f"
  [ "$(grep '^## ' "$f" | tr '\n' '|')" = "## Spec|## Plan|## Tasks|## Log|" ]
  grep -q '^- promoted: kind idea → plan (human:tester)$' "$f"
  grep -q 'acme-x9z2.*plan, draft: Two' units/alpha.md
  [[ "$(last_msg)" == *"Chorus-Item: acme-x9z2"* ]]
  run chorus lint
  [ "$status" -eq 0 ]
  # a plan that has its sections: nothing; one with some: the rest, before its log
  before=$(git rev-parse HEAD)
  run chorus promote acme-x9z2
  [[ "$output" == *"a plan already"* ]]
  [ "$(git rev-parse HEAD)" = "$before" ]
  run chorus promote acme-k3q7
  [ "$(grep '^## ' items/acme-k3q7-build-the-one.md | tr '\n' '|')" = "## Spec|## Plan|## Tasks|## Log|" ]
  grep -q '^It\.$' items/acme-k3q7-build-the-one.md
}

@test "set: priority, assignee, unit, after, tags; each checked; - takes a field out; a unit change rewrites both lists" {
  run chorus set acme-x9z2 priority 1
  [ "$status" -eq 0 ]
  [ "$(sed -n '/^unit:/{n;p;}' items/acme-x9z2-two.md)" = "priority: 1" ]
  [[ "$(last_msg)" == "acme-x9z2: priority 1"*"Chorus-Item: acme-x9z2"* ]]
  run chorus set acme-x9z2 priority 5
  [ "$status" -eq 64 ]
  run chorus set acme-x9z2 assignee "human:rob jones"
  grep -q '^assignee: "human:rob jones"$' items/acme-x9z2-two.md
  run chorus set acme-x9z2 after "acme-k3q7, alpha/01"
  grep -q '^after: \[acme-k3q7\]$' items/acme-x9z2-two.md
  run chorus set acme-x9z2 after acme-zzzz
  [ "$status" -eq 1 ]
  run chorus set acme-x9z2 after acme-x9z2
  [ "$status" -eq 1 ]
  run chorus set acme-x9z2 tags ui,cli
  grep -q '^tags: \[ui, cli\]$' items/acme-x9z2-two.md
  run chorus set acme-x9z2 tags "two words"
  [ "$status" -eq 64 ]
  run chorus set acme-x9z2 unit nope
  [ "$status" -eq 1 ]
  run chorus set acme-x9z2 unit beta
  [ "$status" -eq 0 ]
  not grep -q acme-x9z2 units/alpha.md
  grep -q acme-x9z2 units/beta.md
  [ "$(last_files)" = "items/acme-x9z2-two.md units/alpha.md units/beta.md " ]
  run chorus set acme-x9z2 tags -
  not grep -q '^tags:' items/acme-x9z2-two.md
  run chorus set acme-x9z2 colour red
  [ "$status" -eq 64 ]
  run chorus ls --json
  [ "$(jf "$output" '.[] | select(.id == "acme-x9z2") | "\(.priority) \(.assignee) \(.unit) \(.after | join(",")) \(.tags | length)"')" = "1 human:rob jones beta acme-k3q7 0" ]
  run chorus lint
  [ "$status" -eq 0 ]
}

@test "--repo: state, promote and set from anywhere (a stub wsm); --trailer and --message on the commit" {
  cat > "$BATS_TEST_TMPDIR/bin/wsm" <<STUB
#!/usr/bin/env bash
printf '%s\n' '[{"repository":"acme/docs","space":"acme","path":"docs","dir":"$HOME/docs"}]'
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/wsm"
  cd "$HOME"
  run chorus set acme-x9z2 priority 0 --repo acme/docs --trailer "Co-Authored-By: a <a@example.com>" -m "two: first"
  [ "$status" -eq 0 ]
  msg=$(git -C "$HOME/docs" log -1 --format=%B)
  [[ "$msg" == "two: first"*"Chorus-Item: acme-x9z2"*"Co-Authored-By: a <a@example.com>"* ]]
  run chorus promote acme-x9z2 --space acme --json
  [ "$(jf "$output" .result.to)" = plan ]
  run chorus state acme-x9z2 ready --repo acme/docs
  [ "$status" -eq 0 ]
  grep -q '^state: ready$' "$HOME/docs/items/acme-x9z2-two.md"
  run chorus state acme-x9z2 ready --project acme
  [ "$status" -eq 64 ]
}
