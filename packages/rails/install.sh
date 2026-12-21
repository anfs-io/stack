# rails

post_install() {
  source <(mise activate bash)
  install_gem \
    foreman pg rails \
    factory_bot_rails \
    pry-rails \
    rubocop-rails \
    ruby-lsp-rails \
    tailwindcss-rails
}
