# surfpool.sh (stack/surfpool), in either shell

# surfpool writes _surfpool into the current directory instead of printing it: zsh only
if [ "${ANFS_SHELL:-}" = zsh ] && command -v surfpool >/dev/null 2>&1 &&
   [ -n "${PPM_FPATH:-}" ] && [ ! -s "$PPM_FPATH/_surfpool" ]; then
  mkdir -p "$PPM_FPATH" && (cd "$PPM_FPATH" && surfpool completions zsh >/dev/null 2>&1)
fi
