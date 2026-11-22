# cim: status. The site at a glance: the hosts and the devices on their way, each with its STATUS
# and NEXT (hoststate.sh), the key, the agent, and the one next thing to do. Sourced by bin/cim;
# functions only.

cmd_site_status() {
  local name age="" unknown devices hosts next=""
  cim_require_yq
  cim_site
  cim_site_vars
  cim_current_load
  name="$(cim_yq .name "$SITE_DIR/$CIM_SITE_FILE")"
  [[ ! -f "$SITE_DISCOVERED" ]] || age="$(cim_age "$SITE_DISCOVERED")"
  unknown="$(cim_network_rows | awk -F "$ANFS_US" '$2 == "unknown"' | grep -c . || true)"
  cim_probe_hosts   # resolves the key too
  devices="$(cim_device_rows | awk -F "$ANFS_US" '$3 != "adopted"' | cim_sort_by_ip 1)"
  hosts="$(cim_host_rows | cim_sort_by_ip 1)"

  # The count at each STATUS, and the one next thing to do: the site's own steps first, then the
  # first host with a NEXT, then the first device
  local -A count=()
  local st s n cmd first_host="" first_device="" ndev=0 nhost=0
  while IFS="$ANFS_US" read -r _ _ s n _ _ _ _ _ _ cmd; do
    [[ -n "$s" ]] || continue
    ndev=$((ndev + 1)) count[d_$s]=$(( ${count[d_$s]:-0} + 1 ))
    [[ -n "$first_device" || "$n" == - || -z "$cmd" ]] || first_device="$cmd"
  done <<< "$devices"
  while IFS="$ANFS_US" read -r _ _ s n _ _ _ _ _ _ cmd; do
    [[ -n "$s" ]] || continue
    nhost=$((nhost + 1)) count[h_$s]=$(( ${count[h_$s]:-0} + 1 ))
    [[ -n "$first_host" || "$n" == - || -z "$cmd" ]] || first_host="$cmd"
  done <<< "$hosts"
  if [[ "$KEY_SOURCE" == none ]]; then next="cim setup (the site's key)"
  elif ! $KEY_AUTHORIZED; then next="add the key's public half to the site's ssh/authorized_keys (cim site key)"
  elif [[ -z "$age" ]]; then next="cim device discover"
  elif ! cim_discover_fresh; then next="cim device discover (the discovery is $age old)"
  elif [[ -n "$first_host" ]]; then next="$first_host"
  elif [[ -n "$first_device" ]]; then next="$first_device"
  else next="nothing: every host is online, every device as far as cim takes it"
  fi

  if anfs_json_on; then
    anfs_result site "$SITE_NAME" name "$name" discovered_age "$age" devices "$ndev" hosts "$nhost" \
      discovered "${count[d_discovered]:-0}" defined "${count[d_defined]:-0}" present "${count[d_present]:-0}" \
      adopted "${count[h_adopted]:-0}" online "${count[h_online]:-0}" changed "${count[h_changed]:-0}" \
      failed "${count[h_failed]:-0}" missing "${count[h_missing]:-0}" unknown "$unknown" \
      key "$KEY_FP" key_authorized "$KEY_AUTHORIZED" next "$next"
    return 0
  fi
  printf 'site %s%s · %s\n' "$SITE_NAME" "${name:+ ($name)}" \
    "$([[ -n "$age" ]] && echo "discovered $age ago" || echo "not discovered yet")"
  if [[ -n "$hosts" ]]; then
    printf '\nhosts: '
    for st in online adopted changed failed missing; do
      [[ -z "${count[h_$st]:-}" ]] || printf '%s %s · ' "${count[h_$st]}" "$st"
    done | sed 's/ · $/\n/'
    printf '%s\n' "$hosts" | cim_host_table
  fi
  if [[ -n "$devices" ]]; then
    printf '\ndevices on their way: '
    for st in present defined discovered; do
      [[ -z "${count[d_$st]:-}" ]] || printf '%s %s · ' "${count[d_$st]}" "$st"
    done | sed 's/ · $/\n/'
    printf '%s\n' "$devices" | cim_device_table
  fi
  printf '\n'
  printf 'key    %s\n' "$(cim_key_summary)"
  printf 'agent  %s\n' "$(cim_agent_summary)"
  printf '\nnext: %s\n' "$next"
}
