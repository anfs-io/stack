#!/usr/bin/env bats
# chorus project: the projects chorus finds (anfs-daqw), each defined by its docs repo's
# chorus.yml, among the repositories anfs knows (stub anfs src ls, stub wsm repo list); the cache
# check and brief read; the level per machine; add, remove and import, the writers of the file.
# Run: bats packages/chorus/tests/project.bats </dev/null

load helper
bats_require_minimum_version 1.5.0
setup() { chorus_setup; }

# A space acme, installed: its docs (a chorus source, format 2: an item), runtime (cloned), events
# (not cloned); sources core and stack. acme's chorus.yml: <yaml, \n-escaped>
acme() {
  repo core && src core core
  repo stack && src stack stack
  repo spaces/acme/docs && wsm_repo acme/docs spaces/acme/docs
  repo spaces/acme/runtime && wsm_repo acme/runtime spaces/acme/runtime
  wsm_repo acme/events -
  file spaces/acme/docs/items/acme-7k3q-first.md '---\ntype: item\nid: acme-7k3q\ntitle: First\nkind: plan\nstate: ready\n---\n'
  git -C spaces/acme/docs add -A && git -C spaces/acme/docs commit -q -m items
  file spaces/acme/docs/chorus.yml "${1:-name: acme\nrepos: [core, acme/runtime]\n}"
}

@test "found, not registered: no ~/.config/chorus/projects; a repo anfs knows with chorus.yml is a project's source" {
  acme 'name: acme\nprefix: ac\nlevel: warn\nrepos:\n  - core\n  - acme/runtime\nreport:\n  repos: [stack]\n'
  [ ! -e .config/chorus ]
  run chorus project list
  [ "$status" -eq 0 ]
  [ "$output" = "acme"$'\t'"warn"$'\t'"~/spaces/acme/docs"$'\t'"~/core ~/spaces/acme/runtime" ]
  run chorus project ls --json
  [ "$(jf "$output" '.[0].source_id')" = acme/docs ]
  [ "$(jf "$output" '.[0].prefix')" = ac ]
  [ "$(jf "$output" '.[0].file')" = "$HOME/spaces/acme/docs/chorus.yml" ]
  [ "$(jf "$output" '.[0].ids | join(",")')" = "core,acme/runtime" ]
  [ "$(jf "$output" '.[0].repos | join(",")')" = "$HOME/core,$HOME/spaces/acme/runtime" ]
  run chorus project show acme
  [ "$status" -eq 0 ]
  [ "$output" = "Name: acme
File: ~/spaces/acme/docs/chorus.yml
Level: warn
Prefix: ac
Source id: acme/docs
Source: ~/spaces/acme/docs
Source type: chorus

Repos:
  - core  (~/core)
  - acme/runtime  (~/spaces/acme/runtime)

Reported:
  - stack  (~/stack)" ]
  run chorus project show --repo acme/docs --json
  [ "$(jf "$output" '[keys_unsorted[]] | join(",")')" = "project,file,level,level_from,prefix,source,repos,report_repos,unresolved,planned,priorities,adr" ]
  [ "$(jf "$output" '.repos[0] | [.id, .path, .common] | join(",")')" = "core,$HOME/core,$HOME/core/.git" ]
  [ "$(jf "$output" '.source.id')" = acme/docs ]
  [ "$(jf "$output" '.level_from')" = file ]
  [ "$(jf "$output" '.report_repos[0].path')" = "$HOME/stack" ]
  # the guard and the brief, from it
  run chorus check core/f
  [ "$status" -eq 0 ] && [[ "$output" == "chorus: warning: ~/core/f is on the default branch (main) of a repo project acme governs"* ]]
  run chorus brief spaces/acme/runtime
  [ "${lines[0]}" = "chorus: this is project acme, which chorus manages (level warn)." ]
  # the prefix is the file's: a new item's id
  run chorus new item --repo acme/docs Second one
  [[ "$output" == *"items/ac-"* ]]
}

@test "acceptance: a space with a format 2 docs repo and stub wsm and anfs: brief, the guard, report facts, list and show all find it" {
  acme 'name: acme\nrepos: [core, acme/runtime]\nreport: {repos: [stack]}\n'
  [ ! -e .config/chorus/projects ]
  run chorus brief core
  [[ "$output" == *"this is project acme"*"(chorus format 2): ~/spaces/acme/docs"* ]]
  run chorus check --json spaces/acme/runtime/f
  [ "$status" -eq 1 ] && [ "$(jf "$output" .project)" = acme ] && [ "$(jf "$output" .verdict)" = block ]
  # the source is not governed unless it names itself
  run chorus check --json spaces/acme/docs/x.md
  [ "$(jf "$output" .verdict)" = "not governed" ]
  run chorus list --repo acme/docs
  [[ "$output" == "acme-7k3q"* ]]
  cd spaces/acme/docs
  run chorus show acme-7k3q
  [ "$status" -eq 0 ] && [[ "$output" == *"First"* ]]
  run chorus report facts --project acme --since 1d --json
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '[.sources[].repo] | sort | join(",")')" = "core,docs,runtime,stack" ]
  [ "$(jf "$output" '.sources[] | select(.repo == "stack") | .governed')" = false ]
  run chorus lint
  [ "$status" -eq 0 ]
}

