# 10-lib/oh-my-zsh.zsh — oh-my-zsh, its plugins and the powerlevel10k theme (stack/oh-my-zsh)
#
# On top of stack/zsh's plain shell: its completion, history, options and keys are there with or
# without this file; oh-my-zsh's lib sets much the same, and its plugins add aliases and
# completions. In 10-lib so the plugins' aliases and functions are there for the 20-tools/ files
# (stack/rails unaliases two). Order in the band does not matter: $PPM_FPATH is on fpath from
# 00-env, oh-my-zsh runs compinit itself (after putting its plugins on fpath), and .zshrc's
# _zsh_compinit then sees it ran and does not run it again.

export ZSH=$XDG_DATA_HOME/omz
# Not cloned (install.sh), or removed: the plain shell, as if this file were not here
[[ -r $ZSH/oh-my-zsh.sh ]] || return 0
# Once per shell: zsrc re-sources every snippet, and oh-my-zsh is not made to load twice
(( ${+_omz_loaded} )) && return 0
typeset -g _omz_loaded=1

# The package updates it (its pins), not oh-my-zsh's own updater
zstyle ':omz:update' mode disabled
# Its caches and completion dump in XDG cache, not in the checkout
ZSH_CACHE_DIR=$XDG_CACHE_HOME/oh-my-zsh
[[ -d $ZSH_CACHE_DIR ]] || mkdir -p $ZSH_CACHE_DIR
ZSH_COMPDUMP=$ZSH_CACHE_DIR/zcompdump-$ZSH_VERSION

ZSH_THEME="powerlevel10k/powerlevel10k"
plugins=(ansible aws debian docker docker-compose gem git helm kubectl nmap python rails ruby ssh tmuxinator)
# zsh-history-substring-search is cloned (install.sh) and not loaded; add it here to use it

source $ZSH/oh-my-zsh.sh

# The theme brings the prompt: stack/zsh's plain one (30-ui/prompt.zsh) stays out
[[ -z $ZSH_THEME ]] || ZSH_PROMPT_OWNER=oh-my-zsh
