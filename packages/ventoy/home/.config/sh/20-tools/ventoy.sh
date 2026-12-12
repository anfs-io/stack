# ventoy.sh — ventoy's completion (stack/ventoy), in either shell.

anfs_complete ventoy

# ventoy's globs are its own ('disk:arch*', 'store:deb*'), matched on the disk or in the store:
# zsh must not expand them against the current directory (nomatch would stop the command).
# noglob leaves ~ and $vars as they are, so ventoy cp disk: ~/isos still works. zsh only: noglob
# is a zsh precommand modifier; in bash, quote the globs.
if [ "${ANFS_SHELL:-}" = zsh ]; then
  alias ventoy='noglob ventoy'
fi
