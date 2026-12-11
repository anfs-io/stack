# ovm.zsh — ovm's zsh integration: its completion.
# zcomp is stack/zsh's (10-lib/aliases.zsh), which loads before any 20-tools/ file.

command -v ovm >/dev/null 2>&1 || return 0

zcomp ovm
