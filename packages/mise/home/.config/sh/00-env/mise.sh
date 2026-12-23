# mise's activation, in either shell (anfs/mise: a common package; anfs-k61py, core needs no mise). In 00-env/
# because activating puts every mise-installed tool on PATH at once, which the 20-tools/ files'
# command -v guards need. Its aliases, completion and mconf are 20-tools/mise.sh.

command -v mise >/dev/null 2>&1 || return 0
[ -n "${ANFS_SHELL:-}" ] || return 0   # an rc sets it; a script that sources this file alone does not

eval "$(mise activate "$ANFS_SHELL")"
