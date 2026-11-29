# cim's command: status. The site at a glance: its line (the site, the discovery, the key, the
# agent; on stderr, like every list's), then each layer (devices, hosts, cluster, network,
# services) with its STATUS, a summary and its NEXT, and the one next thing across them all: the
# site's own steps first (the key, the agent, a stale discovery), then the lowest layer's NEXT,
# then the devices'. Every NEXT is a command to type. From the records alone, and an ssh probe
# of the hosts: no play, no plan. Sourced by bin/cim only (not cim.sh); functions only.

# One layer's row from its entries' STATUS: L_STATUS (the worst of them; none when it declares
# nothing), L_COUNTS (JSON), L_NEXT and L_WHY (the first entry's NEXT that is one), L_ENTRIES
# (JSON), L_NAMES (the entries, for the summary). Reads "<entry>\x1f<status>\x1f<next>\x1f<why>" lines.
cim_status_fold() {
  local e st cmd why s order="failed invalid missing changed enrolled pending ok"
  local -A count=() names=()
  L_STATUS=none L_COUNTS="" L_NEXT="" L_WHY="" L_ENTRIES="" L_NAMES=""
  while IFS=$'\x1f' read -r e st cmd why; do
    [[ -n "$e" ]] || continue
    count[$st]=$(( ${count[$st]:-0} + 1 ))
    names[$st]+="${names[$st]:+ }$e"
    L_NAMES+="${L_NAMES:+ · }$e"
    [[ -n "$L_NEXT" || -z "$cmd" || "$cmd" == - ]] || { L_NEXT="$cmd" L_WHY="$why"; }
    L_ENTRIES+="${L_ENTRIES:+,}{\"entry\":$(cim_json_str "$e"),\"status\":$(cim_json_str "$st"),\"next\":$(cim_json_str "$cmd")}"
  done
  L_SUMMARY=""
  for s in $order; do
    [[ -n "${count[$s]:-}" ]] || continue
    [[ "$L_STATUS" != none ]] || L_STATUS="$s"
    L_COUNTS+="${L_COUNTS:+,}$(cim_json_str "$s"):${count[$s]}"
  done
  # the summary: each STATUS's count, the entries named when they need something
  for s in ok enrolled pending changed failed invalid missing; do
    [[ -n "${count[$s]:-}" ]] || continue
    L_SUMMARY+="${L_SUMMARY:+ · }${count[$s]} $s"
    [[ "$s" == ok ]] || L_SUMMARY+=" (${names[$s]// /, })"
  done
}

