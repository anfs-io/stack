# csm: the service commands, status and setup. Sourced by bin/csm; functions only.

# The site a command works on (the cm library's cm_site), and csm's state for it
csm_open_site() {
  cm_require_yq
  cm_site
  CSM_STATE="$(cm_tool_state csm)"
}

# What a service publishes: its tofu output, as JSON ("" when there is none)
csm_outputs() {
  csm_tofu_cmd
  TF_IN_AUTOMATION=1 "${TOFU[@]}" -chdir="$WD" output -json service 2>/dev/null || true
}

cmd_setup() {
  local dry="${CLI_OPT[dry-run]:-false}" rows="" v
  csm_tofu_cmd
  if $dry; then
    rows+="$(anfs_row tofu "would check" "${TOFU[*]} version")"$'\n'
  elif v="$("${TOFU[@]}" version 2>/dev/null | head -1)"; then
    rows+="$(anfs_row tofu ok "$v")"$'\n'
  else
    rows+="$(anfs_row tofu failed "${TOFU[*]} version did not run")"$'\n'
  fi
  if $dry; then rows+="$(anfs_row plugins "would make" "$(anfs_display "$CSM_PLUGINS")")"$'\n'
  else mkdir -p "$CSM_PLUGINS"; rows+="$(anfs_row plugins ok "$(anfs_display "$CSM_PLUGINS")")"$'\n'
  fi
  if command -v yq >/dev/null && yq --version 2>&1 | grep -q mikefarah; then rows+="$(anfs_row yq ok "$(yq --version | awk '{print $NF}')")"$'\n'
  else rows+="$(anfs_row yq missing "mikefarah's yq, which ppm installs")"$'\n'
  fi
  printf '%s' "$rows" | anfs_table "ITEM STATUS DETAIL" "item status detail"
}

cmd_service_kinds() {
  local k rows=""
  while IFS= read -r k; do
    rows+="$(anfs_row "$k" "$(csm_kind_description "$k")")"$'\n'
  done < <(csm_kinds)
  printf '%s' "$rows" | anfs_table "KIND DESCRIPTION" "kind description"
}

cmd_service_list() {
  local svc rows="" kind desc
  csm_open_site
  csm_services_problem
  [[ -z "$REPLY" ]] || anfs_die "$(anfs_display "$SITE_SERVICES"): $REPLY"
  while IFS= read -r svc; do
    csm_service_stage "$svc"
    kind="$(csm_service_kind "$svc")"
    desc="$(csm_entry "$svc" .description)"
    [[ -n "$desc" || -z "$kind" || ! -d "$CSM_LIB/tofu/services/$kind" ]] || desc="$(csm_kind_description "$kind")"
    rows+="$(anfs_row "$svc" "$STATUS" "$NEXT" "${kind:--}" "${desc:--}" "$NEXT_CMD")"$'\n'
  done < <(csm_services)
  printf '%s' "$rows" | anfs_table "SERVICE STATUS NEXT KIND DESCRIPTION" "service status next kind description next_command"
  [[ -n "$rows" ]] || anfs_json_on || anfs_warn "$SITE_NAME has no services: an entry each in $(anfs_display "$SITE_SERVICES") (csm service kinds)"
}

