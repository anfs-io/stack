# anfs/herdr — herdr-core (`hc`)
#
# herdr-core comes from its vendor installer (https://releases.herdr.dev/core/install.sh): no brew
# formula, no mise registry entry and no GitHub release assets exist (remote-agents/01, fact 1). It
# writes ~/.local/bin/herdr-core and ~/.local/bin/hc, and on macOS the signed `Herdr Core.app`
# under ~/.local/share/herdr-core. No service: the core starts when hc or the app needs it.
#
# HERDR_CORE_MIN is a minimum, not an exact pin: the Herdr app (anfs/herdr-app), `hc update` and
# `ppm upgrade` (upgrade_check, upgrade: the newest release) move the core forward, and that is
# fine. post_install runs the installer only when no core is installed or the installed one is
# older, so it never downgrades.
#
# Removal stops the core only when the person says so (it ends every terminal in it), then takes
# out what the installer wrote. The core's state (~/.local/state/herdr-core) and config
# (~/.config/herdr-core) are the person's: kept.

HERDR_CORE_MIN=0.1.23
HERDR_CORE_INSTALLER="${HERDR_CORE_INSTALLER:-https://releases.herdr.dev/core/install.sh}"
# The newest release, as the vendor installer reads it ({"version": "x.y.z", ...})
HERDR_CORE_LATEST="${HERDR_CORE_LATEST:-https://releases.herdr.dev/core/latest.json}"

# The installed core's version (x.y.z), or nothing. ~/.local/bin/herdr-core first, then a
# herdr-core or an hc on PATH whose --version says `hc x.y.z` (some window managers ship an hc).
_herdr_installed_version() {
  local bin v
  for bin in "$HOME/.local/bin/herdr-core" "$(command -v herdr-core 2>/dev/null)" "$(command -v hc 2>/dev/null)"; do
    [[ -n "$bin" && -x "$bin" ]] || continue
    v=$("$bin" --version 2>/dev/null) || continue
    if [[ "$v" =~ ^hc\ ([0-9]+\.[0-9]+\.[0-9]+) ]]; then
      printf '%s\n' "${BASH_REMATCH[1]}"
      return 0
    fi
  done
}

