# bitwarden

# --- anfs onboard (the contract: core/ppm's lib/ppm/onboard.sh) ---------------------------------
#   bitwarden   your login (email; unattended: the API key) and the shared folder vsm uses as its
#               vault. Declared, so `anfs onboard --collect` asks it; applying it is a stub until
#               anfs-dev's vsm/05 builds the plugin and bw's login, unlock and keychain. It runs
#               no bw and writes nothing.

onboard_bitwarden_detect() {
  onboard_state optional
  onboard_detail "Bitwarden integration: vsm/05 (not built yet)"
  return 1
}

onboard_bitwarden() {
  local email folder
  email=$(onboard_opt bitwarden-email) folder=$(onboard_opt bitwarden-folder)
  onboard_state optional
  onboard_detail "Bitwarden integration: vsm/05 (not built yet)${email:+; $email}${folder:+, folder $folder}"
  return 1
}