cmd_service_show() {
  local svc="$1" kind outputs="" log=""
  csm_open_site
  csm_require_service "$svc"
  csm_service_stage "$svc"
  kind="$(csm_service_kind "$svc")"
  [[ "$STATUS" == invalid ]] || log="$(ls -1t "$WD"/logs/*.log 2>/dev/null | grep -v -- '-init.log$' | head -1 || true)"
  if anfs_json_on; then
    [[ "$STATUS" != applied && "$STATUS" != changed ]] || outputs="$(csm_outputs)"
    anfs_result service "$svc" site "$SITE_NAME" kind "$kind" status "$STATUS" next "$NEXT" \
      next_command "$NEXT_CMD" detail "$DETAIL" definition "$SITE_SERVICES" entry "services.$svc" \
      dir "${WD:-}" log "$log" outputs "${outputs:-}"
    return 0
  fi
  printf '%-11s %s\n' service "$svc" site "$SITE_NAME" kind "${kind:--}" status "$STATUS ($DETAIL)" \
    next "${NEXT_CMD:--}" definition "$(anfs_display "$SITE_SERVICES") (services.$svc)"
  [[ "$STATUS" != invalid ]] || return 0
  printf '%-11s %s\n' module "$(anfs_display "$CSM_LIB/tofu/services/$kind")" run "$(anfs_display "$WD")" \
    backend "$BACKEND" log "${log:+$(anfs_display "$log")}"
  echo
  echo "By hand (where fnox sets CSM_PROXMOX_API_TOKEN):"
  csm_tofu_cmd
  echo "  PROXMOX_VE_API_TOKEN=\$CSM_PROXMOX_API_TOKEN ${TOFU[*]} -chdir=$(anfs_display "$WD") plan"
}

cmd_service_plan() {
  local svc="$1"
  csm_open_site
  csm_require_service "$svc"
  csm_service_problem "$svc"
  [[ -z "$REPLY" ]] || anfs_die "$REPLY"
  csm_render "$svc"
  csm_require_token
  csm_init "$svc"
  csm_run "$svc" plan plan -input=false
}

