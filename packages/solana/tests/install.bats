#!/usr/bin/env bats
# anfs/solana's install.sh (anfs-l80q): the pinned versions (package.yml's meta.solana, the
# environment's over them), the linux-arm64 source build in agave-install's layout with its
# version.yml, cargo-build-sbf beside solana, Anchor through avm at its pin. Nothing is fetched or
# built: git, curl, cargo, rustc, avm and agave-install are stubs that log their calls, and the
# Agave tree's cargo-install-all.sh is a stub that writes bin/solana.
#
#   bats packages/solana/tests/install.bats </dev/null

unset ANFS_WORK ANFS_WORK_SAID SOLANA_AGAVE_VERSION SOLANA_SBF_VERSION SOLANA_ANCHOR_VERSION

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_DATA_HOME="$HOME/.local/share" XDG_CONFIG_HOME="$HOME/.config"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  mkdir -p "$HOME" "$BATS_TEST_TMPDIR/bin"
  B="$BATS_TEST_TMPDIR/bin" CALLS="$BATS_TEST_TMPDIR/calls"
  export CALLS
  : > "$CALLS"
  # every stub logs its argv
  for c in curl cargo avm agave-install mise; do
    printf '#!/bin/sh\necho "%s $*" >> "$CALLS"\n' "$c" > "$B/$c"
  done
  cat > "$B/git" <<'S'
#!/bin/sh
echo "git $*" >> "$CALLS"
case "$1" in
  clone) for d; do :; done; mkdir -p "$d/scripts"
         printf '#!/bin/sh\necho "cargo-install-all $*" >> "$CALLS"\n[ -z "$AGAVE_FAIL" ] || exit 1\nmkdir -p "$1/bin"\n: > "$1/bin/solana"\nchmod +x "$1/bin/solana"\n' > "$d/scripts/cargo-install-all.sh"
         chmod +x "$d/scripts/cargo-install-all.sh" ;;
  -C) echo 0123456789abcdef0123456789abcdef01234567 ;;
esac
S
  printf '#!/bin/sh\nprintf "rustc 1.90.0\\nhost: aarch64-unknown-linux-gnu\\n"\n' > "$B/rustc"
  # avm says its version; anchor-<v> is what avm install writes
  cat > "$B/avm" <<'S'
#!/bin/sh
echo "avm $*" >> "$CALLS"
case "$1" in
  --version) [ -n "$AVM_HAVE" ] && echo "avm $AVM_HAVE" ;;
  install) mkdir -p "$HOME/.avm/bin" && : > "$HOME/.avm/bin/anchor-$2" && chmod +x "$HOME/.avm/bin/anchor-$2" ;;
