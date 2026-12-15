#!/usr/bin/env bash
# stack/bitwarden's library: bw's accounts on this machine, the OS keychain, and the session a
# `bitwarden unlock` keeps. Sourced by the bitwarden tool, its install.sh and vsm's bitwarden
# plugin (~/.local/lib/vsm.d/bitwarden/), under bash 5 (anfs's floor). Functions only.
#
# Accounts are bw's own profiles: bw keeps one login per data directory, and fnox's bitwarden
# provider takes `profile = "<p>"` to run bw in "<bw's directory> <p>". The profile `default` is bw's
# own directory, which a plain `bw login` uses; any other is "<bw's directory> <profile>".
#
# The session (anfs-dev units/vsm/05-bitwarden, decided 7): `bw unlock --raw`'s key, kept in the
# OS keychain (service anfs-bitwarden, the entry BW_SESSION), never in a file; fnox reads it there
# through its keychain provider (the config secret BW_SESSION, imports.d/bitwarden.toml), and so
# does vsm's plugin. Beside it, in $XDG_STATE_HOME/bitwarden/session (no secret): the profile it
# unlocks, when it was made, when it ends and the boot it was made in. It ends at `bitwarden lock`,
# at its timeout, at logout and at a restart (the agent, `bitwarden agent`); what reads it treats a
# session past its end, or from another boot, as none.
#
# The keychain is reached through fnox's keychain provider (a private config in
# $XDG_STATE_HOME/bitwarden/keychain/), so the entry is the one fnox reads, made by fnox: macOS lets
# its maker read it without asking, and on Linux fnox speaks the Secret Service itself. fnox cannot
# delete an entry: an ended one is overwritten with the word `locked`, which reads as none.
# BITWARDEN_TEST_KEYCHAIN (a directory; tests only) keeps the entries in files there instead, so
# no test reaches the real keychain.

BITWARDEN_KC_SERVICE=anfs-bitwarden
BITWARDEN_KC_ENDED=locked

# bw's own data directory (its default, as bw computes it), into REPLY
bitwarden_base() {
  case "${BITWARDEN_TEST_OS:-$OSTYPE}" in
    darwin*|macos) REPLY="$HOME/Library/Application Support/Bitwarden CLI" ;;
    *) REPLY="${XDG_CONFIG_HOME:-$HOME/.config}/Bitwarden CLI" ;;
  esac
}

# A profile's data directory, into REPLY: bw's own for default, else "<bw's> <profile>" (fnox's
# `profile`)
bitwarden_appdata() {
  bitwarden_base
  [[ "${1:-default}" == default ]] || REPLY="$REPLY $1"
}

# The profiles with a data directory here, one per line (default first)
bitwarden_profiles() {
  local base d
  bitwarden_base; base=$REPLY
  [[ ! -d "$base" ]] || echo default
  for d in "$base "*; do
    [[ -d "$d" ]] || continue
    printf '%s\n' "${d#"$base "}"
  done
}

# bw for a profile: its directory in BITWARDENCLI_APPDATA_DIR (bw's own for default, unless the
# environment names one). Usage: bitwarden_bw <profile> <bw args...>
bitwarden_bw() {
  local p="${1:-default}"
  shift
  if [[ "$p" == default ]]; then
    bw "$@"
  else
    bitwarden_appdata "$p"
    BITWARDENCLI_APPDATA_DIR="$REPLY" bw "$@"
  fi
}

bitwarden_need_bw() {
  command -v bw >/dev/null 2>&1 || { echo "bitwarden: bw is not installed (ppm install bitwarden)" >&2; return 69; }
}

# --- fnox's version --------------------------------------------------------------------------------

# The oldest fnox this package works with (package.yml's meta.fnox.min, read where this library
# really lives), into REPLY; empty when it cannot be read
bitwarden_fnox_min() {
  local lib
  REPLY=""
  lib=$(cd -P -- "${BASH_SOURCE[0]%/*}" 2>/dev/null && pwd -P) || return 0
  REPLY=$(yq -r '.meta.fnox.min // ""' "${lib%/home/.local/lib/bitwarden}/package.yml" 2>/dev/null) || REPLY=""
}

