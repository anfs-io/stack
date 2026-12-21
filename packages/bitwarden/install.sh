# bitwarden
#
# stack/bitwarden's hooks. post_install writes fnox's side of the session (imports.d/bitwarden.toml:
# the keychain provider and the config secret BW_SESSION) and the session agent's service
# (lib/anfs/service.sh: io.anfs.bitwarden, anfs-bitwarden.service; `bitwarden agent`), and loads it.
# post_remove ends the session (bitwarden lock's steps), then unloads and deletes both. The API key
# kept in the keychain stays: bitwarden apikey rm forgets it.
#
# The package's own library is sourced from this checkout, not from ~/.local/lib (post_remove runs
# after the unstow); core's is the one this run loaded, else ANFS_LIB or ~/.local/lib/anfs.

_bitwarden_pkg() {
  local here core
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # core's library: the one this run loaded (ppm's), else the one way every tool finds it
  core="${ANFS_LIB_DIR:-${ANFS_LIB:-$HOME/.local/lib/anfs}}"
  # shellcheck source=/dev/null
  source "$core/paths.sh"
  # shellcheck source=/dev/null
  source "$core/service.sh"
  # shellcheck source=/dev/null
  source "$here/home/.local/lib/bitwarden/session.sh"
}

post_install() {
  _bitwarden_pkg
  bitwarden_fnox_import
  bitwarden_service_spec
  mkdir -p "${BITWARDEN_SVC[log]%/*}"
  anfs_service_write BITWARDEN_SVC "${BITWARDEN_SVC_ARGV[@]}"
  anfs_service_load BITWARDEN_SVC
  user_message "Bitwarden: bitwarden login, then bitwarden unlock (once a session; bitwarden status says until when)"
}

post_remove() {
  _bitwarden_pkg
  bitwarden_lock
  bitwarden_service_spec
  anfs_service_remove BITWARDEN_SVC
  bitwarden_fnox_import_remove
}

# --- anfs onboard (the contract: core/ppm's lib/ppm/onboard.sh) ---------------------------------
#   bitwarden   your login (email; unattended: the API key) and the shared folder vsm uses as its
#               vault. Declared, so `anfs onboard --collect` asks it; applying it is still a stub
#               (vsm/05 left it out: bitwarden login, bitwarden apikey set and bitwarden unlock do
#               it by hand). It runs no bw and writes nothing.

onboard_bitwarden_detect() {
  onboard_state optional
  onboard_detail "Bitwarden onboarding: not applied yet (bitwarden login, then bitwarden unlock)"
  return 1
}

onboard_bitwarden() {
  local email folder
  email=$(onboard_opt bitwarden-email) folder=$(onboard_opt bitwarden-folder)
  onboard_state optional
  onboard_detail "Bitwarden onboarding: not applied yet (bitwarden login, then bitwarden unlock)${email:+; $email}${folder:+, folder $folder}"
  return 1
}
