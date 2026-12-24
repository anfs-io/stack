# nfs
#
# Linux: nfs-kernel-server, serving the exports in ~/.config/nfs/exports.local (as /etc/exports)
# macOS: autofs, mounting what ~/.config/nfs/mounts.local says (as /etc/auto_nfs, a line in
# /etc/auto_master)
#
# Root-owned files, so neither linked nor copied by ppm: each hook asks for sudo with _system_sudo
# right before it needs it, then runs `sudo -n`, so an unattended install never blocks on a
# prompt. What the install found is recorded (_nfs_record): the first overwrite keeps the
# machine's own file beside it as <file>.pre-ppm (never replaced: it is the original), and the
# remove puts back exactly that: the original, or nothing where there was none; the auto_master
# line and the service only when the install added and enabled them.

NFS_CONFIG_DIR="${HOME}/.config/nfs"
NFS_EXPORTS=/etc/exports
NFS_AUTO_NFS=/etc/auto_nfs
NFS_AUTO_MASTER=/etc/auto_master
NFS_SERVICE=nfs-kernel-server
_NFS_MASTER_LINE='/-  auto_nfs'

_nfs_record() { printf '%s/nfs/record\n' "${XDG_STATE_HOME:-$HOME/.local/state}"; }

# _nfs_recorded <word>: the record says it
_nfs_recorded() { grep -qxF "$1" "$(_nfs_record)" 2>/dev/null; }

# _nfs_note <word>: add it to the record, once
_nfs_note() {
  local record
  record=$(_nfs_record)
  _nfs_recorded "$1" && return 0
  mkdir -p "${record%/*}"
  printf '%s\n' "$1" >> "$record"
}

# _nfs_sudo <what> <the commands a person runs instead>
_nfs_sudo() {
  _system_sudo "$1" "$1 needs sudo. Run:\n$2"
}

# _nfs_place <source> <dest> <name>: dest is source's copy, the original kept the first time
# (<name>-backup: dest.pre-ppm holds it; <name>-created: there was no dest)
_nfs_place() {
  local src="$1" dest="$2" name="$3"
  if ! _nfs_recorded "$name-backup" && ! _nfs_recorded "$name-created"; then
    if [[ -e "$dest" ]]; then
      [[ -e "$dest.pre-ppm" ]] || sudo -n cp -p "$dest" "$dest.pre-ppm" || return 1
      _nfs_note "$name-backup"
    else
      _nfs_note "$name-created"
    fi
  fi
  sudo -n cp "$src" "$dest"
}

# _nfs_unplace <dest> <name>: the original back, or the file gone when the install made it; with
# no record (installed before there was one) the file may be yours, so it stays
_nfs_unplace() {
  local dest="$1" name="$2"
  if _nfs_recorded "$name-backup" && [[ -e "$dest.pre-ppm" ]]; then
    sudo -n mv "$dest.pre-ppm" "$dest"
  elif _nfs_recorded "$name-created"; then
    sudo -n rm -f "$dest"
  fi
}

_nfs_record_drop() {
  local record
  record=$(_nfs_record)
  rm -f "$record"
  rmdir "${record%/*}" 2>/dev/null || true
}

install_linux() {
  local exports="${NFS_CONFIG_DIR}/exports.local"

  if [[ -f "$exports" ]]; then
    _nfs_sudo "Serving the NFS exports in $exports" \
      "  sudo cp $exports $NFS_EXPORTS && sudo exportfs -ra\n  sudo systemctl enable --now $NFS_SERVICE" || return 0
    echo "Applying NFS exports from $exports"
    _nfs_place "$exports" "$NFS_EXPORTS" exports || { ppm_fail "Could not write $NFS_EXPORTS"; return 0; }
    sudo -n exportfs -ra || user_message "exportfs -ra failed: check $NFS_EXPORTS"
  else
    echo "No exports.local found at $exports"
    echo "Create this file with your export definitions, then re-run install."
    echo "See ${NFS_CONFIG_DIR}/exports.example for format."
    _nfs_sudo "Starting $NFS_SERVICE" "  sudo systemctl enable --now $NFS_SERVICE" || return 0
  fi

  # Enabled by the install only when it was not already (the distro's package enables it itself)
  if ! systemctl is-enabled --quiet "$NFS_SERVICE" 2>/dev/null; then
    sudo -n systemctl enable "$NFS_SERVICE" && _nfs_note service-enabled
  fi
  sudo -n systemctl start "$NFS_SERVICE" || user_message "Could not start $NFS_SERVICE"
}

