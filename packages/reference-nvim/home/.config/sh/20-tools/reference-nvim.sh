# reference-nvim.sh — the reference's neovim helpers (anfs/reference-nvim, over anfs/nvim), in either
# shell. viall is zsh/20-tools/reference-nvim.zsh (glob qualifiers).

export EDITOR=nvim

nconf() {
  local dir=$XDG_CONFIG_HOME/nvim/lua/plugins file="../../init.lua" ext="lua"
  if [[ $# == 1 && "$1" == "options" ]]; then
    dir=$dir/..
  fi
  load_conf "$@"
}

alias vi="nvim -p"

# Open files in the current dir (or a given dir), each in its own tab.
vid() {
  if [[ $# -eq 0 ]]; then
    vi ./*
  elif [[ $# -eq 1 && -d "$1" ]]; then
    vi "$1"/*
  else
    vi "$@"
  fi
}

alias vif='nvim $(fzf -m --preview="bat --color=always {}")'