# <a> <b>: true when version a >= b (x.y.z, numeric per part)
_herdr_version_ge() {
  local IFS=. i
  local -a a=($1) b=($2)
  for i in 0 1 2; do
    (( 10#${a[i]:-0} > 10#${b[i]:-0} )) && return 0
    (( 10#${a[i]:-0} < 10#${b[i]:-0} )) && return 1
  done
  return 0
}

# Downloads the vendor installer and runs it for <version> (default HERDR_CORE_MIN) into
# ~/.local/bin. A download that fails is said, not run.
_herdr_run_installer() {
  local version="${1:-$HERDR_CORE_MIN}" tmp rc=0
  tmp=$(mktemp -d) || { ppm_fail "anfs/herdr: no temp directory for the herdr-core installer"; return 1; }
  if ! curl -fsSL "$HERDR_CORE_INSTALLER" -o "$tmp/install.sh"; then
    rm -rf "$tmp"
    ppm_fail "anfs/herdr: could not download the herdr-core installer ($HERDR_CORE_INSTALLER)"
    return 1
  fi
  HC_VERSION="$version" HC_INSTALL_DIR="$HOME/.local/bin" sh "$tmp/install.sh" || rc=$?
  rm -rf "$tmp"
  if (( rc != 0 )); then
    ppm_fail "anfs/herdr: the herdr-core installer failed (above); see https://github.com/herdrdev/herdr-core"
    return 1
  fi
}

# Linux: a line for the install's message when linger is off for this user (loginctl's Linger):
# the core is systemd-run --user units, which end with the user's manager at the last logout. hc
# turns linger on itself when it starts a core, where polkit lets the user (Debian 13 does); a
# server where it cannot takes the administrator, once. Nothing on macOS (launchd), nor when
# loginctl cannot say. agm validate installed says the same (the session host's check)
_herdr_linger_note() {
  local user linger
  [[ "$(uname -s)" == Linux ]] || return 0
  user=$(id -un)
  linger=$(loginctl show-user "$user" -p Linger --value 2>/dev/null) || return 0
  [[ "$linger" == no ]] || return 0
  printf '\n%s' "Linger is off for $user, so the core and its agents end at your last logout. hc turns it on when it starts a core, where the system lets it; else, once: sudo loginctl enable-linger -- $user"
}

post_install() {
  local have
  have=$(_herdr_installed_version)
  if [[ -n "$have" ]] && _herdr_version_ge "$have" "$HERDR_CORE_MIN"; then
    debug "herdr-core $have is at least $HERDR_CORE_MIN: left as it is"
  else
    _herdr_run_installer || return 0
    have=$(_herdr_installed_version)
  fi
  user_message "herdr-core ${have:-?} (hc). It starts when hc or the Herdr app needs it; no service.
Start an agent through your shell, so its keys (fnox) apply: hca pi, hca --bg --name fix claude.
The app: ppm install herdr-app. More: the README (ppm show herdr).$(_herdr_linger_note)"
}

# The newest release's version (x.y.z), read from the release server; 1 when it cannot be read
_herdr_latest_version() {
  local v
  v=$(curl -fsSL "$HERDR_CORE_LATEST" 2>/dev/null | tr -d '\n ' | sed -n 's/^{"version":"\([0-9][0-9.]*\)".*/\1/p')
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  printf '%s\n' "$v"
}

# ppm upgrade -n (and around a run): "herdr-core <installed> <newest>" when a newer release is
# out; nothing when it is current or not installed (installing is post_install's). Reads only.
upgrade_check() {
  local have latest
  have=$(_herdr_installed_version)
  [[ -n "$have" ]] || return 0
  latest=$(_herdr_latest_version) || { echo "anfs/herdr: could not read $HERDR_CORE_LATEST" >&2; return 1; }
  _herdr_version_ge "$have" "$latest" || echo "herdr-core $have $latest"
}

# ppm upgrade: the vendor installer for the newest release, when it is newer than the installed
# core. It swaps the core the planned way: running terminals keep running (on macOS the core
# restarts and its kept terminals come back).
upgrade() {
  local have latest
  have=$(_herdr_installed_version)
  [[ -n "$have" ]] || return 0
  latest=$(_herdr_latest_version) || { ppm_fail "anfs/herdr: could not read $HERDR_CORE_LATEST"; return 1; }
  if _herdr_version_ge "$have" "$latest"; then
    debug "herdr-core $have is the newest ($latest)"
    return 0
  fi
  _herdr_run_installer "$latest"
}

# True when a herdr-core of this user is running: its core (`hc serve`) or a holder that keeps
# terminals (`herdr-core hold`).
_herdr_core_running() {
  pgrep -u "$(id -u)" -f '(^|/)(hc|herdr-core) (serve|hold)( |$)' >/dev/null 2>&1
}

# A reinstall (ppm install -r) runs the remove hooks to re-link: the core stays.
_herdr_reinstalling() { ${keep_tracker:-false}; }

pre_remove() {
  _herdr_reinstalling && return 0
  _herdr_core_running || return 0
  local answer=n
  if ${CLI_OPT[yes]:-false}; then
    answer=y
  elif [[ -t 0 ]]; then
    read -r -p "herdr-core is running: stopping it ends every terminal and agent in it (kept ones come back at its next start). Stop it? [y/N] " answer
  else
    echo "anfs/herdr: herdr-core is running; removing it stops the core, which ends every terminal in it. Pass -y to stop it, or stop it yourself (hc server stop)." >&2
    return 1
  fi
  if [[ "$answer" != [yY]* ]]; then
    echo "anfs/herdr: herdr-core left running, nothing removed" >&2
    return 1
  fi
  "$HOME/.local/bin/herdr-core" server stop >/dev/null 2>&1 || hc server stop >/dev/null 2>&1 || true
}

post_remove() {
  _herdr_reinstalling && return 0
  if _herdr_core_running; then
    user_message "herdr-core is still running, so its files stay: ~/.local/bin/hc, ~/.local/bin/herdr-core, ~/.local/share/herdr-core.
Stop it (hc server stop) and delete them to finish."
    return 0
  fi
  local hc="$HOME/.local/bin/hc" target
  # hc only when it is the installer's link to herdr-core, not another program's hc
  if [[ -L "$hc" ]]; then
    target=$(readlink "$hc")
    case "$target" in herdr-core | */herdr-core) rm -f "$hc" ;; esac
  fi
  rm -f "$HOME/.local/bin/herdr-core"
  rm -rf "$HOME/.local/share/herdr-core"
  user_message "herdr-core removed. Its state (~/.local/state/herdr-core) and config (~/.config/herdr-core) are kept; delete them to forget its terminals and settings."
}