cmd_status() {
  local name age="" agent left=0 layer next="" why="" row st n cmd
  local below_ok=true first_device="" first_why="" devices
  local -a rows=()
  local layers_json=""
  cim_require_yq
  cim_site
  name="$(cim_conf .name)"
  [[ ! -f "$SITE_DISCOVERED" ]] || age="$(cim_age "$SITE_DISCOVERED")"
  cim_site_vars
  cim_current_load
  cim_probe_hosts   # resolves the key, and loads it into the agent when it can
  cim_agent_state
  agent="$REPLY"
  [[ "$agent" != running ]] || left="$(cim_agent_left)"

  # devices: the enrolled (hosts now), the unmanaged, those on their way, the unknown
  local -A dc=()
  devices="$(cim_device_rows | awk -F "$ANFS_US" '$11 == ""' | cim_sort_by_ip 1)"
  local dwhy
  while IFS="$ANFS_US" read -r _ _ st n _ _ _ _ _ _ _ dwhy; do
    [[ -n "$st" ]] || continue
    case "$st:$n" in
      enrolled:*) dc[enrolled]=$(( ${dc[enrolled]:-0} + 1 )) ;;
      discovered:*) dc[unknown]=$(( ${dc[unknown]:-0} + 1 )) ;;
      *:) dc[unmanaged]=$(( ${dc[unmanaged]:-0} + 1 )) ;;
      *) dc[pending]=$(( ${dc[pending]:-0} + 1 )) ;;
    esac
    [[ -n "$first_device" || -z "$n" || "$st" == enrolled ]] || { first_device="$n" first_why="$dwhy"; }
  done <<< "$devices"
  local dsum="${dc[enrolled]:-0} enrolled · ${dc[unmanaged]:-0} unmanaged · ${dc[pending]:-0} on their way · ${dc[unknown]:-0} unknown"
  local dstatus=ok
  [[ -z "$first_device" ]] || dstatus=pending
  rows+=("devices"$'\x1f'"$dstatus"$'\x1f'"$dsum"$'\x1f'"${first_device:--}")
  layers_json+="{\"layer\":\"devices\",\"status\":$(cim_json_str "$dstatus"),\"summary\":$(cim_json_str "$dsum")"
  layers_json+=",\"counts\":{\"enrolled\":${dc[enrolled]:-0},\"unmanaged\":${dc[unmanaged]:-0},\"pending\":${dc[pending]:-0},\"unknown\":${dc[unknown]:-0}}"
  layers_json+=",\"next\":$(cim_json_str "$first_device"),\"reason\":$(cim_json_str "$first_why"),\"entries\":[]}"

  # the layers, in order; one whose layer below is not ok is blocked, unless it is ok itself
  local -a lines=()
  local fold_in summary lnext lwhy problem="" q hwhy
  for layer in $CIM_LAYERS; do
    lines=()
    case "$layer" in
      hosts)
        while IFS="$ANFS_US" read -r _ n st cmd _ _ _ _ _ _ _ hwhy; do
          [[ -z "$n" ]] || lines+=("$n"$'\x1f'"$st"$'\x1f'"$cmd"$'\x1f'"$hwhy")
        done < <(cim_host_rows | cim_sort_by_ip 1) ;;
      *)
        problem=""
        if [[ "$layer" != cluster ]]; then cim_entries_problem "$layer"; problem="$REPLY"; fi
        if [[ -z "$problem" ]]; then
          while IFS= read -r n; do
            [[ -n "$n" ]] || continue
            cim_entry_stage "$layer" "$n"
            lines+=("$n"$'\x1f'"$STATUS"$'\x1f'"$NEXT"$'\x1f'"$NEXT_WHY")
          done < <(cim_layer_entries "$layer")
        fi ;;
    esac
    fold_in="$(printf '%s\n' ${lines[@]+"${lines[@]}"})"
    cim_status_fold <<< "$fold_in"
    lnext="$L_NEXT" lwhy="$L_WHY"
    case "$layer" in
      hosts) summary="$(( ${#lines[@]} )) hosts${L_SUMMARY:+: $L_SUMMARY}"
             [[ ${#lines[@]} -gt 0 ]] || summary="no hosts yet: the devices' next" ;;
      cluster)
        if [[ ! -f "$SITE_CLUSTER" ]]; then summary="nothing declared (cluster.yml)"
        elif [[ -z "$(cim_cluster_members)" ]]; then summary="no members yet (cluster.yml)"
        else
          summary="$(cim_cluster_members | grep -c . || true) members ($(cim_cluster_members | paste -sd' '))"
          q="$(cim_yq .qdevice "$SITE_CLUSTER")"
          [[ -z "$q" ]] || summary+=" · qdevice $q"
        fi ;;
      *) summary="${L_NAMES:-nothing declared (${layer}.yml)}"
         if [[ -n "$problem" ]]; then
           L_STATUS=invalid summary="$problem" lnext="cim $(cim_layer_noun "$layer") list" lwhy="$problem"
         fi ;;
    esac
    if ! $below_ok && [[ "$L_STATUS" != ok && "$L_STATUS" != none ]]; then
      L_STATUS=blocked lnext="" lwhy=""
    fi
    [[ "$L_STATUS" == ok ]] || below_ok=false
    [[ -n "$next" || -z "$lnext" ]] || { next="$lnext" why="$lwhy"; }
    rows+=("$layer"$'\x1f'"$L_STATUS"$'\x1f'"$summary"$'\x1f'"${lnext:--}")
    layers_json+=",{\"layer\":$(cim_json_str "$layer"),\"status\":$(cim_json_str "$L_STATUS"),\"summary\":$(cim_json_str "$summary")"
    layers_json+=",\"counts\":{$L_COUNTS},\"next\":$(cim_json_str "$lnext"),\"reason\":$(cim_json_str "$lwhy"),\"entries\":[$L_ENTRIES]}"
  done

  # the one next thing: the site's own steps first, then the lowest layer's, then the devices'
  local layer_next="$next" layer_why="$why"
  next="" why=""
  if [[ "$KEY_SOURCE" == none ]]; then next="cim site key --generate" why="the site has no key"
  elif ! $KEY_AUTHORIZED; then next="cim site key" why="its public half is not in the site's ssh/authorized_keys: add it there"
  elif [[ "$agent" == empty ]]; then next="cim site agent" why="its key's lifetime ran out"
  elif [[ "$agent" != running ]]; then next="cim site agent" why="the site key in memory"
  elif [[ -z "$age" ]]; then next="cim device discover"
  elif ! cim_discover_fresh; then next="cim device discover" why="the discovery is $age old"
  elif [[ -n "$layer_next" ]]; then next="$layer_next" why="$layer_why"
  elif [[ -n "$first_device" ]]; then next="$first_device" why="$first_why"
  fi

  if anfs_json_on; then
    printf '{"site":%s,"name":%s,"from":%s,"discovered":%s,"discovered_age":%s,"key_source":%s,"key":%s,"key_authorized":%s,"agent":%s,"agent_left":%s,"layers":[%s],"next":%s,"reason":%s}\n' \
      "$(cim_json_str "$SITE_NAME")" "$(cim_json_str "$name")" "$(cim_json_str "$SITE_FROM")" "$([[ -n "$age" ]] && echo true || echo false)" "$(cim_json_str "$age")" \
      "$(cim_json_str "$KEY_SOURCE")" "$(cim_json_str "$KEY_FP")" "$KEY_AUTHORIZED" "$(cim_json_str "$agent")" "$left" \
      "$layers_json" "$(cim_json_str "$next")" "$(cim_json_str "$why")"
    return 0
  fi
  local keysay agentsay
  case "$KEY_SOURCE:$KEY_AUTHORIZED" in
    none:*) keysay="no key" ;;
    *:true) keysay="key authorized" ;;
    *) keysay="key NOT authorized" ;;
  esac
  case "$agent" in
    running) (( left > 0 )) || left=0; agentsay="$(printf 'agent %dh %02dm left' $(( left / 3600 )) $(( left % 3600 / 60 )))" ;;
    empty) agentsay="agent empty" ;;
    *) agentsay="agent not running" ;;
  esac
  cim_site_say "$([[ -n "$age" ]] && echo "discovered $age ago" || echo "not discovered yet") · $keysay · $agentsay"
  for row in "${rows[@]}"; do
    IFS=$'\x1f' read -r layer st summary cmd <<< "$row"
    anfs_row "$layer" "$st" "$summary" "${cmd:--}"
  done | ANFS_TABLE_TONES="ok=32 enrolled=36 pending=36 changed=33 failed=31 blocked=2 invalid=31 missing=31" \
    anfs_table "LAYER STATUS SUMMARY NEXT" "layer status summary next"
  if [[ -n "$next" ]]; then printf '\nnext: %s%s\n' "$next" "${why:+ ($why)}"
  else printf '\nnext: nothing: every layer is as far as it goes\n'
  fi
}
