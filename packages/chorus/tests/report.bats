#!/usr/bin/env bats
# chorus report <kind>...: the period from the state, the file, the narrative (a stub: no model is
# ever called), the checks, the record. Run: bats packages/chorus/tests/report.bats </dev/null

load helper
setup() { chorus_setup; report_fixture; }

SINCE="2026-12-15 00:00 +08"

@test "a tech report: its front matter (type report), the title, the Period line, the body; written and recorded" {
  run chorus report tech --since "$SINCE"
  [ "$status" -eq 0 ]
  f="$HOME/docs/reports/2026-12-15T0600-tech.md"
  [ -f "$f" ]
  [ "$(sed -n 1,6p "$f")" = "$(printf -- '---\ntype: report\ntitle: "Report, technical"\ndate: 2026-12-15\n---\n')" ]
  [ "$(sed -n 7p "$f")" = "# Report, technical" ]
  [ "$(sed -n 9p "$f")" = "**Period: 15 Dec 2026, 00:00 → 15 Dec 2026, 06:00 (+08)**" ]
  [ "$(sed -n 11p "$f")" = "## Done" ]
  [[ "$output" == *"~/docs/reports/2026-12-15T0600-tech.md"*"written"* ]]
  run jq -r '"\(.project) \(.kind) \(.start_epoch) \(.end_epoch) \(.findings)"' "$HOME/.local/state/chorus/reports.jsonl"
  [ "$output" = "anfs tech $T0 $(( T0 + 21600 )) 0" ]
  # what report check reads: the front matter is not the report's text
  run chorus report check "$f"
  [ "$status" -eq 0 ]
}

@test "the next report starts where the last of its kind ended: no gap, no overlap" {
  chorus report tech --since "$SINCE"
  export CHORUS_NOW=$(( T0 + 9 * 3600 ))
  commit_at core $(( 8 * 3600 )) "later work"
  run chorus report tech
  [ "$status" -eq 0 ]
  [ "$(sed -n 9p "$HOME/docs/reports/2026-12-15T0900-tech.md")" = "**Period: 15 Dec 2026, 06:00 → 15 Dec 2026, 09:00 (+08)**" ]
  # another kind has its own start
  run chorus report summary
  [ "$status" -eq 64 ]
  run chorus report list
  [ "${lines[0]}" = "$(printf '2026-12-15T0600-tech\ttech\t15 Dec 00:00 → 15 Dec 06:00\t0')" ]
  [ "${lines[1]}" = "$(printf '2026-12-15T0900-tech\ttech\t15 Dec 06:00 → 15 Dec 09:00\t0')" ]
}

@test "the narrative gets the spec, the previous report as the example and the facts; runs elsewhere" {
  mkdir -p reports
  printf -- '---\ntype: report\ndate: 2026-12-14\n---\n\n# Report, technical\n\n**Period: x**\n\n## Needs you\n\nTHE EXAMPLE\n' > reports/2026-12-14-tech.md
  run chorus report tech --since "$SINCE"
  [ "$status" -eq 0 ]
  p=$(cat "$BATS_TEST_TMPDIR/prompt-1")
  [[ "$p" == *"## The technical report"* ]]
  [[ "$p" == *"State nothing the facts do not support"* ]]
  [[ "$p" == *"THE EXAMPLE"* ]]
  # the example's front matter is chorus's, not the format's
  [[ "$p" != *"type: report"* ]]
  [[ "$p" == *'"subject": "anfs 0.2.0: cli/09, actions speak JSON"'* ]]
  [[ "$(cat "$BATS_TEST_TMPDIR/narrate-pwd")" != "$HOME/docs" ]]
}

@test "the body is cleaned: a fence, a title and a Period line the narrative wrote are taken out" {
  narrative '```markdown\n# My title\n\n**Period: wrong**\n\n## Done\n\n- One.\n```\n'
  run chorus report tech --since "$SINCE"
  [ "$status" -eq 0 ]
  run cat "$HOME/docs/reports/2026-12-15T0600-tech.md"
  [ "$output" = "$(printf -- '---\ntype: report\ntitle: "Report, technical"\ndate: 2026-12-15\n---\n\n# Report, technical\n\n**Period: 15 Dec 2026, 00:00 → 15 Dec 2026, 06:00 (+08)**\n\n## Done\n\n- One.')" ]
}

@test "two kinds in one run; a summary with no internals passes" {
  run chorus report tech summary --since "$SINCE"
  [ "$status" -eq 0 ]
  [ -f "$HOME/docs/reports/2026-12-15T0600-tech.md" ] && [ -f "$HOME/docs/reports/2026-12-15T0600-summary.md" ]
  [[ "$output" == *"anfs: 2 reports"* ]]
}

