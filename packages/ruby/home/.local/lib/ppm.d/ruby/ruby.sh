# ruby helpers for ppm: linked to ~/.local/lib/ppm.d/ruby/ (one directory link) and sourced by ppm,
# so package hooks can call them

# The gems every ruby gets: a list packages add to (install_gem), so DATA, not config. ruby's
# postinstall (ruby-postinstall.sh, ruby.toml) installs them into each ruby mise installs; mise's own
# default gems file (ruby.default_packages_file) is deprecated and goes in mise 2027.11.0
ruby_default_gems_file() { printf '%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}/ruby/default-gems"; }

# install_gem <gem>...: add the gems to the default gems, so every ruby mise installs gets them,
# and install each into the current ruby now
install_gem() {
  local file; file=$(ruby_default_gems_file)
  mkdir -p "${file%/*}"
  add_to_file "$file" "$@"
  sort -o "$file" "$file"

  for gem in "$@"; do
    if ! gem list -i "^${gem}$" &>/dev/null; then
      gem install "$gem"
    fi
  done
}
