# ghostty

# config.d: Ghostty reads one file, ~/.config/ghostty/config (this package's), and no folder. The
# config's last line includes config.d.index, which this package writes: an optional config-file
# for each ~/.config/ghostty/config.d/*.conf, in name order, rebuilt after every ppm run (it listens
# to ppm), so a package's file (config.d/20-<organisation>.conf) comes and goes with the package
# (anfs-k0ski). Ghostty reads it at its next start (or its reload, cmd+shift+,).
_GHOSTTY_INDEX=config.d.index

_ghostty_conf_dir() { printf '%s/ghostty\n' "${XDG_CONFIG_HOME:-$HOME/.config}"; }

ghostty_config_d_index() {
  local dir f
  dir=$(_ghostty_conf_dir)
  mkdir -p "$dir/config.d"
  {
    printf '# Written by anfs/ghostty (its install, and after every ppm run): one config-file per\n'
    printf '# file of config.d/, in name order. Never edit it: a file in config.d/ is how to add to it.\n'
    for f in "$dir"/config.d/*.conf; do
      [[ -e "$f" ]] || continue
      printf 'config-file = ?config.d/%s\n' "${f##*/}"
    done
  } > "$dir/$_GHOSTTY_INDEX.tmp" && mv -f "$dir/$_GHOSTTY_INDEX.tmp" "$dir/$_GHOSTTY_INDEX"
}

ghostty_ppm_changed() { ghostty_config_d_index; }

post_install() {
  ! declare -F anfs_callback_register >/dev/null ||
    anfs_callback_register ppm "$PPM_CURRENT_PACKAGE" ghostty_ppm_changed
  ghostty_config_d_index
}

# ppm drops this package's registration itself. The index goes, and config.d/ when nothing is in it
post_remove() {
  local dir
  dir=$(_ghostty_conf_dir)
  rm -f "$dir/$_GHOSTTY_INDEX"
  rmdir "$dir/config.d" 2>/dev/null || true
}