esac
S
  chmod +x "$B"/*
  # nothing real but the system's and yq and a modern bash: no agave-install, cargo or avm of this machine's
  ln -s "$(command -v yq)" "$B/yq"
  ln -s "$(command -v bash)" "$B/bash"
  export PATH="$B:/usr/bin:/bin:/usr/sbin:/sbin"
  OS=linux ARCH=arm64
}

# Run install.sh's <function> in bash with ppm's hook helpers stubbed (os, arch, ppm_fail, ...)
hook() {
  run bash -c '
    os() { echo "$OS"; }; arch() { echo "$ARCH"; }
    ppm_fail() { echo "FAIL: $*"; }; debug() { :; }; user_message() { echo "MSG: $*"; }
    source "$1"; shift; "$@"' _ "$PKG/install.sh" "$@"
}
export -n OS ARCH

REL() { echo "$XDG_DATA_HOME/solana/install/releases/$1/solana-release"; }

@test "the pins: package.yml's meta.solana; the environment's win; none is a failure" {
  [ "$(yq -r '.meta.solana.agave' "$PKG/package.yml")" = 4.1.2 ]
  [ "$(yq -r '.meta.solana.sbf' "$PKG/package.yml")" = 4.1.0 ]
  [ "$(yq -r '.meta.solana.anchor' "$PKG/package.yml")" = 1.2.2 ]
  run bash -c 'os() { :; }; arch() { :; }; ppm_fail() { echo "FAIL: $*"; }; source "$1"; _solana_versions && echo "$SOLANA_AGAVE $SOLANA_SBF $SOLANA_ANCHOR"' _ "$PKG/install.sh"
  [ "$output" = "4.1.2 4.1.0 1.2.2" ]
  run env SOLANA_AGAVE_VERSION=v4.5.0 SOLANA_ANCHOR_VERSION=1.3.0 bash -c 'ppm_fail() { echo "FAIL: $*"; }; source "$1"; _solana_versions && echo "$SOLANA_AGAVE $SOLANA_SBF $SOLANA_ANCHOR"' _ "$PKG/install.sh"
  [ "$output" = "4.5.0 4.1.0 1.3.0" ]
  cp "$PKG/install.sh" "$BATS_TEST_TMPDIR/install.sh"
  echo "meta: {solana: {agave: 4.1.2}}" > "$BATS_TEST_TMPDIR/package.yml"
  run bash -c 'ppm_fail() { echo "FAIL: $*"; }; source "$1"; _solana_versions' _ "$BATS_TEST_TMPDIR/install.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == "FAIL: solana: no sbf version: package.yml's meta.solana.sbf or SOLANA_SBF_VERSION" ]]
}

@test "linux-arm64: Agave's tag built into agave-install's layout, its version.yml, active_release; cargo-build-sbf beside it; avm and Anchor at the pin" {
  OS=linux ARCH=arm64 hook post_install
  echo "$output"
  [ "$status" -eq 0 ]
  r=$(REL 4.1.2)
  grep -q "^git clone .*--branch v4.1.2 https://github.com/anza-xyz/agave.git" "$CALLS"
  grep -q "^cargo-install-all $r$" "$CALLS"
  [ -x "$r/bin/solana" ]
  [ "$(cat "$r/version.yml")" = $'target: aarch64-unknown-linux-gnu\ncommit: 0123456789abcdef0123456789abcdef01234567\nchannel: v4.1.2' ]
  [ "$(readlink "$XDG_DATA_HOME/solana/install/active_release")" = "$r" ]
  grep -qx "cargo install cargo-build-sbf --version 4.1.0 --locked --force --root $XDG_DATA_HOME/solana/install/active_release" "$CALLS"
  grep -qx "cargo install --git https://github.com/solana-foundation/anchor --tag v1.2.2 avm --locked --force" "$CALLS"
  grep -qx "avm install 1.2.2 --from-source" "$CALLS"
  grep -qx "avm use 1.2.2" "$CALLS"
  # the build's tree is gone, and it was on disk, not /tmp
  [ ! -e "$XDG_CACHE_HOME/solana/build" ]
}

@test "linux-arm64: agave-install's config.yml written as init writes it (list and avm read it); one there keeps its other settings" {
  OS=linux ARCH=arm64 hook post_install
  [ "$status" -eq 0 ]
  c="$HOME/.config/solana/install/config.yml"
  grep -qx 'explicit_release: !Semver 4.1.2' "$c"
  grep -qx "releases_dir: $XDG_DATA_HOME/solana/install/releases" "$c"
  grep -qx "active_release_dir: $XDG_DATA_HOME/solana/install/active_release" "$c"
  grep -qx 'json_rpc_url: http://api.devnet.solana.com' "$c"
  [ "$(grep -cx -- '- 0' "$c")" -eq 32 ]
  sed -i.b 's|^json_rpc_url:.*|json_rpc_url: http://localhost:8899|; s|^explicit_release:.*|explicit_release: !Semver 4.0.0|' "$c"
  OS=linux ARCH=arm64 hook post_install
  grep -qx 'json_rpc_url: http://localhost:8899' "$c"
  grep -qx 'explicit_release: !Semver 4.1.2' "$c"
}

@test "linux-arm64 again: nothing is built twice (Agave there, cargo-build-sbf and avm at their versions, Anchor installed)" {
  OS=linux ARCH=arm64 hook post_install
  printf '#!/bin/sh\necho "cargo-build-sbf 4.1.0"\n' > "$(REL 4.1.2)/bin/cargo-build-sbf"
  chmod +x "$(REL 4.1.2)/bin/cargo-build-sbf"
  : > "$CALLS"
  AVM_HAVE=1.2.2 OS=linux ARCH=arm64 hook post_install
  [ "$status" -eq 0 ]
  not_called() { ! grep -q "$1" "$CALLS"; }
  not_called "^git clone"
  not_called "^cargo install"
  not_called "^avm install"
  grep -qx "avm use 1.2.2" "$CALLS"
}

@test "linux-arm64: anfs/solana 0.1's layout (bin/ in the release directory) is moved into solana-release/ and given its version.yml" {
  old="$XDG_DATA_HOME/solana/install/releases/4.1.2"
  mkdir -p "$old/bin" && : > "$old/bin/solana" && chmod +x "$old/bin/solana"
  ln -s "$old" "$XDG_DATA_HOME/solana/install/active_release"
  OS=linux ARCH=arm64 hook post_install
  [ "$status" -eq 0 ]
  ! grep -q "^git clone" "$CALLS"
  [ -x "$(REL 4.1.2)/bin/solana" ] && [ ! -e "$old/bin" ]
  grep -qx "commit: unknown" "$(REL 4.1.2)/version.yml"
  [ "$(readlink "$XDG_DATA_HOME/solana/install/active_release")" = "$(REL 4.1.2)" ]
}

@test "linux-arm64: a failed Agave build fails the install, leaves no release, and goes no further" {
  AGAVE_FAIL=1 OS=linux ARCH=arm64 hook post_install
  [ "$status" -ne 0 ]
  [[ "$output" == *"FAIL: solana: building Agave 4.1.2 failed"* ]]
  [ ! -e "$XDG_DATA_HOME/solana/install/releases/4.1.2" ]
  ! grep -q "cargo-build-sbf\|^avm" "$CALLS"
}

@test "macOS: agave-install init at the pin (the Anza installer when there is none); no source build, Anchor not from source" {
  OS=macos ARCH=arm64 hook post_install
  [ "$status" -eq 0 ]
  grep -qx "agave-install init 4.1.2" "$CALLS"
  ! grep -q "^git clone" "$CALLS"
  grep -qx "avm install 1.2.2" "$CALLS"
  rm "$B/agave-install"
  : > "$CALLS"
  run bash -c 'os() { echo macos; }; arch() { echo arm64; }; ppm_fail() { echo "FAIL: $*"; }; source "$1"; _solana_versions; _solana_agave' _ "$PKG/install.sh"
  grep -qx "curl -sSfL https://release.anza.xyz/v4.1.2/install" "$CALLS"
}

@test "00-env/solana.sh: the active release's bin and avm's (anchor, the proxy) on PATH" {
  run bash -c 'ensure_path() { PATH="$1:$PATH"; }; . "$1"; echo "$PATH"' _ "$PKG/home/.config/sh/00-env/solana.sh"
  [[ "$output" == "$HOME/.avm/bin:$XDG_DATA_HOME/solana/install/active_release/bin:"* ]]
}

@test "the PATH is in the env band, so a non-interactive shell (bash -lc, an agent's) has it" {
  ! grep -q 'ensure_path' "$PKG/home/.config/sh/20-tools/solana.sh"
  grep -q 'active_release/bin' "$PKG/home/.config/sh/00-env/solana.sh"
  grep -q '.avm/bin' "$PKG/home/.config/sh/00-env/solana.sh"
}
