# fnox.bash — fnox's prompt hook in bash. The secrets model (the generated config, fnox_wrap,
# fnox.loaded) is the portable ~/.config/sh/20-tools/fnox.sh, sourced before this.
# In 20-tools/ so it loads after mise's activation (a top-level file), which puts fnox on PATH.

command -v fnox >/dev/null 2>&1 || return 0

eval "$(fnox activate bash)"
