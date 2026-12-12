# opencode.sh — opencode's background service gets your keys (stack/opencode). bash and zsh.
#
# opencode 2's CLI talks to a background service (`opencode serve --service`; `opencode service
# start|stop|restart|status`), and the service, not the CLI, calls the providers: it reads the
# keys from its own environment, the one it was started with (a config's "{env:VAR}" too, tested;
# anfs-dev units/secrets/03-values/log.md). stack/fnox wraps `opencode` (this package's
# meta.fnox.wrap) and exports the keys to the CLI only, so a service started any other way (the
# desktop app, a login item, `command opencode`, an older shell) has none of them.
#
# So this function, which fnox's wrapper chains to (it is defined here, in 10-lib/, before
# 20-tools/fnox.sh wraps the command: stack/fnox's AGENTS.md, "Declared wraps"), makes sure the
# service the CLI is about to use was started under the wrapper:
#   - not running: it starts it, with the keys in its environment;
#   - running, and its pid is the one in $XDG_STATE_HOME/opencode/fnox-service.pid (written when
#     this function started it): nothing;
#   - running, started otherwise: it restarts it under the wrapper, saying so (a session open in it
#     elsewhere is interrupted; `opencode service status` cannot tell whether one is).
# `opencode service restart` (and `service start` of one not running) through the wrapper records
# the new service; `service stop` drops the record. Keys changed since the service started reach it after `opencode service
# restart`. Only under the wrapper with a key exported ($_fnox_wrapping, stack/fnox's fnox.sh):
# without fnox, or with no key resolved (none declared, 1Password locked), it is `command
# opencode`, and starts, restarts and records nothing: a service with no key is never recorded.

# The service's pid, from opencode's own record ($XDG_STATE_HOME/opencode/service.json), when it
# runs; empty when it does not; "?" when it runs and its pid cannot be read
_opencode_service_pid() {
  local f="${XDG_STATE_HOME:-$HOME/.local/state}/opencode/service.json" pid st
  pid=$(sed -n 's/.*"pid"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$f" 2>/dev/null | head -n 1)
  if [ -n "$pid" ]; then
    ! kill -0 "$pid" 2>/dev/null || printf '%s\n' "$pid"
    return 0
  fi
  # No record: ask opencode (a URL when it runs, `stopped` when not)
  st=$(command opencode service status 2>/dev/null) || return 0
  case $st in '' | stopped) ;; *) printf '?\n' ;; esac
}

_opencode_marker() { printf '%s\n' "${XDG_STATE_HOME:-$HOME/.local/state}/opencode/fnox-service.pid"; }

# Record the running service as started under the wrapper
_opencode_service_mark() {
  local pid m
  m=$(_opencode_marker)
  pid=$(_opencode_service_pid)
  case $pid in
    '' | '?') rm -f "$m" ;;
    *) mkdir -p "${m%/*}" && printf '%s\n' "$pid" > "$m" ;;
  esac
}

# True when this run of the CLI uses the background service
_opencode_uses_service() {
  local a
  case ${1-} in service | serve | upgrade | update | uninstall | auth | help) return 1 ;; esac
  for a in "$@"; do
    case $a in
      --standalone | --server | --server=* | -h | --help | -v | --version | --completions | --completions=*) return 1 ;;
      --) break ;;
    esac
  done
  return 0
}

# The service, started under the wrapper (the keys are in this environment)
_opencode_service_ensure() {
  local pid mark m
  m=$(_opencode_marker)
  pid=$(_opencode_service_pid)
  if [ -z "$pid" ]; then
    command opencode service start >/dev/null 2>&1 ||
      { echo "opencode: could not start its background service (opencode service start says why)" >&2; return 0; }
    _opencode_service_mark
    return 0
  fi
  if [ "$pid" = '?' ]; then
    case " ${_opencode_warned-} " in *' pid '*) ;; *)
      _opencode_warned="${_opencode_warned-} pid"
      echo "opencode: cannot tell whether its background service has your keys (no pid in its service.json); opencode service restart gives it them" >&2 ;;
    esac
    return 0
  fi
  mark=''
  [ ! -f "$m" ] || mark=$(sed -n 1p "$m")
  [ "$mark" != "$pid" ] || return 0
  echo "opencode: its background service (pid $pid) was not started here, so it has none of your keys; restarting it under fnox (a session open in it elsewhere is interrupted)" >&2
  if command opencode service restart >/dev/null 2>&1; then
    _opencode_service_mark
  else
    echo "opencode: the restart failed (opencode service restart says why); its models may lack your keys" >&2
  fi
}

opencode() {
  local rc before
  if [ "${_fnox_wrapping-}" != opencode ]; then
    command opencode "$@"
    return
  fi
  case "${1-} ${2-}" in
    'service restart')
      command opencode "$@"
      rc=$?
      [ "$rc" -ne 0 ] || _opencode_service_mark
      return "$rc"
      ;;
    'service start')
      # A service running already is left as it is, and so is the record
      before=$(_opencode_service_pid)
      command opencode "$@"
      rc=$?
      [ "$rc" -ne 0 ] || [ "$(_opencode_service_pid)" = "$before" ] || _opencode_service_mark
      return "$rc"
      ;;
    'service stop')
      command opencode "$@"
      rc=$?
      [ "$rc" -ne 0 ] || rm -f "$(_opencode_marker)"
      return "$rc"
      ;;
  esac
  ! _opencode_uses_service "$@" || _opencode_service_ensure
  command opencode "$@"
}
