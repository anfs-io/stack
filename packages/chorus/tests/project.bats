#!/usr/bin/env bats
# chorus project: the projects chorus manages, one file each in ~/.config/chorus/projects (the
# person's), and the cache check and brief read them from.
# Run: bats packages/chorus/tests/project.bats </dev/null

load helper
setup() { chorus_setup; }

@test "add writes the file: the source, the repos (~ for home), the level; list, show, --json" {
  repo core
  repo stack
  mkdir -p docs
  run chorus project add anfs --source ~/docs --repo ~/core --repo "$HOME/stack/" --level warn
  [ "$status" -eq 0 ]
  [ "$output" = "chorus: project anfs written (~/.config/chorus/projects/anfs.yml)" ]
  run cat .config/chorus/projects/anfs.yml
  [[ "$output" == *'source: {type: chorus, path: "~/docs"}'* ]]
  [[ "$output" == *$'repos:\n  - "~/core"\n  - "~/stack"\nlevel: warn'* ]]

  run chorus project list
  [ "$status" -eq 0 ]
  [ "$output" = "anfs"$'\t'"warn"$'\t'"~/docs"$'\t'"~/core ~/stack" ]
  run chorus project ls --json
  [ "$(jf "$output" '.[0].project')" = anfs ]
  [ "$(jf "$output" '.[0].level')" = warn ]
  [ "$(jf "$output" '.[0].source')" = "$HOME/docs" ]
  [ "$(jf "$output" '.[0].source_type')" = chorus ]
  [ "$(jf "$output" '.[0].repos | join(",")')" = "$HOME/core,$HOME/stack" ]

  run chorus project show anfs
  [ "$status" -eq 0 ]
  [ "$output" = "Name: anfs
File: ~/.config/chorus/projects/anfs.yml
Level: warn
Source: ~/docs
Source type: chorus

Repos:
  - ~/core  (~/core/.git)
  - ~/stack  (~/stack/.git)" ]
  run chorus project show anfs --json
  [ "$(jf "$output" '.repos[1].common')" = "$HOME/stack/.git" ]
  [ "$(jf "$output" '.source.path')" = "$HOME/docs" ]
  [ "$(jf "$output" '[keys_unsorted[]] | join(",")')" = "project,file,level,source,repos,report_repos" ]
  [ "$(jf "$output" '.repos[0] | [keys_unsorted[]] | join(",")')" = "path,common" ]
}

@test "add: the level defaults to block; a repo not cloned yet and a missing source warn, written anyway" {
  run chorus project add p --source ~/nodocs --repo ~/later
  [ "$status" -eq 0 ]
  [[ "$output" == *"~/nodocs: no such directory (written anyway)"* ]]
  [[ "$output" == *"~/later: not a git repository (yet): written anyway"* ]]
  grep -qx 'level: block' .config/chorus/projects/p.yml
  run chorus project show p
  [[ "$output" == *"  - ~/later  (not a git repository)"* ]]
  # cloned later: the cache is read again, and the repo is governed
  repo later
  run chorus check later/f
  [ "$status" -eq 1 ]
}

@test "add refuses what is wrong: no --source, a bad name or level (64), an existing project (73)" {
  mkdir docs
  run chorus project add p
  [ "$status" -eq 64 ] && [[ "$output" == *"--source is required"* ]]
  run chorus project add ../x --source docs
  [ "$status" -eq 64 ]
  run chorus project add p --source docs --level strict
  [ "$status" -eq 64 ] && [[ "$output" == *"--level: block or warn"* ]]
  chorus project add p --source docs >/dev/null
  run chorus project add p --source docs
  [ "$status" -eq 73 ] && [[ "$output" == *"p: the project exists"* ]]
}

@test "remove asks, deletes the file only; no such project is exit 1" {
  governed
  run chorus project remove anfs
  [ "$status" -eq 77 ]
  [ -f .config/chorus/projects/anfs.yml ]
  run chorus project rm anfs -y
  [ "$status" -eq 0 ]
  [ ! -e .config/chorus/projects/anfs.yml ]
  [ -d repo/.git ] && [ -d docs/.git ]
  run chorus project show anfs
  [ "$status" -eq 1 ]
  run chorus project remove anfs -y
  [ "$status" -eq 1 ]
}

@test "a file that cannot be read is a warning naming it, and is skipped; the others still count" {
  governed
  project broken "source: [\n"
  project nomap "- a\n- b\n"
  project nosrc "repos: [~/repo]\n"
  project lvl "source: {path: ~/docs}\nlevel: strict\n"
  project rel "source: {path: docs}\n"
  project kind "source: {type: jira, path: ~/docs}\n"
  project items "source: {path: ~/docs}\nrepos: [{a: 1}]\n"
  run chorus project list
  [ "$status" -eq 0 ]
  [[ "$output" == *"broken.yml: not YAML, or not a map; the project is skipped"* ]]
  [[ "$output" == *"nomap.yml: not YAML, or not a map"* ]]
  [[ "$output" == *"nosrc.yml: source: not a map"* ]]
  [[ "$output" == *"lvl.yml: level: strict is not block or warn"* ]]
  [[ "$output" == *"rel.yml: source: docs is not an absolute path"* ]]
  [[ "$output" == *"kind.yml: source: type jira is not one chorus knows (chorus)"* ]]
  [[ "$output" == *"items.yml: repos: an item is not a path"* ]]
  [[ "$output" == *"anfs"$'\t'"block"* ]]
  # never a block of everything: check still answers for the good project, and exits as it says
  run chorus check repo/f
  [ "$status" -eq 1 ]
  [[ "$output" == *"broken.yml"* && "$output" == *"blocked: ~/repo/f"* ]]
  run chorus project show broken
  [ "$status" -eq 1 ]
}

@test "no projects: the lists are empty, check and brief say nothing" {
  repo repo
  run chorus project list
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run chorus project list --json
  [ "$output" = "[]" ]
  run chorus check repo/x
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run chorus brief repo
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "completion offers the projects' names" {
  governed
  project other "source: {path: ~/docs}\n"
  run chorus __complete project show ""
  [[ "$output" == *anfs* && "$output" == *other* ]]
}
