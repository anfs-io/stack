#!/usr/bin/env bats
# anfs/chorus 1.0.0's install.sh: what undoes chorus 0.x. pre_remove and post_install refuse until
# agm guards in chorus's place (a stub agm check, a stub wsm listing the spaces' files); post_install
# takes 0.x's hooks out of the harnesses, everyone else's kept; post_remove does that and puts
# ~/.config/chorus back as it was before chorus, and the cache. HOME and every XDG_* directory are
# the test's (TMPDIR's). guard.bats runs the real agm through the real ppm remove.
# Run: timeout 120 bats packages/chorus/tests/install.bats </dev/null

setup() {
  PKG=$(cd -P "$BATS_TEST_DIRNAME/.." && pwd -P)
  export HOME="$BATS_TEST_TMPDIR/home"
  unset XDG_CONFIG_HOME XDG_STATE_HOME XDG_DATA_HOME XDG_CACHE_HOME PI_CODING_AGENT_DIR
  mkdir -p "$HOME/.claude" "$HOME/.config/chorus/hubs.d" "$HOME/.config/chorus/repos.d" \
    "$HOME/.config/opencode/plugins" "$HOME/.pi/agent/extensions" "$HOME/.cache/chorus/reports" \
    "$HOME/.local/state/chorus" "$BATS_TEST_TMPDIR/bin"
  STUB="$BATS_TEST_TMPDIR/bin"
  # jq and yq beside the stubs; never the person's agm or wsm
  local t; for t in jq yq; do ln -s "$(command -v "$t")" "$STUB/$t"; done
  export PATH="$STUB:/usr/bin:/bin" CHECK="$BATS_TEST_TMPDIR/check.json" LS="$BATS_TEST_TMPDIR/ls.json"
  printf '#!/bin/sh\n[ "$1 $2" = "check --json" ] && cat "$CHECK"\n' > "$STUB/agm"
  printf '#!/bin/sh\n[ "$*" = "ls --all --json" ] && cat "$LS"\n' > "$STUB/wsm"
  chmod +x "$STUB/agm" "$STUB/wsm"
  SPACE="$BATS_TEST_TMPDIR/space.yml"
  printf 'agents: {hooks: {before-edit: {guard: block}}}\n' > "$SPACE"
  printf '[{"space":"acme","file":"%s"}]\n' "$SPACE" > "$LS"
  ready
  cat > "$HOME/.claude/settings.json" <<JSON
{"model": "x", "hooks": {
  "SessionStart": [{"hooks": [{"type": "command", "command": "$HOME/.local/lib/chorus/claude/hook", "args": ["session-start"]}]},
                   {"hooks": [{"type": "command", "command": "$HOME/.local/lib/agm.d/claude/hook", "args": ["start"]}]}],
  "PreToolUse": [{"matcher": "Edit|Write|MultiEdit|NotebookEdit", "hooks": [{"type": "command", "command": "$HOME/.local/lib/chorus/claude/hook", "args": ["pre-edit"]}]},
                 {"matcher": "Edit|Write|MultiEdit|NotebookEdit", "hooks": [{"type": "command", "command": "$HOME/.local/lib/agm.d/claude/hook", "args": ["before-edit"]}]}],
  "Stop": [{"hooks": [{"type": "command", "command": "$HOME/.local/lib/chorus/claude/hook", "args": ["stop"]}]}]}}
JSON
  ln -s "$HOME/.local/lib/chorus/opencode/chorus.ts" "$HOME/.config/opencode/plugins/chorus.ts"
  ln -s "$HOME/.local/lib/chorus/pi/chorus.ts" "$HOME/.pi/agent/extensions/chorus.ts"
  ln -s "$HOME/elsewhere.ts" "$HOME/.config/opencode/plugins/mine.ts"
  printf '# chorus settings for this machine\nCHORUS_LEVEL=warn\nCHORUS_UI_URL=https://ui.example\n' > "$HOME/.config/chorus/chorus.local.env"
  # an old ppm's links, whose source is gone
  ln -s "$HOME/.local/share/ppm/gone/hubs.d/a.yml" "$HOME/.config/chorus/hubs.d/a.yml"
  ln -s "$HOME/.local/share/ppm/gone/repos.d/b.yml" "$HOME/.config/chorus/repos.d/b.yml"
  echo '{}' > "$HOME/.local/state/chorus/skips.jsonl"
  echo x > "$HOME/.cache/chorus/projects.tsv"
}

# agm guards: its hooks in place, a guard row ok
ready() {
  echo '[{"harness":"claude","part":"hooks","scope":"user","status":"ok","detail":"","space":null},
         {"harness":"opencode","part":"hooks","scope":"user","status":"skipped","detail":"not installed","space":null},
         {"harness":"opencode","part":"hooks","scope":"acme","status":"unsupported","detail":"start","space":"acme"},
         {"harness":"*","part":"guard","scope":"acme","status":"ok","detail":"level block (acme)","space":"acme"}]' > "$CHECK"
}

hook() {
  run bash -c 'user_message() { echo "msg: $*"; }; ppm_fail() { echo "fail: $*"; return 1; }
    source "$1/install.sh"; '"$1" _ "$PKG"
}

