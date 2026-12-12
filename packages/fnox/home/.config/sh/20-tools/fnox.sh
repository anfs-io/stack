# fnox.sh — fnox owns this host's tool secrets; tools get them on demand, never from the shell's
# environment (stack/fnox, ADR anfs-001). Portable: bash 5.2 and zsh. See this package's AGENTS.md.
#
# 1. The global config fnox reads is generated: $XDG_STATE_HOME/fnox/config.toml imports the
#    shipped ~/.config/fnox/config.toml, every other ~/.config/fnox/*.toml (one per package,
#    from the user's layer of that package: git.toml, nvim.toml), then every
#    $XDG_STATE_HOME/fnox/imports.d/*.toml (what a tool generates: vsm's providers, vsm.toml).
#    fnox's `import` takes explicit paths only, hence the list. Rewritten only when the list changes; a shell start costs a glob
#    and a read, no fnox. FNOX_CONFIG_DIR points fnox there, and FNOX_DAEMON_SOCKET_DIR gives the
#    daemons started with that config their own sockets: a daemon resolves with the global config
#    it was started with, so one started without FNOX_CONFIG_DIR must not answer these shells.
#
# 2. fnox_wrap <command> <VAR>... makes <command> a function that resolves each VAR with fnox
#    and runs the command with them exported to it alone:
#
#      gh() -> resolve GH_TOKEN -> ( export GH_TOKEN=...; <next> "$@" )
#
#    <next> is the function <command> was before (copied as _fnox_next_<command>), else
#    `command <command>`. Not `fnox exec -- <next>`: exec runs a program, not a shell function,
#    and its status cannot tell "fnox failed" from "the command failed". A VAR no config declares
#    is skipped quietly (the command runs as if unwrapped); one that is declared but does not
#    resolve warns once per shell and the command runs without it. Without fnox on PATH at call
#    time the command runs unwrapped. Wrapping again is a no-op (zsrc).
#
# 3. anfs_emit --once fnox.loaded, last: packages register what their tool reads,
#      anfs_on fnox.loaded _git_secrets;  _git_secrets() { fnox_wrap gh GH_TOKEN; }
#    and are called whichever loads first. Without this package the event never fires.
#
# 4. fnox's prompt hook (`fnox activate $ANFS_SHELL`), its completion and fconf, at the end. fnox
#    comes from mise, activated in 00-env/, which every rc loads before this band.
#
# The guard on 1-3 is this package's shipped config, not `command -v fnox`: fnox_wrap asks for
# fnox at call time.

[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/fnox/config.toml" ] || return 0

# Write $XDG_STATE_HOME/fnox/config.toml when the files it imports changed; export fnox's dirs
_fnox_state_config() {
  [ -z "${ZSH_VERSION-}" ] || { emulate -L zsh; setopt null_glob; }
  local src="${XDG_CONFIG_HOME:-$HOME/.config}/fnox" dir="${XDG_STATE_HOME:-$HOME/.local/state}/fnox"
  local f q imports='' nl='
'
  for f in "$src/config.toml" "$src"/*.toml "$dir"/imports.d/*.toml; do
    case $f in "$src/config.toml") [ -z "$imports" ] || continue ;; esac
    [ -f "$f" ] || continue   # a dangling link: fnox fails on a missing import
    q=${f//\\/\\\\}
    q=${q//\"/\\\"}
    imports="$imports  \"$q\",$nl"
  done
  local body="# Generated at shell start by stack/fnox's ~/.config/sh/20-tools/fnox.sh: do not edit.
# fnox's global config (FNOX_CONFIG_DIR): ~/.config/fnox/config.toml, each package's
# ~/.config/fnox/<package>.toml, then what tools generate in imports.d/ (vsm's providers).
# Change those; this list follows them.
import = [
$imports]"
  if [ ! -f "$dir/config.toml" ] || [ "$(< "$dir/config.toml")" != "$body" ]; then
    mkdir -p "$dir" &&
      printf '%s\n' "$body" > "$dir/config.toml.$$" &&
      mv -f "$dir/config.toml.$$" "$dir/config.toml" ||
      { echo "fnox: could not write $dir/config.toml" >&2; return 1; }
  fi
  export FNOX_CONFIG_DIR="$dir" FNOX_DAEMON_SOCKET_DIR="$dir/daemon"
}

fnox_wrap() {
  [ -z "${ZSH_VERSION-}" ] || emulate -L zsh
  local cmd=${1-} def var vars=''
  if [ $# -lt 2 ]; then
    echo "usage: fnox_wrap <command> <VAR>..." >&2
    return 2
  fi
  shift
  case $cmd in
    '' | -* | *[!A-Za-z0-9_.-]*) echo "fnox_wrap: '$cmd' is not a command name" >&2; return 2 ;;
  esac
  for var in "$@"; do
    case $var in
      '' | [0-9]* | *[!A-Za-z0-9_]*) echo "fnox_wrap: '$var' is not a variable name" >&2; return 2 ;;
    esac
    vars="$vars $var"
  done
  def=$(typeset -f "$cmd" 2>/dev/null) || def=''
  case $def in
    *_fnox_wrap_run*) return 0 ;;
    '') eval "function _fnox_next_$cmd { command $cmd \"\$@\"; }" ;;
    *) eval "$(printf '%s\n' "$def" | sed "1s/^$cmd /_fnox_next_$cmd /")" ;;
  esac
  # `function` keeps an alias of the same name from expanding in the definition
  eval "function $cmd { _fnox_wrap_run $cmd$vars -- \"\$@\"; }"
}

# _fnox_wrap_run <command> <VAR>... -- <args>: what a wrapped command runs
_fnox_wrap_run() {
  [ -z "${ZSH_VERSION-}" ] || emulate -L zsh
  local _fw_cmd=$1 _fw_var _fw_val
  local -a _fw_env=()
  shift
  while [ $# -gt 0 ] && [ "$1" != -- ]; do
    _fw_var=$1
    shift
    command -v fnox >/dev/null 2>&1 || continue
    if _fw_val=$(command fnox --if-missing error get "$_fw_var" 2>/dev/null); then
      _fw_env+=("$_fw_var=$_fw_val")
    elif command fnox list 2>/dev/null | awk '{print $1}' | grep -qx "$_fw_var"; then
      case " ${_fnox_wrap_warned-} " in
        *" $_fw_cmd:$_fw_var "*) ;;
        *)
          _fnox_wrap_warned="${_fnox_wrap_warned-} $_fw_cmd:$_fw_var"
          echo "fnox: $_fw_var did not resolve; $_fw_cmd runs without it (fnox check says why)" >&2
          ;;
      esac
    fi
  done
  shift
  _fw_val=''
  if [ ${#_fw_env[@]} -eq 0 ]; then
    "_fnox_next_$_fw_cmd" "$@"
  else
    # A subshell: the values reach the command, and never this shell's environment
    ( export "${_fw_env[@]}"; unset _fw_env; "_fnox_next_$_fw_cmd" "$@" )
  fi
}

_fnox_state_config
if command -v anfs_emit >/dev/null 2>&1; then
  anfs_emit --once fnox.loaded
fi

# Not without an rc's ANFS_SHELL (a script that sources this file alone)
if [ -n "${ANFS_SHELL:-}" ] && command -v fnox >/dev/null 2>&1; then
  eval "$(fnox activate "$ANFS_SHELL")"
  anfs_complete fnox
fi

fconf() {
  local dir=$XDG_CONFIG_HOME/fnox file="config.toml" ext="toml"
  load_conf "$@"
}
