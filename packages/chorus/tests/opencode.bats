#!/usr/bin/env bats
# The OpenCode adapter: ~/.local/lib/chorus/opencode/chorus.ts loaded by adapter.mjs (node, its
# types stripped; OpenCode runs it under Bun, which is not installed here: nothing in it is
# Bun's) with a fake PluginInput, its hooks called with recorded inputs
# (experimental.chat.system.transform, tool.execute.before and after, shell.env). jq only checks
# the JSON here.
# Run: bats packages/chorus/tests/opencode.bats </dev/null

load helper
setup() {
  chorus_setup
  need_node
  OC="$HOME/.local/lib/chorus/opencode/chorus.ts"
}

# The adapter on its own (no chorus beside it), and a chorus on PATH that records each call
lone() {
  mkdir -p "$BATS_TEST_TMPDIR/lone"
  cp "$PKG/home/.local/lib/chorus/opencode/chorus.ts" "$BATS_TEST_TMPDIR/lone/chorus.ts"
  OC="$BATS_TEST_TMPDIR/lone/chorus.ts"
}
recording_chorus() {
  printf '#!/bin/sh\necho "$CHORUS_AGENT $*" >> "%s/calls"\nexec "%s" "$@"\n' "$BATS_TEST_TMPDIR" "$CHORUS" > "$BATS_TEST_TMPDIR/bin/chorus"
  chmod +x "$BATS_TEST_TMPDIR/bin/chorus"
}

# oc <directory> edit <tool> <args JSON> | brief <sessionID> | env | exports
oc() { adapter opencode "$OC" "$@"; }

@test "one export, the default {id, server}; the hooks it returns" {
  run oc "$HOME" exports
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '.exports | join(",")')" = default ]
  [ "$(jf "$output" .id)" = chorus ] && [ "$(jf "$output" .server)" = function ]
  run oc "$HOME" edit read '{"filePath":"/x"}'
  [ "$(jf "$output" '.hooks | join(",")')" = "experimental.chat.system.transform,shell.env,tool.execute.after,tool.execute.before" ]
}

@test "tool.execute.before, governed default branch: thrown, the reason and the brief; edit, write" {
  governed
  run oc "$HOME/elsewhere" edit edit "{\"filePath\":\"$HOME/repo/src/a.sh\",\"oldString\":\"a\",\"newString\":\"b\"}"
  [ "$status" -eq 0 ]
  local why
  why=$(jf "$output" .blocked)
  [[ "$why" == "chorus: this change is blocked: $HOME/repo/src/a.sh is on the default branch (main) of a repo project anfs governs: work on a branch (or a job's worktree). Do not ask for a skip: tell the person, who decides."* ]]
  [[ "$why" == *$'\n\n'"chorus: this is project anfs, which chorus manages (level block)."* ]]
  [ "$(jf "$output" .after)" = null ]
  run oc "$HOME" edit write "{\"filePath\":\"$HOME/repo/new.md\",\"content\":\"x\"}"
  [[ "$(jf "$output" .blocked)" == "chorus: this change is blocked: $HOME/repo/new.md"* ]]
  # path, as the online docs of the day name edit's and write's argument
  run oc "$HOME" edit write "{\"path\":\"$HOME/repo/new.md\",\"content\":\"x\"}"
  [[ "$(jf "$output" .blocked)" == "chorus: this change is blocked: $HOME/repo/new.md"* ]]
}

@test "tool.execute.before: a relative path (the session's directory), ~; apply_patch's paths; other tools not checked" {
  governed
  repo other
  run oc "$HOME/repo" edit edit '{"filePath":"src/a.sh"}'
  [[ "$(jf "$output" .blocked)" == *"$HOME/repo/src/a.sh is on the default branch"* ]]
  run oc "/" edit write '{"filePath":"~/repo/b.md"}'
  [[ "$(jf "$output" .blocked)" == *"$HOME/repo/b.md is on the default branch"* ]]
  # apply_patch: every file it adds, updates, deletes or moves to; one governed is enough
  local patch=$'*** Begin Patch\n*** Add File: '"$HOME"$'/other/new.txt\n+hi\n*** Update File: src/app.py\n@@\n-a\n+b\n*** End Patch'
  run oc "$HOME/repo" edit apply_patch "$(jq -cn --arg p "$patch" '{patchText: $p}')"
  [[ "$(jf "$output" .blocked)" == *"$HOME/repo/src/app.py is on the default branch"* ]]
  patch=$'*** Begin Patch\n*** Update File: '"$HOME"$'/other/a.py\n*** Move to: '"$HOME"$'/repo/a.py\n@@\n-a\n+b\n*** End Patch'
  run oc "$HOME" edit apply_patch "$(jq -cn --arg p "$patch" '{patchText: $p}')"
  [[ "$(jf "$output" .blocked)" == *"$HOME/repo/a.py is on the default branch"* ]]
  patch=$'*** Begin Patch\n*** Delete File: '"$HOME"$'/other/a.py\n*** End Patch'
  run oc "$HOME" edit apply_patch "$(jq -cn --arg p "$patch" '{patchText: $p}')"
  [ "$(jf "$output" .blocked)" = null ] && [ "$(jf "$output" .after)" = done ]
  # read, bash: not edits
  run oc "$HOME" edit read "{\"filePath\":\"$HOME/repo/a\"}"
  [ "$(jf "$output" .blocked)" = null ] && [ "$(jf "$output" .after)" = done ]
  run oc "$HOME/repo" edit bash '{"command":"echo > a"}'
  [ "$(jf "$output" .blocked)" = null ]
}

