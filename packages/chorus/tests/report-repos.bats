#!/usr/bin/env bats
# A project's extra repos for its reports (its chorus.yml's report: {repos: [...]}): read, never
# governed; none by default. Run: bats packages/chorus/tests/report-repos.bats </dev/null

load helper

setup() {
  chorus_setup; report_fixture
  git init -q -b main "$HOME/cnfs"
  commit_at cnfs -3000 "cnfs: before" OLD.md 'x\n'
  commit_at cnfs 3000 "cnfs: a thing" README.md 'x\n'
}

with_repos() {
  project anfs "source: {type: chorus, path: ~/docs}\nrepos:\n  - ~/core\nlevel: block\nreport:\n  repos:\n$1"
}

@test "none by default: only the governed repos and the docs" {
  run chorus report facts --json --since "2026-12-15 00:00 +08"
  [ "$(jf "$output" '.sources | map(.repo) | join(" ")')" = "core docs" ]
  [ "$(jf "$output" '.sources | map(.governed) | all')" = true ]
}

@test "report.repos: their commits in the facts, not governed; one not there is missing" {
  with_repos "    - ~/cnfs\n    - ~/gone\n    - ~/core\n"
  run chorus report facts --json --since "2026-12-15 00:00 +08"
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '.sources | map("\(.repo):\(.status):\(.governed):\(.commits)") | join(" ")')" = "core:ok:true:2 docs:ok:true:1 cnfs:ok:false:1 gone:missing:false:0" ]
  [ "$(jf "$output" '[.commits[] | select(.repo == "cnfs") | .subject] | join("|")')" = "cnfs: a thing" ]
  run chorus report facts direction --json --since "2026-12-15 00:00 +08"
  [ "$(jf "$output" '.identifiers | index("cnfs") != null')" = true ]
  run chorus report facts --since "2026-12-15 00:00 +08"
  [[ "$output" == *"cnfs (reported) 1 commits"* ]]
}

@test "an extra repo is not governed: check allows its default branch" {
  with_repos "    - ~/cnfs\n"
  run chorus check "$HOME/cnfs/README.md"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run chorus check "$HOME/core/README.md"
  [ "$status" -eq 1 ]
}

@test "project show lists them; a value that is not a list is a warning, no repos" {
  with_repos "    - ~/cnfs\n"
  run chorus --json project show anfs
  [ "$(jf "$output" '.report_repos | map(.path) | join(" ")')" = "$HOME/cnfs" ]
  project anfs "source: {type: chorus, path: ~/docs}\nrepos:\n  - ~/core\nreport:\n  repos: ~/cnfs\n"
  run chorus report facts --json --since "2026-12-15 00:00 +08"
  [ "$status" -eq 0 ]
  [[ "$output" == *"report.repos: not a list of ids; none is read"* ]]
}
