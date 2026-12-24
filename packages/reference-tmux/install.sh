# anfs/reference-tmux

# The plugins conf.d/20-reference.conf declares, through anfs/tmux's tpm. With no tpm yet (anfs/tmux
# installs after this layer in a bare `ppm install tmux`), anfs/tmux's own post_install installs them.
post_install() {
  local tpm="$XDG_DATA_HOME/tmux/plugins/tpm"
  [ -x "$tpm/bin/install_plugins" ] || return 0
  tmux -c "$tpm/bin/install_plugins"
}
