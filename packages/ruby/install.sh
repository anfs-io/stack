# ruby

# The default gems (ruby_default_gems_file, ~/.local/share/ruby/default-gems: DATA, nothing here
# writes into ~/.config): ruby's postinstall installs them into each ruby mise installs, which ppm
# does after the hooks, so the list must hold ruby's own before then
post_install() {
  local file; file=$(ruby_default_gems_file)
  mkdir -p "${file%/*}"
  add_to_file "$file" bundler rbs ruby-lsp
}

# ported from ruby-tools
# not sure if want to implement this
x_post_install() {
  source <(mise activate bash)
  install_gem amazing_print git guard pry pry-doc rspec rubocop rubocop-rspec ruby-lsp-rspec
}
