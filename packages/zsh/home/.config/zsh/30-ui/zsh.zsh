# zsh.zsh — keys and interactive aliases (stack/zsh)

# vim keybindings
bindkey -v

# Keys, in vi insert and command mode and emacs mode alike, as a framework would bind them. Each
# key is bound both as terminals send it by default and as terminfo names it.
() {
  local m k
  autoload -Uz up-line-or-beginning-search down-line-or-beginning-search edit-command-line
  zle -N up-line-or-beginning-search
  zle -N down-line-or-beginning-search
  zle -N edit-command-line
  for m in emacs viins vicmd; do
    # Up and Down search history for lines that start with what is typed
    for k in '^[[A' '^[OA' ${terminfo[kcuu1]}; do bindkey -M $m $k up-line-or-beginning-search; done
    for k in '^[[B' '^[OB' ${terminfo[kcud1]}; do bindkey -M $m $k down-line-or-beginning-search; done
    for k in '^[[H' '^[OH' ${terminfo[khome]}; do bindkey -M $m $k beginning-of-line; done
    for k in '^[[F' '^[OF' ${terminfo[kend]}; do bindkey -M $m $k end-of-line; done
    for k in '^[[3~' ${terminfo[kdch1]}; do bindkey -M $m $k delete-char; done
    for k in '^[[Z' ${terminfo[kcbt]}; do bindkey -M $m $k reverse-menu-complete; done
    bindkey -M $m '^?' backward-delete-char
    bindkey -M $m '^[[1;5C' forward-word
    bindkey -M $m '^[[1;5D' backward-word
  done
  bindkey -M viins '^r' history-incremental-search-backward
  bindkey -M viins '^x^e' edit-command-line
  bindkey -M vicmd v edit-command-line
}

# ls in colour, and its short forms (lsa is what lsar calls)
if [[ $OSTYPE == (darwin|freebsd)* ]]; then
  export LSCOLORS=Gxfxcxdxbxegedabagacad
  alias ls='ls -G'
else
  [[ -n $LS_COLORS ]] || ! (( $+commands[dircolors] )) || eval "$(dircolors -b)"
  alias ls='ls --color=tty'
fi
alias l='ls -lah'
alias la='ls -lAh'
alias ll='ls -lh'
alias lsa='ls -lah'
alias lsar='lsa -R'

alias grep='grep --color=auto --exclude-dir={.git,.hg,.svn,.venv,venv}'

# Up the tree, and back along the directory stack
alias -g ...='../..'
alias -g ....='../../..'
alias -g .....='../../../..'
alias -- -='cd -'
alias md='mkdir -p'
alias rd=rmdir

# case-insensitive list of defined aliases
ag() {
  if [[ -z "$1" ]]; then
    echo "Usage: ag <pattern>"
    echo "Search for aliases matching the given pattern"
    return 1
  fi

  echo "Aliases matching '$1':"
  alias | grep --color=auto -i "$1" | sort
}


zconf() {
  local dir=$XDG_CONFIG_HOME/zsh file="10-lib/aliases.zsh" ext="zsh"
  if [[ $# == 1 && "$1" == ".zshrc" ]]; then
    ext=""
  fi
  load_conf "$@"
}

# cd to the directory containing the real file behind a symlink
lcd() {
  [[ -z "$1" ]] && { echo "Usage: lcd <symlink>"; return 1; }
  [[ ! -L "$1" ]] && return
  cd "$(dirname "$(realpath "$1")")"
}
