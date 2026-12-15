#!/usr/bin/env bats
# The default gems for ruby are DATA (core AGENTS.md, "Where files go"): a list packages add to with
# install_gem, at ~/.local/share/ruby/default-gems; nothing writes ~/.config/ruby for it. ruby's
# postinstall installs them (mise's own default gems file is deprecated: not used).
#
#   bats packages/ruby/tests/default-gems.bats

# not <command> [args...]: succeeds when the command fails. A bare `! command` fails a test only as
# its last line (bash's errexit ignores a negated command); a call to not fails it anywhere.
not() { ! "$@"; }

unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

setup() {
  PKG="$BATS_TEST_DIRNAME/.."
  HOME="$BATS_TEST_TMPDIR/home"
  export HOME XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  mkdir -p "$HOME" "$BATS_TEST_TMPDIR/bin"
  # gem is a stub: every gem is already installed, nothing is fetched
  printf '#!/bin/sh\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/gem"
  chmod +x "$BATS_TEST_TMPDIR/bin/gem"
}

@test "ruby.toml uses ruby's postinstall, not mise's deprecated default gems file" {
  not grep -n 'MISE_RUBY_DEFAULT_PACKAGES_FILE\|default_packages_file' "$PKG/home/.config/mise/conf.d/ruby.toml"
  grep -q 'postinstall = "{{ env.HOME }}/.local/share/mise/scripts/ruby-postinstall.sh"' "$PKG/home/.config/mise/conf.d/ruby.toml"
  [ -x "$PKG/home/.local/share/mise/scripts/ruby-postinstall.sh" ]
  not grep -rn '\.config/ruby/default-gems' "$PKG"/install.sh "$PKG"/home
}

@test "ruby-postinstall installs the list with the new ruby's gem, then ruby-lsp.sh" {
  mkdir -p "$HOME/.local/share/ruby" "$BATS_TEST_TMPDIR/ruby/bin" "$BATS_TEST_TMPDIR/scripts"
  printf 'rails\n# a comment\n\npg\n' > "$HOME/.local/share/ruby/default-gems"
  printf '#!/bin/sh\necho "gem $*"\n' > "$BATS_TEST_TMPDIR/ruby/bin/gem"
  printf '#!/bin/sh\necho lsp\n' > "$BATS_TEST_TMPDIR/scripts/ruby-lsp.sh"
  cp "$PKG/home/.local/share/mise/scripts/ruby-postinstall.sh" "$BATS_TEST_TMPDIR/scripts/"
  chmod +x "$BATS_TEST_TMPDIR"/ruby/bin/gem "$BATS_TEST_TMPDIR"/scripts/*.sh
  run env MISE_TOOL_INSTALL_PATH="$BATS_TEST_TMPDIR/ruby" /bin/bash "$BATS_TEST_TMPDIR/scripts/ruby-postinstall.sh"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [[ "$output" == *"gem install --conservative --no-document rails pg"* ]]
  [[ "$output" == *lsp ]]
}

@test "install_gem appends to the file in DATA, sorted, once each; nothing under ~/.config" {
  run env PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin" "$BASH" -c '
    add_to_file() { local f="$1"; shift; mkdir -p "${f%/*}"; touch "$f"
      for s in "$@"; do grep -qxF "$s" "$f" || echo "$s" >> "$f"; done; }
    source "$1"; install_gem rspec pry; install_gem pry amazing_print' _ "$PKG/home/.local/lib/ppm.d/ruby/ruby.sh"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(cat "$HOME/.local/share/ruby/default-gems")" = "amazing_print
pry
rspec" ]
  [ ! -e "$HOME/.config" ]
}

@test "install_gem is ppm's extension: lib/ppm.d/ruby/, one directory link" {
  [ "$(yq '.links[]' "$PKG/package.yml")" = .local/lib/ppm.d/ruby/ ]
  [ "$(cd "$PKG/home/.local/lib" && find . -type f)" = ./ppm.d/ruby/ruby.sh ]
}
