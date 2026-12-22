#!/usr/bin/env bats
# The Claude Code adapter: ~/.local/lib/chorus/claude/hook with fixture hook inputs on stdin, and
# its writer, ~/.local/lib/chorus/claude/settings, merging chorus's handlers into the test HOME's
# ~/.claude/settings.json beside the person's and anfs/claude's; chorus hooks; install.sh's hooks.
# jq only checks the JSON here.
# Run: bats packages/chorus/tests/claude.bats </dev/null

load helper
setup() {
  chorus_setup
  S="$HOME/.claude/settings.json"
}

hook() { "$HOOK" "$@"; }
settings() { "$SET" "$@"; }

# A PreToolUse input for <tool> with <key> (file_path, notebook_path) = <path>
edit_input() {
  printf '{"session_id":"abc","transcript_path":"/x.jsonl","cwd":"%s","permission_mode":"default","hook_event_name":"PreToolUse","tool_name":"%s","tool_input":{"old_string":"a \\"file_path\\": \\"/etc/x\\"","%s":"%s","new_string":"b"},"tool_use_id":"t1"}' \
    "${CWD:-$HOME/elsewhere}" "$1" "$2" "$3"
}

# --- the hook ----------------------------------------------------------------------------

@test "pre-edit, governed default branch: deny, with the reason and the brief" {
  governed
  run hook pre-edit < <(edit_input Edit file_path "$HOME/repo/src/a.sh")
  [ "$status" -eq 0 ]
  [ "$(jf "$output" .hookSpecificOutput.hookEventName)" = PreToolUse ]
  [ "$(jf "$output" .hookSpecificOutput.permissionDecision)" = deny ]
  local why
  why=$(jf "$output" .hookSpecificOutput.permissionDecisionReason)
  [[ "$why" == "chorus: this change is blocked: $HOME/repo/src/a.sh is on the default branch (main) of a repo the store anfs governs: work on a branch (or a job's worktree). Do not ask for a skip: tell the person, who decides."* ]]
  [[ "$why" == *$'\n\n'"chorus: this is anfs, the docs store of space anfs, which chorus manages (level block)."* ]]
  [ "$(jf "$output" '.hookSpecificOutput | has("additionalContext")')" = false ]
}

@test "pre-edit: Write and MultiEdit, a path with spaces, NotebookEdit's notebook_path, a relative path" {
  governed
  run hook pre-edit < <(edit_input Write file_path "$HOME/repo/new dir/a file.md")
  [ "$(jf "$output" .hookSpecificOutput.permissionDecision)" = deny ]
  [[ "$(jf "$output" .hookSpecificOutput.permissionDecisionReason)" == *"$HOME/repo/new dir/a file.md is on the default branch"* ]]
  run hook pre-edit < <(edit_input MultiEdit file_path "$HOME/repo/x")
  [ "$(jf "$output" .hookSpecificOutput.permissionDecision)" = deny ]
  run hook pre-edit < <(edit_input NotebookEdit notebook_path "$HOME/repo/n.ipynb")
  [ "$(jf "$output" .hookSpecificOutput.permissionDecision)" = deny ]
  CWD="$HOME/repo" run hook pre-edit < <(CWD="$HOME/repo" edit_input Edit file_path "sub/rel.txt")
  [ "$(jf "$output" .hookSpecificOutput.permissionDecision)" = deny ]
}

