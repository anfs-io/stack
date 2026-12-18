# claude.sh — the cc shortcuts (stack/claude), in either shell (zsh, bash)
#
#   cc [args]                 claude on a cleared screen; this shell remembers the session it ran
#   cc-continue [args]        cc --continue
#   cc-resume [id] [args]     resume <id>, else this shell's last session, else the picker
#   cc-yolo, cc-yolo-continue, cc-yolo-resume: the same with --dangerously-skip-permissions
#
# The session is CC_SESSION_ID, a plain shell variable (not exported): each shell has its own, and a
# session ended in one shell is never resumed by `cc-resume` in another. How the id is known
# (README, "The cc shortcuts"): a new session gets one made here (--session-id); --resume <uuid>
# keeps its id (claude forks only with --fork-session); --continue, the picker, a name or a fork
# are found after claude exits, the newest transcript in ~/.claude/projects/<cwd>/ written since
# the run started. claude's output, terminal and exit status are untouched.

# Aliases of this file's older version would shadow the functions (zsh expands them at parse time)
unalias cc cc-continue cc-resume cc-yolo cc-yolo-continue cc-yolo-resume 2>/dev/null || true

_CC_UUID_RE='^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$'

# A fresh lowercase uuid on stdout; 1 when none can be made
_cc_uuid() {
  local u
  u=$(uuidgen 2>/dev/null) || u=$(cat /proc/sys/kernel/random/uuid 2>/dev/null) || return 1
  u=$(printf '%s' "$u" | tr 'A-F' 'a-f')
  [[ "$u" =~ $_CC_UUID_RE ]] || return 1
  printf '%s\n' "$u"
}

# The id of the newest transcript of the current directory written since <marker>, on stdout;
# 1 when none. Claude Code keeps them as <config>/projects/<cwd, each non-alphanumeric a ->/<id>.jsonl
# (names and mtimes only are read)
_cc_newest_session() {
  local mark="$1" root="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" d f phys
  phys=$(pwd -P 2>/dev/null) || phys="$PWD"
  for d in "$phys" "$PWD"; do
    d="$root/$(printf '%s' "$d" | sed 's/[^A-Za-z0-9]/-/g')"
    [ -d "$d" ] || continue
    f=$(find "$d" -maxdepth 1 -type f -name '*.jsonl' -newer "$mark" -exec ls -t {} + 2>/dev/null | head -n 1)
    f="${f##*/}" f="${f%.jsonl}"
    if [[ "$f" =~ $_CC_UUID_RE ]]; then printf '%s\n' "$f"; return 0; fi
  done
  return 1
}

# claude <args>, then CC_SESSION_ID is the session it ran (unchanged when it cannot be known);
# claude's exit status
_invoke_claude() {
  local cc_a cc_prev="" cc_id="" cc_rid="" cc_new=1 cc_fork=0 cc_mark="" cc_rc=0
  case "${1:-}" in
    # subcommands: no session of their own
    accept-program|agents|attach|auth|auto-mode|doctor|gateway|import|install|logs|mcp|plugin|plugins|\
    purge|respawn|rm|setup-token|stop|kill|ultrareview|update|upgrade)
      command claude "$@"; return ;;
  esac
  for cc_a in "$@"; do
    case "$cc_prev" in
      --session-id) cc_id="$cc_a" ;;
      -r|--resume) case "$cc_a" in -*) ;; *) cc_rid="$cc_a" ;; esac ;;
    esac
    case "$cc_a" in
      -h|--help|-v|--version|--no-session-persistence) command claude "$@"; return ;;
      --session-id=*) cc_id="${cc_a#*=}" ;;
      --resume=*) cc_new=0 cc_rid="${cc_a#*=}" ;;
      -r|--resume|-c|--continue|--from-pr|--from-pr=*|--teleport|--teleport=*) cc_new=0 ;;
      --fork-session) cc_new=0 cc_fork=1 ;;
    esac
    cc_prev="$cc_a"
  done
  if [ -z "$cc_id" ]; then
    if [ "$cc_fork" = 0 ] && [[ "$cc_rid" =~ $_CC_UUID_RE ]]; then
      cc_id="$cc_rid"
    elif [ "$cc_new" = 1 ] && cc_id=$(_cc_uuid); then
      set -- --session-id "$cc_id" "$@"
    else
      cc_id=""
      cc_mark="${TMPDIR:-/tmp}"
      cc_mark="${cc_mark%/}/cc-session.$$"
      : > "$cc_mark" 2>/dev/null || cc_mark=""
    fi
  fi
  command claude "$@" || cc_rc=$?
  if [ -n "$cc_mark" ]; then
    cc_id=$(_cc_newest_session "$cc_mark") || cc_id=""
    rm -f -- "$cc_mark"
  fi
  [ -z "$cc_id" ] || CC_SESSION_ID=$(printf '%s' "$cc_id" | tr 'A-F' 'a-f')
  return "$cc_rc"
}

# _cc_resume <shortcut> [id] [args]: <shortcut> --resume with the id given, else this shell's last
# session, else none (the picker)
_cc_resume() {
  local f="$1"
  shift
  case "${1:--}" in
    -*) if [ -n "${CC_SESSION_ID:-}" ]; then "$f" --resume "$CC_SESSION_ID" "$@"; else "$f" --resume "$@"; fi ;;
    *) "$f" --resume "$@" ;;
  esac
}

# --- Shortcuts ---
cc() { clear; _invoke_claude "$@"; }
cc-continue() { cc --continue "$@"; }
cc-resume() { _cc_resume cc "$@"; }

cc-yolo() { cc --dangerously-skip-permissions "$@"; }
cc-yolo-continue() { cc-yolo --continue "$@"; }
cc-yolo-resume() { _cc_resume cc-yolo "$@"; }

alias cc-version="claude --version"
