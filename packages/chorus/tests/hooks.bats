#!/usr/bin/env bats
# chorus hooks status|install|remove for the three harnesses: Claude Code's hooks (its settings
# writer, claude.bats has the detail), OpenCode's plugin and Pi's extension (one link each, into
# the test HOME's ~/.config/opencode/plugins and ~/.pi/agent/extensions), only where the harness's
# package is installed (a ppm tracker and the source's package.yml declaring meta.agent); the
# harness's version against the range its adapter was tested with (untested), and --probe asking
# the harness whether it loads the adapter (stub opencode and pi on PATH).
# Run: bats packages/chorus/tests/hooks.bats </dev/null

load helper
setup() {
  chorus_setup
  PI_LINK="$HOME/.pi/agent/extensions/chorus.ts"
  OC_LINK="$HOME/.config/opencode/plugins/chorus.ts"
}

# The status of <harness> (chorus hooks status --json)
state() { jq -r --arg h "$1" '.[] | select(.harness == $h) | .status' <<< "$(chorus hooks status --json)"; }

@test "status: the three harnesses; not installed when no package declares one" {
  run chorus hooks status
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "claude-code"$'\t'"not installed"$'\t'"-"$'\t'"-"$'\t'"-" ]
  [ "${lines[1]}" = "opencode"$'\t'"not installed"$'\t'"-"$'\t'"-"$'\t'">=2.5.1 <2.6.0" ]
  [ "${lines[2]}" = "pi"$'\t'"not installed"$'\t'"-"$'\t'"-"$'\t'">=1.9.0 <1.10.0" ]
  run chorus hooks status --json
  [ "$(jf "$output" '[.[].harness] | join(",")')" = "claude-code,opencode,pi" ]
  [ "$(jf "$output" '.[2].package')" = null ]
  [ "$(jf "$output" '.[2].adapter')" = "$HOME/.local/lib/chorus/pi/chorus.ts" ]
  [ "$(jf "$output" '.[2].target')" = "$PI_LINK" ]
  [ "$(jf "$output" '.[1].target')" = "$OC_LINK" ]
  [ "$(jf "$output" '.[0].target')" = "$HOME/.claude/settings.json" ]
  [ "$(jf "$output" '.[0].adapter')" = "$HOME/.local/lib/chorus/claude/settings" ]
}

@test "install: only the installed harnesses, one link each to the installed adapter; idempotent; status ok" {
  installed pi pi
  run chorus hooks install
  [ "$status" -eq 0 ]
  [[ "$output" == *"claude-code: not installed (no installed package declares meta.agent claude-code)"* ]]
  [[ "$output" == *"opencode: not installed (no installed package declares meta.agent opencode)"* ]]
  [[ "$output" == *"chorus pi adapter: linked (~/.pi/agent/extensions/chorus.ts -> ~/.local/lib/chorus/pi/chorus.ts)"* ]]
  [ -L "$PI_LINK" ] && [ "$(readlink "$PI_LINK")" = "$HOME/.local/lib/chorus/pi/chorus.ts" ]
  # it resolves to the package's adapter
  [ "$(cd -P "$(dirname "$PI_LINK")" && cd -P "$(dirname "$(readlink "$PI_LINK")")" && pwd)/chorus.ts" -ef "$PKG/home/.local/lib/chorus/pi/chorus.ts" ]
  [ ! -e "$OC_LINK" ] && [ ! -e .claude/settings.json ]
  [ "$(state pi)" = ok ] && [ "$(state opencode)" = "not installed" ]
  [ "$(jf "$(chorus hooks status --json)" '.[2].package')" = stack/pi ]
  run chorus hooks install
  [ "$status" -eq 0 ] && [[ "$output" == *"chorus pi adapter: up to date"* ]]
  # OpenCode: beside its own config, which is not touched
  installed opencode opencode
  mkdir -p .config/opencode
  printf '{"model":"x"}\n' > .config/opencode/opencode.json
  run chorus hooks install
  [ "$status" -eq 0 ]
  [[ "$output" == *"chorus opencode adapter: linked (~/.config/opencode/plugins/chorus.ts -> ~/.local/lib/chorus/opencode/chorus.ts)"* ]]
  [ "$(readlink "$OC_LINK")" = "$HOME/.local/lib/chorus/opencode/chorus.ts" ] && [ -f "$OC_LINK" ]
  [ "$(cat .config/opencode/opencode.json)" = '{"model":"x"}' ]
  [ "$(state opencode)" = ok ]
  # Claude Code too, through its writer
  installed claude claude-code
  run chorus hooks install
  [[ "$output" == *"chorus claude settings: written"* ]]
  run chorus hooks status
  [ "$output" = "claude-code"$'\t'"ok"$'\t'"stack/claude"$'\t'"-"$'\t'"-"$'\n'"opencode"$'\t'"ok"$'\t'"stack/opencode"$'\t'"-"$'\t'">=2.5.1 <2.6.0"$'\n'"pi"$'\t'"ok"$'\t'"stack/pi"$'\t'"-"$'\t'">=1.9.0 <1.10.0" ]
}

