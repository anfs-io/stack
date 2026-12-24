# anfs/bosun — the harness's gems (anfs-z4jh4)
#
# post_install has bosun (this package's home/.local/bin/bosun) install its app's bundle on
# Homebrew's Ruby (~/.local/share/bosun/bundle); post_remove (ppm remove, ppm's implode, so anfs
# implode) takes it away; install_check says, for ppm install -n, what post_install puts on the
# machine. Its settings (~/.config/bosun/bosun.local.env) and its sessions
# (~/.local/state/bosun) are the person's and stay.

_bosun() {
  "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/home/.local/bin/bosun" "$@"
}

# For `ppm install -n` (read-only): what post_install would put on the machine
install_check() { _bosun __check; }

post_install() {
  _bosun __install || { ppm_fail "anfs/bosun: its gems could not be installed"; return; }
}

post_remove() {
  # a reinstall only re-links: post_install installs the bundle again
  ! ${keep_tracker:-false} || return 0
  _bosun __uninstall
}
