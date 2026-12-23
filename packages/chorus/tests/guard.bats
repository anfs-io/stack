#!/usr/bin/env bats
# The guard through chorus's end (anfs-ov2uo): an agent's edit on a governed repository's default
# branch is denied before, during and after chorus 1.0.0's remove. A real space (the real wsm
# installs it from a local organisation's source, its repository a real git clone), the real agm
# and anfs/claude's real agm hook and settings writer, from the core checkout (anfs/claude's test
# helper finds it: ANFS_TEST_LIB, else beside). The space starts with chorus 0.x's top-level guard:
# that agm does not read; pre_remove refuses until `wsm migrate` moves it; after post_remove the
# handlers left in ~/.claude/settings.json still deny. No real claude runs.
# Run: ANFS_TEST_LIB=<core>/distro/lib/anfs timeout 300 bats packages/chorus/tests/guard.bats </dev/null

load ../../claude/tests/helper

setup() {
  CHORUS=$(cd -P "$BATS_TEST_DIRNAME/.." && pwd -P)
  # anfs/claude's helper, from its own directory (it finds its package and the core from there)
  local here="$BATS_TEST_DIRNAME"
  BATS_TEST_DIRNAME="$CHORUS/../claude/tests"
  claude_setup
  BATS_TEST_DIRNAME="$here"
  AGM="$CORE/packages/agm/home/.local/bin/agm"
  [[ -x "$AGM" ]] || skip "no agm in the core checkout ($AGM)"
  mkdir -p "$HOME/.local/lib/agm.d" "$HOME/.config/agm"
  ln -s "$PKG/home/.local/lib/agm.d/claude" "$HOME/.local/lib/agm.d/claude"
  ln -s "$AGM" "$HOME/.local/bin/agm"
  ln -s "$CORE/packages/agm/home/.local/lib/agm" "$HOME/.local/lib/agm"
  ln -s "$CORE/packages/agm/home/.config/agm/agm.env" "$HOME/.config/agm/agm.env"
  ln -s "$AGM" "$BATS_TEST_TMPDIR/bin/agm"
  ln -s "$WSM" "$BATS_TEST_TMPDIR/bin/wsm"
  export GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig" GIT_CONFIG_NOSYSTEM=1
  printf '[user]\n  name = t\n  email = t@t\n[init]\n  defaultBranch = main\n' > "$GIT_CONFIG_GLOBAL"
  git init -q --bare "$BATS_TEST_TMPDIR/app.git"
  git clone -q "$BATS_TEST_TMPDIR/app.git" "$BATS_TEST_TMPDIR/seed" 2>/dev/null
  git -C "$BATS_TEST_TMPDIR/seed" commit -q --allow-empty -m one
  git -C "$BATS_TEST_TMPDIR/seed" push -q origin main
  SRC=$(mksource acme)
  space_def acme <<YML
repositories:
  - url: $BATS_TEST_TMPDIR/app.git
guard: {level: block, except: [docs]}
YML
  wsm install acme -y </dev/null >/dev/null
  SP="$HOME/spaces/acme"
  [ -d "$SP/app/.git" ]
  unset AGM_AGENT DSM_AGENT DSM_SESSION CHORUS_AGENT
  S="$HOME/.claude/settings.json"
  # the live order: chorus 0.x's handlers (its hook gone with the package's files), then agm's
  mkdir -p "$HOME/.claude"
  jq -n --arg h "$HOME/.local/lib/chorus/claude/hook" '{hooks: {
    SessionStart: [{hooks: [{type: "command", command: $h, args: ["session-start"]}]}],
    PreToolUse: [{matcher: "Edit|Write|MultiEdit|NotebookEdit", hooks: [{type: "command", command: $h, args: ["pre-edit"]}]}]}}' > "$S"
  "$SET" install >/dev/null
}

# Every PreToolUse handler in settings.json, run as Claude Code runs it, on an edit of <path>: the
# decisions, one word each (none for no output)
decisions() {
  local cmd args out json
  json='{"session_id":"s1","cwd":"'"$SP"'","tool_name":"Edit","tool_input":{"file_path":"'"$1"'"}}'
  while IFS=$'\t' read -r cmd args; do
    [[ -x "$cmd" ]] || { echo "missing"; continue; }
    # shellcheck disable=SC2086
    out=$("$cmd" $args <<< "$json") || true
    if [[ -z "$out" ]]; then echo none; else jq -r '.hookSpecificOutput.permissionDecision // "note"' <<< "$out"; fi
  done < <(jq -r '.hooks.PreToolUse[] | .hooks[] | [.command, ((.args // []) | join(" "))] | @tsv' "$S")
}

chorus_hook() {
  run bash -c 'user_message() { echo "msg: $*"; }; ppm_fail() { echo "fail: $*"; return 1; }
    source "$1/install.sh"; '"$1" _ "$CHORUS"
}

@test "the guard denies before, during and after chorus's remove; the remove waits for wsm migrate" {
  # the old shape: agm does not read it (chorus 0.x did); pre_remove refuses, naming the space
  [ "$(decisions "$SP/app/README.md" | sort | paste -sd' ' -)" = "missing none" ]
  chorus_hook pre_remove
  [ "$status" -eq 1 ]
  [[ "$output" == *"acme/anfs/spaces/space.yml: the old top-level guard:"*"wsm migrate"* ]]
  # the person's step: the guard moves to agm's before-edit hook, and agm denies at once
  wsm migrate acme </dev/null >/dev/null
  [ "$(yq '.agents.hooks."before-edit".guard.level' "$SRC/spaces/space.yml")" = block ]
  [ "$(yq 'has("guard")' "$SRC/spaces/space.yml")" = false ]
  [ "$(decisions "$SP/app/README.md" | sort | paste -sd' ' -)" = "deny missing" ]
  run "$AGM" guard check "$SP/app/README.md"
  [ "$status" -eq 1 ]
  # now the remove goes on: chorus's handlers out, agm's left, and they still deny
  chorus_hook pre_remove
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  chorus_hook post_remove
  [ "$status" -eq 0 ]
  not grep -q '/chorus/claude/hook' "$S"
  [ "$(decisions "$SP/app/README.md")" = deny ]
  # on a branch: allowed
  git -C "$SP/app" switch -q -c work
  [ "$(decisions "$SP/app/README.md")" = none ]
}
