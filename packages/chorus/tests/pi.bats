#!/usr/bin/env bats
# The Pi adapter: ~/.local/lib/chorus/pi/chorus.ts loaded by adapter.mjs (node, its types
# stripped) with a fake ExtensionAPI, its handlers called with recorded events (before_agent_start,
# tool_call, tool_result). jq only checks the JSON here. A real Pi 1.9.0 process loading it, driven
# by a scripted model, was run by hand (02-harnesses/log.md, 02b).
# Run: bats packages/chorus/tests/pi.bats </dev/null

load helper
setup() {
  chorus_setup
  need_node
  PI="$HOME/.local/lib/chorus/pi/chorus.ts"
}

# The adapter on its own (no chorus beside it), and a chorus on PATH that records each call (its
# arguments and CHORUS_AGENT) and runs the real one
lone() {
  mkdir -p "$BATS_TEST_TMPDIR/lone"
  cp "$PKG/home/.local/lib/chorus/pi/chorus.ts" "$BATS_TEST_TMPDIR/lone/chorus.ts"
  PI="$BATS_TEST_TMPDIR/lone/chorus.ts"
}
recording_chorus() {
  printf '#!/bin/sh\necho "$CHORUS_AGENT $*" >> "%s/calls"\nexec "%s" "$@"\n' "$BATS_TEST_TMPDIR" "$CHORUS" > "$BATS_TEST_TMPDIR/bin/chorus"
  chmod +x "$BATS_TEST_TMPDIR/bin/chorus"
}

@test "tool_call, governed default branch: blocked, the reason and the brief; write and edit" {
  governed
  run adapter pi "$PI" edit write "$HOME/repo/src/a.sh" "$HOME/elsewhere"
  [ "$status" -eq 0 ]
  [ "$(jf "$output" .call.block)" = true ]
  local why
  why=$(jf "$output" .call.reason)
  [[ "$why" == "chorus: this change is blocked: $HOME/repo/src/a.sh is on the default branch (main) of a repo the store anfs governs: work on a branch (or a job's worktree). Do not ask for a skip: tell the person, who decides."* ]]
  [[ "$why" == *$'\n\n'"chorus: this is anfs, the docs store of space anfs, which chorus manages (level block)."* ]]
  [ "$(jf "$output" '.notified[0][0]')" = error ]
  run adapter pi "$PI" edit edit "$HOME/repo/README.md" "$HOME"
  [ "$(jf "$output" .call.block)" = true ]
  # the handlers the extension registers
  [ "$(jf "$output" '.handlers | join(",")')" = "before_agent_start,tool_call,tool_result" ]
  # the range chorus hooks status reads
  grep -qE '^const TESTED = ">=1\.9\.0 <1\.10\.0";$' "$PI"
}

@test "tool_call, a codemode script's call (Pi 1.9: <parent>/<n>, parentToolCallId): checked the same" {
  governed
  run adapter pi "$PI" edit write "src/a.sh" "$HOME/repo" nested
  [ "$(jf "$output" .call.block)" = true ]
  [[ "$(jf "$output" .call.reason)" == *"$HOME/repo/src/a.sh is on the default branch"* ]]
  governed warn
  run adapter pi "$PI" edit write "src/a.sh" "$HOME/repo" nested
  [ "$(jf "$output" .call)" = null ]
  [[ "$(jf "$output" '.result.content[-1].text')" == "chorus: warning: $HOME/repo/src/a.sh"* ]]
}

@test "tool_call: a relative path (against the run's cwd), Pi's @ and ~; other tools are not checked" {
  governed
  run adapter pi "$PI" edit write "src/a.sh" "$HOME/repo"
  [ "$(jf "$output" .call.block)" = true ]
  [[ "$(jf "$output" .call.reason)" == *"$HOME/repo/src/a.sh is on the default branch"* ]]
  run adapter pi "$PI" edit edit "@src/a.sh" "$HOME/repo"
  [[ "$(jf "$output" .call.reason)" == *"$HOME/repo/src/a.sh is on the default branch"* ]]
  run adapter pi "$PI" edit write "~/repo/b.md" "/"
  [[ "$(jf "$output" .call.reason)" == *"$HOME/repo/b.md is on the default branch"* ]]
  run adapter pi "$PI" edit read "$HOME/repo/a" "$HOME"
  [ "$(jf "$output" .call)" = null ] && [ "$(jf "$output" .result)" = null ]
  run adapter pi "$PI" edit bash "$HOME/repo/a" "$HOME"
  [ "$(jf "$output" .call)" = null ]
}

@test "tool_call, a branch or a repo not governed: through, nothing said" {
  governed
  repo other
  git -C repo checkout -q -b feature
  run adapter pi "$PI" edit write "$HOME/repo/f" "$HOME"
  [ "$status" -eq 0 ]
  [ "$(jf "$output" .call)" = null ] && [ "$(jf "$output" .result)" = null ]
  [ "$(jf "$output" '.notified | length')" -eq 0 ]
  run adapter pi "$PI" edit write "$HOME/other/f" "$HOME"
  [ "$(jf "$output" .call)" = null ] && [ "$(jf "$output" .result)" = null ]
}

@test "tool_call, warn: through, the warning added to the tool's result and shown; a skip: a reminder" {
  governed warn
  run adapter pi "$PI" edit edit "$HOME/repo/f" "$HOME"
  [ "$status" -eq 0 ]
  [ "$(jf "$output" .call)" = null ]
  [ "$(jf "$output" '.result.content[0].text')" = done ]
  [[ "$(jf "$output" '.result.content[1].text')" == "chorus: warning: $HOME/repo/f is on the default branch (main)"*"say so to the person."*"chorus: this is anfs, the docs store"* ]]
  [ "$(jf "$output" '.notified[0][0]')" = warning ]
  project anfs "source: {path: ~/docs}\nrepos: [~/repo]\n"
  chorus skip --store anfs "the person's reason" >/dev/null
  run adapter pi "$PI" edit write "$HOME/repo/f" "$HOME"
  [ "$(jf "$output" .call)" = null ]
  [[ "$(jf "$output" '.result.content[1].text')" == *"let through by the person's skip until"*"the person's exception"* ]]
}