@test "an id that names no repo: a lint error naming it, a warning elsewhere; one not cloned here a lint warning; the rest governed" {
  acme 'name: acme\nrepos:\n  - core\n  - nope\n  - acme/nope\n  - acme/events\n  - ~/stack\nreport: {repos: [gone]}\n'
  run chorus lint --repo acme/docs
  [ "$status" -eq 1 ]
  [[ "$output" == *"chorus.yml"$'\t'"4"$'\t'"project"$'\t'"error"$'\t'"nope: no such source (anfs src ls)"* ]]
  [[ "$output" == *"chorus.yml"$'\t'"5"$'\t'"project"$'\t'"error"$'\t'"acme/nope: no such wsm repository (wsm repo list)"* ]]
  [[ "$output" == *$'\t'"project"$'\t'"warning"$'\t'"acme/events: not cloned here (wsm repo install acme/events)"* ]]
  [[ "$output" == *$'\t'"project"$'\t'"error"$'\t'"~/stack: a path, not an id"* ]]
  [[ "$output" == *$'\t'"project"$'\t'"error"$'\t'"gone: report.repos: no such source (anfs src ls)"* ]]
  run chorus project list
  [ "$status" -eq 0 ]
  [[ "$output" == *"project acme: nope: no such source (anfs src ls) (chorus lint)"* ]]
  [[ "$output" == *"project acme: acme/nope: no such wsm repository"* ]]
  [[ "$output" != *"acme/events"* ]]
  [[ "$output" == *"acme"$'\t'"block"$'\t'"~/spaces/acme/docs"$'\t'"~/core" ]]
  run --separate-stderr chorus project show acme --json
  [ "$(jf "$output" '[.unresolved[] | .id + "=" + .severity] | join(",")')" = "nope=error,acme/nope=error,acme/events=warning,~/stack=error,gone=error" ]
  # check says nothing of it; the brief names them
  run chorus check core/f
  [ "$status" -eq 1 ] && [[ "$output" != *nope* ]]
  run chorus brief core
  [[ "$output" == *"- Named in its chorus.yml, not governed here: nope (no such source (anfs src ls)); acme/nope ("*"acme/events (not cloned here"* ]]
  # cloned later: governed (the space's directory changed)
  repo spaces/acme/events
  jq --arg h "$HOME" 'map(if .repository == "acme/events" then .dir = ($h + "/spaces/acme/events") | .status = "clean" else . end)' "$STUB/wsm.json" > "$STUB/w" && mv "$STUB/w" "$STUB/wsm.json"
  run chorus check spaces/acme/events/f --json
  [ "$(jf "$output" .verdict)" = block ]
}

@test "a chorus.yml that cannot be read is a warning naming it, and is skipped; the others still count; lint says it" {
  acme
  local n=0 y
  for y in 'name: [\n' '- a\n- b\n' 'repos: [core]\n' 'name: lvl\nlevel: strict\n' 'name: pfx\nprefix: Bad-1\n' \
           'name: items\nrepos: [{a: 1}]\n' 'name: dup\n' 'name: ../x\n' 'name: dup\n'; do
    n=$(( n + 1 ))
    mkdir -p "bad$n" && printf '%b' "$y" > "bad$n/chorus.yml" && src "bad$n" "bad$n"
  done
  run chorus project list
  [ "$status" -eq 0 ]
  [[ "$output" == *"~/bad1/chorus.yml: not YAML; the project is skipped"* ]]
  [[ "$output" == *"~/bad2/chorus.yml: not a map (name:, repos:, level:)"* ]]
  [[ "$output" == *"~/bad3/chorus.yml: name: missing"* ]]
  [[ "$output" == *"~/bad4/chorus.yml: level: strict is not block, warn or off"* ]]
  [[ "$output" == *"~/bad5/chorus.yml: prefix: not an id prefix"* ]]
  [[ "$output" == *"~/bad6/chorus.yml: repos: an item is not an id"* ]]
  [[ "$output" == *"~/bad9/chorus.yml: the name dup is ~/bad7/chorus.yml's too"* ]]
  [[ "$output" == *"~/bad8/chorus.yml: name: not a plain name"* ]]
  [[ "$output" == *"acme"$'\t'"block"* ]]
  # never a block of everything: check still answers for the good project
  run chorus check core/f
  [ "$status" -eq 1 ]
  run chorus lint bad4
  [ "$status" -eq 1 ] && [[ "$output" == *"chorus.yml"$'\t'"0"$'\t'"project"$'\t'"error"$'\t'"level: strict is not block, warn or off: the project is skipped"* ]]
  # a chorus.yml in a repo anfs does not list: lint warns, no project is found from it
  mkdir loose && printf 'name: loose\n' > loose/chorus.yml
  run chorus lint loose
  [[ "$output" == *"this repo is not one anfs knows here"* ]]
}

