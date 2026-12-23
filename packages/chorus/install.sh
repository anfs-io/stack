# anfs/chorus 1.0.0: chorus emptied (anfs-1cmao, anfs-ov2uo). Its guard is agm's before-edit hook,
# its skips `agm skip`, its brief agm's start hook (agm guard show, cxm's CONTEXT.md), its records
# dsm's, its reports rsm's. This file is all that is left: it undoes what chorus 0.x did to the
# machine, once agm guards in its place.
#
# What 0.x changed, and what undoes it here:
# - Claude Code: its handlers in ~/.claude/settings.json (SessionStart and PreToolUse, whose
#   command ends in /chorus/claude/hook): taken out, everyone else's kept in place; an event left
#   empty goes, the file when nothing is left in it (0.x's own `settings remove` did the same).
# - OpenCode's ~/.config/opencode/plugins/chorus.ts and Pi's ~/.pi/agent/extensions/chorus.ts, when
#   they are 0.x's links (into lib/chorus, dangling or not): taken out.
# - Its links (~/.local/bin/chorus, ~/.local/lib/chorus, ~/.config/chorus/chorus.env, the
#   20-tools snippet): ppm's, from the tracker (an upgrade to 1.0.0 drops them as no longer
#   shipped; a remove unlinks them).
# - ~/.config/chorus, back as it was before chorus (not there): chorus.local.env's settings that
#   have a new owner are copied once (CHORUS_LEVEL to agm's AGM_GUARD_LEVEL, CHORUS_UI_URL to dsm's
#   DSM_UI_URL, CHORUS_NOTIFY_CMD to anfs's ANFS_NOTIFY_CMD, each when that tool has none), then the
#   file goes; links that point nowhere (hubs.d/, repos.d/: an old ppm's, whose sources are gone)
#   go; the directories go when empty. Anything else there is left, and said.
# - $XDG_CACHE_HOME/chorus (its indexes and the guard's cache: deleting them loses nothing): gone.
# - Its old services (the chorus-notify service before 0.36.0, the reports' timer before rsm):
#   unloaded and deleted when they are there.
# Left, and said: $XDG_STATE_HOME/chorus (0.x's record of skips and reports: history).
#
# The guard keeps working through it: pre_remove (and post_install, over 0.x) refuses until agm
# guards in chorus's place (_chorus_agm_ready): agm installed, its hooks in place in each harness
# (agm check), and no installed space still stating the old top-level guard: that only 0.x reads
# (wsm migrate <space> moves it to agents.hooks.before-edit.guard). `ppm remove -f anfs/chorus`
# removes it anyway, saying the guard goes with it.

_chorus_cfg() { echo "${XDG_CONFIG_HOME:-$HOME/.config}/$1"; }
_chorus_disp() { anfs_display "$1" 2>/dev/null || echo "$1"; }

# agm guards in chorus's place: agm on PATH; agm check with no harness hooks row missing,
# outdated or failed and no guard row invalid or missing; no installed space's space.yml with the
# old top-level guard:. What is not, into REPLY (a line each)
_chorus_agm_ready() {
  local out f
  REPLY=""
  command -v agm >/dev/null 2>&1 || { REPLY="agm is not installed (ppm install anfs/agm)"; return 1; }
  out=$(agm check --json </dev/null 2>/dev/null) || true
  [[ -n "$out" ]] || { REPLY="agm check said nothing"; return 1; }
  REPLY=$(jq -r '.[] | select((.part == "hooks" and .scope == "user" and (.status == "missing" or .status == "outdated" or .status == "failed"))
    or (.part == "guard" and (.status == "missing" or .status == "invalid"))) | "\(.harness) \(.part) \(.space // .scope): \(.status) (\(.detail))"' <<< "$out" 2>/dev/null) ||
    { REPLY="agm check --json is not a list"; return 1; }
  if command -v wsm >/dev/null 2>&1; then
    while IFS= read -r f; do
      [[ -n "$f" && -f "$f" ]] || continue
      [[ "$(yq 'has("guard")' "$f" 2>/dev/null)" == true ]] || continue
      REPLY+="${REPLY:+$'\n'}$(_chorus_disp "$f"): the old top-level guard: (only chorus 0.x reads it; wsm migrate moves it to agm's)"
    done < <(wsm ls --all --json </dev/null 2>/dev/null | jq -r '.[]? | .file // empty' 2>/dev/null)
  fi
  [[ -z "$REPLY" ]]
}

