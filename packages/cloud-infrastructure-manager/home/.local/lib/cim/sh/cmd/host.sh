# cim's host commands: list, show, log, ssh, update, and the hosts layer's plan, apply, test.
# The hosts are the devices cim has enrolled, the hosts layer's entries. Sourced by bin/cim only
# (not cim.sh); functions only.

# Completion: the devices hosts.yml declares (a host, or a device with a log)
complete_host() {
  cim_site 2>/dev/null || return 0
  [[ -f "$SITE_INV/hosts.yml" ]] || return 0
  yq -r '(.all.hosts // {}) | keys | .[]' "$SITE_INV/hosts.yml" 2>/dev/null || true
}

# The hosts host list has to probe: those its patterns and its filters on the columns no probe
# decides (all but STATUS and NEXT) leave, one per line. Asked of the list itself
# (anfs_list_match), in a subshell, so its own filters are untouched.
cim_host_list_wanted() {
  local name role os mac target
  (
    unset 'CLI_FILTER[status]' 'CLI_FILTER[next]'
    while IFS="$ANFS_US" read -r name role os mac target; do
      [[ -n "$name" ]] || continue
      cim_is_host "$name" || continue
      cim_host_updated "$name"
      anfs_list_match "$(anfs_row "$name" "" "" "$role" "$os" "$target" "$REPLY" "$mac" "${CURRENT[$name]:-}" \
        "$(cim_storage_ip "$role" "$target")")" && echo "$name"
    done < <(cim_declared_rows)
  )
}