@test "tool.execute.before, a branch or a repo not governed: through, nothing said" {
  governed
  repo other
  git -C repo checkout -q -b feature
  run oc "$HOME" edit edit "{\"filePath\":\"$HOME/repo/f\"}"
  [ "$(jf "$output" .blocked)" = null ] && [ "$(jf "$output" .after)" = done ]
  run oc "$HOME" edit write "{\"filePath\":\"$HOME/other/f\"}"
  [ "$(jf "$output" .blocked)" = null ] && [ "$(jf "$output" .after)" = done ]
}

@test "warn: through, the warning added to the tool's output; a skip: a reminder" {
  governed warn
  run oc "$HOME" edit edit "{\"filePath\":\"$HOME/repo/f\"}"
  [ "$(jf "$output" .blocked)" = null ]
  [[ "$(jf "$output" .after)" == "done"$'\n\n'"chorus: warning: $HOME/repo/f is on the default branch (main)"*"say so to the person."*"chorus: this is project anfs"* ]]
  project anfs "source: {path: ~/docs}\nrepos: [~/repo]\n"
  touch -t 200001010000 .cache/chorus/projects.tsv
  chorus skip --project anfs "the person's reason" >/dev/null
  run oc "$HOME" edit write "{\"filePath\":\"$HOME/repo/f\"}"
  [ "$(jf "$output" .blocked)" = null ]
  [[ "$(jf "$output" .after)" == *"let through by the person's skip until"*"the person's exception"* ]]
}

@test "outside git, or no project file: no chorus process; in a governed repo chorus runs with CHORUS_AGENT=opencode" {
  governed
  lone
  recording_chorus
  mkdir -p loose
  run oc "$HOME" edit write "{\"filePath\":\"$HOME/loose/f\"}"
  [ "$(jf "$output" .blocked)" = null ] && [ "$(jf "$output" .after)" = done ]
  run oc "$HOME" edit write "{\"filePath\":\"/no-such-dir-$$/f\"}"
  [ "$(jf "$output" .blocked)" = null ]
  [ ! -f "$BATS_TEST_TMPDIR/calls" ]
  run oc "$HOME" edit write "{\"filePath\":\"$HOME/repo/f\"}"
  [[ "$(jf "$output" .blocked)" == "chorus: this change is blocked"* ]]
  [ "$(cat "$BATS_TEST_TMPDIR/calls")" = "opencode --json check -- $HOME/repo/f" ]
  rm -f "$BATS_TEST_TMPDIR/calls" .config/chorus/projects/*.yml
  run oc "$HOME" edit write "{\"filePath\":\"$HOME/repo/f\"}"
  [ "$(jf "$output" .blocked)" = null ] && [ "$(jf "$output" .after)" = done ]
  run oc "$HOME/repo" brief s1
  [ "$(jf "$output" '.first | length')" -eq 1 ]
  [ ! -f "$BATS_TEST_TMPDIR/calls" ]
}

@test "chorus missing or failing: the edit goes through, and the agent is told chorus could not check" {
  governed
  lone
  run oc "$HOME" edit edit "{\"filePath\":\"$HOME/repo/f\"}"
  [ "$status" -eq 0 ]
  [ "$(jf "$output" .blocked)" = null ]
  [[ "$(jf "$output" .after)" == "done"$'\n\n'"chorus: could not check $HOME/repo/f (chorus is not installed"*"the change went through unchecked. Tell the person"* ]]
  printf '#!/bin/sh\necho broken >&2\nexit 70\n' > "$BATS_TEST_TMPDIR/bin/chorus"
  chmod +x "$BATS_TEST_TMPDIR/bin/chorus"
  run oc "$HOME" edit edit "{\"filePath\":\"$HOME/repo/f\"}"
  [ "$(jf "$output" .blocked)" = null ]
  [[ "$(jf "$output" .after)" == *"chorus: could not check $HOME/repo/f (chorus check failed: exit 70: broken)"* ]]
  run oc "$HOME/repo" brief s1
  [ "$status" -eq 0 ] && [ "$(jf "$output" '.first | join("|")')" = base ]
}

@test "system.transform: the brief of the session's directory, once per session; nothing outside a project" {
  governed
  lone
  recording_chorus
  run oc "$HOME/repo" brief s1
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '.first[0]')" = base ]
  [[ "$(jf "$output" '.first[1]')" == "chorus: this is project anfs, which chorus manages (level block)."* ]]
  [ "$(jf "$output" '.second')" = "$(jf "$output" '.first')" ]
  # no session (OpenCode's agent generation): nothing
  [ "$(jf "$output" '.nosession | join("|")')" = base ]
  # chorus brief ran once for the two requests of the session
  [ "$(cat "$BATS_TEST_TMPDIR/calls")" = "opencode brief -- $HOME/repo" ]
  run oc "$HOME/docs" brief s2
  [[ "$(jf "$output" '.first[1]')" == *"- Here: its source."* ]]
  mkdir elsewhere
  run oc "$HOME/elsewhere" brief s3
  [ "$(jf "$output" '.first | join("|")')" = base ] && [ "$(jf "$output" '.second | join("|")')" = base ]
}

@test "shell.env: CHORUS_AGENT=opencode in every shell, so an agent's skip is refused" {
  run oc "$HOME" env
  [ "$(jf "$output" .env.CHORUS_AGENT)" = opencode ]
  # OpenCode's own environment is left alone
  [ "$(jf "$output" .process)" = null ]
  governed
  cd repo
  run env CHORUS_AGENT=opencode "$CHORUS" skip "an agent's"
  [ "$status" -eq 77 ]
}