# Claude Code: chorus 0.x's handlers out of ~/.claude/settings.json (theirs end in
# /chorus/claude/hook), everyone else's kept; an event left empty goes, the file when nothing is left
_chorus_claude_out() {
  local f="$HOME/.claude/settings.json" body new
  [[ -f "$f" && ! -L "$f" ]] || return 0
  grep -q '/chorus/claude/hook' "$f" || return 0
  body=$(cat -- "$f")
  new=$(jq '.hooks = ((.hooks // {}) | with_entries(.value |= (map(.hooks |= map(select((.command // "") | test("/chorus/claude/hook$") | not))) | map(select((.hooks | length) > 0)))) | with_entries(select(.value | length > 0))) | if (.hooks | length) == 0 then del(.hooks) else . end' <<< "$body") ||
    { user_message "$f is not JSON: chorus's Claude Code hooks are left in it (take out the ones running .../chorus/claude/hook)"; return 0; }
  if [[ "$new" == "{}" ]]; then rm -f -- "$f"
  else
    printf '%s\n' "$new" > "$f.chorus.tmp" && chmod 600 "$f.chorus.tmp" && mv -f -- "$f.chorus.tmp" "$f"
  fi
  user_message "Took chorus's Claude Code hooks out of ~/.claude/settings.json (agm's guard and start hooks are there)"
}

# OpenCode's and Pi's chorus.ts, when it is chorus 0.x's link (into lib/chorus, or dangling)
_chorus_links_out() {
  local f t
  for f in "$(_chorus_cfg opencode)/plugins/chorus.ts" "${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/extensions/chorus.ts"; do
    [[ -L "$f" ]] || continue
    t=$(readlink "$f")
    [[ "$t" == */chorus/opencode/chorus.ts || "$t" == */chorus/pi/chorus.ts ]] || continue
    rm -f -- "$f" && user_message "Took chorus's plugin out: $(_chorus_disp "$f")"
  done
}