@test "remove: our links go, the harnesses' directories and everything else stay" {
  installed pi pi
  installed opencode opencode
  chorus hooks install >/dev/null
  touch .pi/agent/extensions/mine.ts
  run chorus hooks remove
  [ "$status" -eq 0 ]
  [[ "$output" == *"chorus pi adapter: taken out (~/.pi/agent/extensions/chorus.ts)"* ]]
  [[ "$output" == *"chorus opencode adapter: taken out (~/.config/opencode/plugins/chorus.ts)"* ]]
  [ ! -e "$PI_LINK" ] && [ ! -L "$PI_LINK" ] && [ ! -L "$OC_LINK" ]
  [ -f .pi/agent/extensions/mine.ts ] && [ -d .config/opencode/plugins ]
  [ "$(state pi)" = missing ]
  # nothing there: nothing to say, exit 0
  run chorus hooks remove
  [ "$status" -eq 0 ] && [[ "$output" != *"taken out"* ]]
}

@test "a file not ours in the way: refused (install exit 1, status refused); remove leaves it alone" {
  installed pi pi
  installed opencode opencode
  mkdir -p .pi/agent/extensions .config/opencode/plugins
  printf 'export default function () {}\n' > "$PI_LINK"
  ln -s /somewhere/else/plugin.ts "$OC_LINK"
  run chorus hooks install
  [ "$status" -eq 1 ]
  [[ "$output" == *"~/.pi/agent/extensions/chorus.ts is not chorus's: chorus links its pi adapter only where nothing else is"* ]]
  [[ "$output" == *"~/.config/opencode/plugins/chorus.ts is not chorus's"* ]]
  [ "$(state pi)" = refused ] && [ "$(state opencode)" = refused ]
  [ "$(cat "$PI_LINK")" = "export default function () {}" ]
  run chorus hooks remove
  [ "$status" -eq 0 ]
  [ -f "$PI_LINK" ] && [ "$(readlink "$OC_LINK")" = /somewhere/else/plugin.ts ]
  [ "$(cat "$PI_LINK")" = "export default function () {}" ]
}

@test "our link to another adapter (an old home, dangling): outdated; install replaces it, remove takes it" {
  installed pi pi
  mkdir -p .pi/agent/extensions
  ln -s /old/home/.local/lib/chorus/pi/chorus.ts "$PI_LINK"
  [ "$(state pi)" = outdated ]
  run chorus hooks install
  [ "$status" -eq 0 ] && [ "$(readlink "$PI_LINK")" = "$HOME/.local/lib/chorus/pi/chorus.ts" ]
  rm "$PI_LINK"
  ln -s /old/home/.local/lib/chorus/pi/chorus.ts "$PI_LINK"
  chorus hooks remove >/dev/null
  [ ! -L "$PI_LINK" ]
}

@test "our link where the harness is not installed is still reported (not 'not installed')" {
  mkdir -p .pi/agent/extensions
  ln -s "$HOME/.local/lib/chorus/pi/chorus.ts" "$PI_LINK"
  [ "$(state pi)" = ok ]
  chorus hooks remove >/dev/null
  [ ! -L "$PI_LINK" ]
}

@test "Pi's agent directory from PI_CODING_AGENT_DIR; OpenCode's from XDG_CONFIG_HOME" {
  installed pi pi
  installed opencode opencode
  export PI_CODING_AGENT_DIR="$HOME/pi-agent" XDG_CONFIG_HOME="$HOME/xdg"
  run chorus hooks install
  [ "$status" -eq 0 ]
  [ -L pi-agent/extensions/chorus.ts ] && [ -L xdg/opencode/plugins/chorus.ts ]
  [ ! -e "$PI_LINK" ] && [ ! -e "$OC_LINK" ]
}

