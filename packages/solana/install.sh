# solana: the latest stable Agave CLI, Anchor (through avm) and txtx. Versions are not pinned here:
# a project pins its own (Anchor.toml [toolchain], rust-toolchain.toml), which avm and rustup follow.
# Surfpool is its own package (stack/surfpool).
#
# linux-arm64 has no release binaries for any of the three, so there each is built from source:
# allow an hour or more, and several GB of memory, the first time.

SOLANA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/solana/install"

post_install() {
  command -v cargo >/dev/null 2>&1 || source <(mise activate bash)
  # A source build's tree and cargo install's target dir go in $TMPDIR: on disk, not /tmp, which is
  # a tmpfs of half the memory on Debian 13 and fills up (Agave's target alone is tens of GB)
  if _solana_source_build; then
    export TMPDIR="${XDG_CACHE_HOME:-$HOME/.cache}/solana/build"
    mkdir -p "$TMPDIR"
  fi
  _solana_agave || return
  _solana_anchor || return
  _solana_txtx || return
  _solana_source_build && rm -rf "${XDG_CACHE_HOME:-$HOME/.cache}/solana/build"
  return 0
}

post_remove() {
  rm -rf "$SOLANA_DIR" "${XDG_CACHE_HOME:-$HOME/.cache}/solana"
  command -v cargo >/dev/null 2>&1 && cargo uninstall avm >/dev/null 2>&1
  rm -rf "$HOME/.avm"
  rm -f "$HOME/.local/bin/txtx"
  user_message "Your Solana keypairs and config are kept: ${XDG_CONFIG_HOME:-$HOME/.config}/solana"
}

_solana_source_build() { [[ "$(os)" == linux && "$(arch)" == arm64 ]]; }

# The tag of a repo's latest release, from the redirect GitHub answers releases/latest with
_solana_latest() {
  local url
  url=$(curl -fsSIL -o /dev/null -w '%{url_effective}' "https://github.com/$1/releases/latest") || return 1
  [[ "$url" == */tag/v* ]] || return 1
  echo "${url##*/}"
}

# Agave: Anza's installer (it keeps releases in $SOLANA_DIR, active_release the current one), or
# on linux-arm64 the latest release's tag built with the repo's own cargo-install-all.sh
_solana_agave() {
  local tag release
  if ! _solana_source_build; then
    if command -v agave-install >/dev/null 2>&1; then
      agave-install update || { ppm_fail "solana: agave-install update failed"; return 1; }
    else
      sh -c "$(curl -sSfL https://release.anza.xyz/stable/install)" -- --no-modify-path ||
        { ppm_fail "solana: the Anza installer failed"; return 1; }
    fi
    return
  fi
  tag=$(_solana_latest anza-xyz/agave) || { ppm_fail "solana: could not find Agave's latest release"; return 1; }
  release="$SOLANA_DIR/releases/${tag#v}"
  if [[ ! -x "$release/bin/solana" ]]; then
    local tmp
    tmp=$(mktemp -d)
    git clone -q -c advice.detachedHead=false --depth 1 --branch "$tag" https://github.com/anza-xyz/agave.git "$tmp/agave" &&
      (cd "$tmp/agave" && ./scripts/cargo-install-all.sh "$release") ||
      { rm -rf "$tmp"; ppm_fail "solana: building Agave $tag failed"; return 1; }
    rm -rf "$tmp"
  fi
  ln -sfn "$release" "$SOLANA_DIR/active_release"
}

# Anchor: avm, then the latest Anchor as the default; a project's Anchor.toml anchor_version wins
_solana_anchor() {
  local from=()
  _solana_source_build && from=(--from-source)
  command -v avm >/dev/null 2>&1 ||
    cargo install --git https://github.com/otter-sec/anchor avm --locked --force ||
    { ppm_fail "solana: installing avm failed"; return 1; }
  avm install latest "${from[@]}" && avm use latest ||
    { ppm_fail "solana: installing Anchor with avm failed"; return 1; }
}

# txtx (runbooks, which surfpool runs): the latest release into ~/.local/bin, or built on linux-arm64
_solana_txtx() {
  local tag asset tmp
  tag=$(_solana_latest solana-foundation/txtx) || { ppm_fail "solana: could not find txtx's latest release"; return 1; }
  command -v txtx >/dev/null 2>&1 && [[ "$(txtx --version 2>/dev/null)" == *"${tag#v}"* ]] && return
  # From a clone, not cargo install --git: the repo has a submodule with no .gitmodules entry
  # (addons/evm/.../openzeppelin-contracts), which cargo's checkout fails on; the build needs none
  if _solana_source_build; then
    tmp=$(mktemp -d)
    git clone -q -c advice.detachedHead=false --depth 1 --branch "$tag" https://github.com/solana-foundation/txtx.git "$tmp/txtx" &&
      cargo install --path "$tmp/txtx/crates/txtx-cli" --locked --force --root "$HOME/.local" ||
      { rm -rf "$tmp"; ppm_fail "solana: building txtx $tag failed"; return 1; }
    rm -rf "$tmp"
    return
  fi
  case "$(os)-$(arch)" in
    macos-arm64) asset=txtx-darwin-arm64.tar.gz ;;
    macos-amd64) asset=txtx-darwin-x64.tar.gz ;;
    linux-amd64) asset=txtx-linux-x64.tar.gz ;;
  esac
  tmp=$(mktemp -d)
  if curl -fsSL "https://github.com/solana-foundation/txtx/releases/download/$tag/$asset" | tar -xz -C "$tmp"; then
    mkdir -p "$HOME/.local/bin"
    install -m 0755 "$tmp/txtx" "$HOME/.local/bin/txtx"
  else
    ppm_fail "solana: download of $asset ($tag) failed"
  fi
  rm -rf "$tmp"
}
