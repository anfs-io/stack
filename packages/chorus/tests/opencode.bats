#!/usr/bin/env bats
# The OpenCode adapter: ~/.local/lib/chorus/opencode/chorus.ts loaded by adapter.mjs (node, its
# types stripped; OpenCode runs it under Bun, which is not installed here: nothing in it is
# Bun's) with a fake OpenCode 2 plugin context (ctx.location, ctx.session.get and the hooks of
# ctx.session, ctx.tool and ctx.shell), its hooks called with recorded events (session "context",
# tool "execute.before" and "execute.after", shell "create.before"). jq only checks the JSON here.
# Real OpenCode 2.5.1 sessions were run by hand (02-harnesses/log.md, 02b).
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

# oc <directory> edit <tool> <input JSON> [<session dir>] | brief <sessionID> [<session dir>] | env | exports
oc() { adapter opencode "$OC" "$@"; }

@test "OpenCode 2's definition: one export, the default {id, setup}; the hooks setup registers; TESTED" {
  run oc "$HOME" exports
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '.exports | join(",")')" = default ]
  [ "$(jf "$output" .id)" = chorus ] && [ "$(jf "$output" .setup)" = function ]
  [ "$(jf "$output" '.keys | join(",")')" = "id,setup" ]
  run oc "$HOME" edit read '{"path":"/x"}'
  [ "$(jf "$output" '.hooks | join(",")')" = "session.context,shell.create.before,tool.execute.after,tool.execute.before" ]
  # the range chorus hooks status reads
  grep -qE '^const TESTED = ">=2\.5\.1 <2\.6\.0";$' "$OC"
}

@test "execute.before, governed default branch: thrown, the reason and the brief; edit, write" {
  governed
  run oc "$HOME/elsewhere" edit edit "{\"path\":\"$HOME/repo/src/a.sh\",\"oldString\":\"a\",\"newString\":\"b\"}"
  [ "$status" -eq 0 ]
  local why
  why=$(jf "$output" .blocked)
  [[ "$why" == "chorus: this change is blocked: $HOME/repo/src/a.sh is on the default branch (main) of a repo the store anfs governs: work on a branch (or a job's worktree). Do not ask for a skip: tell the person, who decides."* ]]
  [[ "$why" == *$'\n\n'"chorus: this is anfs, the docs store of space anfs, which chorus manages (level block)."* ]]
  [ "$(jf "$output" .after)" = null ]
  run oc "$HOME" edit write "{\"path\":\"$HOME/repo/new.md\",\"content\":\"x\"}"
  [[ "$(jf "$output" .blocked)" == "chorus: this change is blocked: $HOME/repo/new.md"* ]]
  # filePath, OpenCode 1's name for it, still read
  run oc "$HOME" edit write "{\"filePath\":\"$HOME/repo/new.md\",\"content\":\"x\"}"
  [[ "$(jf "$output" .blocked)" == "chorus: this change is blocked: $HOME/repo/new.md"* ]]
}

