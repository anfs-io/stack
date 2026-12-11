#!/usr/bin/env bats
# chorus brief: what an agent should know on starting in a directory of a project chorus manages.
# Run: bats packages/chorus/tests/brief.bats </dev/null

load helper
setup() { chorus_setup; }

@test "in a governed repo: the project, its source, the repo and branch and what check says, what it expects" {
  governed
  run chorus brief repo
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "chorus: this is project anfs, which chorus manages (level block)." ]
  [[ "$output" == *"- Its work is written down in its source (chorus format): ~/docs. Read the plan"* ]]
  [[ "$output" == *"- Here: ~/repo, branch main (the default branch is main). A change here is blocked (level block): work on a branch."* ]]
  [[ "$output" == *"- It governs these repos, and every worktree of them: ~/repo."* ]]
  [[ "$output" == *"Work off the default branch: on a branch."* ]]
  [[ "$output" == *"Findings go to the source"* ]]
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
  [ "${lines[0]}" = "chorus: this is project anfs, which chorus manages (level block)." ]
  [[ "$output" == *"- Here: its source."* ]]
  git -C docs worktree add -q -b job "$HOME/work/job/docs"
  run chorus brief work/job/docs
  [[ "$output" == *"- Here: its source."* ]]
  # a space's directory: ~/space holds the source (docs) directly
  mkdir space
  git init -q -b main space/docs
  project anfs "source: {path: ~/space/docs}\nrepos: [~/repo]\n"
  touch -t 200001010000 .cache/chorus/projects.tsv
  run chorus brief space
  [[ "$output" == *"- Here: the directory that holds its source or a repo it governs."* ]]
}

@test "a live skip is in the brief" {
  governed
  chorus skip --project anfs "hotfix" >/dev/null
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
