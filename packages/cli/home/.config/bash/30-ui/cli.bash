# cli.bash — bash-only config for stack/cli's tools (the portable part is .config/sh/20-tools/cli.sh)

# key bindings (ctrl-r, ctrl-t) and completion
command -v fzf >/dev/null 2>&1 && eval "$(fzf --bash)"
