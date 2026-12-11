# nvim

post_install() {
  # Sync plugins, then wait for the treesitter parsers to build.
  nvim --headless "+Lazy! sync" "+TSInstallWait" +qa
}
