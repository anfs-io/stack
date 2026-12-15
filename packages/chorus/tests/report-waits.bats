#!/usr/bin/env bats
# chorus report facts: what waits on the person: an open item with needs: person (FORMAT.md 4),
# with the line of its marker (**Needs the person:**). Run:
# bats packages/chorus/tests/report-waits.bats </dev/null

load helper
setup() { chorus_setup; report_fixture; }

waits() { chorus report facts --json --since "2026-12-15 00:00 +08" | jq -c '.waits'; }

@test "needs: person on an open item is a wait, with its marker's line; marked" {
  commit_at docs 12000 "items: waits" \
    items/anfs-t4g1-tag-events.md '---\ntype: item\nid: anfs-t4g1\ntitle: Tag events\nkind: task\nstate: draft\nneeds: [person]\n---\n\n- v1.2.0.\n  **Needs the person:** the tag, from their key.\n'
  run waits
  [ "$status" -eq 0 ]
  [ "$(jf "$output" 'map("\(.id):\(.marked)") | join(" ")')" = "anfs-pu5h:true anfs-t4g1:true" ]
  [ "$(jf "$output" 'map(select(.id == "anfs-t4g1"))[0] | "\(.line) \(.text)"')" = "11 **Needs the person:** the tag, from their key." ]
}

@test "needs: person with no marker is a wait with no text; a done item's is none; the words alone are none" {
  commit_at docs 12000 "items: waits" \
    items/anfs-n0m4-no-marker.md '---\ntype: item\nid: anfs-n0m4\ntitle: No marker\nkind: task\nstate: ready\nneeds: person\n---\n\nBy hand.\n' \
    items/anfs-d0n3-done.md '---\ntype: item\nid: anfs-d0n3\ntitle: Done one\nkind: task\nstate: done\nneeds: person\n---\n\n**Needs the person:** old.\n' \
    items/anfs-w0rd-words.md '---\ntype: item\nid: anfs-w0rd\ntitle: Words\nkind: task\nstate: ready\n---\n\nThis waits for the person.\n'
  run waits
  [ "$(jf "$output" 'map(.id) | join(" ")')" = "anfs-n0m4 anfs-pu5h" ]
  [ "$(jf "$output" 'map(select(.id == "anfs-n0m4"))[0].text')" = "" ]
}
