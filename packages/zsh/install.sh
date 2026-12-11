# zsh

post_install() {
  # The login shell when PPM_LOGIN_SHELL is zsh (ppm.env; the default)
  ppm_login_shell zsh "$(command -v zsh)"
}
