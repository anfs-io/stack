# ventoy.zsh

# zcomp is stack/zsh's (10-lib/aliases.zsh), which loads before any 20-tools/ file, so no guard is needed.
zcomp ventoy

# ventoy's globs are its own ('disk:arch*', 'store:deb*'), matched on the disk or in the store:
# zsh must not expand them against the current directory (nomatch would stop the command).
# noglob leaves ~ and $vars as they are, so ventoy cp disk: ~/isos still works.
alias ventoy='noglob ventoy'
