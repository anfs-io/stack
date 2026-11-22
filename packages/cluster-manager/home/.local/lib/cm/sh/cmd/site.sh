# cm's commands: site list, site show. Sourced by bin/cm only (not cm.sh); functions only.

cmd_site_list() {
  local dir current status name lan rows=""
  cm_require_yq
  cm_paths
  current="$(cm_site_default)"
  while IFS= read -r dir; do
    status=ok
    name="$(cm_yq .name "$dir/$CM_SITE_FILE")"
    lan="$(cm_yq .lan_cidr "$dir/inventory/group_vars/all.yml")"
    if [[ ! -f "$dir/inventory/hosts.yml" ]]; then status="no inventory"
    elif [[ -z "$name" ]]; then status="no name in cm.yml"
    fi
    rows+="$(anfs_row "${dir##*/}" "$status" "$name" "$lan" "$dir" "$([[ "$dir" == "$current" ]] && echo true || echo false)")"$'\n'
  done < <(cm_site_dirs)
  printf '%s' "$rows" | anfs_table "SITE STATUS NAME LAN DIR" "site status name lan dir current"
  if [[ -z "$rows" ]] && ! anfs_json_on; then
    if [[ -z "$CM_SITES_DIR" ]]; then anfs_warn "CM_SITES_DIR is not set (cm config set CM_SITES_DIR=<the sites directory>)"
    else anfs_warn "no sites in $(anfs_display "$CM_SITES_DIR") (cm site new <name> makes one)"
    fi
  fi
}

cmd_site_show() {
  local name hosts services discovered="" age="" agent
  cm_require_yq
  cm_site "${1:-}"
  name="$(cm_conf .name)"
  hosts="$(cm_yq '.all.hosts | length' "$SITE_INV/hosts.yml")"
  services="$(cm_yq '.services | length' "$SITE_SERVICES")"
  if [[ -f "$SITE_DISCOVERED" ]]; then discovered="$SITE_DISCOVERED" age="$(cm_age "$SITE_DISCOVERED")"; fi
  cm_key_resolve
  cm_agent_state
  agent="$REPLY"
  if anfs_json_on; then
    anfs_result site "$SITE_NAME" name "$name" dir "$SITE_DIR" conf "$SITE_CONF" inventory "$SITE_INV" hosts "$hosts" \
      services_file "$SITE_SERVICES" services "$services" state "$SITE_STATE" data "$SITE_DATA" \
      discovered "$discovered" discovered_age "$age" \
      key_source "$KEY_SOURCE" key "$KEY_FP" key_authorized "$KEY_AUTHORIZED" agent "$agent"
    return 0
  fi
  printf '%-11s %s\n' \
    Site: "$SITE_NAME${name:+ ($name)}" \
    Directory: "$(anfs_display "$SITE_DIR")" \
    Inventory: "$(anfs_display "$SITE_INV") (${hosts:-0} hosts)" \
    Services: "$(anfs_display "$SITE_SERVICES") ($([[ -f "$SITE_SERVICES" ]] && echo "${services:-0} services" || echo "none yet"))" \
    State: "$(anfs_display "$SITE_STATE")" \
    Data: "$(anfs_display "$SITE_DATA")" \
    Discovery: "$([[ -n "$discovered" ]] && echo "$age old" || echo "none yet (chm device discover)")" \
    Key: "$(cm_key_summary)" \
    Agent: "$(cm_agent_summary)"
}
