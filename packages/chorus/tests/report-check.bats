#!/usr/bin/env bats
# chorus report check: the summary and direction name no internals; what a report names is in the
# facts; direction: no percentages, every milestone. Run: bats packages/chorus/tests/report-check.bats </dev/null

load helper
setup() { chorus_setup; report_fixture; }

PERIOD="**Period: 15 Dec 2026, 00:00 → 15 Dec 2026, 06:00 (+08)**"

# A report file in ~/docs/reports: <name> <body, \n-escaped>
report() {
  mkdir -p "$HOME/docs/reports"
  printf '# R\n\n%s\n\n%b' "$PERIOD" "$2" > "$HOME/docs/reports/$1"
}

sha() { git -C "$HOME/core" log -1 --format=%h --grep "$1"; }

@test "tech: commits, versions and plans of the facts pass; others do not" {
  report 2026-12-15T0600-tech.md "## Done\n\n- cli/09 (core $(sha 'cli/09'); anfs 0.2.0)\n"
  run chorus report check reports/2026-12-15T0600-tech.md
  [ "$status" -eq 0 ] && [ -z "$output" ]
  report 2026-12-15T0600-tech.md "## Done\n\n- cli/07 (core 1234abc; anfs 0.3.0), \`~/x\` is fine here\n"
  run chorus report check reports/2026-12-15T0600-tech.md
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "$(printf 'commit\t1234abc is no commit of the period')" ]
  [ "${lines[1]}" = "$(printf 'version\t0.3.0 is in no fact')" ]
  [ "${lines[2]}" = "$(printf 'plan\tcli/07 is in no fact')" ]
  [ "${#lines[@]}" -eq 3 ]
}

@test "tech: an item by its id or by an old name (aka) of the facts passes; an unknown id does not" {
  report 2026-12-15T0600-tech.md "## Open\n\n- cli/10, anfs-10nx; anfs-09ac done\n"
  run chorus report check reports/2026-12-15T0600-tech.md
  [ "$status" -eq 0 ] && [ -z "$output" ]
  report 2026-12-15T0600-tech.md "## Open\n\n- anfs-zz99\n"
  run chorus report check reports/2026-12-15T0600-tech.md
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'item\tanfs-zz99 is in no fact')" ]
}

@test "a commit before the period is not one of it" {
  report 2026-12-15T0600-tech.md "## Done\n\n- $(sha 'old:')\n"
  run chorus report check reports/2026-12-15T0600-tech.md
  [ "$status" -eq 1 ]
}

@test "summary: no code, path, address, host, commit, version, plan or tool name" {
  report 2026-12-15T0600-summary.md "## Highlights\n\n- Plain words: Bitwarden and 1Password work; core tools, the docs.\n"
  run chorus report check reports/2026-12-15T0600-summary.md
  [ "$status" -eq 0 ] && [ -z "$output" ]
  report 2026-12-15T0600-summary.md "## Highlights\n\n- \`ppm\` in ~/x/y and units/cli.md, at 10.0.0.5, https://x.example, nas.local, on testhost.\n- anfs 0.2.0 and cli/09 in $(sha 'cli/09').\n"
  run chorus --json report check reports/2026-12-15T0600-summary.md
  [ "$status" -eq 1 ]
  d=$(jq -r 'map(.detail) | join("|")' <<< "$output")
  for want in 'code: `ppm`' 'path: ~/x/y' 'path: units/cli.md' 'address: 10.0.0.5' 'address: https://x.example,' \
              'host: nas.local' 'commit: ' 'version: 0.2.0' 'plan: cli/09' 'tool or host: anfs' 'tool or host: testhost'; do
    [[ "$d" == *"$want"* ]] || { echo "missing: $want in $d"; return 1; }
  done
}

@test "direction: no percentages, every milestone named" {
  report 2026-12-15T0600-direction.md "## Milestones\n\n- **M1 One toolkit**: nearly done.\n"
  run chorus report check reports/2026-12-15T0600-direction.md
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'milestone\tM2 is not named')" ]
  report 2026-12-15T0600-direction.md "## Milestones\n\n- **M1**: 80% done.\n- **M2**: not started.\n"
  run chorus report check reports/2026-12-15T0600-direction.md
  [ "$output" = "$(printf 'percent\t80%%: a milestone is measured by its criteria, in words')" ]
}

@test "the period: the state's record of the file, else its Period line; not a report: 1" {
  report 2026-12-15T0600-tech.md "## Done\n\n- $(sha 'cli/09')\n"
  # a Period line with a note after it, as the samples have
  sed -i.bak 's/(+08)\*\*/(+08)** · the first report/' "$HOME/docs/reports/2026-12-15T0600-tech.md"
  run chorus report check reports/2026-12-15T0600-tech.md
  [ "$status" -eq 0 ]
  printf '# x\n' > "$HOME/docs/reports/notes.md"
  run chorus report check reports/notes.md
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a report"* ]]
  run chorus report check reports/none-tech.md
  [ "$status" -eq 1 ]
}