@test "install.sh: post_install links the installed harnesses' adapters, post_remove takes them out" {
  installed pi pi
  installed opencode opencode
  run bash -c 'ppm_fail() { echo "FAIL: $*"; }; user_message() { echo "MSG: $*"; }
    source "$1/install.sh"; post_install' _ "$PKG"
  [ "$status" -eq 0 ] && [[ "$output" != *FAIL* ]]
  [ -L "$PI_LINK" ] && [ -L "$OC_LINK" ]
  run bash -c 'ppm_fail() { echo "FAIL: $*"; }; user_message() { echo "MSG: $*"; }
    source "$1/install.sh"; post_remove' _ "$PKG"
  [ "$status" -eq 0 ]
  [ ! -L "$PI_LINK" ] && [ ! -L "$OC_LINK" ]
  # a refusal is post_install's failure
  mkdir -p .pi/agent/extensions
  touch "$PI_LINK"
  run bash -c 'ppm_fail() { echo "FAIL: $*"; }; user_message() { echo "MSG: $*"; }
    source "$1/install.sh"; post_install' _ "$PKG"
  [[ "$output" == *"FAIL: stack/chorus could not write its harness hooks"* ]]
}

# chorus before 0.36.0 had its own notifier: an upgrade (post_install) stops and deletes its
# service and state; chorus.local.env's CHORUS_NOTIFY* read once (the command moved to anfs's
# ANFS_NOTIFY_CMD, its text variables renamed, unless anfs has one), then taken out
@test "install.sh: the old chorus-notify service and settings go on upgrade" {
  mkdir -p Library/LaunchAgents .local/state/chorus .config/chorus
  touch Library/LaunchAgents/io.anfs.chorus-notify.plist .local/state/chorus/notify.seen
  printf '#!/bin/sh\necho "launchctl $*" >> "%s/svc.log"\n' "$STUB" > "$BATS_TEST_TMPDIR/bin/launchctl"
  chmod +x "$BATS_TEST_TMPDIR/bin/launchctl"
  printf 'CHORUS_LEVEL=warn\nCHORUS_NOTIFY_EVENTS=report.filed\nCHORUS_NOTIFY_CMD="ntfy -t \"$CHORUS_NOTIFY_TITLE\" \"$CHORUS_NOTIFY_MESSAGE\""\n' > .config/chorus/chorus.local.env
  run env ANFS_SERVICE_OS=macos bash -c 'ppm_fail() { echo "FAIL: $*"; }; user_message() { echo "MSG: $*"; }
    source "$1/install.sh"; post_install' _ "$PKG"
  [ "$status" -eq 0 ] && [[ "$output" != *FAIL* ]] || { echo "$output"; false; }
  [ ! -e Library/LaunchAgents/io.anfs.chorus-notify.plist ] && [ ! -e .local/state/chorus/notify.seen ]
  grep -q 'launchctl bootout gui/.*/io.anfs.chorus-notify' "$STUB/svc.log"
  [[ "$output" == *"MSG: Removed the chorus-notify service"* ]]
  [ "$(cat .config/anfs/anfs.local.env)" = 'ANFS_NOTIFY_CMD=ntfy -t "$ANFS_NOTIFY_TITLE" "$ANFS_NOTIFY_MESSAGE"' ]
  [ "$(cat .config/chorus/chorus.local.env)" = CHORUS_LEVEL=warn ]
  [[ "$output" == *"MSG: Took CHORUS_NOTIFY_CMD CHORUS_NOTIFY_EVENTS out of"* ]]
  # again: nothing left to do, nothing said; anfs's own command is never replaced
  printf 'CHORUS_NOTIFY_CMD=other\n' >> .config/chorus/chorus.local.env
  run env ANFS_SERVICE_OS=macos bash -c 'ppm_fail() { echo "FAIL: $*"; }; user_message() { echo "MSG: $*"; }
    source "$1/install.sh"; post_install' _ "$PKG"
  [[ "$output" != *"Removed the chorus-notify"* && "$output" != *"is anfs's ANFS_NOTIFY_CMD now"* ]]
  [ "$(cat .config/anfs/anfs.local.env)" = 'ANFS_NOTIFY_CMD=ntfy -t "$ANFS_NOTIFY_TITLE" "$ANFS_NOTIFY_MESSAGE"' ]
}

