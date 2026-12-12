# tailscale.sh (stack/tailscale), in either shell
#
# On Linux the vendor installer puts `tailscale` on PATH and there is nothing to do.
#
# On macOS the cask installs the GUI app, whose CLI lives inside the bundle and has no
# `binary` stanza to link it out — so `tailscale` is not a command, and `anfs_complete tailscale`
# generates nothing (it looks for a file of that name on PATH, not a function).
#
# A function, not an alias: aliases do not expand when the name appears as an argument,
# which is exactly how the completion system looks a command up. The path is
# written out rather than held in a variable, because the body is evaluated at call time
# and any helper variable would have to leak into the shell to still be there.
if [[ "${OSTYPE:-}" == darwin* ]] && ! command -v tailscale >/dev/null 2>&1; then
  if [[ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ]]; then
    tailscale() { /Applications/Tailscale.app/Contents/MacOS/Tailscale "$@"; }
  fi
fi

# anfs_complete skips a command it cannot find on PATH, so tailscale's is a no-op on macOS.
anfs_complete tailscale
anfs_complete tsm
