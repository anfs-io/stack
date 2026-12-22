#!/usr/bin/env bats
# chorus check: is a path in a governed repo, and may it be changed now. The rule needs only git:
# a governed repo's default branch is not changed in place.
# Run: bats packages/chorus/tests/check.bats </dev/null   (the timing test is tagged slow)

load helper
setup() { chorus_setup; }

@test "not in a git repository: not governed, nothing printed, exit 0" {
  governed
  mkdir plain
  run chorus check plain/f
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run chorus check plain/f --json
  [ "$status" -eq 0 ]
  [ "$(jf "$output" .verdict)" = "not governed" ]
  [ "$(jf "$output" .project)" = null ]
  [ "$(jf "$output" .reason)" = "not in a git repository" ]
}

@test "a repo no project governs is not governed; nor is the project's source" {
  governed
  repo other
  run chorus check other/f
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run chorus check docs/units/x.md --json
  [ "$(jf "$output" .verdict)" = "not governed" ]
  [ "$(jf "$output" .reason)" = "not in a repo any store governs" ]
}

@test "governed, on the default branch: block (exit 1) or warn (exit 0), as the level says" {
  governed block
  run chorus check repo/f
  [ "$status" -eq 1 ]
  [ "$output" = 'chorus: blocked: ~/repo/f is on the default branch (main) of a repo the store anfs governs: work on a branch. Only the person may let changes through for a while: chorus skip "<why>".' ]
  project anfs "source: {type: chorus, path: ~/docs}\nrepos: [~/repo]\nlevel: warn\n"
  touch -t 200001010000 .cache/dsm/stores.tsv
  run chorus check repo/f
  [ "$status" -eq 0 ]
  [ "$output" = "chorus: warning: ~/repo/f is on the default branch (main) of a repo the store anfs governs: work on a branch." ]
}

@test "--json: path, project, repo, branch, default, verdict, level, reason, brief, skip" {
  governed
  run chorus check "$HOME/repo/src/a.sh" --json
  [ "$status" -eq 1 ]
  [ "$(jf "$output" '[keys_unsorted[]] | join(",")')" = "path,project,store,repo,branch,default,verdict,level,reason,brief,skip" ]
  [ "$(jf "$output" .path)" = "$HOME/repo/src/a.sh" ]
  [ "$(jf "$output" .project)" = anfs ]
  [ "$(jf "$output" .repo)" = "$HOME/repo" ]
  [ "$(jf "$output" .branch)" = main ]
  [ "$(jf "$output" .default)" = main ]
  [ "$(jf "$output" .verdict)" = block ]
  [ "$(jf "$output" .level)" = block ]
  [ "$(jf "$output" .skip)" = null ]
  [[ "$(jf "$output" .brief)" == "chorus: this is anfs, the docs store"* ]]
  # a relative path is the current directory's
  cd repo
  run chorus check ./src/../x --json
  [ "$(jf "$output" .verdict)" = block ]
}

@test "governed, on another branch: allowed, nothing printed; a detached HEAD: allowed" {
  governed
  git -C repo checkout -q -b feature
  run chorus check repo/f
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run chorus check repo/f --json
  [ "$(jf "$output" .verdict)" = allowed ]
  [ "$(jf "$output" .branch)" = feature ]
  [ "$(jf "$output" .reason)" = "on branch feature, not the default branch (main)" ]
  git -C repo checkout -q --detach main
  run chorus check repo/f --json
  [ "$status" -eq 0 ]
  [ "$(jf "$output" .verdict)" = allowed ]
  [ "$(jf "$output" .branch)" = null ]
  [ "$(jf "$output" .reason)" = "a detached HEAD, not the default branch (main)" ]
}

