# solana: the Agave CLI (solana, solana-keygen, solana-test-validator, agave-install),
# cargo-build-sbf and cargo-test-sbf (what `anchor build` runs), and Anchor through avm, each at
# the version package.yml's meta.solana pins (anfs-l80q): the same build every time, which matters
# where it is a source build of an hour or two. Each pin is overridden by the environment of the
# install (SOLANA_AGAVE_VERSION, SOLANA_SBF_VERSION, SOLANA_ANCHOR_VERSION), `latest` the newest
# release. A project pins its own Anchor (Anchor.toml anchor_version, which avm follows) and its
# own Solana ([toolchain] solana_version): that version must be the one installed here on
# linux-arm64, which has no release to switch to. txtx is its own package (stack/txtx), surfpool
# too (stack/surfpool).
#
# linux-arm64 has no Agave or Anchor release binaries, so there both are built from source: allow
# two hours or more, and several GB of memory and ~30 GB of disk, the first time. The build is laid
# out as agave-install lays a release out (releases/<version>/solana-release/{bin,version.yml},
# active_release linked to it), so `agave-install init <version>` and avm's `anchor`, which reads
# the active release and calls agave-install, find it as if it were downloaded.

SOLANA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/solana/install"

post_install() {
  command -v cargo >/dev/null 2>&1 || source <(mise activate bash)
  _solana_versions || return
  # A source build's tree and cargo install's target dir go in $TMPDIR: on disk, not /tmp, which is
  # a tmpfs of half the memory on Debian 13 and fills up (Agave's target alone is tens of GB)
  if _solana_source_build; then
    export TMPDIR="${XDG_CACHE_HOME:-$HOME/.cache}/solana/build"
    mkdir -p "$TMPDIR"
  fi
  _solana_agave || return
  _solana_sbf || return
  _solana_anchor || return
  _solana_source_build && rm -rf "${XDG_CACHE_HOME:-$HOME/.cache}/solana/build"
  return 0
}

post_remove() {
  rm -rf "$SOLANA_DIR" "${XDG_CACHE_HOME:-$HOME/.cache}/solana"
  command -v cargo >/dev/null 2>&1 && cargo uninstall avm >/dev/null 2>&1
  rm -rf "$HOME/.avm"
  user_message "Your Solana keypairs and config are kept: ${XDG_CONFIG_HOME:-$HOME/.config}/solana"
}

_solana_source_build() { [[ "$(os)" == linux && "$(arch)" == arm64 ]]; }

# The versions to install: the environment's, else package.yml's meta.solana; `latest` resolved.
# Sets SOLANA_AGAVE, SOLANA_SBF, SOLANA_ANCHOR (x.y.z, no v)
_solana_versions() {
  local yml="${BASH_SOURCE[0]%/*}/package.yml" k var v
  for k in agave sbf anchor; do
    var="SOLANA_${k^^}_VERSION"
    v="${!var:-}"
    [[ -n "$v" ]] || v=$(K="$k" yq -r '.meta.solana[strenv(K)] // ""' "$yml")
    [[ -n "$v" ]] || { ppm_fail "solana: no $k version: package.yml's meta.solana.$k or $var"; return 1; }
    if [[ "$v" == latest ]]; then
      case "$k" in
        agave) v=$(_solana_latest anza-xyz/agave) ;;
        sbf) v=$(_solana_latest_crate cargo-build-sbf) ;;
        anchor) v=$(_solana_latest solana-foundation/anchor) ;;
      esac || { ppm_fail "solana: could not find $k's latest release"; return 1; }
    fi
    printf -v "SOLANA_${k^^}" '%s' "${v#v}"
  done
}

# The tag of a repo's latest release, from the redirect GitHub answers releases/latest with
_solana_latest() {
  local url
  url=$(curl -fsSIL -o /dev/null -w '%{url_effective}' "https://github.com/$1/releases/latest") || return 1
  [[ "$url" == */tag/v* ]] || return 1
  echo "${url##*/}"
}

# A crate's newest version on crates.io
_solana_latest_crate() {
  curl -fsSL -A "anfs-ppm (stack/solana)" "https://crates.io/api/v1/crates/$1" | yq -p json -r '.crate.max_stable_version // ""' | grep .
}

# The source build's release in agave-install's layout: the binaries in solana-release/bin and the
# version.yml agave-install writes (target, commit, channel: the tag), which `agave-install init`
# checks the target of and avm's `anchor` reads the active release by
# Usage: _solana_release_yml <release dir> <commit>
_solana_release_yml() {
  local target
  target=$(rustc -vV 2>/dev/null | sed -n 's/^host: //p')
  [[ -n "$target" ]] || return 1
  printf 'target: %s\ncommit: %s\nchannel: v%s\n' "$target" "$2" "$SOLANA_AGAVE" > "$1/solana-release/version.yml"
}