@test "the level on this machine: CHORUS_LEVEL, for every project or for one; config set writes it; off lets changes through" {
  acme
  mkdir -p .config/chorus && ln -s "$PKG/home/.config/chorus/chorus.env" .config/chorus/chorus.env
  run chorus config set CHORUS_LEVEL=acme=warn
  [ "$status" -eq 0 ]
  grep -q "CHORUS_LEVEL=acme=warn" .config/chorus/chorus.local.env
  run chorus check core/f --json
  [ "$(jf "$output" .verdict)" = warn ] && [ "$(jf "$output" .level)" = warn ]
  run chorus project show acme --json
  [ "$(jf "$output" .level)" = warn ] && [ "$(jf "$output" .level_from)" = CHORUS_LEVEL ]
  run chorus project show acme
  [[ "$output" == *"Level: warn (this machine's CHORUS_LEVEL; the file's: block)"* ]]
  # another project's word does not apply; a bare level is every project's; one's wins over it
  CHORUS_LEVEL="other=warn" run chorus check core/f --json
  [ "$(jf "$output" .verdict)" = block ]
  CHORUS_LEVEL="warn, acme=block" run chorus check core/f --json
  [ "$(jf "$output" .verdict)" = block ]
  CHORUS_LEVEL=off run chorus check core/f --json
  [ "$status" -eq 0 ] && [ "$(jf "$output" .verdict)" = allowed ] && [[ "$(jf "$output" .reason)" == *"guard is off here (level off)"* ]]
  CHORUS_LEVEL=off run chorus brief core
  [[ "$output" == *"(level off)"* && "$output" == *"is not checked here (level off)"* ]]
  CHORUS_LEVEL=strict run chorus project list
  [[ "$output" == *"CHORUS_LEVEL: strict is not <level> or <project>=<level>"* ]]
}

@test "add writes chorus.yml in its source, repos by id; refuses an unknown id, a bad name or level; exists is 73; remove deletes it" {
  repo core && src core core
  repo spaces/acme/docs && wsm_repo acme/docs spaces/acme/docs
  wsm_repo acme/later -
  run chorus project add acme --source acme/docs --repo core --repo acme/later --level warn --prefix ac
  [ "$status" -eq 0 ]
  [[ "$output" == *"acme/later: not cloned here (wsm repo install acme/later): written anyway"* ]]
  [[ "$output" == *"chorus: project acme written (~/spaces/acme/docs/chorus.yml); commit it in that repo"* ]]
  run cat spaces/acme/docs/chorus.yml
  [[ "$output" == *$'name: acme\nprefix: ac\nlevel: warn\nrepos:\n  - core\n  - acme/later'* ]]
  [ ! -e .config/chorus/projects ]
  run chorus project show acme --json
  [ "$(jf "$output" .level)" = warn ]
  # the source by its directory (the current one by default)
  repo spaces/acme/other && wsm_repo acme/other spaces/acme/other
  cd spaces/acme/other
  run chorus project add other --repo core
  [ "$status" -eq 0 ] && [ -f chorus.yml ]
  cd "$HOME"
  run chorus project add x --source acme/docs
  [ "$status" -eq 73 ] && [[ "$output" == *"the repo defines a project already"* ]]
  run chorus project add y --source acme/nope
  [ "$status" -eq 1 ] && [[ "$output" == *"acme/nope: no such wsm repository"* ]]
  run chorus project add y --source core --repo nope
  [ "$status" -eq 1 ] && [[ "$output" == *"--repo nope: no such source (anfs src ls)"* ]]
  [ ! -e core/chorus.yml ]
  run chorus project add ../x --source core
  [ "$status" -eq 64 ]
  run chorus project add y --source core --level strict
  [ "$status" -eq 64 ] && [[ "$output" == *"--level: block, warn or off"* ]]
  mkdir plain
  run chorus project add y --source plain
  [ "$status" -eq 1 ] && [[ "$output" == *"not a repository anfs knows here"* ]]
  # remove: asks; deletes the file only
  run chorus project remove acme
  [ "$status" -eq 77 ] && [ -f spaces/acme/docs/chorus.yml ]
  run chorus project rm acme -y
  [ "$status" -eq 0 ] && [[ "$output" == *"project acme removed"* ]]
  [ ! -e spaces/acme/docs/chorus.yml ] && [ -d spaces/acme/docs/.git ]
  run chorus project show acme
  [ "$status" -eq 1 ]
}