@test "pre-edit: not governed, or allowed: nothing, exit 0; no projects: chorus is not run" {
  governed
  repo other
  run hook pre-edit < <(edit_input Edit file_path "$HOME/other/f")
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run hook pre-edit < <(edit_input Edit file_path "/tmp/not-in-git-$$/f")
  [ "$status" -eq 0 ] && [ -z "$output" ]
  git -C repo checkout -q -b feature
  run hook pre-edit < <(edit_input Edit file_path "$HOME/repo/f")
  [ "$status" -eq 0 ] && [ -z "$output" ]
  # no input, no path, an entry it does not have: nothing
  run hook pre-edit < /dev/null
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run hook pre-edit <<< '{"tool_input":{"command":"ls"}}'
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run hook bogus < <(edit_input Edit file_path "$HOME/repo/f")
  [ "$status" -eq 0 ] && [ -z "$output" ]
  # no project (its chorus.yml gone; the cache, found again, lists none): the hook does not
  # start chorus at all
  git -C repo checkout -q main
  unstore
  chorus store list >/dev/null
  mv "$HOME/.local/bin/chorus" "$HOME/.local/bin/chorus.off"
  printf '#!/bin/sh\necho ran >> "%s/chorus.log"\n' "$BATS_TEST_TMPDIR" > "$HOME/.local/bin/chorus"
  chmod +x "$HOME/.local/bin/chorus"
  run hook pre-edit < <(edit_input Edit file_path "$HOME/repo/f")
  [ "$status" -eq 0 ] && [ -z "$output" ]
  [ ! -f "$BATS_TEST_TMPDIR/chorus.log" ]
}

@test "pre-edit, warn: no decision, the message as additionalContext; a skip: a reminder" {
  governed warn
  run hook pre-edit < <(edit_input Edit file_path "$HOME/repo/f")
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '.hookSpecificOutput | has("permissionDecision")')" = false ]
  [[ "$(jf "$output" .hookSpecificOutput.additionalContext)" == "chorus: warning: $HOME/repo/f is on the default branch (main)"*"say so to the person."* ]]
  project anfs "source: {path: ~/docs}\nrepos: [~/repo]\n"
  chorus skip --store anfs "the person's reason" >/dev/null
  run hook pre-edit < <(edit_input Edit file_path "$HOME/repo/f")
  [ "$(jf "$output" '.hookSpecificOutput | has("permissionDecision")')" = false ]
  [[ "$(jf "$output" .hookSpecificOutput.additionalContext)" == *"let through by the person's skip until"*"the person's exception"* ]]
}

@test "session-start: the brief of cwd on stdout; nothing outside a project; CHORUS_AGENT, DSM_AGENT and DSM_SESSION into CLAUDE_ENV_FILE" {
  governed
  local in='{"session_id":"abc","cwd":"%s","hook_event_name":"SessionStart","source":"startup"}'
  run hook session-start < <(printf "$in" "$HOME/repo")
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "chorus: this is anfs, the docs store of space anfs, which chorus manages (level block)." ]
  run hook session-start < <(printf "$in" "$HOME/docs")
  [[ "$output" == *"- Here: its source."* ]]
  mkdir elsewhere
  export CLAUDE_ENV_FILE="$BATS_TEST_TMPDIR/env"
  run hook session-start < <(printf "$in" "$HOME/elsewhere")
  [ "$status" -eq 0 ] && [ -z "$output" ]
  [ "$(cat "$CLAUDE_ENV_FILE")" = "export CHORUS_AGENT=claude-code"$'\n'"export DSM_AGENT=claude-code"$'\n'"export DSM_SESSION=abc" ]
  # once
  hook session-start < <(printf "$in" "$HOME/repo") >/dev/null
  [ "$(wc -l < "$CLAUDE_ENV_FILE")" -eq 3 ]
  # a session id that is not a plain word is not written
  rm "$CLAUDE_ENV_FILE"
  hook session-start < <(printf '{"session_id":"a b;c","cwd":"%s"}' "$HOME/elsewhere") >/dev/null
  [ "$(wc -l < "$CLAUDE_ENV_FILE")" -eq 2 ]
}

@test "the hook runs under macOS's bash 3.2 too" {
  [[ -x /bin/bash ]] && /bin/bash -c '[ "${BASH_VERSINFO[0]}" -lt 5 ]' || skip "no bash 3.2 at /bin/bash"
  governed
  run /bin/bash "$HOOK" pre-edit < <(edit_input Edit file_path "$HOME/repo/f")
  [ "$(jf "$output" .hookSpecificOutput.permissionDecision)" = deny ]
}

