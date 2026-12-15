#!/usr/bin/env bats
# chorus report facts: what a report states, gathered with no AI from fixture git repos, docs and
# an event log (a stub anfs). Run: bats packages/chorus/tests/report-facts.bats </dev/null

load helper
setup() { chorus_setup; report_fixture; }

facts() { chorus report facts --json --since "2026-12-15 00:00 +08" "$@"; }

@test "the period: --since and --until, local, with the zone; the default end is now" {
  run facts
  [ "$status" -eq 0 ]
  [ "$(jf "$output" .period.start)" = "2026-12-15T00:00:00+08:00" ]
  [ "$(jf "$output" .period.end)" = "2026-12-15T06:00:00+08:00" ]
  [ "$(jf "$output" .period.tz)" = "+08" ]
  run chorus report facts --json --since 2026-12-15T01:30Z --until '2026-12-15 12:00'
  [ "$(jf "$output" .period.start)" = "2026-12-15T09:30:00+08:00" ]
  [ "$(jf "$output" .period.end)" = "2026-12-15T12:00:00+08:00" ]
  run chorus report facts --json --since 3h
  [ "$(jf "$output" .period.start)" = "2026-12-15T03:00:00+08:00" ]
}

@test "commits: the default branch's in the period, grouped by item (an old name: inferred); trailers dropped" {
  run facts
  [ "$(jf "$output" '[.commits[] | select(.repo == "core") | .subject] | join("|")')" = "anfs 0.2.0: cli/09, actions speak JSON|a fix with no plan" ]
  [ "$(jf "$output" '.groups[0].group')" = "anfs-09ac" ]
  [ "$(jf "$output" '.groups[0].item.path')" = "items/anfs-09ac-actions.md" ]
  [ "$(jf "$output" '.groups[0].inferred')" = true ]
  [ "$(jf "$output" '.groups[0].commits | length')" = 2 ]   # core's (cli/09, its aka) and the docs' 
  [ "$(jf "$output" '.groups[-1].group')" = null ]
  [ "$(jf "$output" '.sources | map("\(.repo):\(.commits)") | join(" ")')" = "core:2 docs:1" ]
}

@test "version bumps from package.yml, and the unmerged branch" {
  run facts
  [ "$(jf "$output" '.versions[0] | "\(.repo) \(.package) \(.from) \(.to)"')" = "core anfs 0.1.0 0.2.0" ]
  [ "$(jf "$output" '.versions | length')" = 1 ]
  [ "$(jf "$output" '.branches[0] | "\(.repo) \(.branch) \(.ahead)"')" = "core work 1" ]
}

@test "the docs: items whose state changed, added and closed, ROADMAP ticked, decisions, documents" {
  run facts
  [ "$(jf "$output" '.docs.items_changed | map("\(.id) \(.from) → \(.to)") | join("|")')" = "anfs-09ac draft → done|anfs-f1x0 ready → done" ]
  [ "$(jf "$output" '.docs.items_added | map("\(.id) \(.kind) \(.title)") | join("|")')" = "anfs-pu5h task Push the repos" ]
  [ "$(jf "$output" '.docs.items_closed | map(.id) | join(" ")')" = "anfs-09ac anfs-f1x0" ]
  [ "$(jf "$output" '.docs.roadmap_ticked[0].text')" = '- [x] `cli/09`: actions (done 2026-12-15)' ]
  [ "$(jf "$output" '.docs.decisions | map(.text) | join("|")')" = "### D1. JSON Lines for actions" ]
  [ "$(jf "$output" '.docs.documents | map(select(.path == "notes/idea.md"))[0] | "\(.change) \(.kind)"')" = "added note" ]
  [ "$(jf "$output" '.docs.documents | map(select(.path == "items/anfs-09ac-actions.log.md"))[0].kind')" = log ]
  [ "$(jf "$output" '.docs.open_items | map(.id) | join(" ")')" = "anfs-10nx" ]
  [ "$(jf "$output" '.docs.open_counts | to_entries | map("\(.key)=\(.value)") | join(" ")')" = "idea=1 plan=1 task=1" ]
}

