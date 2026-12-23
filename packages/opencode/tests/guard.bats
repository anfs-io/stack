#!/usr/bin/env bats
# agm's guard in OpenCode (anfs-1cmao): agm-guard.ts loaded by guard.mjs (node, its types
# stripped) with a fake plugin API, against a stub agm that answers `hook run before-edit --json` by the
# path (main/: block, warn/: warn, skip/: a skip, else not governed) and records AGM_AGENT; and
# the adapter's hooks check|sync|remove and guard check in a temp HOME. No real opencode runs.
# Run: timeout 120 bats packages/opencode/tests/guard.bats </dev/null

load guard_helper

setup() {
  guard_setup opencode
  T="$XDG_CONFIG_HOME/opencode/plugins/agm-guard.ts"
}
g() { run node --experimental-strip-types --no-warnings "$PKG/tests/guard.mjs" opencode "$F" "$HOME/r" "$@"; }

@test "execute.before: block throws agm's reason; warn and a skip are added to the result; else nothing" {
  g edit write '{"path":"main/a.rb"}'
  [ "$status" -eq 0 ]
  [[ "$(jf "$output" .blocked)" == "agm guard: this change is blocked: $HOME/r/main/a.rb is on the default branch (main) of acme/app"*"Do not ask for a skip"* ]]
  [ "$(jf "$output" .id)" = agm-guard ]
  [ "$(jf "$output" '.hooks | join(",")')" = "shell.create.before,tool.execute.after,tool.execute.before" ]
  grep -qx "opencode hook run before-edit --json -- $HOME/r/main/a.rb" "$BATS_TEST_TMPDIR/calls"
  g edit patch '{"patchText":"*** Begin Patch\n*** Update File: ok.rb\n*** Add File: main/b.rb\n*** End Patch"}'
  [[ "$(jf "$output" .blocked)" == *"$HOME/r/main/b.rb"* ]]
  g edit edit '{"path":"warn/a.rb"}'
  [ "$(jf "$output" .blocked)" = null ]
  [[ "$(jf "$output" .after)" == *$'\n\n'"agm guard: warning: $HOME/r/warn/a.rb"* ]]
  g edit edit '{"path":"skip/a.rb"}'
  [[ "$(jf "$output" .after)" == *"the person's exception"* ]]
  g edit edit '{"path":"free/a.rb"}'
  [ "$(jf "$output" .after)" = done ]
  # outside a git work tree: agm is not run
  : > "$BATS_TEST_TMPDIR/calls"
  g edit write "{\"path\":\"$BATS_TEST_TMPDIR/main/x\"}"
  [ "$(jf "$output" .blocked)" = null ] && [ ! -s "$BATS_TEST_TMPDIR/calls" ]
  # agm's cache lists no repository: not run either
  mkdir -p "$XDG_CACHE_HOME/agm" && printf '#agm guard v1\n' > "$XDG_CACHE_HOME/agm/guard.tsv"
  g edit write '{"path":"main/a.rb"}'
  [ "$(jf "$output" .blocked)" = null ] && [ ! -s "$BATS_TEST_TMPDIR/calls" ]
}

@test "agm failing or missing: the edit goes on, the agent told; the shells get AGM_AGENT and DSM_AGENT" {
  printf '#!/bin/sh\nexit 3\n' > "$BATS_TEST_TMPDIR/bin/agm"
  g edit write '{"path":"main/a.rb"}'
  [ "$(jf "$output" .blocked)" = null ]
  [[ "$(jf "$output" .after)" == *"agm guard: could not check $HOME/r/main/a.rb (agm hook run before-edit failed: exit 3)"* ]]
  rm "$BATS_TEST_TMPDIR/bin/agm"
  g edit write '{"path":"main/a.rb"}'
  [[ "$(jf "$output" .after)" == *"agm is not installed"* ]]
  g env
  [ "$(jq -c .env <<< "$output")" = '{"AGM_AGENT":"opencode","DSM_AGENT":"opencode"}' ]
}

@test "the adapter: hooks sync links the plugin into opencode's plugins; check; a person's file is kept; remove" {
  adapter_cases "~/.config/opencode/plugins/agm-guard.ts"
}
