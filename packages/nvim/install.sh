# nvim

# Sync the plugins lua/plugins/ declares, then wait for the treesitter parsers to build. A package
# that adds plugins runs the same from its own post_install.
post_install() {
  nvim --headless "+Lazy! sync" "+TSInstallWait" +qa
}