# agave-install's own config (~/.config/solana/install/config.yml: agave-install fixes the place),
# as `agave-install init <version>` writes it: what `agave-install list`, `init` and avm read. The
# source build installs no agave-install release, so nothing else writes it. Missing: written whole
# (devnet, no update manifest, as init's defaults); there: only its release and directories set.
_solana_install_config() {
  local f="$HOME/.config/solana/install/config.yml" tmp i
  mkdir -p "${f%/*}" || return 1
  tmp=$(mktemp "${f%/*}/.config.yml.XXXXXX") || return 1
  if [[ -f "$f" ]]; then
    sed -e "s|^explicit_release:.*|explicit_release: !Semver $SOLANA_AGAVE|" \
        -e "s|^releases_dir:.*|releases_dir: $SOLANA_DIR/releases|" \
        -e "s|^active_release_dir:.*|active_release_dir: $SOLANA_DIR/active_release|" "$f" > "$tmp"
  else
    {
      printf -- '---\njson_rpc_url: http://api.devnet.solana.com\nupdate_manifest_pubkey:\n'
      for ((i = 0; i < 32; i++)); do printf -- '- 0\n'; done
      printf 'current_update_manifest: null\nupdate_poll_secs: 3600\n'
      printf 'explicit_release: !Semver %s\nreleases_dir: %s\nactive_release_dir: %s\n' \
        "$SOLANA_AGAVE" "$SOLANA_DIR/releases" "$SOLANA_DIR/active_release"
    } > "$tmp"
  fi
  mv -f "$tmp" "$f"
}

# Agave: Anza's installer at the pinned version (it keeps releases in $SOLANA_DIR, active_release
# the current one), or on linux-arm64 the release's tag built with the repo's own
# cargo-install-all.sh into the same layout
_solana_agave() {
  local release="$SOLANA_DIR/releases/$SOLANA_AGAVE" tmp commit
  if ! _solana_source_build; then
    if command -v agave-install >/dev/null 2>&1; then
      agave-install init "$SOLANA_AGAVE" || { ppm_fail "solana: agave-install init $SOLANA_AGAVE failed"; return 1; }
    else
      sh -c "$(curl -sSfL "https://release.anza.xyz/v$SOLANA_AGAVE/install")" -- --no-modify-path ||
        { ppm_fail "solana: the Anza installer for $SOLANA_AGAVE failed"; return 1; }
    fi
    return
  fi
  # stack/solana 0.1 put a build's bin/ straight in the release directory: moved into the layout
  if [[ -x "$release/bin/solana" && ! -e "$release/solana-release" ]]; then
    mkdir -p "$release/solana-release"
    mv "$release/bin" "$release/solana-release/bin"
  fi
  if [[ ! -x "$release/solana-release/bin/solana" ]]; then
    tmp=$(mktemp -d)
    if git clone -q -c advice.detachedHead=false --depth 1 --branch "v$SOLANA_AGAVE" https://github.com/anza-xyz/agave.git "$tmp/agave" &&
      (cd "$tmp/agave" && ./scripts/cargo-install-all.sh "$release/solana-release"); then
      commit=$(git -C "$tmp/agave" rev-parse HEAD)
      rm -rf "$tmp"
    else
      rm -rf "$tmp" "$release"
      ppm_fail "solana: building Agave $SOLANA_AGAVE failed"
      return 1
    fi
    _solana_release_yml "$release" "$commit" || { ppm_fail "solana: could not write $release/solana-release/version.yml (no rustc?)"; return 1; }
  elif [[ ! -f "$release/solana-release/version.yml" ]]; then
    _solana_release_yml "$release" unknown || { ppm_fail "solana: could not write $release/solana-release/version.yml (no rustc?)"; return 1; }
  fi
  ln -sfn "$release/solana-release" "$SOLANA_DIR/active_release"
  _solana_install_config || { ppm_fail "solana: could not write agave-install's config.yml"; return 1; }
}

# cargo-build-sbf and cargo-test-sbf (one crate, anza-xyz/cargo-build-sbf): no longer in Agave's
# cargo-install-all (4.x), so `anchor build` found none. Into the active release's bin, beside
# solana, at the pinned version; cargo install leaves it alone when that version is there
_solana_sbf() {
  local have
  have=$("$SOLANA_DIR/active_release/bin/cargo-build-sbf" --version 2>/dev/null) || have=""
  [[ "$have" != *" $SOLANA_SBF"* ]] || return 0
  cargo install cargo-build-sbf --version "$SOLANA_SBF" --locked --force --root "$SOLANA_DIR/active_release" ||
    { ppm_fail "solana: installing cargo-build-sbf $SOLANA_SBF failed"; return 1; }
}

# Anchor: avm at the pinned Anchor's tag, then that Anchor as the default; a project's Anchor.toml
# anchor_version wins
_solana_anchor() {
  local from=()
  _solana_source_build && from=(--from-source)
  if [[ "$(avm --version 2>/dev/null)" != *" $SOLANA_ANCHOR"* ]]; then
    cargo install --git https://github.com/solana-foundation/anchor --tag "v$SOLANA_ANCHOR" avm --locked --force ||
      { ppm_fail "solana: installing avm $SOLANA_ANCHOR failed"; return 1; }
  fi
  if [[ ! -x "$HOME/.avm/bin/anchor-$SOLANA_ANCHOR" ]]; then
    avm install "$SOLANA_ANCHOR" "${from[@]}" || { ppm_fail "solana: installing Anchor $SOLANA_ANCHOR with avm failed"; return 1; }
  fi
  avm use "$SOLANA_ANCHOR" || { ppm_fail "solana: avm use $SOLANA_ANCHOR failed"; return 1; }
}
