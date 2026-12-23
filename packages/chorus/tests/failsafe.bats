#!/usr/bin/env bats
# The Claude Code adapter fails open (anfs-k61py, task 0): ~/.local/lib/chorus/claude/hook exits 0
# with no decision on any internal error (chorus missing, crashing, failing to load, output that
# is not check's), and denies only on check's deliberate verdict: block, its exit 1, its whole
# JSON object. A stub chorus stands in for the real one (beside the hook, as ppm links it).
# Run: timeout 120 bats packages/chorus/tests/failsafe.bats </dev/null

load helper

setup() {
  chorus_setup
  repo repo
  rm -f "$HOME/.local/bin/chorus"
}

edit_input() {
  printf '{"session_id":"abc","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Edit","tool_input":{"file_path":"%s"}}' "$HOME" "$1"
}

# stub_chorus <exit> <stdout>: the chorus beside the hook prints <stdout> and exits <exit>
stub_chorus() {
  printf '#!/bin/bash\nprintf "%%s" %q\nexit %s\n' "$2" "$1" > "$HOME/.local/bin/chorus"
  chmod +x "$HOME/.local/bin/chorus"
}

BLOCK='{"path":"/x","project":"anfs","store":"anfs","repo":"/r","branch":"main","default":"main","verdict":"block","level":"block","reason":"on the default branch","brief":null,"skip":null}'

@test "check's block (exit 1, its whole object) is a deny" {
  stub_chorus 1 "$BLOCK"
  run "$HOOK" pre-edit < <(edit_input "$HOME/repo/a")
  [ "$status" -eq 0 ]
  [ "$(jq -r .hookSpecificOutput.permissionDecision <<< "$output")" = deny ]
}

@test "a block with another exit, partial output or garbage is nothing" {
  stub_chorus 0 "$BLOCK"
  run "$HOOK" pre-edit < <(edit_input "$HOME/repo/a")
  [ "$status" -eq 0 ] && [ -z "$output" ]
  stub_chorus 2 "$BLOCK"
  run "$HOOK" pre-edit < <(edit_input "$HOME/repo/a")
  [ "$status" -eq 0 ] && [ -z "$output" ]
  stub_chorus 1 '{"path":"/x","verdict":"block","reason":"r"'
  run "$HOOK" pre-edit < <(edit_input "$HOME/repo/a")
  [ "$status" -eq 0 ] && [ -z "$output" ]
  stub_chorus 1 'chorus: error: "verdict":"block"'
  run "$HOOK" pre-edit < <(edit_input "$HOME/repo/a")
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "chorus missing, crashing (139) or without bash 5 (69): exit 0, nothing" {
  run "$HOOK" pre-edit < <(edit_input "$HOME/repo/a")
  [ "$status" -eq 0 ] && [ -z "$output" ]
  stub_chorus 139 ""
  run "$HOOK" pre-edit < <(edit_input "$HOME/repo/a")
  [ "$status" -eq 0 ] && [ -z "$output" ]
  stub_chorus 69 ""
  run "$HOOK" session-start < <(edit_input "$HOME/repo/a")
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "an error in the hook itself exits 0 (the EXIT trap)" {
  local h="$BATS_TEST_TMPDIR/hook-copy/lib/chorus/claude/hook"
  mkdir -p "${h%/hook}"
  sed 's|^HOOK_ENTRY="\${1:-}"$|HOOK_ENTRY="${1:-}"; exit 2|' "$HOOK" > "$h"
  chmod +x "$h"
  grep -q 'exit 2$' "$h"
  run "$h" pre-edit < <(edit_input "$HOME/repo/a")
  [ "$status" -eq 0 ] && [ -z "$output" ]
}
