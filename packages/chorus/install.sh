# anfs/chorus
#
# Installs chorus (~/.local/bin/chorus), the workflow over dsm's docs stores (units/chorus.md):
# whether a path in a store's repos may be changed now (chorus check), what an agent should know on
# starting there (chorus brief), and the person's way past the guard (chorus skip). The stores and
# their records are dsm's (anfs/dsm, a dependency); chorus's records verbs exec dsm, for a while.
#
# The harness adapters are in ~/.local/lib/chorus/<harness>/ (one link). post_install writes the
# adapter of each installed harness (chorus hook install: Claude Code's hooks merged into
# ~/.claude/settings.json, only ours, everyone else's kept; OpenCode's plugin linked as
# ~/.config/opencode/plugins/chorus.ts; Pi's extension as ~/.pi/agent/extensions/chorus.ts);
# post_remove takes them out (chorus hook remove). Both run this package's own copy: post_remove
# runs after the unstow. Install a harness later (ppm install anfs/claude, anfs/opencode,
# anfs/pi) and run `chorus hook install` again.
#
# ~/.config/chorus/chorus.env (the settings) is linked; nothing else is written into
# ~/.config/chorus: a docs store is declared in its space's space.yml.
#
# Reports are anfs/rsm's (rsm run <entry>): chorus before rsm wrote them (chorus report) and ran
# them daily (chorus timer). post_install and post_remove unload and delete that timer when it is
# there, and take chorus.local.env's CHORUS_REPORT_* lines out, said (rsm's narrative command is
# RSM_NARRATIVE: rsm help narrative). The reports written stay where they are, in the stores.
#
# Notifications are core's (anfs notify; which events, a space's rules:): chorus before 0.36.0 had
# its own, the chorus-notify service, which post_install (an upgrade installs again) and
# post_remove stop and delete, with its state; the CHORUS_NOTIFY* lines of chorus.local.env are
# read once: CHORUS_NOTIFY_CMD becomes anfs's ANFS_NOTIFY_CMD (its text variables renamed) when
# anfs has none, and every one is taken out, said.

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

# The chorus-notify service of chorus before 0.36.0, unloaded and deleted, with its state
_chorus_old_notify() {
  local lib="$ANFS_LIB_DIR" st="${XDG_STATE_HOME:-$HOME/.local/state}/chorus"
  rm -f -- "$st/notify.seen" "$st/notify.err" "$st/notify.batch" "$st/notify.log"
  [[ -f "$lib/service.sh" ]] || return 0
  # shellcheck source=/dev/null
  source "$lib/service.sh"
  # shellcheck disable=SC2034
  declare -gA CHORUS_OLD_NOTIFY_SVC=([label]=io.anfs.chorus-notify [unit]=chorus-notify.service [by]=anfs/chorus)
  anfs_service_file CHORUS_OLD_NOTIFY_SVC
  [[ -f "$REPLY" ]] || return 0
  anfs_service_remove CHORUS_OLD_NOTIFY_SVC
  user_message "Removed the chorus-notify service: notifications are anfs notify's now, and a space turns on the events it wants in its space.yml (rules: - {on: report.created, notify: person}); anfs bus test-notify tries it"
}

# Whether this HOME may unload the user's <tool> (launchctl, systemctl) <label or unit>
_chorus_unit_ok() { ! declare -F anfs_unit_home_ok >/dev/null || anfs_unit_home_ok "$@"; }

# The daily reports' timer of chorus before rsm (chorus timer install), unloaded and deleted
_chorus_old_timer() {
  local label=io.anfs.chorus-report unit=chorus-report f n=0
  local ud="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
  local -a files=("$HOME/Library/LaunchAgents/$label.plist" "$ud/$unit.service" "$ud/$unit.timer")
  for f in "${files[@]}"; do [[ ! -e "$f" ]] || n=$(( n + 1 )); done
  [[ $n -gt 0 ]] || return 0
  # never from a HOME other than the user's own with the system's launchctl or systemctl (core's
  # anfs_unit_home_ok, when the library has it): the labels are the user's, not a HOME's
  if [[ -e "${files[0]}" ]] && command -v launchctl >/dev/null 2>&1 && _chorus_unit_ok launchctl "$label"; then
    launchctl bootout "gui/$(id -u)/$label" >/dev/null 2>&1 || true
  fi
  if [[ -e "${files[2]}" ]] && command -v systemctl >/dev/null 2>&1 && _chorus_unit_ok systemctl "$unit.timer"; then
    systemctl --user disable --now "$unit.timer" >/dev/null 2>&1 || true
  fi
  rm -f -- "${files[@]}" "${XDG_STATE_HOME:-$HOME/.local/state}/chorus/timer.log"
  [[ ! -e "${files[2]}" ]] && command -v systemctl >/dev/null 2>&1 && _chorus_unit_ok systemctl "$unit.timer" 2>/dev/null &&
    systemctl --user daemon-reload >/dev/null 2>&1 || true
  user_message "Removed chorus's daily reports' timer: reports are rsm's now (anfs/rsm: rsm run <entry>; a space's reports: in its space.yml)"
}

