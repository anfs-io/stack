# ssh.sh — `ssh` wrapped once, here, so packages extend it through hooks (anfs/ssh, ADR
# anfs-001) instead of each defining a competing `ssh` function. Portable: bash 5.2 and zsh.
#
# Hooks (anfs/anfs's anfs_hook_run; a handler is called with ssh's arguments, --no-op removed):
#
#   ssh.connecting    before ssh runs. A handler may change these locals of _ssh_connect (dynamic
#                     scope, which bash and zsh share):
#                       ssh_opts   extra ssh options, put before ssh's own arguments:
#                                  ssh_opts+=(-o SendEnv=FOO)
#                       ssh_env    VAR=value pairs exported for the ssh process only
#                     A handler that returns non-zero stops the rest and the connection: ssh never
#                     runs and that status is ssh's. One with nothing to do returns 0; one that
#                     cannot do its job warns and returns 0, so a broken handler never makes ssh
#                     unusable.
#   ssh.disconnected  after ssh returns, or after a connecting handler stopped it; $1 is the status
#                     ssh returns. Every handler runs, in the order added: each undoes only what
#                     its own connecting handler did (anfs/ghostty restores its colours).
#
# Neither runs for `ssh` with no arguments, nor for `ssh --no-op ...`, which runs ssh unmodified
# (--no-op is taken out wherever it is on the line, a remote command's included).
#
# Helpers for handlers, called with the handler's arguments:
#
#   ssh_host_arg "$@"   the host as typed (aliases), skipping options and their values
#   ssh_target "$@"     sets REPLY to the resolved hostname (status 1: none): one `ssh -G` per
#                       connection, shared by its handlers. Not in $(...), whose subshell would
#                       keep the lookup to itself
#
# Chaining: ssh runs through _ssh_next, the `ssh` function there was before the wrapper (Ghostty's
# shell integration defines one that installs its terminfo on the remote), else `command ssh`.
# Ghostty defines its function after the rc (in zsh at the first prompt, in bash after .bashrc),
# so the first prompt adopts an ssh function defined after this file. Sourcing this file again
# (zsrc) keeps the chain: the wrapper is never its own next.

# ssh-key's completion (this package's tool)
anfs_complete ssh-key

command -v ssh >/dev/null 2>&1 || return 0

_ssh_connect() {
  [ -z "${ZSH_VERSION-}" ] || emulate -L zsh
  local -a ssh_opts=() ssh_env=() args=()
  local ssh_target_cached='' arg hooks=1 ret=0
  for arg in "$@"; do
    case $arg in
      --no-op) hooks='' ;;
      *) args+=("$arg") ;;
    esac
  done
  [ ${#args[@]} -gt 0 ] || hooks=''
  command -v anfs_hook_run >/dev/null 2>&1 || hooks=''   # anfs/anfs's hooks

  if [ -n "$hooks" ]; then
    anfs_hook_run ssh.connecting "${args[@]}" || ret=$?
  fi
  if [ "$ret" -eq 0 ]; then
    if [ ${#ssh_env[@]} -gt 0 ]; then
      # A subshell, not env: _ssh_next may be a function (Ghostty's), and env runs only commands
      ( export "${ssh_env[@]}"; _ssh_next "${ssh_opts[@]}" "${args[@]}" )
    else
      _ssh_next "${ssh_opts[@]}" "${args[@]}"
    fi
    ret=$?
  fi
  [ -z "$hooks" ] || anfs_hook_run ssh.disconnected "$ret"
  return "$ret"
}

# Make `ssh` the wrapper, keeping a different ssh function as _ssh_next (copied under that name)
_ssh_adopt() {
  local def
  def=$(typeset -f ssh 2>/dev/null) || def=''
  case $def in
    *_ssh_connect*) return 0 ;;
    '') typeset -f _ssh_next >/dev/null 2>&1 || _ssh_next() { command ssh "$@"; } ;;
    *) eval "$(printf '%s\n' "$def" | sed '1s/^ssh /_ssh_next /')" ;;
  esac
  ssh() { _ssh_connect "$@"; }
}

# Once, at the first prompt: adopt an ssh function defined after the rc. Keeps $? for the prompt.
_ssh_prompt() {
  local rc=$?
  if [ -z "${_ssh_prompted-}" ]; then
    _ssh_prompted=1
    _ssh_adopt
  fi
  return "$rc"
}

# REPLY: the resolved hostname for this connection, memoised into _ssh_connect's local
ssh_target() {
  if [ -z "${ssh_target_cached-}" ]; then
    ssh_target_cached=$(command ssh -G "$@" 2>/dev/null | awk '$1=="hostname"{print $2; exit}')
  fi
  REPLY=$ssh_target_cached
  [ -n "$REPLY" ]
}

# The host as typed on the line: the first argument that is not an option or an option's value,
# without user@. `ssh -J bastion vm1 uptime` -> vm1. Handlers that match on aliases want this;
# ones that need the real hostname want ssh_target.
ssh_host_arg() {
  local withval='bcDEeFIiJLlmOopQRSWw'   # ssh options that take a value
  while [ $# -gt 0 ]; do
    case $1 in
      --) shift; break ;;
      -[$withval]) shift 2 2>/dev/null || shift; continue ;;   # -o Foo=bar
      -[$withval]*) shift; continue ;;                         # -oFoo=bar
      -*) shift; continue ;;                                   # flags, possibly bundled
      *) break ;;
    esac
  done
  [ $# -eq 0 ] || printf '%s\n' "${1#*@}"
}

_ssh_adopt
if [ -n "${ZSH_VERSION-}" ]; then
  case " ${precmd_functions[*]-} " in
    *" _ssh_prompt "*) ;;
    *) precmd_functions+=(_ssh_prompt) ;;
  esac
else
  case " ${PROMPT_COMMAND[*]-} " in
    *_ssh_prompt*) ;;
    *) PROMPT_COMMAND+=(_ssh_prompt) ;;
  esac
fi
