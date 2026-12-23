# mise's aliases, completion and mconf (anfs/mise: a common package; anfs-k61py, core needs no mise).
# Activation is 00-env/mise.sh.

command -v mise >/dev/null 2>&1 || return 0

alias mi="mise install"
alias mra="mise run all"
alias mtd="mise trust ."
alias mui="mise upgrade --interactive"

anfs_complete mise

mconf() {
  local dir=$XDG_CONFIG_HOME/mise/conf.d file="." ext="toml"
  load_conf "$@"
}
