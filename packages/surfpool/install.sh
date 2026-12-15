# surfpool: the latest release from solana-foundation/surfpool into ~/.local/bin. There is no
# linux-arm64 release, so there it is built from the release's tag with cargo (needs stack/rust).

SURFPOOL_REPO=solana-foundation/surfpool

post_install() {
  local tag
  tag=$(_surfpool_latest) || { ppm_fail "surfpool: could not find the latest release of $SURFPOOL_REPO"; return; }
  if command -v surfpool >/dev/null 2>&1 && [[ "$(surfpool --version 2>/dev/null)" == *"${tag#v}"* ]]; then
    debug "surfpool ${tag#v} is installed"
    return
  fi
  if [[ "$(os)" == linux && "$(arch)" == arm64 ]]; then
    _surfpool_build "$tag"
  else
    _surfpool_download "$tag"
  fi
}

post_remove() {
  rm -f "$HOME/.local/bin/surfpool"
}

# The tag of the latest release, from the redirect GitHub answers releases/latest with (no API rate limit)
_surfpool_latest() {
  local url
  url=$(curl -fsSIL -o /dev/null -w '%{url_effective}' "https://github.com/$SURFPOOL_REPO/releases/latest") || return 1
  [[ "$url" == */tag/v* ]] || return 1
  echo "${url##*/}"
}

_surfpool_download() {
  local tag="$1" asset tmp
  case "$(os)-$(arch)" in
    macos-arm64) asset=surfpool-darwin-arm64.tar.gz ;;
    macos-amd64) asset=surfpool-darwin-x64.tar.gz ;;
    linux-amd64) asset=surfpool-linux-x64.tar.gz ;;
    *) ppm_fail "surfpool: no release for $(os)-$(arch)"; return ;;
  esac
  tmp=$(mktemp -d)
  if curl -fsSL "https://github.com/$SURFPOOL_REPO/releases/download/$tag/$asset" | tar -xz -C "$tmp"; then
    mkdir -p "$HOME/.local/bin"
    install -m 0755 "$tmp/surfpool" "$HOME/.local/bin/surfpool"
  else
    ppm_fail "surfpool: download of $asset ($tag) failed"
  fi
  rm -rf "$tmp"
}

# As the repo's own `cargo surfpool-install`, less its update check, into ~/.local/bin
_surfpool_build() {
  local tag="$1" tmp
  command -v cargo >/dev/null 2>&1 || source <(mise activate bash)
  command -v cargo >/dev/null 2>&1 || { ppm_fail "surfpool: building it on $(os)-$(arch) needs cargo (ppm install stack/rust)"; return; }
  tmp=$(mktemp -d)
  if git clone -q --depth 1 --branch "$tag" "https://github.com/$SURFPOOL_REPO.git" "$tmp/surfpool"; then
    (cd "$tmp/surfpool" && cargo install --path crates/cli --locked --force --root "$HOME/.local" \
      --features supervisor_ui --features sqlite) || ppm_fail "surfpool: cargo build of $tag failed"
  else
    ppm_fail "surfpool: clone of $tag failed"
  fi
  rm -rf "$tmp"
}
