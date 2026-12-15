#!/bin/bash
# ruby's postinstall (ruby.toml): what every ruby mise installs gets, in place of mise's deprecated
# default gems file (ruby.default_packages_file, gone in mise 2027.11.0). mise runs it with
# MISE_TOOL_INSTALL_PATH, the new ruby's directory.
#   1. the default gems: ~/.local/share/ruby/default-gems, which packages add to (stack/ruby's
#      install_gem), installed with the new ruby's own gem
#   2. ruby-lsp for nvim's Mason (ruby-lsp.sh)
set -uo pipefail
list="${XDG_DATA_HOME:-$HOME/.local/share}/ruby/default-gems"
gem="${MISE_TOOL_INSTALL_PATH:+$MISE_TOOL_INSTALL_PATH/bin/}gem"
if [[ -s "$list" ]]; then
  gems=()   # macOS's bash 3.2: no mapfile
  while IFS= read -r g; do [[ -n "$g" && "$g" != \#* ]] && gems+=("$g"); done < "$list"
  if (( ${#gems[@]} )); then
    echo "Installing the default gems into ruby: ${gems[*]}"
    "$gem" install --conservative --no-document "${gems[@]}" || echo "ruby-postinstall: some default gems failed to install" >&2
  fi
fi
"$(dirname -- "${BASH_SOURCE[0]}")/ruby-lsp.sh"
