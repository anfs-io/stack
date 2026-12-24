# tmux

# tpm, then the plugins conf.d/'s files declare (none, with this package alone). A package that
# adds a conf.d/ file with plugins runs tpm's install_plugins from its own post_install.
post_install() {
  local tpm_dir="${XDG_DATA_HOME:?}/tmux/plugins/tpm"
  if [[ ! -d "$tpm_dir" ]]; then
    git clone -q https://github.com/tmux-plugins/tpm "$tpm_dir" ||
      { ppm_fail "could not clone tpm into $tpm_dir"; return 1; }
  fi

  tmux -c "$tpm_dir/bin/install_plugins"
}
