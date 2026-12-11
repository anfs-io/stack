# 10-lib/completion.zsh — the completion system, with no framework (stack/zsh)
#
# What a framework set before (oh-my-zsh's lib/completion.zsh), kept: the menu, case-insensitive
# and partial-word matching, the cache. compinit itself is _zsh_compinit, which .zshrc runs once,
# after every snippet; $PPM_FPATH is on fpath from 00-env/zsh.zsh.

zmodload -i zsh/complist

unsetopt menu_complete   # do not insert the first match at once
unsetopt flow_control    # ^S/^Q are keys, not terminal flow control
setopt auto_menu         # a second tab opens the menu
setopt complete_in_word
setopt always_to_end

zstyle ':completion:*:*:*:*:*' menu select
# case-insensitive, then partial words (f-b completes foo-bar)
zstyle ':completion:*' matcher-list 'm:{[:lower:][:upper:]}={[:upper:][:lower:]}' 'r:|=*' 'l:|=* r:|=*'
zstyle ':completion:*' special-dirs true
zstyle ':completion:*' list-colors ''
zstyle ':completion:*:*:kill:*:processes' list-colors '=(#b) #([0-9]#) ([0-9a-z-]#)*=01;34=0=01'
zstyle ':completion:*:*:*:*:processes' command "ps -u $USERNAME -o pid,user,comm -w -w"
zstyle ':completion:*:cd:*' tag-order local-directories directory-stack path-directories
zstyle ':completion:*' use-cache yes
zstyle ':completion:*' cache-path $XDG_CACHE_HOME/zsh/zcompcache
bindkey -M menuselect '^o' accept-and-infer-next-history

# compdef is compinit's. A snippet that calls it before compinit has run gets this one, which
# queues the call for _zsh_compinit to make. Once compinit has run (here, or a framework's), the
# real compdef is defined and this is not.
typeset -ga _zsh_compdef_queue
(( $+functions[compdef] )) || compdef() { _zsh_compdef_queue+=("${(j: :)${(@q)@}}"); }

# compinit once per shell, with its dump in the cache, then the queued compdefs. Skipped when
# something has run compinit already ($_comps is compinit's): a framework that runs its own
# (oh-my-zsh does, after putting its plugins on fpath) is not followed by a second one.
# -f runs it anyway: zsrc's reload, to pick up completion files written since.
_zsh_compinit() {
  local q dump=$XDG_CACHE_HOME/zsh/zcompdump-$ZSH_VERSION
  if [[ $1 == -f ]] || (( ! ${+_comps} )); then
    [[ -d ${dump:h} ]] || mkdir -p ${dump:h}
    autoload -Uz compinit
    compinit -i -d $dump
    # bash-style completion scripts (complete -C ...), as a framework would allow
    autoload -Uz +X bashcompinit && bashcompinit
  fi
  for q in $_zsh_compdef_queue; do
    eval "compdef $q"
  done
  _zsh_compdef_queue=()
}
