# stack/chorus
#
# Installs chorus (~/.local/bin/chorus), the workflow over dsm's docs stores (units/chorus.md):
# whether a path in a store's repos may be changed now (chorus check), what an agent should know on
# starting there (chorus brief), and the person's way past the guard (chorus skip). The stores and
# their records are dsm's (core/dsm, a dependency); chorus's records verbs exec dsm, for a while.
#
# The harness adapters are in ~/.local/lib/chorus/<harness>/ (one link). post_install writes the
# adapter of each installed harness (chorus hooks install: Claude Code's hooks merged into
# ~/.claude/settings.json, only ours, everyone else's kept; OpenCode's plugin linked as
# ~/.config/opencode/plugins/chorus.ts; Pi's extension as ~/.pi/agent/extensions/chorus.ts);
# post_remove takes them out (chorus hooks remove). Both run this package's own copy: post_remove
# runs after the unstow. Install a harness later (ppm install stack/claude, stack/opencode,
# stack/pi) and run `chorus hooks install` again.
#
# ~/.config/chorus/chorus.env (the settings) is linked; nothing else is written into
# ~/.config/chorus: a docs store is declared in its space's space.yml. `chorus timer install`
# (the daily reports) is the person's to run: an install loads no timer.
#
# chorus-notify (chorus notify: the bus's events from every host as OS notifications) is a user
# service that comes with the chorus stack: post_install writes and loads it when the bus is here
# (core/nats's STATE: the chorus stack installs core/nats first) and CHORUS_NOTIFY is on;
# post_remove unloads and deletes it.

_chorus() { "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/home/.local/bin/chorus" "$@"; }

# CHORUS_UI_URL (chorus.local.env) into dsm.local.env as DSM_UI_URL, when dsm has none
_chorus_ui_url() {
  local cf="${XDG_CONFIG_HOME:-$HOME/.config}/chorus/chorus.local.env" df="${XDG_CONFIG_HOME:-$HOME/.config}/dsm/dsm.local.env" v
  [[ -f "$cf" ]] || return 0
  ! grep -q '^DSM_UI_URL=.' "$df" 2>/dev/null || return 0
  v=$(sed -n 's/^CHORUS_UI_URL=//p' "$cf" | tail -1)
  [[ -n "$v" ]] || return 0
  command -v dsm >/dev/null 2>&1 && dsm config set "DSM_UI_URL=$v" >/dev/null 2>&1 && return 0
  mkdir -p "${df%/*}" && printf 'DSM_UI_URL=%s\n' "$v" >> "$df"
}

post_install() {
  _chorus hooks install || ppm_fail "stack/chorus could not write its harness hooks (above): fix that, then chorus hooks install" || true
  if [[ -f "${NATS_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/nats}/port" ]]; then
    _chorus notify install || ppm_fail "stack/chorus could not write chorus-notify (above): fix that, then chorus notify install" || true
  fi
  # its ui's address, dsm's now: copied to dsm's settings once, when dsm has none (never printed)
  _chorus_ui_url
  # what it found (anfs-ijkp): the stores, or how to declare one when there is none
  local stores
  stores=$(_chorus store list 2>/dev/null | cut -f1 | paste -sd, - | sed 's/,/, /g') || stores=""
  if [[ -n "$stores" ]]; then
    user_message "chorus guards the docs stores $stores (chorus store list); each space's guard: in its space.yml says what it covers (chorus help stores)"
  else
    user_message "chorus found no docs store here: a space names its own in its space.yml, stores: {docs: <repository name>} (chorus help stores)"
  fi
}

post_remove() {
  _chorus hooks remove || true
  _chorus notify remove || true
  user_message "Left in place: each docs store's chorus.yml (report.repos), and \$XDG_STATE_HOME/chorus (the skips' record)."
}