@test "outside git, or no project: no chorus process for an edit; in a governed repo chorus runs with CHORUS_AGENT=pi" {
  governed
  lone
  recording_chorus
  mkdir -p loose
  run adapter pi "$PI" edit write "$HOME/loose/f" "$HOME"
  [ "$(jf "$output" .call)" = null ]
  run adapter pi "$PI" edit write "/no-such-dir-$$/f" "$HOME"
  [ "$(jf "$output" .call)" = null ]
  [ ! -f "$BATS_TEST_TMPDIR/calls" ]
  run adapter pi "$PI" edit write "$HOME/repo/f" "$HOME"
  [ "$(jf "$output" .call.block)" = true ]
  [ "$(cat "$BATS_TEST_TMPDIR/calls")" = "pi --json check -- $HOME/repo/f" ]
  # no store (its space's role: docs gone; the cache, found again, lists none): an edit runs no chorus
  unstore
  "$CHORUS" store list >/dev/null
  rm -f "$BATS_TEST_TMPDIR/calls"
  run adapter pi "$PI" edit write "$HOME/repo/f" "$HOME"
  [ "$(jf "$output" .call)" = null ] && [ "$(jf "$output" .result)" = null ]
  [ ! -f "$BATS_TEST_TMPDIR/calls" ]
  # the brief always asks (chorus finds projects when its cache is stale): nothing to say
  run adapter pi "$PI" brief "$HOME/repo"
  [ "$(jf "$output" .chorus)" = null ]
  [ "$(cat "$BATS_TEST_TMPDIR/calls")" = "pi brief -- $HOME/repo" ]
}

@test "chorus missing or failing: the edit goes through, and the agent is told chorus could not check" {
  governed
  lone
  run adapter pi "$PI" edit write "$HOME/repo/f" "$HOME"
  [ "$status" -eq 0 ]
  [ "$(jf "$output" .call)" = null ]
  [[ "$(jf "$output" '.result.content[1].text')" == "chorus: could not check $HOME/repo/f (chorus is not installed"*"the change went through unchecked. Tell the person"* ]]
  [ "$(jf "$output" '.notified[0][0]')" = warning ]
  # a chorus that fails
  printf '#!/bin/sh\necho broken >&2\nexit 70\n' > "$BATS_TEST_TMPDIR/bin/chorus"
  chmod +x "$BATS_TEST_TMPDIR/bin/chorus"
  run adapter pi "$PI" edit write "$HOME/repo/f" "$HOME"
  [ "$(jf "$output" .call)" = null ]
  [[ "$(jf "$output" '.result.content[1].text')" == "chorus: could not check $HOME/repo/f (chorus check failed: exit 70: broken)"* ]]
  # the brief: nothing, no error
  run adapter pi "$PI" brief "$HOME/repo"
  [ "$status" -eq 0 ] && [ "$(jf "$output" .chorus)" = null ]
  # a chorus that says nothing JSON
  printf '#!/bin/sh\necho hello\n' > "$BATS_TEST_TMPDIR/bin/chorus"
  run adapter pi "$PI" edit write "$HOME/repo/f" "$HOME"
  [ "$(jf "$output" .call)" = null ]
  [[ "$(jf "$output" '.result.content[1].text')" == "chorus: could not check $HOME/repo/f (chorus check --json gave no JSON)"* ]]
}

@test "before_agent_start: the brief as the prompt section chorus; outside a project the section goes" {
  governed
  run adapter pi "$PI" brief "$HOME/repo"
  [ "$status" -eq 0 ]
  [ "$(jf "$output" .returned)" = null ]
  [[ "$(jf "$output" .chorus)" == "chorus: this is anfs, the docs store of space anfs, which chorus manages (level block)."* ]]
  [ "$(jf "$output" .stale)" = x ]
  run adapter pi "$PI" brief "$HOME/docs"
  [[ "$(jf "$output" .chorus)" == *"- Here: its source."* ]]
  mkdir elsewhere
  run adapter pi "$PI" brief "$HOME/elsewhere"
  [ "$(jf "$output" .chorus)" = null ] && [ "$(jf "$output" .stale)" = x ]
}

@test "the bash tool's environment: CHORUS_AGENT=pi once the extension is loaded, so an agent's skip is refused" {
  run adapter pi "$PI" env
  [ "$(jf "$output" .CHORUS_AGENT)" = pi ]
  # what that does: chorus skip refuses an agent's
  governed
  cd repo
  run env CHORUS_AGENT=pi "$CHORUS" skip "an agent's"
  [ "$status" -eq 77 ]
}

# bats test_tags=slow
@test "a chorus that hangs is killed after 5 s: the edit goes through, the agent told" {
  governed
  lone
  printf '#!/bin/sh\nsleep 30\n' > "$BATS_TEST_TMPDIR/bin/chorus"
  chmod +x "$BATS_TEST_TMPDIR/bin/chorus"
  local t0=$SECONDS
  run adapter pi "$PI" edit write "$HOME/repo/f" "$HOME"
  [ $(( SECONDS - t0 )) -lt 15 ]
  [ "$(jf "$output" .call)" = null ]
  [[ "$(jf "$output" '.result.content[1].text')" == "chorus: could not check $HOME/repo/f (chorus check failed: killed (SIGTERM"* ]]
}
