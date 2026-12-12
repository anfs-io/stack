# cli.sh (30-ui) — fzf's key bindings and xt, in either shell (stack/cli). The tools' aliases and
# functions are 20-tools/cli.sh.

# key bindings (ctrl-r, ctrl-t) and completion: fzf prints a script for the shell, to be sourced
if [ -n "${ANFS_SHELL:-}" ] && command -v fzf >/dev/null 2>&1; then
  eval "$(fzf --"$ANFS_SHELL")"
fi

xt() { export TERM=xterm-256color; }
