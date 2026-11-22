# chm: status. The site's hosts at a glance: the hosts and the devices on their way, each with its
# STATUS and NEXT (hoststate.sh), and the one next thing to do. --json is chm's layer status, the
# object cm status reads (cm.sh's header has the shape): tool, title, site, summary, counts, next,
# next_command. Sourced by bin/chm; functions only.

# The order the counts are said in: the hosts', then the devices on their way
CHM_STATUS_ORDER="online adopted changed failed missing present defined discovered"

cmd_status() {
  local name age="" devices hosts next="" next_cmd=""
  cm_require_yq
  chm_site
  chm_site_vars
  chm_current_load
  name="$(cm_conf .name)"
  [[ ! -f "$SITE_DISCOVERED" ]] || age="$(cm_age "$SITE_DISCOVERED")"
  chm_probe_hosts   # resolves the key too
  # the devices on their way: not the adopted ones (hosts now), nor those another tool published
  devices="$(chm_device_rows | awk -F "$ANFS_US" '$3 != "adopted" && $12 == ""' | chm_sort_by_ip 1)"
  hosts="$(chm_host_rows | chm_sort_by_ip 1)"

  # The count at each STATUS, and the one next thing to do: the site's own steps first, then the
  # first host with a NEXT, then the first device
  local -A count=()
  local st s n cmd first_host="" first_device="" summary="" counts=""
  while IFS="$ANFS_US" read -r _ _ s n _ _ _ _ _ _ cmd _; do
    [[ -n "$s" ]] || continue
    count[d_$s]=$(( ${count[d_$s]:-0} + 1 ))
    [[ -n "$first_device" || "$n" == - || -z "$cmd" ]] || first_device="$cmd"
  done <<< "$devices"
  while IFS="$ANFS_US" read -r _ _ s n _ _ _ _ _ _ cmd; do
    [[ -n "$s" ]] || continue
    count[h_$s]=$(( ${count[h_$s]:-0} + 1 ))
    [[ -n "$first_host" || "$n" == - || -z "$cmd" ]] || first_host="$cmd"
  done <<< "$hosts"
  if [[ "$KEY_SOURCE" == none ]]; then next="cm site key --generate (the site has no key)"
  elif ! $KEY_AUTHORIZED; then next="add the key's public half to the site's ssh/authorized_keys (cm site key)"
  elif [[ -z "$age" ]]; then next="chm device discover"
  elif ! chm_discover_fresh; then next="chm device discover (the discovery is $age old)"
  elif [[ -n "$first_host" ]]; then next="$first_host"
  elif [[ -n "$first_device" ]]; then next="$first_device"
  fi
  # the command alone: what is said after it in brackets left out; none when it is not one to
  # type as it is (a <placeholder> in it, or words)
  next_cmd="${next%% (*}"
  [[ "$next_cmd" != *"<"* && "$next_cmd" =~ ^(chm|cm|ssh-keygen)\  ]] || next_cmd=""

  # host and device statuses are distinct words, so one map of counts holds both
  for st in $CHM_STATUS_ORDER; do
    n=$(( ${count[h_$st]:-0} + ${count[d_$st]:-0} ))
    (( n > 0 )) || continue
    summary+="${summary:+ · }$n $st"
    counts+="${counts:+,}$(cm_json_str "$st"):$n"
  done

  if anfs_json_on; then
    printf '{"tool":"chm","title":"hosts","site":%s,"summary":%s,"counts":{%s},"next":%s,"next_command":%s}\n' \
      "$(cm_json_str "$SITE_NAME")" "$(cm_json_str "$summary")" "$counts" "$(cm_json_str "$next")" "$(cm_json_str "$next_cmd")"
    return 0
  fi
  printf 'site %s%s · %s\n' "$SITE_NAME" "${name:+ ($name)}" \
    "$([[ -n "$age" ]] && echo "discovered $age ago" || echo "not discovered yet")"
  if [[ -n "$hosts" ]]; then
    printf '\nhosts: '
    for st in online adopted changed failed missing; do
      [[ -z "${count[h_$st]:-}" ]] || printf '%s %s · ' "${count[h_$st]}" "$st"
    done | sed 's/ · $/\n/'
    printf '%s\n' "$hosts" | chm_host_table
  fi
  if [[ -n "$devices" ]]; then
    printf '\ndevices on their way: '
    for st in present defined discovered; do
      [[ -z "${count[d_$st]:-}" ]] || printf '%s %s · ' "${count[d_$st]}" "$st"
    done | sed 's/ · $/\n/'
    printf '%s\n' "$devices" | chm_device_table
  fi
  printf '\n'
  printf 'key    %s\n' "$(cm_key_summary)"
  printf 'agent  %s\n' "$(cm_agent_summary)"
  printf '\nnext: %s\n' "${next:-nothing: every host is online, every device as far as chm takes it}"
}
