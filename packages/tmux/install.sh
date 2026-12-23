# tmux

# tpm, then the plugins conf.d/'s files declare (none, with this package alone). A package that
# adds a conf.d/ file with plugins runs tpm's install_plugins from its own post_install.
post_install() {
  tmux_plugins_dir=$XDG_DATA_HOME/tmux/plugins
  tpm_dir=$tmux_plugins_dir/tpm
  if [ ! -d $tpm_dir ]; then
    git clone https://github.com/tmux-plugins/tpm $tpm_dir
  fi

  tmux -c $tpm_dir/bin/install_plugins
}
