#!/usr/bin/env bats
# chorus report facts: what waits on the person, by the marker (**Needs the person:**) and, as a
# fallback, by phrases; done entries, struck text, quotes and backticks are not read. Run:
# bats packages/chorus/tests/report-waits.bats </dev/null

load helper
setup() { chorus_setup; report_fixture; }

waits() {
  commit_at docs 12000 "backlog: waits" BACKLOG.md "$1" "${@:2}"
  chorus report facts --json --since "2026-12-15 00:00 +08" | jq -c '.waits'
}

@test "the marker, bold or not, anywhere in an entry; marked first" {
  run waits '# Backlog\n\n- **Push the repos**: waits for the person.\n- **Tag events**: v1.2.0.\n  **Needs the person:** the tag, from their key.\n- **Build the image**: Needs the person: Xcode.\n'
  [ "$status" -eq 0 ]
  [ "$(jf "$output" 'map("\(.entry):\(.marked)") | join("|")')" = "Tag events:true|Build the image:true|Push the repos:false" ]
  [ "$(jf "$output" '.[0].text')" = "**Needs the person:** the tag, from their key." ]
}

@test "phrases are the fallback: other words, and 'by hand, before'" {
  run waits '# Backlog\n\n- **A**: the person'"'"'s step.\n- **B**: by hand, before the plan.\n- **C**: fixed by hand.\n- **D**: the person to tag it.\n'
  [ "$(jf "$output" 'map(.entry) | join(" ")')" = "A B D" ]
  [ "$(jf "$output" 'map(.marked) | any')" = false ]
}

@test "not in a done entry, struck text, quotes or backticks" {
  run waits '# Backlog\n\n- **Done** (core abc): **Needs the person:** gone.\n- **Done: an old one** waits for the person.\n- ~~**Gone**: waits for the person~~\n- **Convention**: write `**Needs the person:**`; it reads "waits for the person".\n- **Open**: **Needs the person:** this one.\n'
  [ "$(jf "$output" 'map(.entry) | join(" ")')" = "Open" ]
}

@test "plans: an open plan's marker is read, a done plan's not changed in the period not" {
  commit_at docs -7000 "an old plan" units/old/01-x/plan.md '---\nstatus: done\n---\n\n**Needs the person:** old.\n'
  commit_at docs 12500 "a plan" units/cli/10-next/plan.md '---\nstatus: draft 2026-12-15\n---\n\n# 10\n\n**Needs the person:** the name.\n'
  run chorus report facts --json --since "2026-12-15 00:00 +08"
  [ "$(jf "$output" '.waits | map(select(.marked)) | map(.file) | join(" ")')" = "units/cli/10-next/plan.md" ]
}
