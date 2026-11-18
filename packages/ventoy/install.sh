# stack/ventoy - Ventoy USB boot manager (wrapper: ~/.local/bin/ventoy)
#
# Ventoy2Disk.sh only runs on Linux, so the release is only fetched there.
# On macOS the wrapper can still copy ISOs to an already-prepared stick.

VENTOY_VERSION="1.1.17"
VENTOY_SHA256="7fb4ed08cef6a6b4d39dd19260d8c80291a78dfdf9af7d461571e23cbbc43805"

install_linux() {
  local data="${XDG_DATA_HOME:-$HOME/.local/share}/ventoy"
  local release="$data/ventoy-$VENTOY_VERSION"

  if [[ ! -f "$release/Ventoy2Disk.sh" ]]; then
    local tarball
    tarball="$(mktemp)"
    curl -fsSL -o "$tarball" \
      "https://github.com/ventoy/Ventoy/releases/download/v$VENTOY_VERSION/ventoy-$VENTOY_VERSION-linux.tar.gz"
    if ! echo "$VENTOY_SHA256  $tarball" | sha256sum -c --quiet -; then
      rm -f "$tarball"
      echo "ventoy: checksum mismatch for ventoy-$VENTOY_VERSION-linux.tar.gz" >&2
      return 1
    fi
    mkdir -p "$data"
    tar -xzf "$tarball" -C "$data"
    rm -f "$tarball"
  fi

  ln -sfn "ventoy-$VENTOY_VERSION" "$data/current"
}

post_install() {
  user_message "Put ISOs on a Ventoy disk with: ventoy iso pull <id> (list them with: ventoy iso ls -c), then ventoy cp store:<id> disk:; they are downloaded once, into the store pmm uses too. A disk that has ISOs already: ventoy cp disk: store:"
  user_message "For a PiKVM, use a disk image instead of a USB disk: ventoy disk prepare /srv/nfs/pikvm/ventoy.img (see: ventoy help)"
}

remove_linux() {
  rm -rf "${XDG_DATA_HOME:-$HOME/.local/share}/ventoy"
}
