#!/usr/bin/env bats
# chorus hooks status|install|remove for the three harnesses: Claude Code's hooks (its settings
# writer, claude.bats has the detail), OpenCode's plugin and Pi's extension (one link each, into
# the test HOME's ~/.config/opencode/plugins and ~/.pi/agent/extensions), only where the harness's
# package is installed (a ppm tracker and the source's package.yml declaring meta.agent).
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
  [ "${lines[0]}" = "claude-code"$'\t'"not installed"$'\t'"-" ]
  [ "${lines[1]}" = "opencode"$'\t'"not installed"$'\t'"-" ]
  [ "${lines[2]}" = "pi"$'\t'"not installed"$'\t'"-" ]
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
  [ "$output" = "claude-code"$'\t'"ok"$'\t'"stack/claude"$'\n'"opencode"$'\t'"ok"$'\t'"stack/opencode"$'\n'"pi"$'\t'"ok"$'\t'"stack/pi" ]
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
