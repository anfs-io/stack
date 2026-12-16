#!/usr/bin/env bats
# stack/txtx's install.sh (anfs-l80q): the pinned version (package.yml's meta.txtx.version,
# TXTX_VERSION over it), the release download, and on linux-arm64 the build from the tag with a
# `forge` that does nothing when there is no Foundry. git, curl, cargo and tar are stubs that log.
#
#   bats packages/txtx/tests/install.bats </dev/null

unset ANFS_WORK ANFS_WORK_SAID TXTX_VERSION

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_DATA_HOME="$HOME/.local/share" XDG_CONFIG_HOME="$HOME/.config"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  mkdir -p "$HOME" "$BATS_TEST_TMPDIR/bin"
  B="$BATS_TEST_TMPDIR/bin"
  export CALLS="$BATS_TEST_TMPDIR/calls"
  : > "$CALLS"
  printf '#!/bin/sh\necho "git $*" >> "$CALLS"\nfor d; do :; done\nmkdir -p "$d/crates/txtx-cli"\n' > "$B/git"
  # cargo: what forge the build would run, and whether it starts
  printf '#!/bin/sh\necho "cargo $*" >> "$CALLS"\necho "forge: $(command -v forge)" >> "$CALLS"\nforge build 2>> "$CALLS"\n' > "$B/cargo"
  printf '#!/bin/sh\necho "curl $*" >> "$CALLS"\n' > "$B/curl"
  printf '#!/bin/sh\nfor a; do case "$p" in -C) d="$a";; esac; p="$a"; done\nprintf "#!/bin/sh\\necho txtx 0.5.2\\n" > "$d/txtx"\n' > "$B/tar"
  chmod +x "$B"/*
  ln -s "$(command -v yq)" "$B/yq"
  ln -s "$(command -v bash)" "$B/bash"
  export PATH="$B:/usr/bin:/bin:/usr/sbin:/sbin"
}

# install.sh's <function> with ppm's hook helpers stubbed, on <os> <arch>
hook() {
  local o="$1" a="$2"
  shift 2
  run bash -c '
    O="$0" A="$1"; os() { echo "$O"; }; arch() { echo "$A"; }
    ppm_fail() { echo "FAIL: $*"; }; debug() { :; }
    source "$2"; shift 3; "$@"' "$o" "$a" "$PKG/install.sh" _ "$@"
}

@test "the pin: meta.txtx.version; TXTX_VERSION wins" {
  [ "$(yq -r '.meta.txtx.version' "$PKG/package.yml")" = 0.5.2 ]
  hook linux arm64 _txtx_version
  [ "$output" = 0.5.2 ]
  TXTX_VERSION=v0.6.0 hook linux arm64 _txtx_version
  [ "$output" = 0.6.0 ]
}

@test "linux-arm64: built from the pinned tag into ~/.local, with a forge that does nothing when there is no Foundry" {
  hook linux arm64 post_install
  echo "$output"
  [ "$status" -eq 0 ]
  grep -q "^git clone .*--branch v0.5.2 https://github.com/solana-foundation/txtx.git" "$CALLS"
  grep -q "^cargo install --path .*/txtx/crates/txtx-cli --no-default-features --features cli --locked --force --root $HOME/.local$" "$CALLS"
  grep -q "^forge: /.*/bin/forge$" "$CALLS"
  grep -q "the EVM add-on's contracts are not built" "$CALLS"
}

@test "linux-arm64: a Foundry on PATH is the build's forge" {
  printf '#!/bin/sh\necho real forge >&2\n' > "$B/forge"
  chmod +x "$B/forge"
  hook linux arm64 post_install
  [ "$status" -eq 0 ]
  grep -qx "forge: $B/forge" "$CALLS"
}

@test "macOS: the pinned release's asset into ~/.local/bin" {
  hook macos arm64 post_install
  echo "$output"
  [ "$status" -eq 0 ]
  grep -qx "curl -fsSL https://github.com/solana-foundation/txtx/releases/download/v0.5.2/txtx-darwin-arm64.tar.gz" "$CALLS"
  [ -x "$HOME/.local/bin/txtx" ]
  # installed at the pin: nothing again
  : > "$CALLS"
  PATH="$HOME/.local/bin:$PATH" hook macos arm64 post_install
  [ ! -s "$CALLS" ]
}
