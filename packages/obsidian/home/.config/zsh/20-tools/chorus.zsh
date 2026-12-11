# chorus.zsh — chorus's zsh integration: its completion.
# zcomp is stack/zsh's (10-lib/aliases.zsh), which loads before any 20-tools/ file.

command -v chorus >/dev/null 2>&1 || return 0

zcomp chorus
