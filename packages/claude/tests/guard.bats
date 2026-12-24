#!/usr/bin/env bats
# lib/agm.d/claude/hook: agm's lifecycle hooks in Claude Code (anfs-1msga): start and before-edit
# (the guard, anfs-1cmao). The hook as Claude Code runs it
# (the event's JSON on stdin), against the core checkout's real agm with a stub wsm naming a space
# whose repository is a real git repo in the test's temp dir; the settings writer putting its
# handlers in beside another owner's, keeping them; and the adapter's guard check. No real claude runs.
# Run: timeout 300 bats packages/claude/tests/guard.bats </dev/null

load helper

setup() {
  claude_setup
  AGM="$CORE/packages/agm/home/.local/bin/agm"
  [[ -x "$AGM" ]] || skip "no agm in the core checkout ($AGM)"
  mkdir -p "$HOME/.local/lib/agm.d" "$HOME/.config/agm"
  ln -s "$PKG/home/.local/lib/agm.d/claude" "$HOME/.local/lib/agm.d/claude"
  # agm, its library and settings: claude_setup links them (the messages line's agm); again here
  ln -sfn "$AGM" "$HOME/.local/bin/agm"
  ln -sfn "$CORE/packages/agm/home/.local/lib/agm" "$HOME/.local/lib/agm"
  ln -sfn "$CORE/packages/agm/home/.config/agm/agm.env" "$HOME/.config/agm/agm.env"
  GUARD="$HOME/.local/lib/agm.d/claude/hook"
  export GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig" GIT_CONFIG_NOSYSTEM=1
  printf '[user]\n  name = t\n  email = t@t\n[init]\n  defaultBranch = main\n' > "$GIT_CONFIG_GLOBAL"
  SP="$HOME/spaces/acme"
  mkdir -p "$SP/app" "$BATS_TEST_TMPDIR/fx"
  git -C "$SP/app" init -q && git -C "$SP/app" commit -q --allow-empty -m one
  printf 'agents: {hooks: {before-edit: {guard: block}}}\n' > "$SP/space.yml"
  printf '[{"space":"acme","dir":"%s","file":"%s/space.yml"}]\n' "$SP" "$SP" > "$BATS_TEST_TMPDIR/fx/ls.json"
  printf '[{"repository":"acme/app","space":"acme","name":"app","dir":"%s/app"}]\n' "$SP" > "$BATS_TEST_TMPDIR/fx/repos.json"
  # agm reads the spaces from wsm: a stub on PATH, ahead of the real one (~/.local/bin is not on it)
  cat > "$BATS_TEST_TMPDIR/bin/wsm" <<STUB
#!/usr/bin/env bash
case "\$*" in
  # wsm ls --json gives each space's sections (agm reads no space.yml): read from it at the call
  "ls --all --json") s=\$(yq ea -o json -I0 '[select(tag == "!!map")] | (.[] as \$x ireduce ({}; . * \$x)) | with_entries(select(.key == "agents" or .key == "stores"))' "$SP/space.yml" 2>/dev/null)
                     jq -c --argjson s "\${s:-null}" 'map(. + {sections: (\$s // {})})' "$BATS_TEST_TMPDIR/fx/ls.json" ;;
  "repo ls --all --json") cat "$BATS_TEST_TMPDIR/fx/repos.json" ;;
  # wsm run (anfs-7lsa5): where it ran, and with what stdin; what it says, the fixture's
  run) { echo "\$PWD"; [ -t 0 ] && echo terminal || echo none; } > "$BATS_TEST_TMPDIR/fx/enter.ran"
       cat "$BATS_TEST_TMPDIR/fx/enter.txt" 2>/dev/null || true ;;
  *) echo '[]' ;;
esac
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/wsm"
  ln -s "$AGM" "$BATS_TEST_TMPDIR/bin/agm"
  unset AGM_AGENT DSM_AGENT DSM_SESSION
}

# The hook's entry <entry> with the event <json> on stdin
hook() { run bash -c '"$1" "$2" <<< "$3"' _ "$GUARD" "$1" "$2"; }
edit() { hook before-edit '{"session_id":"s1","cwd":"'"$SP"'","tool_name":"Edit","tool_input":{"file_path":"'"$1"'"}}'; }

@test "before-edit: a governed repo's default branch is denied, agm's reason with it" {
  edit "$SP/app/README.md"
  [ "$status" -eq 0 ]
  [ "$(jq -r .hookSpecificOutput.permissionDecision <<< "$output")" = deny ]
  [ "$(jq -r .hookSpecificOutput.hookEventName <<< "$output")" = PreToolUse ]
  [[ "$(jq -r .hookSpecificOutput.permissionDecisionReason <<< "$output")" == "agm guard: this change is blocked: $SP/app/README.md is on the default branch (main) of acme/app"*"Do not ask for a skip"* ]]
  # a relative path, by the session's cwd
  edit "app/new.rb"
  [ "$(jq -r .hookSpecificOutput.permissionDecision <<< "$output")" = deny ]
  # NotebookEdit's notebook_path
  hook before-edit '{"cwd":"'"$SP"'","tool_input":{"notebook_path":"'"$SP"'/app/n.ipynb"}}'
  [ "$(jq -r .hookSpecificOutput.permissionDecision <<< "$output")" = deny ]
}

