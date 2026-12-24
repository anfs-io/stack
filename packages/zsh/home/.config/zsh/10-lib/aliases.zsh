# 10-lib/aliases.zsh — zsrc, zsh's reload (anfs/zsh)
#
# The XDG/BIN_DIR exports, Homebrew on PATH, ensure_path and ANFS_SHELL are .base.zsh's, which
# sets them before it sources any snippet. The helpers every snippet may call as it loads
# (anfs_complete, os, load_conf) are anfs/core's ~/.config/sh/10-lib/anfs-shell.sh, in both shells;
# xt is anfs/cli's. $PPM_FPATH, where anfs_complete writes in zsh, is set and put on fpath in
# 00-env/zsh.zsh.

# Re-source every snippet, in .zshrc's order (core's loader, anfs_shell_load), then run compinit again so completion
# files written since are registered. anfs/ppm's _ppm_shell_reload calls this after an install.
# zsrc -c <cmd> [generator args...] also regenerates <cmd>'s completion (anfs_complete's arguments).
zsrc() {
  # Handle the optional -c flag
  local opt run_compinit=0
  local OPTIND=1 # Reset OPTIND locally so repeated calls work correctly

  while getopts "c" opt; do
    case "$opt" in
      c) run_compinit=1 ;;
      *) return 1 ;;
    esac
  done
  shift $((OPTIND - 1)) # Remove the parsed flag, leaving extra arguments in $@

  # Re-source every snippet, in .zshrc's order: core's loader, which anfs's line in .base.zsh defined
  (( $+functions[anfs_shell_load] )) && anfs_shell_load "$XDG_CONFIG_HOME" zsh

  # If -c was passed, regenerate the completion file: zsrc -c <cmd> [generator args...]
  if (( run_compinit && $# > 0 )); then
    rm -f "$PPM_FPATH/_$1"
    anfs_complete "$@"
  fi

  # Run compinit again to register the changes (10-lib/completion.zsh)
  _zsh_compinit -f
}
