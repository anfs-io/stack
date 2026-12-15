#!/usr/bin/env bats
# chorus report direction: its facts trimmed to the milestones (units and plans they name, their
# status and changes, commits counted, ROADMAP ticks, the person's decisions, DELIVERABLE.md's
# changes), and a run with a stub narrative (no model). Run:
# bats packages/chorus/tests/report-direction.bats </dev/null

load helper

setup() {
  chorus_setup; report_fixture
  # more of the period: a plan of machines carried out, a commit to a package named after a unit,
  # a decision not the person's, a change to DELIVERABLE.md's text
  commit_at docs 12000 "machines: units" \
    units/machines.md '---\ntype: unit\nid: machines\nobjective: machines\nstate: active\n---\n\n# machines\n' \
    items/anfs-m01f-files.md '---\ntype: item\nid: anfs-m01f\ntitle: Machine files\nkind: plan\nstate: draft\nunit: machines\naka: [machines/01]\n---\n\n# 01\n' \
    units/other.md '---\ntype: unit\nid: other\nobjective: other\nstate: idea\n---\n\n### D3. A choice\n\n*Decided 2026-12-15 by claude-code.*\n'
  commit_at docs 14000 "machines/01: done" \
    items/anfs-m01f-files.md '---\ntype: item\nid: anfs-m01f\ntitle: Machine files\nkind: plan\nstate: done\nunit: machines\naka: [machines/01]\n---\n\n# 01\n\n## Log\n\n### 2026-12-15\n\nDone.\n' \
    DELIVERABLE.md '# The deliverable\n\n| # | Milestone | Done when | Status |\n|---|---|---|---|\n| M1 | **One toolkit** | every tool passes; cli | **Nearly done.** cli/09 done |\n| M2 | **Machines** | machines from repos; `cli vm` gone | **Started.** machines/01 done |\n\nNew line.\n'
  commit_at core 15000 "machines: a fix" packages/machines/x.sh 'x\n'
  commit_at core 15100 "other work" packages/other/x.sh 'x\n'
}

dfacts() { chorus report facts direction --json --since "2026-12-15 00:00 +08"; }

@test "direction's facts: no commit list, versions, branches, events or documents" {
  run dfacts
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '.kind')" = direction ]
  [ "$(jf "$output" '[has("versions"), has("branches"), has("groups"), has("docs")] | any')" = false ]
  [ "$(jf "$output" '.commits | type')" = object ]
  [ "$(jf "$output" '.events')" = 1 ]   # counted only (the other is before the period)
  [[ "$output" != *"actions speak JSON"* ]]   # no subject
}

@test "per milestone: the units and plans it names, their status, what moved, commits counted" {
  run dfacts
  [ "$(jf "$output" '.milestones | map(.id) | join(" ")')" = "M1 M2" ]
  [ "$(jf "$output" '.milestones[0].units | map(.unit) | join(" ")')" = cli ]
  [ "$(jf "$output" '.milestones[0].plans[0] | "\(.plan) \(.id) \(.status) \(.log)"')" = "cli/09 anfs-09ac done written" ]
  [ "$(jf "$output" '.milestones[0].moved.status_changes | map("\(.id) \(.from) \(.to)") | join(" ")')" = "anfs-09ac draft done" ]
  [ "$(jf "$output" '.milestones[0].moved.commits')" = 2 ]   # core's cli/09 commit and the docs'
  # M2 names machines/01 (a plan) and machines (a unit); `cli vm` in backticks names no unit
  [ "$(jf "$output" '.milestones[1].units | map(.unit) | join(" ")')" = machines ]
  [ "$(jf "$output" '.milestones[1].plans[0] | "\(.plan) \(.status) \(.log)"')" = "machines/01 done written" ]
  [ "$(jf "$output" '.milestones[1].moved.commits_by_area | to_entries | map("\(.key)=\(.value)") | join(" ")')" = "anfs-m01f=2 machines=1" ]   # the docs' item, core's package
  [ "$(jf "$output" '.milestones[1].was')" = '**Not started.**' ]
  [ "$(jf "$output" '.milestones[1].changed')" = true ]
}

