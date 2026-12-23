# anfs/obsidian
#
# Installs ovm (~/.local/bin/ovm), the Obsidian Vault Manager: documentation vaults (Obsidian or
# plain markdown) whose vault spaces are linked into wsm spaces, as ~/.config/ovm/links.yml
# declares, and whose documents are found by a stable id. The nvim plugin config and the `ob`
# alias are stowed with it. (chorus, once here, is anfs/chorus.)
#
# ovm listens to wsm (lib/anfs/callbacks.sh): when wsm installs a space, ovm creates the links
# that point into it; when wsm removes one, ovm removes them. wsm knows nothing about ovm. The
# registration is kept by anfs, so it outlives a wsm implode and goes when ovm is removed; a
# reinstall replaces it (one handler per package).

post_install() {
  anfs_callback_register wsm "$PPM_CURRENT_PACKAGE" "ovm space apply --callback"
  user_message "Vaults are the entries of the vaults home (~/.local/share/ovm/vaults): ovm new <name>, or link a directory there and ovm init it (ovm config get OVM_VAULTS_HOME says where)\n" \
               "Link a vault space into a wsm space: ovm space link <vault>/<space> <source>/<ws>/<space>"
}

post_remove() {
  anfs_callback_unregister wsm "$PPM_CURRENT_PACKAGE"
  user_message "Left in place: the vaults home (OVM_VAULTS_HOME), your vaults' vault.yml, ~/.config/ovm/links.yml and the links in your spaces.\n" \
               "The record of those links is in \$XDG_STATE_HOME/ovm."
}
