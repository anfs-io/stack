#!/usr/bin/env bats
# chorus brief: what an agent should know on starting in a directory of a project chorus manages.
# Run: bats packages/chorus/tests/brief.bats </dev/null

load helper
setup() { chorus_setup; }

@test "in a governed repo: the project, its source, the repo and branch and what check says, what it expects" {
  governed
  run chorus brief repo
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "chorus: this is anfs, the docs store of space anfs, which chorus manages (level block)." ]
  [[ "$output" == *"- Its work is written down in its docs store (format 1: dsm migrate --to 2 moves it to items): ~/docs. Read the plan"* ]]
  [[ "$output" == *"- Here: ~/repo, branch main (the default branch is main). A change here is blocked (level block): work on a branch."* ]]
  [[ "$output" == *"- It governs these repos, and every worktree of them: ~/repo."* ]]
  [[ "$output" == *"Work off the default branch: on a branch."* ]]
  [[ "$output" == *"Findings go to the docs store"* ]]
  [[ "$output" == *"Load the chorus skill"* ]]
  [[ "$output" == *"Only the person runs chorus skip; never ask for one."* ]]
  (( ${#lines[@]} <= 20 ))
  # the current directory by default; on a branch, allowed
  git -C repo checkout -q -b feature
  cd repo
  run chorus brief
  [[ "$output" == *"- Here: ~/repo, branch feature (the default branch is main). A change here is allowed."* ]]
}

@test "in its source, a worktree of the source, and the directory that holds the source" {
  governed
  mkdir -p docs/units
  run chorus brief docs/units
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "chorus: this is anfs, the docs store of space anfs, which chorus manages (level block)." ]
  [[ "$output" == *"- Here: its source."* ]]
  git -C docs worktree add -q -b job "$HOME/work/job/docs"
  run chorus brief work/job/docs
  [[ "$output" == *"- Here: its source."* ]]
  # a space's directory: ~/space holds the source (docs) directly
  mkdir space
  git init -q -b main space/docs
  jq 'map(select(.repository != "anfs/docs"))' "$STUB/wsm.json" > "$STUB/w" && mv "$STUB/w" "$STUB/wsm.json"
  project anfs "source: {path: ~/space/docs}\nrepos: [~/repo]\n"
  run chorus brief space
  [[ "$output" == *"- Here: the directory that holds its source or a repo it governs."* ]]
}

@test "a live skip is in the brief" {
  governed
  chorus skip --store anfs "hotfix" >/dev/null
  run chorus brief repo
  [[ "$output" == *'- A skip is live until '*': "hotfix" (by tester).'* ]]
  [[ "$output" == *"A change here is allowed while the person's skip lasts."* ]]
}

@test "outside every project: nothing, exit 0 (home itself too)" {
  governed
  repo other
  mkdir plain
  run chorus brief other
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run chorus brief plain
  [ "$status" -eq 0 ] && [ -z "$output" ]
  # ~ holds the source and the repo, but is never "here"
  run chorus brief "$HOME"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run chorus brief /nonexistent
  [ "$status" -eq 1 ]
}

@test "a source in format 2: items, the Dsm-Item trailer, --only; a branch named for an item" {
  governed
  file docs/items/anfs-7k3q-cloud-init.md "---\ntype: item\nid: anfs-7k3q\ntitle: \"Cloud init\"\nkind: plan\nstate: ready\n---\n"
  run chorus brief repo
  [[ "$output" == *"(dsm, format 2): ~/docs: items/<id>-<slug>.md"* ]]
  [[ "$output" == *"Dsm-Item: <id>"*"git commit --only"* ]]
  [[ "$output" != *"This branch is item"* ]]
  git -C repo checkout -q -b anfs-7k3q-cloud-init
  run chorus brief repo
  [[ "$output" == *"- This branch is item anfs-7k3q: Cloud init (~/docs/items/anfs-7k3q-cloud-init.md). Its commits carry Dsm-Item: anfs-7k3q."* ]]
  git -C repo checkout -q -b feature/anfs-zzzz-gone
  run chorus brief repo
  [[ "$output" != *"This branch is item"* ]]
}

# best <command...>: the best of 5 runs' milliseconds, after a warm run, into BEST
best() {
  local b=999999 i s e
  "$@" >/dev/null
  for i in 1 2 3 4 5; do
    s=${EPOCHREALTIME/./}; "$@" >/dev/null; e=${EPOCHREALTIME/./}
    (( e - s >= b )) || b=$(( e - s ))
  done
  BEST=$(( b / 1000 ))
}

# bats test_tags=slow
@test "timing: brief with a format 2 source (200 items, a branch named for one) costs no more than format 1's" {
  governed
  git -C repo checkout -q -b anfs-0150-t
  best chorus brief repo; local v1=$BEST
  local n
  mkdir -p docs/items
  for n in $(seq 1 200); do
    printf -- '---\ntype: item\nid: anfs-%04d\ntitle: t\nkind: idea\nstate: draft\n---\n' "$n" > "docs/items/anfs-$(printf %04d "$n")-t.md"
  done
  best chorus brief repo; local v2=$BEST
  echo "# chorus brief: format 1 ${v1} ms, format 2 ${v2} ms (best of 5)" >&3
  [[ "$(chorus brief repo)" == *"This branch is item anfs-0150"* ]]
  (( v2 <= v1 + 3 ))
  (( v2 < 60 ))   # check's budget is 50 ms (check.bats); brief runs once, at a session's start
}