@test "findings: written and recorded with them, warned, exit 1; with retries the narrative is asked again with them" {
  narrative '## Highlights\n\n- The `anfs` tool 0.2.0 shipped (cli/09, core abc1234).\n'
  run chorus report summary --since "$SINCE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"written"*"findings"* ]]
  [[ "$output" == *"summary: internals: code: \`anfs\`"* ]]
  [[ "$output" == *"summary: commit: abc1234 is no commit of the period"* ]]
  [ -f "$HOME/docs/reports/2026-12-15T0600-summary.md" ]
  [ "$(jq -r .findings "$HOME/.local/state/chorus/reports.jsonl")" -gt 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/prompt-2" ]
  CHORUS_REPORT_RETRIES=1 run chorus report summary -f --since "$SINCE"
  [ "$status" -eq 1 ]
  [ -e "$BATS_TEST_TMPDIR/prompt-3" ]
  [[ "$(cat "$BATS_TEST_TMPDIR/prompt-3")" == *"failed these checks"*"internals"* ]]
}

@test "the same end again: 73, unless -f" {
  chorus report tech --since "$SINCE"
  run chorus report tech --since "$SINCE"
  [ "$status" -eq 73 ]
  [[ "$output" == *"exists"* ]]
  run chorus report tech -f --since "$SINCE"
  [ "$status" -eq 0 ]
}

@test "-n: the period, the file and the facts; nothing written, run or recorded; --json is JSON" {
  run chorus report tech -n --since "$SINCE"
  [ "$status" -eq 0 ]
  [[ "$output" == *"2026-12-15T0600-tech.md"*"would write"*"15 Dec 2026, 00:00 → 15 Dec 2026, 06:00 (+08)"* ]]
  [[ "$output" == *"facts: 3 commits, 1 versions"* ]]
  [ ! -e "$HOME/docs/reports" ] && [ ! -e "$BATS_TEST_TMPDIR/prompt-1" ] && [ ! -e "$HOME/.local/state/chorus/reports.jsonl" ]
  run chorus report tech -n --json --since "$SINCE"
  [ "$status" -eq 0 ]
  jq -e . <<< "$output" >/dev/null
  [ "$(jq -sr '.[0].status' <<< "$output")" = "would write" ]
}

@test "nothing done in the period: nothing written, the state kept" {
  run chorus report tech --since "2026-12-15 05:30 +08"
  [ "$status" -eq 0 ]
  [[ "$output" == *"skipped"*"nothing done"* ]]
  [ ! -e "$HOME/.local/state/chorus/reports.jsonl" ]
}

@test "the narrative fails or writes nothing: exit 1, nothing written or recorded" {
  export CHORUS_REPORT_NARRATIVE='echo broken >&2; exit 3'
  run chorus report tech --since "$SINCE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"failed"*"exited 3"* ]]
  [[ "$output" == *"broken"* ]]
  export CHORUS_REPORT_NARRATIVE='cat >/dev/null'
  run chorus report tech --since "$SINCE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"wrote nothing"* ]]
  [ ! -e "$HOME/docs/reports/2026-12-15T0600-tech.md" ] && [ ! -e "$HOME/.local/state/chorus/reports.jsonl" ]
}

@test "the narrative past CHORUS_REPORT_TIMEOUT is stopped" {
  export CHORUS_REPORT_NARRATIVE='sleep 5' CHORUS_REPORT_TIMEOUT=1
  run chorus report tech --since "$SINCE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"exited 124"* ]]
}

@test "--notify: the person told through core's anfs notify; when it fails, a warning and the report still written" {
  run chorus report tech --notify --since "$SINCE"
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB/notified")" = "notify|--from|chorus|--|chorus: anfs|The tech report is written|" ]
  touch "$STUB/notify-fail"
  run chorus report tech --notify --since "$SINCE" --force
  [ "$status" -eq 0 ]
  [[ "$output" == *"not notified (anfs log anfs says why)"* ]]
}

@test "usage: a kind that is not one, no project, CHORUS_REPORT_DIR" {
  run chorus report weekly
  [ "$status" -eq 64 ]
  run chorus report new weekly
  [ "$status" -eq 64 ]
  [[ "$output" == *"weekly: not a kind of report"* ]]
  run chorus report tech --store nope --since "$SINCE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"nope: no such store"* ]]
  CHORUS_REPORT_DIR="$HOME/out" run chorus report tech --since "$SINCE"
  [ "$status" -eq 0 ]
  [ -f "$HOME/out/2026-12-15T0600-tech.md" ]
}