# Reports are core/rsm's: an upgrade (post_install) unloads and deletes chorus's daily reports'
# timer (launchd's plist, systemd's service and timer) and takes chorus.local.env's CHORUS_REPORT_*
# out; post_remove takes the timer too
@test "install.sh: the old daily reports' timer and its settings go on upgrade" {
  mkdir -p Library/LaunchAgents .config/systemd/user .local/state/chorus .config/chorus
  touch Library/LaunchAgents/io.anfs.chorus-report.plist .config/systemd/user/chorus-report.service \
    .config/systemd/user/chorus-report.timer .local/state/chorus/timer.log
  printf '#!/bin/sh\necho "launchctl $*" >> "%s/svc.log"\n' "$STUB" > "$BATS_TEST_TMPDIR/bin/launchctl"
  printf '#!/bin/sh\necho "systemctl $*" >> "%s/svc.log"\n' "$STUB" > "$BATS_TEST_TMPDIR/bin/systemctl"
  chmod +x "$BATS_TEST_TMPDIR/bin/launchctl" "$BATS_TEST_TMPDIR/bin/systemctl"
  printf 'CHORUS_LEVEL=warn\nCHORUS_REPORT_NARRATIVE=x -p\nCHORUS_REPORT_RETRIES=0\n' > .config/chorus/chorus.local.env
  run bash -c 'ppm_fail() { echo "FAIL: $*"; }; user_message() { echo "MSG: $*"; }
    source "$1/install.sh"; post_install' _ "$PKG"
  [ "$status" -eq 0 ] && [[ "$output" != *FAIL* ]] || { echo "$output"; false; }
  [ ! -e Library/LaunchAgents/io.anfs.chorus-report.plist ] && [ ! -e .config/systemd/user/chorus-report.timer ]
  [ ! -e .config/systemd/user/chorus-report.service ] && [ ! -e .local/state/chorus/timer.log ]
  grep -q 'launchctl bootout gui/.*/io.anfs.chorus-report' "$STUB/svc.log"
  grep -q 'systemctl --user disable --now chorus-report.timer' "$STUB/svc.log"
  [[ "$output" == *"MSG: Removed chorus's daily reports' timer: reports are rsm's now"* ]]
  [ "$(cat .config/chorus/chorus.local.env)" = CHORUS_LEVEL=warn ]
  [[ "$output" == *"MSG: Took CHORUS_REPORT_NARRATIVE CHORUS_REPORT_RETRIES out of"*"RSM_NARRATIVE"* ]]
  # again: nothing left, nothing said
  run bash -c 'ppm_fail() { echo "FAIL: $*"; }; user_message() { echo "MSG: $*"; }
    source "$1/install.sh"; post_install' _ "$PKG"
  [[ "$output" != *"daily reports' timer"* && "$output" != *"CHORUS_REPORT"* ]]
  # post_remove takes a timer too
  touch Library/LaunchAgents/io.anfs.chorus-report.plist
  run bash -c 'ppm_fail() { echo "FAIL: $*"; }; user_message() { echo "MSG: $*"; }
    source "$1/install.sh"; post_remove' _ "$PKG"
  [ ! -e Library/LaunchAgents/io.anfs.chorus-report.plist ]
}

# A stub harness on PATH: <name> <--version's output> [<the rest of its script>]
harness() {
  printf '#!/bin/sh\nif [ "$1" = --version ]; then echo "%s"; exit 0; fi\n%s\n' "$2" "${3:-}" > "$BATS_TEST_TMPDIR/bin/$1"
  chmod +x "$BATS_TEST_TMPDIR/bin/$1"
}

@test "status: the harness's version against the adapter's tested range: ok inside, untested outside, both versions said" {
  installed pi pi
  installed opencode opencode
  chorus hooks install >/dev/null
  harness opencode "opencode v2.5.1"
  harness pi "1.9.0"
  run chorus hooks status
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "opencode"$'\t'"ok"$'\t'"stack/opencode"$'\t'"2.5.1"$'\t'">=2.5.1 <2.6.0" ]
  [ "${lines[2]}" = "pi"$'\t'"ok"$'\t'"stack/pi"$'\t'"1.9.0"$'\t'">=1.9.0 <1.10.0" ]
  harness opencode "opencode v2.6.0"
  harness pi "1.4.0"
  run chorus hooks status
  [ "$status" -eq 0 ]
  [[ "$output" == *"opencode 2.6.0 is outside the versions chorus's adapter was tested with (>=2.5.1 <2.6.0): it may not load it"* ]]
  [[ "$output" == *"pi 1.4.0 is outside the versions chorus's adapter was tested with (>=1.9.0 <1.10.0)"* ]]
  [[ "$output" == *"opencode"$'\t'"untested"$'\t'"stack/opencode"$'\t'"2.6.0"$'\t'">=2.5.1 <2.6.0"* ]]
  [[ "$output" == *"pi"$'\t'"untested"$'\t'"stack/pi"$'\t'"1.4.0"$'\t'">=1.9.0 <1.10.0"* ]]
  run chorus hooks status --json
  [ "$(jf "$output" '.[1] | .status + " " + .version + " " + .tested')" = "untested 2.6.0 >=2.5.1 <2.6.0" ]
  # 2.5.10 and 1.9.12 are inside (numbers, not strings)
  harness opencode "opencode v2.5.10"
  harness pi "pi 1.9.12"
  [ "$(state opencode)" = ok ] && [ "$(state pi)" = ok ]
  # a version that cannot be read: not untested
  harness opencode "no version here"
  [ "$(state opencode)" = ok ]
  # not ours there: refused stays refused, whatever the version
  rm "$PI_LINK" && touch "$PI_LINK"
  harness pi "1.4.0"
  [ "$(state pi)" = refused ]
}

