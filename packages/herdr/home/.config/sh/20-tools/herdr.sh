# herdr.sh (stack/herdr), in either shell: hc's completion, and hca, which starts an agent in
# herdr-core through your interactive login shell.
#
# Why hca: `hc run pi` execs pi directly and a template's `command:` runs under plain `sh -c`, so
# neither sees what only your interactive shell defines: fnox's wrappers (shell functions) that
# hand pi and opencode their keys. The Herdr app already starts agents through your shell
# ($SHELL -lic); hca does the same from the command line. In a template, write the same thing:
# `command: zsh -lic pi`.

command -v hc >/dev/null 2>&1 || return 0

# hca [hc run options] [--] <agent> [args...]
#   hc run <options> -- "$SHELL" -lic '<agent> <args...>', each argument single-quoted
#   hca pi                       pi in a terminal, here, until it ends
#   hca --bg --name fix claude   in the background; hc attach fix to take over
# HCA_SHELL picks another shell than $SHELL (with --on, the other machine's path to it).
hca() {
  local opts=() line="" a q="'" b='\'
  while [ $# -gt 0 ]; do
    case "$1" in
      --) shift; break ;;
      --name | --cwd | --on | --label | --parent | --timeout)
        if [ $# -lt 2 ]; then
          echo "hca: $1 needs a value" >&2
          return 64
        fi
        opts+=("$1" "$2")
        shift 2
        ;;
      -*) opts+=("$1"); shift ;;
      *) break ;;
    esac
  done
  if [ $# -eq 0 ]; then
    echo "usage: hca [hc run options] [--] <agent> [args...]" >&2
    return 64
  fi
  for a in "$@"; do
    line="$line${line:+ }'${a//$q/$q$b$q$q}'"
  done
  hc run "${opts[@]}" -- "${HCA_SHELL:-${SHELL:-/bin/sh}}" -lic "$line"
}

# hc has no completion command of its own, so this is a small one: its commands and the
# subcommands of machine, server and file; files after that. No terminal names: listing them
# would start a core.
_hc_cmds=(run ls get attach read kill rm label keep send keys interrupt wait put machine exec file templates events server update connect schema)
_hc_sub() {
  case "$1" in
    machine) echo "add ls login update rename rm" ;;
    server) echo "start stop status restart" ;;
    file) echo "read write edit" ;;
  esac
}

if [ "${ANFS_SHELL:-}" = zsh ]; then
  _hc_complete() {
    local subs
    if [ "$CURRENT" -eq 2 ]; then
      compadd -a _hc_cmds
    elif [ "$CURRENT" -eq 3 ] && subs=$(_hc_sub "${words[2]}") && [ -n "$subs" ]; then
      compadd -- $(echo $subs)
    else
      _files
    fi
  }
  compdef _hc_complete hc
  compdef _precommand hca
elif [ "${ANFS_SHELL:-}" = bash ]; then
  _hc_complete() {
    local cur="${COMP_WORDS[COMP_CWORD]}" subs
    if [ "$COMP_CWORD" -eq 1 ]; then
      COMPREPLY=($(compgen -W "${_hc_cmds[*]}" -- "$cur"))
    elif [ "$COMP_CWORD" -eq 2 ] && subs=$(_hc_sub "${COMP_WORDS[1]}") && [ -n "$subs" ]; then
      COMPREPLY=($(compgen -W "$subs" -- "$cur"))
    else
      COMPREPLY=($(compgen -f -- "$cur"))
    fi
  }
  complete -o filenames -F _hc_complete hc
  complete -c hca
fi
