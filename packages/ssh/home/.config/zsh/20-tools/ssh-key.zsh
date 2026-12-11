# ssh-key's completion (stack/ssh). zcomp is stack/zsh's (10-lib/aliases.zsh), which ssh does not depend on.
(( $+functions[zcomp] )) && zcomp ssh-key