@test "a plan a milestone names that does not exist is said so; a range is each plan" {
  file docs/DELIVERABLE.md '| # | Milestone | Done when | Status |\n|---|---|---|---|\n| M1 | **One toolkit** | x | cli/08-10 |\n'
  git -C "$HOME/docs" commit -qam range --date="@$(( T0 + 16000 )) +0800"
  GIT_COMMITTER_DATE="@$(( T0 + 16000 )) +0800" git -C "$HOME/docs" commit -q --amend --no-edit
  run dfacts
  [ "$(jf "$output" '.milestones[0].plans | map("\(.plan):\(if .exists == false then "none" else "y" end)") | join(" ")')" = "cli/08:none cli/09:y cli/10:y" ]
}

@test "commits outside every milestone, and those with no unit, are counted apart" {
  run dfacts
  [ "$(jf "$output" '.commits.total')" = 7 ]
  [ "$(jf "$output" '.commits.outside_milestones | to_entries | map("\(.key)=\(.value)") | join(" ")')" = "other=1" ]   # its package
  [ "$(jf "$output" '.commits.ungrouped')" = 1 ]   # "a fix with no plan"
}

@test "ROADMAP ticks, the person's decisions only, DELIVERABLE.md's changes, waits, identifiers" {
  run dfacts
  [ "$(jf "$output" '.roadmap_ticked[0]')" = '- [x] `cli/09`: actions (done 2026-12-15)' ]
  [ "$(jf "$output" '.decisions | map(.text) | join("|")')" = "" ]   # D1 and D3 are by-lines, not "(the person"
  [ "$(jf "$output" '.deliverable.in_period')" = changed ]
  [[ "$(jf "$output" '.deliverable.changes | map(.sign + .text) | join("|")')" == *"+| M2 | **Machines**"* ]]
  [ "$(jf "$output" '.waits[0].entry')" = "Push the repos" ]
  [ "$(jf "$output" '.identifiers | index("core") != null and index("anfs") != null and index("home") != null')" = true ]
}

@test "as text for a person" {
  run chorus report facts direction --since "2026-12-15 00:00 +08"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Project: anfs (direction)"* ]]
  [[ "$output" == *"  M2 Machines: **Started.** machines/01 done (was: **Not started.**)"* ]]
  [[ "$output" == *"    machines/01: done; log written"* ]]
  [[ "$output" == *"Commits: 7; outside the milestones: other 1; ungrouped 1"* ]]
}

@test "a direction report: the prompt has the trimmed facts; written and checked" {
  narrative "## Where we are\n\nOne toolkit is nearly there.\n\n## Milestones\n\n- **M1 One toolkit**: nearly done. Actions finished.\n- **M2 Machines**: started; the first plan is carried out.\n\n## Direction changes\n\nNone.\n"
  run chorus report direction --since "2026-12-15 00:00 +08"
  [ "$status" -eq 0 ]
  [ -f "$HOME/docs/reports/2026-12-15T0600-direction.md" ]
  grep -q '"outside_milestones"' "$BATS_TEST_TMPDIR/prompt-1"
  ! grep -q 'actions speak JSON' "$BATS_TEST_TMPDIR/prompt-1"
  run chorus report check reports/2026-12-15T0600-direction.md
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "direction's check refuses the facts' identifiers and a missing milestone" {
  narrative "## Milestones\n\n- **M1 One toolkit**: core is nearly done, in anfs.\n"
  run chorus report direction --since "2026-12-15 00:00 +08"
  [ "$status" -eq 1 ]
  [[ "$output" == *"internals: tool or host: anfs"* ]]
  [[ "$output" == *"milestone: M2 is not named"* ]]
}