# --- the writer --------------------------------------------------------------------------

# the hook handlers of <event>: command (H: ours), args, matcher, timeout
handlers() {
  jq -r --arg e "$1" '.hooks[$e] // [] | .[] | (.matcher // "") as $m | .hooks[] |
    [(.command | if . == env.HOOK then "H" else . end), ((.args // []) | join(" ")), $m, (.timeout | tostring)] | join("|")' "$S"
}

@test "install: SessionStart and PreToolUse, exec form, the absolute path; idempotent; status ok" {
  run settings install
  [ "$status" -eq 0 ]
  [ "$output" = "chorus claude settings: written (~/.claude/settings.json: the brief at SessionStart, chorus check before an edit)" ]
  [ "$(handlers SessionStart)" = "H|session-start||5" ]
  [ "$(handlers PreToolUse)" = "H|pre-edit|Edit|Write|MultiEdit|NotebookEdit|5" ]
  [ "$(jq '[.hooks[][] | .hooks[] | select(.type != "command" or (.args | type) != "array")] | length' "$S")" -eq 0 ]
  [ "$(stat -f %Lp "$S" 2>/dev/null || stat -c %a "$S")" = 600 ]
  local sum
  sum=$(cksum < "$S")
  run settings install
  [ "$output" = "chorus claude settings: up to date (~/.claude/settings.json)" ]
  [ "$(cksum < "$S")" = "$sum" ]
  run settings status
  [ "$status" -eq 0 ] && [ "$output" = "chorus claude settings: ok (~/.claude/settings.json)" ]
  run settings status --json
  [ "$(jf "$output" .state)" = ok ]
}

@test "the person's and anfs/claude's hooks are kept, in place; remove takes only ours" {
  mkdir -p "$HOME/.claude"
  cat > "$S" <<EOF
{
  "permissions": {"allow": ["Bash(ls:*)"]},
  "model": "opus",
  "hooks": {
    "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "/usr/local/bin/guard", "args": ["x"]}]}],
    "SessionStart": [{"hooks": [{"type": "command", "command": "$HOME/.local/lib/wsm.d/claude/hook", "args": ["session-start"], "timeout": 10}]}],
    "Stop": [{"hooks": [{"type": "command", "command": "$HOME/.local/lib/wsm.d/claude/hook", "args": ["listen"], "asyncRewake": true}]}]
  },
  "statusLine": {"type": "command", "command": "'$HOME/.local/lib/wsm.d/claude/hook' statusline"}
}
EOF
  local before
  before=$(jq -S . "$S")
  run settings status
  [ "$output" = "chorus claude settings: missing (~/.claude/settings.json)" ]
  settings install >/dev/null
  [ "$(handlers PreToolUse)" = $'/usr/local/bin/guard|x|Bash|null\nH|pre-edit|Edit|Write|MultiEdit|NotebookEdit|5' ]
  [ "$(handlers SessionStart)" = "$HOME/.local/lib/wsm.d/claude/hook|session-start||10"$'\n'"H|session-start||5" ]
  [ "$(handlers Stop)" = "$HOME/.local/lib/wsm.d/claude/hook|listen||null" ]
  [ "$(jq -r .model "$S")" = opus ]
  [[ "$(jq -r .statusLine.command "$S")" == *"/wsm.d/claude/hook' statusline" ]]
  # an older entry of ours (another path to the hook): outdated, then replaced
  jq '.hooks.SessionStart += [{"hooks":[{"type":"command","command":"/old/.local/lib/chorus/claude/hook","args":["session-start"]}]}]' "$S" > "$S.n" && mv "$S.n" "$S"
  run settings status
  [ "$status" -eq 1 ] && [[ "$output" == *"chorus claude settings: outdated"* && "$output" == *"chorus hooks install writes them"* ]]
  settings install >/dev/null
  [ "$(handlers SessionStart | grep -c /old/)" -eq 0 ]
  run settings remove
  [ "$status" -eq 0 ]
  [ "$(jq -S . "$S")" = "$before" ]
  run settings status
  [ "$output" = "chorus claude settings: missing (~/.claude/settings.json)" ]
}

@test "remove: the file goes when nothing else is in it; a link and a file that is not JSON are refused" {
  settings install >/dev/null
  settings remove >/dev/null
  [ ! -e "$S" ]
  [ -d "$HOME/.claude" ]
  # a link
  printf '{}\n' > "$BATS_TEST_TMPDIR/real.json"
  ln -s "$BATS_TEST_TMPDIR/real.json" "$S"
  run settings install
  [ "$status" -eq 1 ] && [[ "$output" == *"is a link: chorus writes its Claude Code hooks only into a file"* ]]
  run settings status
  [ "$status" -eq 1 ] && [[ "$output" == *"refused"* ]]
  [ "$(cat "$BATS_TEST_TMPDIR/real.json")" = "{}" ]
  rm "$S"
  # not a JSON object
  printf '[1, 2]\n' > "$S"
  run settings install
  [ "$status" -eq 1 ] && [[ "$output" == *"is not a JSON object"* ]]
  run settings status --json
  [ "$(jf "$output" .state)" = invalid ]
  [ "$(cat "$S")" = "[1, 2]" ]
}

# --- chorus hooks, install.sh ----------------------------------------------------------------

# anfs/claude installed, as ppm records it: a tracker, and the source's package.yml with meta.agent
installed_claude() {
  mkdir -p .local/state/ppm/installed/anfs .local/share/anfs/sources/anfs/extensions/packages/claude
  printf 'version: 0.1.4\n' > .local/state/ppm/installed/anfs/claude.yml
  printf 'version: 0.1.4\nmeta:\n  agent: claude-code\n' > .local/share/anfs/sources/anfs/extensions/packages/claude/package.yml
}

@test "chorus hooks: install only where the harness is installed; status; remove" {
  run chorus hooks install
  [ "$status" -eq 0 ]
  [[ "$output" == *"claude-code: not installed (no installed package declares meta.agent claude-code)"* ]]
  [ ! -e "$S" ]
  run chorus hooks status
  [ "${lines[0]}" = "claude-code"$'\t'"not installed"$'\t'"-"$'\t'"-"$'\t'"-" ]
  installed_claude
  run chorus hooks install
  [ "$status" -eq 0 ] && [[ "$output" == *"chorus claude settings: written"* ]]
  run chorus hooks status --json
  [ "$(jf "$output" '.[0].harness')" = claude-code ]
  [ "$(jf "$output" '.[0].status')" = ok ]
  [ "$(jf "$output" '.[0].package')" = anfs/claude ]
  run chorus hooks remove
  [ "$status" -eq 0 ]
  [ ! -e "$S" ]
}

@test "install.sh: post_install writes the hooks, post_remove takes them out" {
  installed_claude
  run bash -c 'ppm_fail() { echo "FAIL: $*"; }; user_message() { echo "MSG: $*"; }
    source "$1/install.sh"; post_install' _ "$PKG"
  [ "$status" -eq 0 ]
  [[ "$output" == *"chorus claude settings: written"* && "$output" != *FAIL* ]]
  [[ "$output" == *"MSG: chorus found no docs store here: a space names its own in its space.yml, stores: {docs: <repository name>}"* ]]
  [ -f "$S" ]
  [ ! -e .config/chorus ]
  run bash -c 'ppm_fail() { echo "FAIL: $*"; }; user_message() { echo "MSG: $*"; }
    source "$1/install.sh"; post_remove' _ "$PKG"
  [ "$status" -eq 0 ]
  [ ! -e "$S" ]
}
