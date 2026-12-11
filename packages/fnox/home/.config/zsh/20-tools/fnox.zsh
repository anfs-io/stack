# fnox.zsh — fnox's prompt hook and completions in zsh. The secrets model (the generated config,
# fnox_wrap, fnox.loaded) is the portable ~/.config/sh/20-tools/fnox.sh, sourced before this.
# In 20-tools/ so it loads after mise's activation (a top-level file), which puts fnox on PATH.

if command -v fnox >/dev/null 2>&1; then
  eval "$(fnox activate zsh)"
  zcomp fnox
fi

fconf() {
  local dir=$XDG_CONFIG_HOME/fnox file="config.toml" ext="toml"
  load_conf "$@"
}