# The last value of <name> in chorus.local.env, its quotes taken off, into REPLY
_chorus_local() {
  local f v
  f="$(_chorus_cfg chorus)/chorus.local.env" REPLY=""
  [[ -f "$f" ]] || return 1
  v=$(sed -n "s/^$1=//p" "$f" | tail -1)
  case "$v" in \"*\") v="${v#\"}"; v="${v%\"}" ;; \'*\') v="${v#\'}"; v="${v%\'}" ;; esac
  REPLY="$v"
  [[ -n "$v" ]]
}

# <name>=<value> into <tool>'s <tool>.local.env, when it has no <name> yet; 1 when it had one
_chorus_carry() {
  local f
  f="$(_chorus_cfg "$1")/$1.local.env"
  ! grep -q "^$2=." "$f" 2>/dev/null || return 1
  mkdir -p "${f%/*}" && printf '%s=%s\n' "$2" "$3" >> "$f"
}

# chorus.local.env's settings that have a new owner, copied once (never printed but the level)
_chorus_settings() {
  local cmd
  if _chorus_local CHORUS_LEVEL && _chorus_carry agm AGM_GUARD_LEVEL "$REPLY"; then
    user_message "CHORUS_LEVEL=$REPLY is agm's AGM_GUARD_LEVEL now ($(_chorus_disp "$(_chorus_cfg agm)/agm.local.env"))"
  fi
  if _chorus_local CHORUS_UI_URL; then _chorus_carry dsm DSM_UI_URL "$REPLY" || true; fi
  if _chorus_local CHORUS_NOTIFY_CMD; then
    cmd="${REPLY//CHORUS_NOTIFY_TITLE/ANFS_NOTIFY_TITLE}" cmd="${cmd//CHORUS_NOTIFY_MESSAGE/ANFS_NOTIFY_MESSAGE}"
    if _chorus_carry anfs ANFS_NOTIFY_CMD "$cmd"; then
      user_message "CHORUS_NOTIFY_CMD is anfs's ANFS_NOTIFY_CMD now (the text in ANFS_NOTIFY_TITLE and ANFS_NOTIFY_MESSAGE)"
    fi
  fi
}

# Whether this HOME may unload the user's <tool> (launchctl, systemctl) <label or unit>
_chorus_unit_ok() { ! declare -F anfs_unit_home_ok >/dev/null || anfs_unit_home_ok "$@"; }

# chorus before 0.36.0's chorus-notify service, and before rsm its reports' timer: unloaded and
# deleted, with their state, when they are there; never unloaded from a HOME other than the user's
# own with the system's launchctl or systemctl (core's anfs_unit_home_ok): the labels are the user's
_chorus_old_services() {
  local st="${XDG_STATE_HOME:-$HOME/.local/state}/chorus" ud f label unit
  ud="$(_chorus_cfg systemd/user)"
  rm -f -- "$st/notify.seen" "$st/notify.err" "$st/notify.batch" "$st/notify.log" "$st/timer.log"
  for label in io.anfs.chorus-notify io.anfs.chorus-report; do
    f="$HOME/Library/LaunchAgents/$label.plist"
    [[ -e "$f" ]] || continue
    if command -v launchctl >/dev/null 2>&1 && _chorus_unit_ok launchctl "$label"; then
      launchctl bootout "gui/$(id -u)/$label" >/dev/null 2>&1 || true
    fi
    rm -f -- "$f" && user_message "Removed chorus's old service $label"
  done
  for unit in chorus-notify.service chorus-report.timer chorus-report.service; do
    f="$ud/$unit"
    [[ -e "$f" ]] || continue
    if command -v systemctl >/dev/null 2>&1 && _chorus_unit_ok systemctl "$unit"; then
      systemctl --user disable --now "$unit" >/dev/null 2>&1 || true
    fi
    rm -f -- "$f" && user_message "Removed chorus's old service $unit"
  done
}

# ~/.config/chorus back as it was before chorus (not there): the settings carried over first; then
# chorus.local.env (only chorus's settings and comments in it), links that point nowhere, and the
# directories left empty go. Anything else is left, said
_chorus_config_out() {
  local d f rel
  local -a left=()
  d="$(_chorus_cfg chorus)"
  [[ -d "$d" && ! -L "$d" ]] || return 0
  _chorus_settings
  f="$d/chorus.local.env"
  if [[ -f "$f" && ! -L "$f" ]]; then
    if grep -qvE '^[[:space:]]*(#.*)?$|^CHORUS_[A-Z0-9_]*=' "$f"; then left+=("chorus.local.env")
    else rm -f -- "$f"
    fi
  fi
  while IFS= read -r f; do
    [[ -L "$f" && ! -e "$f" ]] && rm -f -- "$f"
  done < <(find "$d" -type l 2>/dev/null)
  find "$d" -depth -type d -empty -delete 2>/dev/null || true
  [[ -d "$d" ]] || { user_message "Took ~/.config/chorus away (as it was before chorus)"; return 0; }
  while IFS= read -r f; do
    rel="${f#"$d"/}"
    [[ " ${left[*]-} " == *" $rel "* ]] || left+=("$rel")
  done < <(find "$d" ! -type d 2>/dev/null)
  user_message "Left in $(_chorus_disp "$d"), not chorus 1.0.0's to take: ${left[*]-}"
}

# What 0.x did to the harnesses (the guard's and the brief's handlers)
_chorus_harnesses_out() {
  _chorus_claude_out
  _chorus_links_out
}

post_install() {
  if ! _chorus_agm_ready; then
    ppm_fail "chorus 1.0.0 takes chorus's guard out only once agm guards in its place; not yet:
$REPLY
next: agm sync, wsm migrate <space> (each space above with the old guard:), agm check; then install this again"
    return 1
  fi
  _chorus_harnesses_out
  _chorus_settings
  _chorus_old_services
  user_message "chorus is empty now: agm guards (agm help guard) and starts a session (agm help hooks); next: ppm remove anfs/chorus"
}

pre_remove() {
  # a reinstall re-stows only, and an upgrade's remove of the old layer, neither is the guard's end
  ! ${keep_tracker:-false} || return 0
  _chorus_agm_ready && return 0
  echo "chorus's hooks are the guard on this machine until agm guards in their place; not yet:"
  printf '  %s\n' "${REPLY//$'\n'/$'\n'  }"
  echo "next: agm sync, wsm migrate <space> (each space above with the old guard:), agm check; then remove it again (-f: remove it anyway, and the guard with it)"
  return 1
}

post_remove() {
  # a reinstall (keep_tracker) installs this again at once: post_install does the rest
  ${keep_tracker:-false} && return 0
  _chorus_harnesses_out
  _chorus_old_services
  _chorus_config_out
  rm -rf -- "${XDG_CACHE_HOME:-$HOME/.cache}/chorus"
  if ${force:-false} && ! _chorus_agm_ready; then
    user_message "Removed with -f: agm does not guard in chorus's place yet (agm check; agm help guard)"
  fi
  user_message "Left in place: \$XDG_STATE_HOME/chorus (0.x's record of skips and reports: history)."
}