cmd_service_apply() {
  local svc="$1" dry="${CLI_OPT[dry-run]:-false}" only="${CLI_OPT[member]:-}" m ip out rc=0
  local -a members=()
  csm_open_site
  csm_require_service "$svc"
  csm_service_problem "$svc"
  [[ -z "$REPLY" ]] || anfs_die "$REPLY"
  csm_render "$svc"
  # The backups first, the master (the lowest index: VRRP's highest priority) last: a new
  # configuration that does not come up shows on a member carrying no traffic, and stops the rest
  mapfile -t members < <(csm_entry "$svc" '.members // {} | keys | sort | reverse | .[]')
  if [[ -n "$only" && " ${members[*]} " != *" $only "* ]]; then
    cli_usage_err "$svc has no member $only (${members[*]:-none})"
  fi
  csm_require_token
  $dry || csm_require_handover
  $dry || cm_agent_require
  csm_init "$svc"
  if $dry; then csm_run "$svc" plan plan -input=false; return; fi

  # One plan to look at, then the apply: of that plan when it is all at once, member by member
  # when there are several (each one rebuilt and answering before the next is touched)
  csm_run "$svc" plan plan -input=false -out=tfplan || { csm_state_put "$svc" failed plan; return 1; }
  anfs_confirm "apply makes $svc as the plan above says" "Apply $svc${only:+ (member $only)}?"
  if [[ -n "$only" ]]; then
    csm_run "$svc" "apply-$only" apply -input=false -auto-approve -target="module.service.module.member[\"$only\"]" || rc=$?
    rm -f "$WD/tfplan"
    (( rc == 0 )) || { csm_state_put "$svc" failed "apply-$only"; return "$rc"; }
    csm_hosts_record "$svc" "$(csm_outputs)"
    echo "$svc: $only applied; the others are as they were (csm service apply $svc for all of it)" >&2
    return 0
  fi
  if (( ${#members[@]} > 1 )); then
    for m in "${members[@]}"; do
      csm_run "$svc" "apply-$m" apply -input=false -auto-approve -target="module.service.module.member[\"$m\"]" || rc=$?
      (( rc == 0 )) || { csm_state_put "$svc" failed "apply-$m"; anfs_die "$m failed; the members after it are untouched"; }
      out="$(csm_outputs)"
      ip="$(M="$m" yq -p=json -r '.members[strenv(M)].address // ""' <<< "$out" 2>/dev/null || true)"
      if [[ -n "$ip" ]] && ! csm_wait_ssh "$ip"; then
        csm_state_put "$svc" failed "wait-$m"
        anfs_die "$m ($ip) does not answer on ssh after its rebuild; the members after it are untouched (its console: VM $(M="$m" yq -p=json -r '.members[strenv(M)].vm_id' <<< "$out") in the Proxmox UI)"
      fi
    done
    csm_run "$svc" apply apply -input=false -auto-approve || rc=$?
  else
    csm_run "$svc" apply apply -input=false tfplan || rc=$?
  fi
  rm -f "$WD/tfplan"
  if (( rc != 0 )); then csm_state_put "$svc" failed apply; return "$rc"; fi
  csm_state_put "$svc" failed
  csm_state_put "$svc" applied "$FP"
  csm_hosts_record "$svc" "$(csm_outputs)"
  echo "$svc: applied (csm service show $svc --json has what it publishes)" >&2
}

cmd_service_destroy() {
  local svc="$1" answer
  csm_open_site
  csm_require_service "$svc"
  csm_service_problem "$svc"
  [[ -z "$REPLY" ]] || anfs_die "$REPLY"
  csm_render "$svc"
  csm_require_token
  cm_agent_require
  csm_init "$svc"
  csm_run "$svc" plan-destroy plan -destroy -input=false -out=tfplan || return 1
  [[ -t 0 ]] || anfs_fail "$CLI_EX_TERMINAL" "destroying $svc is confirmed by typing its name, which needs a terminal"
  read -r -p "This removes everything $svc made, above. Type its name to go on: " answer
  [[ "$answer" == "$svc" ]] || { echo "csm: nothing done" >&2; rm -f "$WD/tfplan"; exit 1; }
  csm_run "$svc" destroy apply -input=false tfplan || { csm_state_put "$svc" failed destroy; return 1; }
  rm -f "$WD/tfplan"
  csm_state_put "$svc" applied
  csm_state_put "$svc" failed
  csm_hosts_forget "$svc"
  echo "$svc: destroyed; its definition stays (csm service apply $svc makes it again)" >&2
}

# The layer's status, for a person and for cm status (cm.sh's header has the shape): the
# services' counts by STATUS, and the first service's NEXT (services.yml's order). Exit 0
# whatever the services' state.
cmd_status() {
  local svc st first_next="" first_cmd="" summary="" counts="" n problem=""
  local -a order=(applied changed failed defined invalid)
  local -A count=()
  csm_open_site
  csm_services_problem
  problem="$REPLY"
  if [[ -z "$problem" ]]; then
    while IFS= read -r svc; do
      [[ -n "$svc" ]] || continue
      csm_service_stage "$svc"
      count[$STATUS]=$(( ${count[$STATUS]:-0} + 1 ))
      if [[ -z "$first_next" && "$NEXT" != - ]]; then
        if [[ -n "$NEXT_CMD" ]]; then first_next="$NEXT_CMD ($svc: $WHY)" first_cmd="$NEXT_CMD"
        else first_next="fix $svc in $(anfs_display "$SITE_SERVICES"): ${WHY#services.yml: }"
        fi
      fi
    done < <(csm_services)
    for st in "${order[@]}"; do
      n="${count[$st]:-0}"
      (( n > 0 )) || continue
      summary+="${summary:+ · }$n $st"
      counts+="${counts:+,}$(cm_json_str "$st"):$n"
    done
    [[ -n "$summary" ]] || summary="no services"
  else
    summary="services.yml does not read"
    first_next="$problem: fix $(anfs_display "$SITE_SERVICES")"
  fi
  if anfs_json_on; then
    printf '{"tool":"csm","title":"services","site":%s,"summary":%s,"counts":{%s},"next":%s,"next_command":%s}\n' \
      "$(cm_json_str "$SITE_NAME")" "$(cm_json_str "$summary")" "$counts" \
      "$(cm_json_str "$first_next")" "$(cm_json_str "$first_cmd")"
    return 0
  fi
  printf '%-9s %s\n' site "$SITE_NAME" services "$summary" next "${first_next:--}"
}