cmd_host_list() {
  local -a wanted=()
  cim_require_yq
  cim_site
  cim_site_say
  cim_site_vars
  cim_current_load
  # The probe is ssh to every host: not while completion runs the list for its values, and only
  # of the hosts the list can show
  if anfs_list_completing; then :
  elif anfs_list_filtering; then
    mapfile -t wanted < <(cim_host_list_wanted)
    # none: nothing to ask, and nothing to warn of
    if (( ${#wanted[@]} > 0 )); then cim_probe_hosts "${wanted[@]}"; else CIM_PROBED=true; fi
  else cim_probe_hosts
  fi
  cim_host_rows | cim_host_table
  cim_discover_note
  if [[ -t 2 ]] && ! anfs_json_on && ! anfs_list_completing; then
    $CIM_PROBED || anfs_warn "no site key here: cim cannot tell which hosts it reaches (cim site key)"
    local n
    n="$(cim_device_rows | awk -F "$ANFS_US" '$4 != "" && $3 != "enrolled"' | grep -c . || true)"
    [[ "$n" -eq 0 ]] || echo "$n device(s) on their way: cim device list" >&2
  fi
}

# A host in full: a detail view (lib/anfs/detail.sh), host list's keys first
cmd_host_show() {
  local host="$1" role os mac target atx updated
  cim_require_yq
  cim_site
  cim_site_vars
  cim_current_load
  cim_hosts_enrolled "$host"
  # shellcheck disable=SC2016
  IFS="$ANFS_US" read -r role os mac target atx < <(HOST="$host" cim_yq_rows '.all.hosts[strenv(HOST)] |
    [.role // "", .os // "", .mac_address // "", .target_ip // "", .atx // ""] | join(strenv(US))' "$SITE_INV/hosts.yml")
  cim_probe_hosts "$host"
  cim_host_stage "$host" "$role" "$os" "$mac" "$target"
  cim_host_updated "$host"; updated="$REPLY"
  FAILED_TASKS="" FAILED_RUN=""
  [[ -z "$FAILED_RUNS" ]] || cim_host_log_failure "$host"
  anfs_field host "$host"
  anfs_field status "$STATUS" "$DETAIL"
  cim_detail_next "$NEXT" "$NEXT_WHY"
  anfs_field role "$role"
  anfs_field os "$os"
  anfs_field target "$target"
  anfs_field updated "$updated"
  anfs_field mac "$mac"
  anfs_field current "${CURRENT[$host]:-}"
  anfs_field storage "$(cim_storage_ip "$role" "$target")"
  anfs_field detail "$DETAIL"
  anfs_field reason "$NEXT_WHY"
  anfs_field fqdn "${SITE_DOMAIN:+$host.$SITE_DOMAIN}"
  anfs_field atx "$atx"
  anfs_field fingerprint "$(cim_host_fp "$host")" "its entry, its groups' group_vars, cim's plays"
  # shellcheck disable=SC2086 # one run a word
  anfs_items failed $FAILED_RUNS
  local -a tasks=()
  [[ -z "$FAILED_TASKS" ]] || mapfile -t tasks <<< "$FAILED_TASKS"
  anfs_items failed_tasks ${tasks[@]+"${tasks[@]}"}
  anfs_field failed_run "$FAILED_RUN" "${FAILED_RUNS:+cim host log $host --failed}"
  anfs_block --label "Defined ($(anfs_display "$SITE_INV/hosts.yml"))" definition \
    "$(HOST="$host" yq '.all.hosts[strenv(HOST)]' "$SITE_INV/hosts.yml")" --yaml
  cim_detail_record hosts "$host"
  anfs_field log "$(cim_host_log_file "$host")" "cim host log $host"
  anfs_field playbook "$(cim_playbook_line) -l $host"
  anfs_detail
  cim_discover_note
}

# A host's log, or a device's: every run that touched it, and the steps of its life
cmd_host_log() {
  local host="$1" f n="${CLI_OPT[last]:-}" start=1 total
  local -a starts=()
  cim_require_yq
  cim_site
  f="$(cim_host_log_file "$host")"
  if [[ ! -f "$f" ]]; then
    cim_hosts_declared "$host" || cli_usage_err "$SITE_NAME has no host $host, and no log for one; the devices: $(complete_host | paste -sd' ' | sed 's/^$/none/')"
    anfs_die "$host has no log yet: nothing has run on it ($(anfs_display "$f"))"
  fi
  [[ -z "$n" || "$n" =~ ^[1-9][0-9]*$ ]] || cli_usage_err "-n $n: a number of runs, 1 or more"
  if ${CLI_OPT[failed]:-false}; then
    ! ${CLI_OPT[follow]:-false} || cli_usage_err "--failed is one run: it does not follow (-f)"
    [[ -z "$n" ]] || cli_usage_err "--failed is one run: -n does not go with it"
    total="$(cim_host_log_last_failed "$f")"
    [[ -n "$total" ]] || anfs_die "$host's log has no failed run ($(anfs_display "$f"))"
    printf '%s' "$total"
    return 0
  fi
  if [[ -n "$n" ]]; then
    mapfile -t starts < <(cim_host_log_starts "$f")
    (( ${#starts[@]} <= n )) || start="${starts[${#starts[@]} - n]}"
  fi
  if ${CLI_OPT[follow]:-false}; then exec tail -n "+$start" -f "$f"; fi
  tail -n "+$start" "$f"
}

cmd_host_ssh() {
  local host="$1"
  shift
  cim_require_yq
  cim_site
  cim_hosts_check "" "$host"
  cim_key_resolve
  cim_agent_start
  cim_ssh_config_write
  local role os user addr
  role="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")"
  os="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].os' "$SITE_INV/hosts.yml")"
  user="$(cim_ssh_user "$role" "$os")"
  [[ -n "$user" ]] || anfs_die "$host is a $role${os:+ ($os)}: cim does not ssh to it"
  addr="${CURRENT[$host]:-$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")}"
  # The site's options given here too, so it works whether or not ~/.ssh/config includes
  # 05-cim.conf; `ssh <host>.<site>` is the same through the generated config
  local -a argv=(ssh -o "IdentityAgent=$CIM_AGENT_SOCK" -o "IdentityFile=$CIM_SITE_PUB" -o IdentitiesOnly=yes
    -o "UserKnownHostsFile=$CIM_AGENT_DIR/known_hosts" -o StrictHostKeyChecking=accept-new -o BatchMode=yes
    -o ConnectTimeout=10 "$user@$addr" "$@")
  printf '$ %s   (ssh %s.%s, through the site agent)\n' "$(cim_cmdline ssh "$user@$addr" "$@")" "$host" "$SITE_NAME" >&2
  exec "${argv[@]}"
}

cmd_host_update() {
  local reboot="${CLI_OPT[reboot]:-false}"
  cim_require_yq
  cim_site
  cim_site_lock
  cim_hosts_enrolled "$@"
  CIM_RUN_WHAT="update" cim_hosts_check "pikvm" "$@"
  cim_ansible_ready
  cim_discover_ensure
  anfs_confirm "update brings $*'s packages up to date$($reboot && echo ", rebooting each one that needs it")" "Update $*?"
  CIM_RECORD=update cim_playbook update "update-$(cim_limit "$@" | tr , -)" -l "$(cim_limit "$@")" -e "update_reboot=$reboot"
}

cmd_host_plan() { cim_noun_plan hosts "$@"; }
cmd_host_apply() { cim_noun_apply hosts "$@"; }
cmd_host_test() { cim_noun_test hosts "$@"; }