@test "import: the old file written as its source's chorus.yml, each path an id; a path with none refused, named; the old file removed on -y" {
  repo core && src core core
  repo stack && src stack stack
  repo spaces/acme/docs && wsm_repo acme/docs spaces/acme/docs
  repo spaces/acme/runtime && wsm_repo acme/runtime spaces/acme/runtime
  mkdir -p .config/chorus/projects
  printf 'source: {type: chorus, path: "~/spaces/acme/docs"}\nrepos:\n  - "~/core"\n  - %s/spaces/acme/runtime\n  - ~/nowhere\n  - ~/plain\nlevel: warn\nprefix: ac\nreport:\n  repos: ["~/stack"]\n' "$HOME" > .config/chorus/projects/acme.yml
  mkdir plain
  # the old file is no longer read: a warning says what to run
  run chorus project list
  [[ "$output" == *"~/.config/chorus/projects/acme.yml is no longer read"*"chorus project import acme"* ]]
  run chorus project import acme -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"no id for ~/nowhere, ~/plain"* ]]
  [ ! -e spaces/acme/docs/chorus.yml ] && [ -f .config/chorus/projects/acme.yml ]
  printf 'source: {type: chorus, path: "~/spaces/acme/docs"}\nrepos:\n  - "~/core"\n  - %s/spaces/acme/runtime\nlevel: warn\nprefix: ac\nreport:\n  repos: ["~/stack"]\n' "$HOME" > .config/chorus/projects/acme.yml
  # --keep: written, kept
  run chorus project import acme --keep
  [ "$status" -eq 0 ]
  [[ "$output" == *"~/spaces/acme/docs/chorus.yml"*"written"* ]]
  [[ "$output" == *"git -C ~/spaces/acme/docs add chorus.yml"* ]]
  [[ "$output" == *"acme.yml kept (no longer read): chorus project import acme -y removes it"* ]]
  [ -f .config/chorus/projects/acme.yml ]
  run cat spaces/acme/docs/chorus.yml
  [[ "$output" == *$'name: acme\nprefix: ac\nlevel: warn\nrepos:\n  - core\n  - acme/runtime\nreport:\n  repos:\n    - stack'* ]]
  run chorus project show acme --json
  [ "$(jf "$output" '.repos | length')" = 2 ] && [ "$(jf "$output" .report_repos[0].id)" = stack ]
  # no terminal, no -y: refused, kept
  run chorus project import acme
  [ "$status" -eq 77 ] && [ -f .config/chorus/projects/acme.yml ]
  # -y: unchanged, the old file and its empty directory removed
  run chorus project import acme -y
  [ "$status" -eq 0 ]
  [[ "$output" == *"unchanged"* && "$output" == *"acme.yml removed"* ]]
  [ ! -e .config/chorus/projects ]
  run chorus project import acme -y
  [ "$status" -eq 1 ]
  # a chorus.yml that says otherwise: 73, --force replaces it
  mkdir -p .config/chorus/projects
  printf 'source: {path: ~/spaces/acme/docs}\nrepos: [~/core]\n' > .config/chorus/projects/acme.yml
  run chorus project import acme --keep
  [ "$status" -eq 73 ] && [[ "$output" == *"says otherwise"* ]]
  run chorus project import acme --keep --force
  [ "$status" -eq 0 ] && grep -qx 'level: block' spaces/acme/docs/chorus.yml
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
  # and no wsm, no anfs at all
  rm "$BATS_TEST_TMPDIR/bin/wsm" "$BATS_TEST_TMPDIR/bin/anfs"
  rm -rf .cache
  run chorus project list
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "completion offers the projects' names" {
  governed
  repo other
  project other "source: {path: ~/other}\n"
  run chorus __complete project show ""
  [[ "$output" == *anfs* && "$output" == *other* ]]
}
