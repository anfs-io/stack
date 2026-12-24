# anfs/reference-nvim

# The plugins and parsers this package's specs add, as anfs/nvim's post_install does for its own
post_install() {
  nvim --headless "+Lazy! sync" "+TSInstallWait" +qa
}