@test "a worktree of a governed clone, elsewhere: governed by its common directory; on main and on a branch" {
  governed
  git -C repo checkout -q -b parked
  mkdir -p work/job
  git -C repo worktree add -q "$HOME/work/job/repo" main
  run chorus check work/job/repo/f --json
  [ "$status" -eq 1 ]
  [ "$(jf "$output" .verdict)" = block ]
  [ "$(jf "$output" .repo)" = "$HOME/work/job/repo" ]
  git -C repo worktree add -q -b job "$HOME/work/job2"
  run chorus check work/job2/f
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "a new file in a new directory is checked by where it will go; a path with spaces" {
  governed
  run chorus check "repo/not/yet/made/f.txt"
  [ "$status" -eq 1 ]
  run chorus check "$HOME/repo/a dir/with spaces.md" --json
  [ "$(jf "$output" .path)" = "$HOME/repo/a dir/with spaces.md" ]
  [ "$(jf "$output" .verdict)" = block ]
  run chorus check "$HOME/nowhere/at/all"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "origin/HEAD names the default: a clone whose default is trunk is blocked on trunk, not on main" {
  git init -q --bare -b trunk origin.git
  git clone -q origin.git seed 2>/dev/null
  git -C seed commit -q --allow-empty -m init
  git -C seed push -q origin trunk 2>/dev/null
  git clone -q origin.git clone
  [ "$(git -C clone symbolic-ref refs/remotes/origin/HEAD)" = refs/remotes/origin/trunk ]
  project p "source: {path: ~/seed}\nrepos: [~/clone]\n"
  run chorus check clone/f --json
  [ "$(jf "$output" .default)" = trunk ]
  [ "$(jf "$output" .verdict)" = block ]
  git -C clone checkout -q -b main
  run chorus check clone/f --json
  [ "$(jf "$output" .verdict)" = allowed ]
}

@test "a source: entry (anfs-mtsyn) is governed from its link in the space and from its own path; its brief from both" {
  repo docs
  repo srcs/lib
  src lib "$HOME/srcs/lib"
  project anfs "source: {path: ~/docs}\nlevel: block\n"
  # the space's link to the source, as wsm install makes it, and wsm's row for it
  ln -s "$HOME/srcs/lib" "$HOME/lib"
  jq --arg d "$HOME/lib" '. + [{repository: "anfs/lib", status: "clean", space: "anfs", path: "lib", dir: $d, role: "code", name: "lib", source: "lib"}]' \
    "$STUB/wsm.json" > "$STUB/wsm.tmp" && mv "$STUB/wsm.tmp" "$STUB/wsm.json"
  printf 'repositories:\n  - {source: lib}\nstores:\n  docs: docs\nguard:\n  level: block\n' > "$HOME/space.yml"
  rm -f .cache/chorus/projects.tsv .cache/dsm/stores.tsv
  run chorus check --json lib/f
  [ "$status" -eq 1 ] && [ "$(jf "$output" .verdict)" = block ] && [ "$(jf "$output" .project)" = anfs ]
  run chorus check --json srcs/lib/f
  [ "$status" -eq 1 ] && [ "$(jf "$output" .verdict)" = block ]
  run chorus brief lib
  [[ "${lines[0]}" == "chorus: this is anfs"* ]]
  run chorus brief srcs/lib
  [[ "${lines[0]}" == "chorus: this is anfs"* ]]
  git -C srcs/lib checkout -q -b work
  run chorus check --json lib/f
  [ "$(jf "$output" .verdict)" = allowed ]
}

@test "no origin/HEAD: main, else master (packed refs too)" {
  repo old master
  git -C old pack-refs --all
  [ ! -f old/.git/refs/heads/master ]
  repo pdocs
  project p "source: {path: ~/pdocs}\nrepos: [~/old]\n"
  run chorus check old/f --json
  [ "$(jf "$output" .default)" = master ]
  [ "$(jf "$output" .verdict)" = block ]
}

@test "a live skip lets the change through, with a reminder; an expired or ended one does not" {
  governed
  cd repo
  run chorus skip "fixing the release" --for 30m
  [ "$status" -eq 0 ]
  run chorus check f
  [ "$status" -eq 0 ]
  [[ "$output" == "chorus: skip: ~/repo/f is on the default branch (main), let through by the person's skip until "*'("fixing the release", by tester).' ]]
  run chorus check f --json
  [ "$(jf "$output" .verdict)" = allowed ]
  [ "$(jf "$output" .skip)" != null ]
  # half an hour and a second later
  CHORUS_NOW=$(( $(date +%s) + 1801 )) run chorus check f
  [ "$status" -eq 1 ]
  chorus skip end >/dev/null
  run chorus check f
  [ "$status" -eq 1 ]
}

@test "the cache: built once, read after; found again when a space.yml or chorus.yml changes" {
  governed
  chorus check repo/f >/dev/null || true
  [ -f .cache/chorus/projects.tsv ]
  # read, not rebuilt: yq is not needed
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho yq-ran >> "%s/yq.log"; exit 1\n' "$BATS_TEST_TMPDIR" > "$BATS_TEST_TMPDIR/bin/yq"
  chmod +x "$BATS_TEST_TMPDIR/bin/yq"
  run chorus check repo/f
  [ "$status" -eq 1 ]
  [ ! -f "$BATS_TEST_TMPDIR/yq.log" ]
  rm "$BATS_TEST_TMPDIR/bin/yq"
  # the level changed: rebuilt (the cache made older, so the test does not hang on mtime resolution)
  touch -t 200001010000 .cache/dsm/stores.tsv
  project anfs "source: {path: ~/docs}\nrepos: [~/repo]\nlevel: warn\n"
  run chorus check repo/f
  [ "$status" -eq 0 ] && [[ "$output" == "chorus: warning:"* ]]
  # the store removed (its space's role: docs gone): not governed
  unstore
  run chorus check repo/f
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "the cache: found again when what it was found from changes (stats only, no wsm or anfs while fresh)" {
  governed
  chorus check repo/f >/dev/null || true
  # fresh: neither list is asked for (a wsm and an anfs that only say they ran)
  mv "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/bin.stubs"
  mkdir "$BATS_TEST_TMPDIR/bin"
  for c in wsm anfs; do
    printf '#!/bin/sh\necho %s >> "%s/lists.log"; exit 1\n' "$c" "$BATS_TEST_TMPDIR" > "$BATS_TEST_TMPDIR/bin/$c"
    chmod +x "$BATS_TEST_TMPDIR/bin/$c"
  done
  run chorus check repo/f
  [ "$status" -eq 1 ]
  [ ! -f "$BATS_TEST_TMPDIR/lists.log" ]
  rm -r "$BATS_TEST_TMPDIR/bin"
  mv "$BATS_TEST_TMPDIR/bin.stubs" "$BATS_TEST_TMPDIR/bin"
  # an organisation added (anfs organization add writes the machine's list): found again
  touch -t 200001010000 .cache/dsm/stores.tsv
  mkdir -p .config/anfs && printf 'organizations: {}\n' > .config/anfs/organizations.yml
  run chorus check repo/f
  [ "$status" -eq 1 ]
  grep -q '^#w .*/.config/anfs/organizations.yml$' .cache/dsm/stores.tsv
  # a space's repository cloned: its space's directory changes, found again; a new clone with a
  # chorus.yml is a project
  mkdir -p spaces/acme
  repo spaces/acme/docs
  printf 'name: acme\nrepos: [acme/code]\n' > spaces/acme/docs/chorus.yml
  repo spaces/acme/code
  jq --arg h "$HOME" '. + [{repository: "acme/docs", space: "acme", path: "docs", dir: ($h + "/spaces/acme/docs")},
    {repository: "acme/code", space: "acme", path: "code", dir: ($h + "/spaces/acme/code")}]' "$STUB/wsm.json" > "$STUB/w" && mv "$STUB/w" "$STUB/wsm.json"
  touch -t 200001010000 .cache/dsm/stores.tsv
  touch spaces
  run chorus check spaces/acme/code/f --json
  [ "$(jf "$output" .project)" = acme ]
  [ "$(jf "$output" .verdict)" = block ]
  grep -q "^#w $HOME/spaces/acme/docs/chorus.yml$" .cache/dsm/stores.tsv
  # its chorus.yml changed (a git pull): found again
  touch -t 200001010000 .cache/dsm/stores.tsv
  printf 'name: acme\nlevel: warn\nrepos: [acme/code]\n' > spaces/acme/docs/chorus.yml
  run chorus check spaces/acme/code/f --json
  [ "$(jf "$output" .verdict)" = warn ]
}

@test "usage: a path is required" {
  run chorus check
  [ "$status" -eq 64 ]
}

# bats test_tags=slow
@test "timing: check of a governed path is under 50 ms (best of 5, after a warm run)" {
  governed
  chorus check repo/f >/dev/null || true
  local best=999999 i s e ms
  for i in 1 2 3 4 5; do
    s=${EPOCHREALTIME/./}
    chorus check --json repo/f >/dev/null || true
    e=${EPOCHREALTIME/./}
    (( e - s >= best )) || best=$(( e - s ))
  done
  ms=$(( best / 1000 ))
  echo "# chorus check, a governed path: ${ms} ms (best of 5)" >&3
  [ "$ms" -lt 50 ]
}
