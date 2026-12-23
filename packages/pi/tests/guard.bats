#!/usr/bin/env bats
# agm's guard in Pi (anfs-1cmao): agm-guard.ts loaded by guard.mjs (node, its types stripped) with
# a fake ExtensionAPI, against a stub agm (guard_helper.bash); and the adapter's hooks
# check|sync|remove and guard check in a temp HOME. No real pi runs.
# Run: timeout 120 bats packages/pi/tests/guard.bats </dev/null

load guard_helper

setup() {
  guard_setup pi
  T="$HOME/.pi/agent/extensions/agm-guard.ts"
}
g() { run node --experimental-strip-types --no-warnings "$PKG/tests/guard.mjs" pi "$F" "$@"; }
e() { g edit "$1" "$2" "$HOME/r"; }

@test "tool_call: block is {block, reason}, the person notified; warn and a skip added to the result; else nothing" {
  e write main/a.rb
  [ "$status" -eq 0 ]
  [ "$(jf "$output" .call.block)" = true ]
  [[ "$(jf "$output" .call.reason)" == "agm guard: this change is blocked: $HOME/r/main/a.rb is on the default branch (main) of acme/app"*"Do not ask for a skip"* ]]
  [ "$(jf "$output" '.notified[0][0]')" = error ]
  [ "$(jf "$output" '.handlers | join(",")')" = "tool_call,tool_result" ]
  grep -qx "pi hook run before-edit --json -- $HOME/r/main/a.rb" "$BATS_TEST_TMPDIR/calls"
  e edit @main/b.rb
  [[ "$(jf "$output" .call.reason)" == *"$HOME/r/main/b.rb"* ]]
  e edit warn/a.rb
  [ "$(jf "$output" .call)" = null ]
  [[ "$(jf "$output" '.result.content[-1].text')" == "agm guard: warning: $HOME/r/warn/a.rb"* ]]
  e write skip/a.rb
  [[ "$(jf "$output" '.result.content[-1].text')" == *"the person's exception"* ]]
  e write free/a.rb
  [ "$(jf "$output" .result)" = null ]
  e read main/a.rb
  [ "$(jf "$output" .call)" = null ]
  : > "$BATS_TEST_TMPDIR/calls"
  g edit write "$BATS_TEST_TMPDIR/main/x" "$HOME"
  [ "$(jf "$output" .call)" = null ] && [ ! -s "$BATS_TEST_TMPDIR/calls" ]
}

@test "agm failing or missing: the edit goes on, the agent told; Pi's environment gets AGM_AGENT and DSM_AGENT" {
  printf '#!/bin/sh\nexit 3\n' > "$BATS_TEST_TMPDIR/bin/agm"
  e write main/a.rb
  [ "$(jf "$output" .call)" = null ]
  [[ "$(jf "$output" '.result.content[-1].text')" == *"agm guard: could not check $HOME/r/main/a.rb (agm hook run before-edit failed: exit 3)"* ]]
  rm "$BATS_TEST_TMPDIR/bin/agm"
  e write main/a.rb
  [[ "$(jf "$output" '.result.content[-1].text')" == *"agm is not installed"* ]]
  g env
  [ "$(jq -c . <<< "$output")" = '{"AGM_AGENT":"pi","DSM_AGENT":"pi"}' ]
}

@test "the adapter: hooks sync links the extension into pi's extensions; check; a person's file is kept; remove" {
  adapter_cases "~/.pi/agent/extensions/agm-guard.ts"
}