@test "before-edit: nothing on a branch, outside every repo, with no agm; warn and a skip are context" {
  git -C "$SP/app" switch -q -c work
  edit "$SP/app/README.md"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  git -C "$SP/app" switch -q main
  edit "$BATS_TEST_TMPDIR/elsewhere.txt"
  [ -z "$output" ]
  printf 'agents: {hooks: {before-edit: {guard: warn}}}\n' > "$SP/space.yml"
  edit "$SP/app/README.md"
  [ "$(jq -r '.hookSpecificOutput | has("permissionDecision")' <<< "$output")" = false ]
  [[ "$(jq -r .hookSpecificOutput.additionalContext <<< "$output")" == "agm guard: warning: "* ]]
  printf 'agents: {hooks: {before-edit: {guard: block}}}\n' > "$SP/space.yml"
  ( cd "$SP" && ANFS_TEST_TERMINAL=1 "$AGM" skip "a release" </dev/null >/dev/null )
  edit "$SP/app/README.md"
  [[ "$(jq -r .hookSpecificOutput.additionalContext <<< "$output")" == *"the person's exception"* ]]
  # no agm: the hook does nothing (the guard is not this machine's)
  rm "$BATS_TEST_TMPDIR/bin/agm" "$HOME/.local/bin/agm"
  edit "$SP/app/README.md"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "start: AGM_AGENT, DSM_AGENT and DSM_SESSION into CLAUDE_ENV_FILE, once; the start hook's text as context" {
  export CLAUDE_ENV_FILE="$BATS_TEST_TMPDIR/env"
  hook start '{"session_id":"abc-1","cwd":"'"$SP"'"}'
  [ "$status" -eq 0 ] && [ -z "$output" ]
  # a start hook: its text is the session's context
  printf 'agents: {hooks: {start: {read: [NOTES.md]}, before-edit: {guard: block}}}\n' > "$SP/space.yml"
  printf 'the notes\n"quoted"\n' > "$SP/NOTES.md"
  hook start '{"session_id":"abc-1","cwd":"'"$SP"'/app"}'
  [ "$(jq -r .hookSpecificOutput.hookEventName <<< "$output")" = SessionStart ]
  [ "$(jq -r .hookSpecificOutput.additionalContext <<< "$output")" = $'the notes\n"quoted"' ]
  hook start '{"session_id":"abc-1","cwd":"'"$SP"'"}'
  [ "$(cat "$CLAUDE_ENV_FILE")" = $'export AGM_AGENT=claude-code\nexport DSM_AGENT=claude-code\nexport DSM_SESSION=abc-1' ]
  # an agent's skip, in that shell, is refused
  run bash -c 'source "$1"; cd "$2" && ANFS_TEST_TERMINAL=1 "$3" skip "please" </dev/null' _ "$CLAUDE_ENV_FILE" "$SP" "$AGM"
  [ "$status" -eq 77 ]
}

@test "start: wsm run in the session's directory with no terminal; what it said first in the context" {
  hook start '{"session_id":"abc-1","cwd":"'"$SP"'"}'
  [ "$status" -eq 0 ] && [ -z "$output" ]
  [ "$(cat "$BATS_TEST_TMPDIR/fx/enter.ran")" = "$SP"$'\nnone' ]
  printf 'wsm: acme: linked 1 file\nwsm: acme: not done (on_enter ask, no terminal): clone "app"; wsm install acme does it\n' > "$BATS_TEST_TMPDIR/fx/enter.txt"
  hook start '{"session_id":"abc-1","cwd":"'"$SP"'"}'
  [ "$(jq -r .hookSpecificOutput.additionalContext <<< "$output")" = $'wsm: acme: linked 1 file\nwsm: acme: not done (on_enter ask, no terminal): clone "app"; wsm install acme does it' ] || { echo "$output"; false; }
  # with the start hook's own text: wsm's first, then a blank line
  printf 'agents: {hooks: {start: {read: [NOTES.md]}, before-edit: {guard: block}}}\n' > "$SP/space.yml"
  printf 'the notes\n' > "$SP/NOTES.md"
  hook start '{"session_id":"abc-1","cwd":"'"$SP"'"}'
  [ "$(jq -r .hookSpecificOutput.additionalContext <<< "$output")" = $'wsm: acme: linked 1 file\nwsm: acme: not done (on_enter ask, no terminal): clone "app"; wsm install acme does it\n\nthe notes' ] || { echo "$output"; false; }
}

@test "the settings: the guard's handlers beside another owner's; each kept by the other; the adapter's guard check" {
  S="$HOME/.claude/settings.json"
  # someone else's pre-edit handler is there first
  mkdir -p "$HOME/.claude"
  printf '{"hooks":{"PreToolUse":[{"matcher":"Edit|Write","hooks":[{"type":"command","command":"%s/.local/lib/other/hook","args":["pre-edit"]}]}]}}\n' "$HOME" > "$S"
  run "$HOME/.local/lib/agm.d/claude/adapter" guard check
  [ "$status" -eq 1 ]
  [[ "$output" == *"not in ~/.claude/settings.json (agm sync)"* ]]
  "$SET" install >/dev/null
  pre() { jq -r '[.hooks.PreToolUse[] | .hooks[] | (.command | sub(".*/\\.local/lib/"; "")) + " " + ((.args // []) | join(" "))] | join(",")' "$S"; }
  [ "$(pre)" = "other/hook pre-edit,agm.d/claude/hook before-edit" ]
  run "$HOME/.local/lib/agm.d/claude/adapter" guard check
  [ "$status" -eq 0 ] && [[ "$output" == "the guard's before-edit hook is in ~/.claude/settings.json" ]]
  # ours out: the other's stay
  "$SET" remove >/dev/null
  [ "$(pre)" = "other/hook pre-edit" ]
}