@test "post_install and pre_remove refuse while agm's hooks are missing or a space has the old guard:, and change nothing" {
  cp "$HOME/.claude/settings.json" "$BATS_TEST_TMPDIR/before.json"
  echo '[{"harness":"claude","part":"hooks","scope":"user","status":"outdated","detail":"claude settings: outdated","space":null}]' > "$CHECK"
  hook post_install
  [ "$status" -eq 1 ]
  [[ "$output" == *"fail: chorus 1.0.0 takes chorus's guard out only once agm guards in its place"* ]]
  [[ "$output" == *"claude hooks user: outdated"* && "$output" == *"next: agm sync"* ]]
  ready
  printf 'guard: {level: block}\n' > "$SPACE"
  hook pre_remove
  [ "$status" -eq 1 ]
  [[ "$output" == *"space.yml: the old top-level guard:"*"wsm migrate"* && "$output" == *"-f: remove it anyway"* ]]
  cmp "$HOME/.claude/settings.json" "$BATS_TEST_TMPDIR/before.json"
  [ -L "$HOME/.config/opencode/plugins/chorus.ts" ]
  rm -f "$STUB/agm"
  hook pre_remove
  [ "$status" -eq 1 ]
  [[ "$output" == *"agm is not installed"* ]]
}

@test "pre_remove: agm guards, or a reinstall (keep_tracker): it goes on" {
  hook pre_remove
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf 'guard: {level: block}\n' > "$SPACE"
  run bash -c 'keep_tracker=true; source "$1/install.sh"; pre_remove' _ "$PKG"
  [ "$status" -eq 0 ]
}

@test "post_install: chorus's handlers out, agm's and the person's kept; plugins out; the level copied, once" {
  hook post_install
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"next: ppm remove anfs/chorus"* ]]
  f="$HOME/.claude/settings.json"
  [ "$(jq -r '.model' "$f")" = x ]
  not grep -q '/chorus/claude/hook' "$f"
  [ "$(jq -r '.hooks.PreToolUse[0].hooks[0].args[0]' "$f")" = before-edit ]
  [ "$(jq -r '.hooks.SessionStart | length' "$f")" = 1 ]
  [ "$(jq -r '.hooks.Stop // "gone"' "$f")" = gone ]
  [ ! -L "$HOME/.config/opencode/plugins/chorus.ts" ]
  [ ! -L "$HOME/.pi/agent/extensions/chorus.ts" ]
  [ -L "$HOME/.config/opencode/plugins/mine.ts" ]
  grep -qx 'AGM_GUARD_LEVEL=warn' "$HOME/.config/agm/agm.local.env"
  grep -qx 'DSM_UI_URL=https://ui.example' "$HOME/.config/dsm/dsm.local.env"
  hook post_install
  [ "$status" -eq 0 ]
  [ "$(grep -c AGM_GUARD_LEVEL "$HOME/.config/agm/agm.local.env")" = 1 ]
}

@test "post_remove: the harnesses, ~/.config/chorus as it was before chorus, the cache; the state left" {
  hook post_remove
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  not grep -q '/chorus/claude/hook' "$HOME/.claude/settings.json"
  [ "$(jq -r '.hooks.PreToolUse | length' "$HOME/.claude/settings.json")" = 1 ]
  [ ! -L "$HOME/.pi/agent/extensions/chorus.ts" ]
  [ ! -e "$HOME/.config/chorus" ]
  [[ "$output" == *"Took ~/.config/chorus away"* ]]
  grep -qx 'AGM_GUARD_LEVEL=warn' "$HOME/.config/agm/agm.local.env"
  grep -qx 'DSM_UI_URL=https://ui.example' "$HOME/.config/dsm/dsm.local.env"
  [ ! -e "$HOME/.cache/chorus" ]
  [ -f "$HOME/.local/state/chorus/skips.jsonl" ]
  [[ "$output" == *"Left in place: \$XDG_STATE_HOME/chorus"* ]]
}

@test "post_remove: what is not chorus's in ~/.config/chorus is left, and said; a settings.json with only chorus's hooks goes" {
  echo 'MINE=1' >> "$HOME/.config/chorus/chorus.local.env"
  echo 'a: 1' > "$HOME/real.yml"
  ln -s "$HOME/real.yml" "$HOME/.config/chorus/repos.d/live.yml"
  printf '{"hooks": {"PreToolUse": [{"matcher": "Edit", "hooks": [{"type": "command", "command": "%s/.local/lib/chorus/claude/hook"}]}]}}\n' "$HOME" > "$HOME/.claude/settings.json"
  hook post_remove
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.claude/settings.json" ]
  [ -f "$HOME/.config/chorus/chorus.local.env" ]
  [ -L "$HOME/.config/chorus/repos.d/live.yml" ]
  [ ! -L "$HOME/.config/chorus/repos.d/b.yml" ]
  [ ! -e "$HOME/.config/chorus/hubs.d" ]
  [[ "$output" == *"not chorus 1.0.0's to take: chorus.local.env repos.d/live.yml"* ]]
}

@test "post_remove under a reinstall (keep_tracker) changes nothing; -f with no guard in place says so" {
  cp "$HOME/.claude/settings.json" "$BATS_TEST_TMPDIR/before.json"
  run bash -c 'keep_tracker=true; user_message() { echo "msg: $*"; }; source "$1/install.sh"; post_remove' _ "$PKG"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  cmp "$HOME/.claude/settings.json" "$BATS_TEST_TMPDIR/before.json"
  printf 'guard: {level: block}\n' > "$SPACE"
  run bash -c 'force=true; user_message() { echo "msg: $*"; }; source "$1/install.sh"; post_remove' _ "$PKG"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Removed with -f: agm does not guard in chorus's place yet"* ]]
}

@test "the package is install.sh, its README and its tests: no tool, no adapter, no ui" {
  [ ! -e "$PKG/home" ]
  [ ! -e "$PKG/ui" ]
  [ ! -e "$PKG/bin" ]
  [ "$(yq -r '.version' "$PKG/package.yml")" = 1.0.0 ]
  [ "$(yq -r '.depends | join(" ")' "$PKG/package.yml")" = anfs/agm ]
  [ "$(yq -r '.meta | keys | join(" ")' "$PKG/package.yml")" = layer ]
}

not() { ! "$@"; }