# chorus.local.env's CHORUS_REPORT_* lines (chorus before rsm), taken out, said
_chorus_old_report_settings() {
  local f="${XDG_CONFIG_HOME:-$HOME/.config}/chorus/chorus.local.env" names
  [[ -f "$f" ]] && grep -q '^CHORUS_REPORT' "$f" || return 0
  names=$(grep -o '^CHORUS_REPORT[A-Z_]*' "$f" | sort -u | paste -sd' ' -)
  sed -i.bak '/^CHORUS_REPORT/d' "$f" && rm -f -- "$f.bak"
  user_message "Took $names out of $(anfs_display "$f" 2>/dev/null || echo "$f"): reports are rsm's now; its narrative command is RSM_NARRATIVE (rsm help narrative)"
}

# chorus.local.env's CHORUS_NOTIFY* lines, read once: CHORUS_NOTIFY_CMD to anfs.local.env's
# ANFS_NOTIFY_CMD when anfs has none (never printed), then every one taken out
_chorus_old_notify_settings() {
  local f="${XDG_CONFIG_HOME:-$HOME/.config}/chorus/chorus.local.env" af="${XDG_CONFIG_HOME:-$HOME/.config}/anfs/anfs.local.env" cmd names
  [[ -f "$f" ]] && grep -q '^CHORUS_NOTIFY' "$f" || return 0
  names=$(grep -o '^CHORUS_NOTIFY[A-Z_]*' "$f" | sort -u | paste -sd' ' -)
  cmd=$(sed -n 's/^CHORUS_NOTIFY_CMD=//p' "$f" | tail -1)
  case "$cmd" in \"*\") cmd="${cmd#\"}"; cmd="${cmd%\"}" ;; \'*\') cmd="${cmd#\'}"; cmd="${cmd%\'}" ;; esac
  if [[ -n "$cmd" ]] && ! grep -q '^ANFS_NOTIFY_CMD=.' "$af" 2>/dev/null; then
    cmd="${cmd//CHORUS_NOTIFY_TITLE/ANFS_NOTIFY_TITLE}" cmd="${cmd//CHORUS_NOTIFY_MESSAGE/ANFS_NOTIFY_MESSAGE}"
    mkdir -p "${af%/*}" && printf 'ANFS_NOTIFY_CMD=%s\n' "$cmd" >> "$af"
    user_message "CHORUS_NOTIFY_CMD is anfs's ANFS_NOTIFY_CMD now: moved to $(anfs_display "$af" 2>/dev/null || echo "$af") (the text in ANFS_NOTIFY_TITLE and ANFS_NOTIFY_MESSAGE)"
  fi
  sed -i.bak '/^CHORUS_NOTIFY/d' "$f" && rm -f -- "$f.bak"
  user_message "Took $names out of $(anfs_display "$f" 2>/dev/null || echo "$f"): chorus notifies nothing now; anfs notify does, for the events a space's rules: turn on (anfs.env: ANFS_NOTIFY, ANFS_NOTIFY_CMD)"
}

post_install() {
  _chorus hook install || ppm_fail "anfs/chorus could not write its harness hooks (above): fix that, then chorus hook install" || true
  _chorus_old_notify
  _chorus_old_notify_settings
  _chorus_old_timer
  _chorus_old_report_settings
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
  _chorus hook remove || true
  _chorus_old_notify
  _chorus_old_timer
  user_message "Left in place: \$XDG_STATE_HOME/chorus (the skips' record)."
}
