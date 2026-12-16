# txtx: the pinned release into ~/.local/bin, or on linux-arm64 (no release binary) built from its
# tag with cargo. Its EVM add-on's build script runs `forge build` (Foundry) on contracts whose
# submodule (openzeppelin-contracts) has no .gitmodules entry; it only needs `forge` to start and
# ignores its exit, and nothing is compiled in from it. So with no Foundry on PATH the build gets a
# `forge` that does nothing (the EVM add-on's contract deployments are then unavailable; the
# Solana add-on is whole), rather than this package pulling Foundry in. A Foundry on PATH is used.
# The build turns off txtx-cli's default features and takes only `cli`: the other default,
# `supervisor_ui` (the web console), runs npm in a directory not in the repo and fails the build.
# `txtx runbooks run --unsupervised` (and --term-console) need only `cli`.

post_install() {
  local version
  version=$(_txtx_version) || return
  if command -v txtx >/dev/null 2>&1 && [[ "$(txtx --version 2>/dev/null)" == *" $version"* ]]; then
    debug "txtx $version is installed"
    return
  fi
  if [[ "$(os)" == linux && "$(arch)" == arm64 ]]; then
    _txtx_build "$version"
  else
    _txtx_download "$version"
  fi
}

post_remove() {
  rm -f "$HOME/.local/bin/txtx"
}

# The version: TXTX_VERSION, else package.yml's meta.txtx.version; `latest` resolved (x.y.z)
_txtx_version() {
  local v="${TXTX_VERSION:-}" url
  [[ -n "$v" ]] || v=$(yq -r '.meta.txtx.version // ""' "${BASH_SOURCE[0]%/*}/package.yml")
  if [[ "$v" == latest ]]; then
    url=$(curl -fsSIL -o /dev/null -w '%{url_effective}' https://github.com/solana-foundation/txtx/releases/latest) &&
      [[ "$url" == */tag/v* ]] && v="${url##*/}" || v=""
  fi
  [[ -n "$v" ]] || { ppm_fail "txtx: no version (package.yml's meta.txtx.version, or TXTX_VERSION)"; return 1; }
  echo "${v#v}"
}

_txtx_download() {
  local version="$1" asset tmp
  case "$(os)-$(arch)" in
    macos-arm64) asset=txtx-darwin-arm64.tar.gz ;;
    macos-amd64) asset=txtx-darwin-x64.tar.gz ;;
    linux-amd64) asset=txtx-linux-x64.tar.gz ;;
    *) ppm_fail "txtx: no release for $(os)-$(arch)"; return 1 ;;
  esac
  tmp=$(mktemp -d)
  if curl -fsSL "https://github.com/solana-foundation/txtx/releases/download/v$version/$asset" | tar -xz -C "$tmp"; then
    mkdir -p "$HOME/.local/bin"
    install -m 0755 "$tmp/txtx" "$HOME/.local/bin/txtx"
    rm -rf "$tmp"
  else
    rm -rf "$tmp"
    ppm_fail "txtx: download of $asset (v$version) failed"
    return 1
  fi
}

# From a clone, not cargo install --git: the submodule with no .gitmodules entry fails cargo's checkout
_txtx_build() {
  local version="$1" tmp
  command -v cargo >/dev/null 2>&1 || source <(mise activate bash)
  command -v cargo >/dev/null 2>&1 || { ppm_fail "txtx: building it on $(os)-$(arch) needs cargo (ppm install stack/rust)"; return 1; }
  tmp=$(mktemp -d)
  if ! command -v forge >/dev/null 2>&1; then
    mkdir -p "$tmp/bin"
    printf '#!/bin/sh\necho "forge: not installed (stack/txtx): the EVM add-on'"'"'s contracts are not built" >&2\n' > "$tmp/bin/forge"
    chmod +x "$tmp/bin/forge"
  fi
  if git clone -q -c advice.detachedHead=false --depth 1 --branch "v$version" https://github.com/solana-foundation/txtx.git "$tmp/txtx" &&
    PATH="$tmp/bin:$PATH" cargo install --path "$tmp/txtx/crates/txtx-cli" --no-default-features --features cli --locked --force --root "$HOME/.local"; then
    rm -rf "$tmp"
  else
    rm -rf "$tmp"
    ppm_fail "txtx: building v$version failed"
    return 1
  fi
}