# The fnox on PATH's version (`fnox 1.52.0`), into REPLY; empty: none, or it said no version
bitwarden_fnox_version() {
  REPLY=""
  command -v fnox >/dev/null 2>&1 || return 0
  [[ "$(fnox --version 2>/dev/null)" =~ ([0-9]+(\.[0-9]+)+) ]] && REPLY="${BASH_REMATCH[1]}"
  return 0
}

# True when version <a> is older than <b> (dotted numbers; a missing part is 0)
bitwarden_version_lt() {
  local -a a b
  local i x y
  IFS=. read -ra a <<< "$1"
  IFS=. read -ra b <<< "$2"
  for (( i = 0; i < ${#a[@]} || i < ${#b[@]}; i++ )); do
    x=$((10#${a[i]:-0})) y=$((10#${b[i]:-0}))
    (( x == y )) || return $(( x > y ))
  done
  return 1
}

# True when the fnox on PATH is older than the minimum; REPLY its version, BW_FNOX_MIN the
# minimum. False when either is unknown (no fnox is bitwarden_need's, not this)
bitwarden_fnox_old() {
  bitwarden_fnox_min
  BW_FNOX_MIN="$REPLY"
  bitwarden_fnox_version
  [[ -n "$REPLY" && -n "$BW_FNOX_MIN" ]] && bitwarden_version_lt "$REPLY" "$BW_FNOX_MIN"
}

# --- the keychain ---------------------------------------------------------------------------------

# fnox on the private keychain config. Usage: _bitwarden_kc_fnox <fnox args...>
_bitwarden_kc_fnox() {
  local dir="${XDG_STATE_HOME:-$HOME/.local/state}/bitwarden/keychain"
  command -v fnox >/dev/null 2>&1 || { echo "bitwarden: fnox is needed to reach the keychain (ppm install fnox)" >&2; return 69; }
  mkdir -p "$dir/global"
  chmod 700 "$dir"
  [[ -f "$dir/fnox.toml" ]] || printf '%s\n' \
    '# stack/bitwarden: how bitwarden reaches the OS keychain (fnox'"'"'s keychain provider). No values here.' \
    '[providers.keychain]' 'type = "keychain"' "service = \"$BITWARDEN_KC_SERVICE\"" '' '[secrets]' > "$dir/fnox.toml"
  (cd "$dir" && FNOX_CONFIG_DIR="$dir/global" FNOX_DAEMON=off fnox --no-daemon "$@")
}

# An entry's value on stdout; 1 when there is none (or it ended). Usage: bitwarden_kc_get <NAME>
bitwarden_kc_get() {
  local v
  if [[ -n "${BITWARDEN_TEST_KEYCHAIN:-}" ]]; then
    [[ -f "$BITWARDEN_TEST_KEYCHAIN/$1" ]] || return 1
    v=$(< "$BITWARDEN_TEST_KEYCHAIN/$1")
  else
    v=$(_bitwarden_kc_fnox --if-missing error get "$1" 2>/dev/null) || return 1
  fi
  [[ -n "$v" && "$v" != "$BITWARDEN_KC_ENDED" ]] || return 1
  printf '%s\n' "$v"
}

# Keep stdin as an entry's value (never an argument). Usage: bitwarden_kc_set <NAME>
bitwarden_kc_set() {
  if [[ -n "${BITWARDEN_TEST_KEYCHAIN:-}" ]]; then
    mkdir -p "$BITWARDEN_TEST_KEYCHAIN"
    (umask 077; cat > "$BITWARDEN_TEST_KEYCHAIN/$1")
    return
  fi
  _bitwarden_kc_fnox set "$1" --provider keychain >/dev/null
}

# End an entry: overwritten with `locked` (fnox has no delete); nothing there: nothing done
# Usage: bitwarden_kc_end <NAME>
bitwarden_kc_end() {
  bitwarden_kc_get "$1" >/dev/null 2>&1 || return 0
  printf '%s' "$BITWARDEN_KC_ENDED" | bitwarden_kc_set "$1"
}

# --- the session ----------------------------------------------------------------------------------

bitwarden_state_file() { REPLY="${XDG_STATE_HOME:-$HOME/.local/state}/bitwarden/session"; }

# This boot's identity, into REPLY (the session's must match)
bitwarden_boot_id() {
  if [[ -n "${BITWARDEN_TEST_BOOT_ID:-}" ]]; then REPLY=$BITWARDEN_TEST_BOOT_ID; return 0; fi
  if [[ -r /proc/sys/kernel/random/boot_id ]]; then
    REPLY=$(< /proc/sys/kernel/random/boot_id)
  else
    REPLY=$(sysctl -n kern.boottime 2>/dev/null) || REPLY=""
    [[ "$REPLY" =~ sec\ =\ ([0-9]+) ]] && REPLY=${BASH_REMATCH[1]}
  fi
}

# The session's record into BW_S_PROFILE BW_S_SINCE BW_S_UNTIL BW_S_BOOT; 1 when there is none
bitwarden_state_read() {
  local f k v
  BW_S_PROFILE="" BW_S_SINCE="" BW_S_UNTIL="" BW_S_BOOT=""
  bitwarden_state_file; f=$REPLY
  [[ -f "$f" ]] || return 1
  while IFS='=' read -r k v; do
    case "$k" in
      profile) BW_S_PROFILE=$v ;;
      since) BW_S_SINCE=$v ;;
      until) BW_S_UNTIL=$v ;;
      boot) BW_S_BOOT=$v ;;
    esac
  done < "$f"
  [[ -n "$BW_S_PROFILE" ]]
}

# Usage: bitwarden_state_write <profile> <until (epoch; 0: no timeout)>
bitwarden_state_write() {
  local f
  bitwarden_state_file; f=$REPLY
  mkdir -p "${f%/*}"
  bitwarden_boot_id
  printf 'profile=%s\nsince=%s\nuntil=%s\nboot=%s\n' "$1" "$(date +%s)" "$2" "$REPLY" > "$f.$$"
  mv -f "$f.$$" "$f"
}

# Whether the recorded session has ended, and why, into REPLY (empty: it has not; else timeout,
# restart); 1 when there is no record
bitwarden_state_ended() {
  bitwarden_state_read || return 1
  REPLY=""
  if [[ "$BW_S_UNTIL" =~ ^[0-9]+$ ]] && (( BW_S_UNTIL > 0 && $(date +%s) >= BW_S_UNTIL )); then REPLY=timeout; return 0; fi
  local b
  bitwarden_boot_id; b=$REPLY
  REPLY=""
  [[ -z "$BW_S_BOOT" || -z "$b" || "$BW_S_BOOT" == "$b" ]] || REPLY=restart
  return 0
}

# The session to use for <profile>, into REPLY: BW_SESSION from the environment (a shell's own
# `export BW_SESSION=$(bw unlock --raw)`), else the kept one when it is this profile's and has
# not ended. 1 when there is none, BW_S_WHY saying why: locked, ended (timeout, restart), other
# (another profile is unlocked). An ended one is locked on the way (bw lock, the entry ended).
# Usage: bitwarden_session <profile>
bitwarden_session() {
  local p="${1:-default}"
  BW_S_WHY=""
  if [[ -n "${BW_SESSION:-}" ]]; then REPLY=$BW_SESSION; return 0; fi
  REPLY=""
  if ! bitwarden_state_ended; then BW_S_WHY=locked; return 1; fi
  if [[ -n "$REPLY" ]]; then
    BW_S_WHY="ended ($REPLY)"
    bitwarden_lock >/dev/null 2>&1 || true
    REPLY=""
    return 1
  fi
  if [[ "$BW_S_PROFILE" != "$p" ]]; then BW_S_WHY="other ($BW_S_PROFILE is unlocked)"; return 1; fi
  REPLY=$(bitwarden_kc_get BW_SESSION) || { REPLY=""; BW_S_WHY=locked; return 1; }
}

# End the session: bw lock (the key no longer opens anything), the keychain entry ended, the
# record removed, fnox's daemons cleared of what they fetched with it. Safe to run again.
bitwarden_lock() {
  local f p=default
  ! bitwarden_state_read || p=$BW_S_PROFILE
  if command -v bw >/dev/null 2>&1; then bitwarden_bw "$p" lock >/dev/null 2>&1 || true; fi
  bitwarden_kc_end BW_SESSION 2>/dev/null || true
  bitwarden_state_file; f=$REPLY
  rm -f "$f"
  if command -v fnox >/dev/null 2>&1; then
    FNOX_DAEMON_SOCKET_DIR="${FNOX_DAEMON_SOCKET_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/fnox/daemon}" \
      fnox daemon clear >/dev/null 2>&1 || true
  fi
}

# fnox's side: the keychain provider and the config secret BW_SESSION, in stack/fnox's drop-in
# directory (imported by its generated config). env = false: no command gets the session in its
# environment; if_missing = "ignore": while locked, fnox's other secrets still resolve. Written
# only when it differs; REPLY: written or current.
bitwarden_fnox_import() {
  local f="${XDG_STATE_HOME:-$HOME/.local/state}/fnox/imports.d/bitwarden.toml" want
  want="# Generated by stack/bitwarden: do not edit. fnox's bitwarden providers (vsm's) read the
# session \`bitwarden unlock\` keeps in the OS keychain through this secret.
[providers.anfs-bitwarden-session]
type = \"keychain\"
service = \"$BITWARDEN_KC_SERVICE\"

[secrets]
BW_SESSION = { provider = \"anfs-bitwarden-session\", value = \"BW_SESSION\", env = false, if_missing = \"ignore\" }"
  if [[ -f "$f" && "$(< "$f")" == "$want" ]]; then REPLY=current; return 0; fi
  mkdir -p "${f%/*}"
  printf '%s\n' "$want" > "$f.$$" && mv -f "$f.$$" "$f"
  REPLY=written
}

bitwarden_fnox_import_remove() {
  rm -f "${XDG_STATE_HOME:-$HOME/.local/state}/fnox/imports.d/bitwarden.toml"
}

# A duration (30m, 12h, 1d, 2h30m: s m h d) in seconds, into REPLY; none or 0: 0 (no timeout).
# 1 for anything else. Usage: bitwarden_seconds <duration>
bitwarden_seconds() {
  local d="$1" n=0 rest
  case "$d" in none|0) REPLY=0; return 0 ;; esac
  [[ "$d" =~ ^([0-9]+[smhd])+$ ]] || return 1
  rest=$d
  while [[ "$rest" =~ ^([0-9]+)([smhd])(.*)$ ]]; do
    case "${BASH_REMATCH[2]}" in
      s) n=$(( n + 10#${BASH_REMATCH[1]} )) ;;
      m) n=$(( n + 10#${BASH_REMATCH[1]} * 60 )) ;;
      h) n=$(( n + 10#${BASH_REMATCH[1]} * 3600 )) ;;
      d) n=$(( n + 10#${BASH_REMATCH[1]} * 86400 )) ;;
    esac
    rest=${BASH_REMATCH[3]}
  done
  (( n > 0 )) || return 1
  REPLY=$n
}

# The session agent's service (core's lib/anfs/service.sh): `bitwarden agent`, from login to
# logout. Fills the array BITWARDEN_SVC; its argv in BITWARDEN_SVC_ARGV.
bitwarden_service_spec() {
  declare -gA BITWARDEN_SVC=(
    [label]=io.anfs.bitwarden
    [unit]=anfs-bitwarden.service
    [desc]="Bitwarden's session agent: ends the session at its timeout, logout and restart"
    [by]=stack/bitwarden
    [log]="${XDG_STATE_HOME:-$HOME/.local/state}/bitwarden/agent.log"
  )
  BITWARDEN_SVC_ARGV=("$HOME/.local/bin/bitwarden" agent)
}
