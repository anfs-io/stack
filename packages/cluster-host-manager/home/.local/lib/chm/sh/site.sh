# chm: the site, as chm uses it. The site itself (choosing it, its paths, its key and agent) is
# cm's library's (cm_site, cm_key_resolve, cm_agent_ensure): chm reads its part of it, the
# inventory, and records what it finds in the site's state. Sourced by bin/chm; functions only.

# The site a chm command works on (cm_site: --site, CM_SITE, the directory, the only one), and
# chm's own state for it: CHM_STATE ($SITE_STATE/chm: logs/, media/)
chm_site() {
  cm_site "$@"
  CHM_STATE="$(cm_tool_state chm)"
}

# The command that runs a playbook by hand for the site, as chm runs it
chm_playbook_line() {
  local inv="-i $(anfs_display "$SITE_INV")"
  [[ ! -f "$SITE_DISCOVERED" ]] || inv+=" -i $(anfs_display "$SITE_DISCOVERED")"
  printf 'CHM_STATE=%s ANSIBLE_CONFIG=%s ANSIBLE_COLLECTIONS_PATH=%s %s %s %s\n' \
    "$(anfs_display "$CHM_STATE")" \
    "$(anfs_display "$CHM_LIB/ansible/ansible.cfg")" "$(anfs_display "$CHM_COLLECTIONS")" \
    "$(anfs_display "$CHM_VENV/bin/ansible-playbook")" "$inv" \
    "$(anfs_display "$CHM_LIB/ansible/playbooks")/${1:-site}.yml"
}
