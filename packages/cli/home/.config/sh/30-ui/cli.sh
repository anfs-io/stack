# cli.sh (30-ui) — fzf's key bindings, in either shell (anfs/cli). The tools' own setup is
# 20-tools/cli.sh.

# key bindings (ctrl-r, ctrl-t) and completion: fzf prints a script for the shell, to be sourced
if [ -n "${ANFS_SHELL:-}" ] && command -v fzf >/dev/null 2>&1; then
  eval "$(fzf --"$ANFS_SHELL")"
fi