@test "execute.before: a relative path (the session's directory, else the plugin's), ~; patch's paths; other tools not checked" {
  governed
  repo other
  run oc "$HOME/repo" edit edit '{"path":"src/a.sh"}'
  [[ "$(jf "$output" .blocked)" == *"$HOME/repo/src/a.sh is on the default branch"* ]]
  # the session's own directory (a cd moved it) wins over where the plugin was loaded
  run oc "$HOME/other" edit edit '{"path":"src/a.sh"}' "$HOME/repo"
  [[ "$(jf "$output" .blocked)" == *"$HOME/repo/src/a.sh is on the default branch"* ]]
  run oc "$HOME/repo" edit edit '{"path":"src/a.sh"}' "$HOME/other"
  [ "$(jf "$output" .blocked)" = null ] && [ "$(jf "$output" .after)" = done ]
  run oc "/" edit write '{"path":"~/repo/b.md"}'
  [[ "$(jf "$output" .blocked)" == *"$HOME/repo/b.md is on the default branch"* ]]
  # patch: every file it adds, updates, deletes or moves to; one governed is enough
  local patch=$'*** Begin Patch\n*** Add File: '"$HOME"$'/other/new.txt\n+hi\n*** Update File: src/app.py\n@@\n-a\n+b\n*** End Patch'
  run oc "$HOME/repo" edit patch "$(jq -cn --arg p "$patch" '{patchText: $p}')"
  [[ "$(jf "$output" .blocked)" == *"$HOME/repo/src/app.py is on the default branch"* ]]
  patch=$'*** Begin Patch\n*** Update File: '"$HOME"$'/other/a.py\n*** Move to: '"$HOME"$'/repo/a.py\n@@\n-a\n+b\n*** End Patch'
  run oc "$HOME" edit patch "$(jq -cn --arg p "$patch" '{patchText: $p}')"
  [[ "$(jf "$output" .blocked)" == *"$HOME/repo/a.py is on the default branch"* ]]
  # apply_patch, patch's other name
  run oc "$HOME" edit apply_patch "$(jq -cn --arg p "$patch" '{patchText: $p}')"
  [[ "$(jf "$output" .blocked)" == *"$HOME/repo/a.py is on the default branch"* ]]
  patch=$'*** Begin Patch\n*** Delete File: '"$HOME"$'/other/a.py\n*** End Patch'
  run oc "$HOME" edit patch "$(jq -cn --arg p "$patch" '{patchText: $p}')"
  [ "$(jf "$output" .blocked)" = null ] && [ "$(jf "$output" .after)" = done ]
  # read, shell: not edits
  run oc "$HOME" edit read "{\"path\":\"$HOME/repo/a\"}"
  [ "$(jf "$output" .blocked)" = null ] && [ "$(jf "$output" .after)" = done ]
  run oc "$HOME/repo" edit shell '{"command":"echo > a"}'
  [ "$(jf "$output" .blocked)" = null ]
}

@test "execute.before, a branch or a repo not governed: through, nothing said" {
  governed
  repo other
  git -C repo checkout -q -b feature
  run oc "$HOME" edit edit "{\"path\":\"$HOME/repo/f\"}"
  [ "$(jf "$output" .blocked)" = null ] && [ "$(jf "$output" .after)" = done ]
  run oc "$HOME" edit write "{\"path\":\"$HOME/other/f\"}"
  [ "$(jf "$output" .blocked)" = null ] && [ "$(jf "$output" .after)" = done ]
}

@test "warn: through, the warning added to the tool's result; a skip: a reminder" {
  governed warn
  run oc "$HOME" edit edit "{\"path\":\"$HOME/repo/f\"}"
  [ "$(jf "$output" .blocked)" = null ]
  [[ "$(jf "$output" .after)" == "done"$'\n\n'"chorus: warning: $HOME/repo/f is on the default branch (main)"*"say so to the person."*"chorus: this is anfs, the docs store"* ]]
  project anfs "source: {path: ~/docs}\nrepos: [~/repo]\n"
  chorus skip --store anfs "the person's reason" >/dev/null
  run oc "$HOME" edit write "{\"path\":\"$HOME/repo/f\"}"
  [ "$(jf "$output" .blocked)" = null ]
  [[ "$(jf "$output" .after)" == *"let through by the person's skip until"*"the person's exception"* ]]
}

