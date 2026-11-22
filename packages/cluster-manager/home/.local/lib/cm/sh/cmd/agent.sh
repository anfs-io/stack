# cm's command: site agent. Sourced by bin/cm only (not cm.sh); functions only.

cmd_site_agent() {
  local state left=0
  cm_site "${1:-}"
  if ${CLI_OPT[stop]:-false}; then
    cm_agent_stop
    anfs_json_on || anfs_info "$SITE_NAME: agent stopped, the key is out of memory"
    anfs_result site "$SITE_NAME" agent none
    return 0
  fi
  if ! ${CLI_OPT[status]:-false}; then
    cm_key_resolve
    cm_agent_ensure
  fi
  cm_agent_state
  state="$REPLY"
  [[ "$state" != running ]] || left="$(cm_agent_left)"
  if anfs_json_on; then
    anfs_result site "$SITE_NAME" agent "$state" socket "$CM_AGENT_SOCK" left "$left"
  else
    anfs_info "$SITE_NAME: $(cm_agent_summary)"
    [[ "$state" != running ]] || anfs_info "  ssh <host>.$SITE_NAME works from anywhere until then (cm site agent --stop ends it)"
  fi
  [[ "$state" == running ]]
}
