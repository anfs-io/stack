#!/usr/bin/env bats
# chorus's records verbs are dsm's (anfs/dsm; its tests are core's): chorus <verb> execs dsm,
# the same output, a note on stderr only with -v; chorus lint is dsm's and the guard's; the options
# every tool takes. The fixture is store acme's (prefix acme), not anfs's.
# Run: bats packages/chorus/tests/chorus.bats </dev/null

load helper
bats_require_minimum_version 1.5.0

# item <id-slug> <front matter lines, \n-escaped> [body]: items/<id-slug>.md in ~/docs
item() { file "docs/items/$1.md" "---\ntype: item\n$2---\n\n${3:-}"; }

setup() {
  chorus_setup
  git init -q -b main "$HOME/docs"
  file docs/units/alpha.md "---\ntype: unit\nid: alpha\nobjective: The first unit\nstate: active\n---\n\n# Alpha\n\n## Decisions\n\n### D1. A thing\n\n*Decided 2026-12-15 by human:person.*\n"
  file docs/units/beta.md "---\ntype: unit\nid: beta\nobjective: \"The second: quoted\"\nstate: idea\n---\n\n# Beta\n"
  item acme-k3q7-build-the-one "id: acme-k3q7\ntitle: Build the one\nkind: plan\nstate: ready\nunit: alpha\naka: [alpha/01]\ncreated: 2026-12-01\n" "# One\n\nSee [two](acme-x9z2-two.md).\n"
  item acme-x9z2-two "id: acme-x9z2\ntitle: \"Two: quoted\"\nkind: bug\nstate: draft\nunit: alpha\nafter: [acme-k3q7]\nneeds: person\n" "**Needs the person:** a key.\n"
  item acme-d0n3-old "id: acme-d0n3\ntitle: Old\nkind: idea\nstate: done\nunit: beta\n"
  file docs/items/acme-k3q7-build-the-one.log.md "## 2026-12-15\n\nStarted.\n"
  git -C "$HOME/docs" add -A && git -C "$HOME/docs" commit -qm init
  project acme "source: {type: docs, path: ~/docs}\nrepos: []\nprefix: acme\n"
  cd "$HOME/docs"
  chorus units sync >/dev/null
  git -C "$HOME/docs" commit -qam sync
}

@test "the records verbs exec dsm: the same output; -v notes it on stderr; help of one is dsm's" {
  run --separate-stderr chorus ls --json
  [ "$status" -eq 0 ]
  [ "$output" = "$(dsm ls --json)" ]
  [ -z "$stderr" ]
  run --separate-stderr chorus -v show acme-k3q7
  [ "$status" -eq 0 ]
  [[ "$output" == *"Build the one"* ]]
  [[ "$stderr" == *"chorus show is dsm show now"* ]]
  run chorus --json list --state ready
  [ "$(jf "$output" 'map(.id) | join(" ")')" = acme-k3q7 ]
  run chorus help documents
  [[ "$output" == *"FORMAT.md"* ]]
  run chorus help list
  [[ "$output" == *"dsm list"* ]]
  # chorus's settings carried to dsm: its ui's address
  CHORUS_UI_URL=http://ui.test run chorus show acme-k3q7 --url
  [[ "$output" == "http://ui.test/"* ]]
  # no dsm here: says what to install
  rm "$HOME/.local/bin/dsm"
  run chorus ls
  [ "$status" -eq 69 ]
  [[ "$output" == *"ppm install anfs/dsm"* ]]
}

@test "lint: dsm's findings and the guard's" {
  run chorus lint
  [ "$status" -eq 0 ]
  printf 'level: warn\nreport:\n  repos: [nope]\n' > chorus.yml
  run chorus lint
  [ "$status" -eq 2 ]   # warnings only
  [[ "$output" == *"chorus.yml"*"level: is deprecated"* ]]
  # report.repos: chorus's reports' until reports were rsm's, read by nothing now
  [[ "$output" == *"chorus.yml"$'\t'"2"$'\t'"project"$'\t'"warning"$'\t'"read by nothing now: reports are rsm's"* ]]
  # dsm lint has none of the guard's
  run dsm lint
  [[ "$output" != *"level: is deprecated"* ]]
}

@test "the options every tool takes: help, --version, an unknown option or command" {
  run chorus help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Commands:"*"check"*"brief"* ]]
  [[ "$output" == *"-d, --debug"* ]]
  [[ "$output" == *"chorus help stores"* ]]
  run chorus help stores
  [[ "$output" == *"guard.except"* ]]
  run chorus --version
  [[ "$output" == "chorus "[0-9]* ]]
  run chorus check --bogus
  [ "$status" -eq 64 ]
  [[ "$output" == *"unknown option '--bogus'"* ]]
  run chorus nope
  [ "$status" -eq 64 ]
}