remove_linux() {
  [[ -f "$(_nfs_record)" ]] || return 0
  _nfs_sudo "Undoing the NFS exports" \
    "  sudo mv $NFS_EXPORTS.pre-ppm $NFS_EXPORTS && sudo exportfs -ra\n  sudo systemctl disable --now $NFS_SERVICE" || return 0
  _nfs_unplace "$NFS_EXPORTS" exports || user_message "Could not restore $NFS_EXPORTS"
  if _nfs_recorded service-enabled; then
    sudo -n systemctl disable --now "$NFS_SERVICE" || user_message "Could not stop $NFS_SERVICE"
  elif command -v exportfs >/dev/null 2>&1; then
    sudo -n exportfs -ra || true
  fi
  _nfs_record_drop
}

install_macos() {
  local mounts="${NFS_CONFIG_DIR}/mounts.local" line mount_point

  if [[ ! -f "$mounts" ]]; then
    echo "No mounts.local found at $mounts"
    echo "Create this file with your mount definitions, then re-run install."
    echo "See ${NFS_CONFIG_DIR}/mounts.example for format."
    return 1
  fi

  _nfs_sudo "Mounting the NFS shares in $mounts" \
    "  sudo cp $mounts $NFS_AUTO_NFS\n  echo '$_NFS_MASTER_LINE' | sudo tee -a $NFS_AUTO_MASTER\n  sudo automount -vc" || return 0

  # The mount points: a map's first field
  while IFS= read -r line; do
    [[ "$line" =~ ^#.*$ || -z "$line" ]] && continue
    mount_point=$(awk '{print $1}' <<< "$line")
    [[ -z "$mount_point" ]] || mkdir -p "$mount_point"
  done < "$mounts"

  echo "Installing autofs NFS map from $mounts"
  _nfs_place "$mounts" "$NFS_AUTO_NFS" auto_nfs || { ppm_fail "Could not write $NFS_AUTO_NFS"; return 0; }

  if ! grep -q "auto_nfs" "$NFS_AUTO_MASTER" 2>/dev/null; then
    echo "Adding auto_nfs to $NFS_AUTO_MASTER"
    printf '%s\n' "$_NFS_MASTER_LINE" | sudo -n tee -a "$NFS_AUTO_MASTER" >/dev/null &&
      _nfs_note master-added
  fi

  sudo -n automount -vc || user_message "automount -vc failed: check $NFS_AUTO_NFS"
}

# The mount points stay: they may hold what was mounted on them, and autofs unmounts on its own
remove_macos() {
  local tmp
  [[ -f "$(_nfs_record)" ]] || return 0
  _nfs_sudo "Undoing the NFS mounts" \
    "  sudo rm $NFS_AUTO_NFS (or: sudo mv $NFS_AUTO_NFS.pre-ppm $NFS_AUTO_NFS)\n  remove '$_NFS_MASTER_LINE' from $NFS_AUTO_MASTER\n  sudo automount -vc" || return 0
  _nfs_unplace "$NFS_AUTO_NFS" auto_nfs || user_message "Could not restore $NFS_AUTO_NFS"
  if _nfs_recorded master-added && grep -qxF "$_NFS_MASTER_LINE" "$NFS_AUTO_MASTER" 2>/dev/null; then
    # Written back in place (sudo -n tee), so the file keeps its owner and mode
    tmp=$(mktemp)
    { grep -vxF "$_NFS_MASTER_LINE" "$NFS_AUTO_MASTER" || true; } > "$tmp"
    sudo -n tee "$NFS_AUTO_MASTER" < "$tmp" >/dev/null || user_message "Could not take '$_NFS_MASTER_LINE' out of $NFS_AUTO_MASTER"
    rm -f "$tmp"
  fi
  sudo -n automount -vc || true
  _nfs_record_drop
}
