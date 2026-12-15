#!/usr/bin/env bats
# chorus's help: a command's summary is one line; its details, after a blank line, are what -h
# leaves out and --help prints (lib/anfs/cli.sh). Run: bats packages/chorus/tests/help.bats </dev/null

load helper
setup() { chorus_setup; }

@test "every multi-line summary has a blank line after its first line, under 72 characters" {
  run bash -c '"$0" __summaries | tr "\0" "\36"' "$CHORUS"
  [ "$status" -eq 0 ]
  bad=$(printf '%s' "$output" | awk 'BEGIN { RS = "\036" } { n = split($0, l, "\n"); s = l[1]; sub(/^[^\t]*\t/, "", s)
    if (length(s) >= 72 || (n > 1 && l[2] != "")) print s }')
  [ -z "$bad" ] || { echo "$bad"; return 1; }
}

@test "the older commands keep their details in --help" {
  run chorus check --help
  [[ "$output" == *"Prints one line per finding"* ]]
  run chorus brief --help
  [[ "$output" == *"The project, its source and level"* ]]
  run chorus skip new --help
  [[ "$output" == *"never an agent's: refused when CHORUS_AGENT is set (77)"* ]]
  run chorus hooks status --help
  [[ "$output" == *"STATUS is the adapter's state"* ]]
  run chorus project list --help
  [[ "$output" == *"A project file that cannot be read is a warning"* ]]
  run chorus project add --help
  [[ "$output" == *"Paths are made absolute"* ]]
  run chorus project show --help
  [[ "$output" == *"by which its worktrees are matched"* ]]
  run chorus skip list --help
  [[ "$output" == *"STATUS is live, ended"* ]]
}