@test "a commit's Chorus-Item trailer groups it, not inferred; an item's file, too" {
  commit_at core 9000 "$(printf 'something\n\nChorus-Item: anfs-10nx')" README.md 'next\n'
  commit_at docs 9100 "a note on the next plan" items/anfs-10nx-next.md '---\ntype: item\nid: anfs-10nx\ntitle: chorus next\nkind: plan\nstate: ready\nunit: cli\naka: [cli/10]\n---\n\n# 10, ready\n'
  run facts
  [ "$(jf "$output" '.groups | map(select(.group == "anfs-10nx"))[0] | "\(.inferred) \(.commits | join(","))"')" = "false core $(git -C "$HOME/core" log -1 --format=%h --grep=something),docs $(git -C "$HOME/docs" log -1 --format=%h --grep='a note')" ]
  [ "$(jf "$output" '.docs.open_items | map("\(.id) \(.state) \(.progress)") | join(" ")')" = "anfs-10nx ready merged" ]
}

@test "what waits on the person: an open item with needs: person, and its marker's line" {
  run facts
  [ "$(jf "$output" '.waits | length')" = 1 ]
  [ "$(jf "$output" '.waits[0] | "\(.id) \(.entry) \(.file):\(.line)"')" = "anfs-pu5h Push the repos items/anfs-pu5h-push-the-repos.md:10" ]
  [ "$(jf "$output" '.waits[0].text')" = "**Needs the person:** the push, from their key." ]
}

@test "events in the period from the log, the ones before it left out" {
  run facts
  [ "$(jf "$output" '.events.counts | to_entries | map("\(.key)=\(.value)") | join(" ")')" = "site.applied=1" ]
  [ "$(jf "$output" '.events.items[0].subject')" = home ]
}

@test "milestones (no kind: every fact): status, what it was, its units, what moved it" {
  run facts
  [ "$(jf "$output" '.milestones | map(.id) | join(" ")')" = "M1 M2" ]
  [ "$(jf "$output" '.milestones[0].changed')" = true ]
  [ "$(jf "$output" '.milestones[0].was')" = '**Started.** cli/09 open' ]
  [ "$(jf "$output" '.milestones[0].units | join(" ")')" = cli ]
  [ "$(jf "$output" '.milestones[0].moved.groups[0].group')" = anfs-09ac ]
  [ "$(jf "$output" '.milestones[1].changed')" = false ]
  [[ "$(jf "$output" .deliverable)" == *"| M2 |"* ]]
  run facts direction
  [[ "$(jf "$output" .deliverable.text)" == *"| M2 |"* ]]   # direction's own facts: report-direction.bats
  run facts tech
  [ "$(jf "$output" .milestones)" = null ]
}

@test "a governed repo that is not there is a source with status missing" {
  project anfs "source: {type: chorus, path: ~/docs}\nrepos:\n  - ~/core\n  - ~/gone\n"
  run facts
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '.sources | map("\(.repo):\(.status)") | join(" ")')" = "core:ok gone:missing docs:ok" ]
}

@test "text for a person; the first report of a kind needs --since (64, next:)" {
  run chorus report facts --since "2026-12-15 00:00 +08"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Period: 2026-12-15T00:00:00+08:00 → 2026-12-15T06:00:00+08:00"* ]]
  [[ "$output" == *"anfs-09ac (inferred): core "* ]]
  [[ "$output" == *"core/anfs 0.1.0 → 0.2.0"* ]]
  run chorus report facts tech
  [ "$status" -eq 64 ]
  [[ "$output" == *"no previous tech report of anfs to start from: give --since"* ]]
  [[ "$output" == *"next: chorus report tech --since"* ]]
  run chorus report facts --since yesterday
  [ "$status" -eq 64 ]
  [[ "$output" == *"--since yesterday: not a time"* ]]
}

@test "--facts on report is report facts" {
  run chorus report --facts --json --since "2026-12-15 00:00 +08"
  [ "$status" -eq 0 ]
  [ "$(jf "$output" .project)" = anfs ]
  run chorus report new tech --facts --json --since "2026-12-15 00:00 +08"
  [ "$(jf "$output" .kind)" = tech ]
}