@test "status --probe: OpenCode's plugin list and Pi's load errors; failed with the harness's reason" {
  installed pi pi
  installed opencode opencode
  chorus hooks install >/dev/null
  # OpenCode: GET /api/plugin, our link's entry (a failed reload beside a running instance: failed)
  local oc_ok oc_failed
  oc_ok=$(jq -cn --arg p "$OC_LINK" '{location: {directory: "x"}, data: [{id: "opencode.agent", source: {type: "builtin"}, state: {status: "active"}}, {id: "chorus", source: {type: "local", path: $p}, state: {status: "active"}}]}')
  oc_failed=$(jq -cn --arg p "$OC_LINK" '{data: [{id: "chorus", source: {type: "local", path: $p}, state: {status: "active"}}, {source: {type: "local", path: $p}, state: {status: "failed", error: "Plugin must export a default definition with an id and an effect or setup function.", ref: "err_1"}}]}')
  printf '%s\n' "$oc_ok" > "$BATS_TEST_TMPDIR/oc.json"
  harness opencode "opencode v2.5.1" 'echo "$*" >> "'"$BATS_TEST_TMPDIR"'/oc.calls"; cat "'"$BATS_TEST_TMPDIR"'/oc.json"'
  # Pi: a load failure is a line on stderr
  harness pi "1.9.0" 'echo "$*" >> "'"$BATS_TEST_TMPDIR"'/pi.calls"; [ -f "'"$BATS_TEST_TMPDIR"'/pi.fail" ] && echo "Error: Failed to load extension \"$4\": Extension does not export a valid factory function: $4" >&2; echo "No models available." >&2; exit 0'
  run chorus hooks status --probe --json
  [ "$status" -eq 0 ]
  [ "$(jf "$output" '.[1] | .status + " " + .loaded')" = "ok active" ]
  [ "$(jf "$output" '.[2] | .status + " " + .loaded')" = "ok active" ]
  [ "$(cat "$BATS_TEST_TMPDIR/oc.calls")" = "api GET /api/plugin?location[directory]=$HOME" ]
  [ "$(cat "$BATS_TEST_TMPDIR/pi.calls")" = "--offline -ne -e $PI_LINK --list-models" ]
  # without --probe neither is asked
  rm "$BATS_TEST_TMPDIR/oc.calls" "$BATS_TEST_TMPDIR/pi.calls"
  chorus hooks status >/dev/null
  [ ! -f "$BATS_TEST_TMPDIR/oc.calls" ] && [ ! -f "$BATS_TEST_TMPDIR/pi.calls" ]
  printf '%s\n' "$oc_failed" > "$BATS_TEST_TMPDIR/oc.json"
  touch "$BATS_TEST_TMPDIR/pi.fail"
  run chorus hooks status --probe
  [[ "$output" == *"opencode does not load chorus's adapter: Plugin must export a default definition with an id and an effect or setup function."* ]]
  [[ "$output" == *"pi does not load chorus's adapter: \"$PI_LINK\": Extension does not export a valid factory function"* ]]
  [[ "$output" == *"opencode"$'\t'"failed"$'\t'"stack/opencode"* ]] && [[ "$output" == *"pi"$'\t'"failed"$'\t'"stack/pi"* ]]
  run chorus hooks status --probe --json
  [ "$(jf "$output" '.[1].error')" = "Plugin must export a default definition with an id and an effect or setup function." ]
}