@test "outside git, or no project: no chorus process for an edit; in a governed repo chorus runs with CHORUS_AGENT=opencode" {
  governed
  lone
  recording_chorus
  mkdir -p loose
  run oc "$HOME" edit write "{\"path\":\"$HOME/loose/f\"}"
  [ "$(jf "$output" .blocked)" = null ] && [ "$(jf "$output" .after)" = done ]
  run oc "$HOME" edit write "{\"path\":\"/no-such-dir-$$/f\"}"
  [ "$(jf "$output" .blocked)" = null ]
  [ ! -f "$BATS_TEST_TMPDIR/calls" ]
  run oc "$HOME" edit write "{\"path\":\"$HOME/repo/f\"}"
  [[ "$(jf "$output" .blocked)" == "chorus: this change is blocked"* ]]
  [ "$(cat "$BATS_TEST_TMPDIR/calls")" = "opencode --json check -- $HOME/repo/f" ]
  # no store (its space's role: docs gone; the cache, found again, lists none): an edit runs no chorus
  unstore
  "$CHORUS" store list >/dev/null
  rm -f "$BATS_TEST_TMPDIR/calls"
  run oc "$HOME" edit write "{\"path\":\"$HOME/repo/f\"}"
  [ "$(jf "$output" .blocked)" = null ] && [ "$(jf "$output" .after)" = done ]
  [ ! -f "$BATS_TEST_TMPDIR/calls" ]
  # the brief always asks (chorus finds projects when its cache is stale): nothing to say
  run oc "$HOME/repo" brief s1
  [ "$(jf "$output" '.first | length')" -eq 1 ]
  [ "$(cat "$BATS_TEST_TMPDIR/calls")" = "opencode brief -- $HOME/repo" ]
  # no cache at all: an edit asks chorus (which finds the projects)
  rm -f "$BATS_TEST_TMPDIR/calls" .cache/chorus/projects.tsv .cache/chorus/stores.tsv
  run oc "$HOME" edit write "{\"path\":\"$HOME/repo/f\"}"
  [ "$(cat "$BATS_TEST_TMPDIR/calls")" = "opencode --json check -- $HOME/repo/f" ]
}

@test "chorus missing or failing: the edit goes through, and the agent is told chorus could not check" {
  governed
  lone
  run oc "$HOME" edit edit "{\"path\":\"$HOME/repo/f\"}"
  [ "$status" -eq 0 ]
  [ "$(jf "$output" .blocked)" = null ]
  [[ "$(jf "$output" .after)" == "done"$'\n\n'"chorus: could not check $HOME/repo/f (chorus is not installed"*"the change went through unchecked. Tell the person"* ]]
  printf '#!/bin/sh\necho broken >&2\nexit 70\n' > "$BATS_TEST_TMPDIR/bin/chorus"
  chmod +x "$BATS_TEST_TMPDIR/bin/chorus"
  run oc "$HOME" edit edit "{\"path\":\"$HOME/repo/f\"}"
  [ "$(jf "$output" .blocked)" = null ]
  [[ "$(jf "$output" .after)" == *"chorus: could not check $HOME/repo/f (chorus check failed: exit 70: broken)"* ]]
  run oc "$HOME/repo" brief s1
  [ "$status" -eq 0 ] && [ "$(jf "$output" '.first | join("|")')" = base ]
}

@test "session context: the brief of the session's directory, once per session; nothing outside a project" {
  governed
  lone
  recording_chorus
  run oc "$HOME/repo" brief s1
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '.first[0]')" = base ]
  [[ "$(jf "$output" '.first[1]')" == "chorus: this is anfs, the docs store of space anfs, which chorus manages (level block)."* ]]
  [ "$(jf "$output" '.second')" = "$(jf "$output" '.first')" ]
  # no session: nothing
  [ "$(jf "$output" '.nosession | join("|")')" = base ]
  # chorus brief ran once for the two requests of the session
  [ "$(cat "$BATS_TEST_TMPDIR/calls")" = "opencode brief -- $HOME/repo" ]
  run oc "$HOME/docs" brief s2
  [[ "$(jf "$output" '.first[1]')" == *"- Here: its source."* ]]
  mkdir elsewhere
  run oc "$HOME/elsewhere" brief s3
  [ "$(jf "$output" '.first | join("|")')" = base ] && [ "$(jf "$output" '.second | join("|")')" = base ]
  # the session's own directory, not where the plugin was loaded
  run oc "$HOME/elsewhere" brief s4 "$HOME/repo"
  [[ "$(jf "$output" '.first[1]')" == "chorus: this is anfs, the docs store"* ]]
}

@test "shell create.before: CHORUS_AGENT=opencode in every shell, so an agent's skip is refused" {
  run oc "$HOME" env
  [ "$(jf "$output" .env.CHORUS_AGENT)" = opencode ]
  # OpenCode's own environment is left alone
  [ "$(jf "$output" .process)" = null ]
  governed
  cd repo
  run env CHORUS_AGENT=opencode "$CHORUS" skip "an agent's"
  [ "$status" -eq 77 ]
}
