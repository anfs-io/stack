# cim's declarative commands: plan, apply and verify of a layer, for its noun (cim host apply
# node2, cim cluster plan, cim network apply router, cim service verify) and for the whole site
# (cim plan, apply, verify: every layer, in order); an entry's show and destroy; kinds. Sourced
# by bin/cim only (not cim.sh); functions only.
#
# What runs for each layer:
#   hosts     plan: site.yml --check --diff -l <hosts> (approximate); apply: site.yml -l
#             <hosts> (it ends with the hosts' checks); verify: host-verify.yml -l <hosts>
#   cluster   plan: the members against the last apply's, and cluster.yml --check --diff;
#             apply: cluster.yml; verify: verify.yml (here, read-only, no key)
#   network,  per entry, its run directory (tofu.sh): plan: plan -out (kept); apply: that plan
#   services  while it is fresh, else a new one; verify: the kind's verify.sh, when it has one

# --- Plans -----------------------------------------------------------------------------------

# A plan's lines are PLAN_LINES, "<sign> <layer> <entry> <what>" (+ create, ~ change, -
# destroy), with the counts PLAN_ADD PLAN_CHANGE PLAN_DESTROY
cim_plan_begin() {
  PLAN_LINES=() PLAN_ADD=0 PLAN_CHANGE=0 PLAN_DESTROY=0 APPROXIMATE=false PLAN_NOTES=()
}

# Print PLAN_LINES, aligned: "+ network router   1 to add, ..."
cim_plan_print() {
  local l sign layer entry what
  for l in ${PLAN_LINES[@]+"${PLAN_LINES[@]}"}; do
    read -r sign layer entry what <<< "$l"
    printf '%s %-20s %s\n' "$sign" "$(cim_entry_label "$layer" "$entry")" "$what"
  done
}

# The plan, for a person (the lines, the counts, the notes) or --json
cim_plan_end() {
  local l sign layer entry what rows=""
  if anfs_json_on; then
    for l in ${PLAN_LINES[@]+"${PLAN_LINES[@]}"}; do
      read -r sign layer entry what <<< "$l"
      rows+="$(anfs_row "$layer" "$entry" "$sign" "$what")"$'\n'
    done
    printf '%s' "$rows" | anfs_table "LAYER ENTRY ACTION WHAT" "layer entry action what"
    return 0
  fi
  cim_plan_print
  (( ${#PLAN_LINES[@]} > 0 )) || echo "No changes."
  printf 'Plan: %d to create, %d to change, %d to destroy.%s\n' "$PLAN_ADD" "$PLAN_CHANGE" "$PLAN_DESTROY" \
    "$($APPROXIMATE && echo " (approximate: a check run cannot know all a task will change)")"
  for l in ${PLAN_NOTES[@]+"${PLAN_NOTES[@]}"}; do anfs_warn "$l"; done
}

# Whether apply goes ahead without asking: -y; a fresh plan with no - line; no terminal and no
# - line (no terminal and a - line is 64). A plan with nothing in it goes ahead. Else it asks.
# Usage: cim_plan_confirm <what> <fresh: true|false>
cim_plan_confirm() {
  local what="$1" fresh="$2"
  ! ${CLI_OPT[yes]:-false} || return 0
  (( ${#PLAN_LINES[@]} > 0 )) || return 0
  if (( PLAN_DESTROY == 0 )); then
    ! $fresh || return 0
    [[ -t 0 ]] || return 0
  elif [[ ! -t 0 ]]; then
    cli_usage_err "the plan for $what takes something away (- above): run it in a terminal to confirm, or pass -y"
  fi
  anfs_confirm "apply makes $what as the plan above says" "Apply $what?"
}

# The tail of a failed run's log, and where it is
cim_show_failure() {
  echo "  ... the end of $(anfs_display "$1"):" >&2
  grep -v '^#' "$1" | tail -n 12 | sed 's/^/  | /' >&2
}

# A check run of site.yml for <hosts>: PLAN_LINES, one ~ line for each host it says would change
cim_plan_hosts() {
  local log host result changed rc=0
  cim_ansible_ready
  cim_discover_ensure
  log="$(cim_log_new "plan-hosts-$(cim_limit "$@" | tr , -)")"
  CIM_LOG="$log" CIM_QUIET=true CIM_CHECK=true CIM_BECOME="$(cim_hosts_backplane "$@" && echo true || echo false)" \
    cim_playbook site plan-hosts -l "$(cim_limit "$@")" || rc=$?
  while read -r host result changed; do
    [[ " $* " == *" $host "* ]] || continue
    if [[ "$result" != ok ]]; then
      PLAN_LINES+=("~ hosts $host its check run failed: apply would find out (approximate; cim host log $host)")
      PLAN_CHANGE=$((PLAN_CHANGE + 1))
    elif (( changed > 0 )); then
      PLAN_LINES+=("~ hosts $host $changed task(s) would change (approximate)")
      PLAN_CHANGE=$((PLAN_CHANGE + 1))
    fi
  done < <(cim_recap "$log")
  APPROXIMATE=true
  if (( rc != 0 )) && [[ -z "$(cim_recap "$log")" ]]; then
    cim_show_failure "$log"
    anfs_die "the check run of the hosts failed before it reached them"
  fi
  return 0
}

# The cluster's plan: the members against the last apply's (cim_cluster_plan), then a check run
# of cluster.yml; a task it says would change, with no line yet, is a ~ line
cim_plan_cluster() {
  local log rc=0 changed=0
  cim_ansible_ready
  cim_discover_ensure
  local -a lines=("${PLAN_LINES[@]+"${PLAN_LINES[@]}"}")
  local a=$PLAN_ADD c=$PLAN_CHANGE d=$PLAN_DESTROY
  cim_cluster_plan
  PLAN_LINES=("${lines[@]+"${lines[@]}"}" "${PLAN_LINES[@]+"${PLAN_LINES[@]}"}")
  PLAN_ADD=$((PLAN_ADD + a)) PLAN_CHANGE=$((PLAN_CHANGE + c)) PLAN_DESTROY=$((PLAN_DESTROY + d))
  if ${CIM_PLAN_RUN:-true}; then
    log="$(cim_log_new plan-cluster)"
    CIM_LOG="$log" CIM_QUIET=true CIM_CHECK=true cim_playbook cluster plan-cluster -e "cluster_file=$SITE_CLUSTER" || rc=$?
    changed="$(cim_recap "$log" | awk '{ n += $3 } END { print n + 0 }')"
    if (( rc != 0 )); then
      cim_show_failure "$log"
      anfs_die "the cluster's check run failed: cim cluster verify says what is missing"
    fi
    if (( changed > 0 )) && ! printf '%s\n' "${PLAN_LINES[@]+"${PLAN_LINES[@]}"}" | grep -q '^. cluster cluster '; then
      PLAN_LINES+=("~ cluster cluster $changed task(s) would change")
      PLAN_CHANGE=$((PLAN_CHANGE + 1))
    fi
  fi
  APPROXIMATE=true
}

# A network or service entry's plan: saved in its run directory; PLAN_LINES its line
cim_plan_entry() {
  local layer="$1" name="$2"
  cim_entry_problem "$layer" "$name"
  [[ -z "$REPLY" ]] || anfs_die "$REPLY"
  cim_tofu_render "$layer" "$name"
  cim_tofu_require_token
  cim_tofu_warn_local
  cim_tofu_init "$layer" "$name"
  local a=$PLAN_ADD c=$PLAN_CHANGE d=$PLAN_DESTROY
  cim_tofu_plan "$layer" "$name" || { cim_show_failure "$LAST_LOG"; anfs_die "the plan of $(cim_entry_label "$layer" "$name") failed"; }
  cim_tofu_plan_line "$layer" "$name"
  PLAN_ADD=$((PLAN_ADD + a)) PLAN_CHANGE=$((PLAN_CHANGE + c)) PLAN_DESTROY=$((PLAN_DESTROY + d))
}

# Plan <layer>'s <names> (none: nothing), into PLAN_LINES; a layer above one that is not ok is
# noted in PLAN_NOTES. Usage: cim_plan_layer <layer> [name...]
cim_plan_layer() {
  local layer="$1" name
  shift
  (( $# > 0 )) || return 0
  cim_layer_below "$layer"
  if [[ -n "$REPLY" ]] && ! cim_layer_ok "$REPLY"; then
    PLAN_NOTES+=("$layer is blocked: $REPLY, below it, is not all ok; apply would stop there (cim status)")
  fi
  case "$layer" in
    hosts) cim_plan_hosts "$@" ;;
    cluster) cim_plan_cluster ;;
    *) for name in "$@"; do cim_plan_entry "$layer" "$name"; done ;;
  esac
}

# A noun's plan: <layer>'s entries named, or all of them. Usage: cim_noun_plan <layer> [name...]
cim_noun_plan() {
  local layer="$1"
  shift
  cim_require_yq
  cim_site
  cim_layer_names "$layer" "$@"
  cim_plan_begin
  cim_plan_layer "$layer" ${NAMES[@]+"${NAMES[@]}"}
  cim_plan_end
}

# The whole site's plan: every layer, in order
cmd_plan() {
  local layer
  cim_require_yq
  cim_site
  cim_plan_begin
  for layer in $CIM_LAYERS; do
    cim_layer_names "$layer"
    cim_plan_layer "$layer" ${NAMES[@]+"${NAMES[@]}"}
  done
  cim_plan_end
}

# --- Apply ---------------------------------------------------------------------------------

# Apply <hosts>: site.yml for them, recorded host by host; the plan first when someone is there
# to read it and no -y
cim_apply_hosts() {
  local become=false rc=0
  cim_ansible_ready
  cim_discover_ensure
  ! cim_hosts_backplane "$@" || become=true
  PLAN_LINES=() PLAN_ADD=0 PLAN_CHANGE=0 PLAN_DESTROY=0
  if ! ${CLI_OPT[yes]:-false} && [[ -t 0 ]]; then
    cim_plan_hosts "$@"
    cim_plan_print
    cim_plan_confirm "$(cim_limit "$@" | sed 's|,|, |g')" false
  fi
  CIM_RECORD=apply CIM_BECOME="$become" cim_playbook site "apply-hosts-$(cim_limit "$@" | tr , -)" -l "$(cim_limit "$@")" || rc=$?
  (( rc == 0 )) || anfs_fail "$rc" "the apply of the hosts failed (cim host list says which; cim host log <host> --failed, what)"
}

# Apply the cluster: cluster.yml, recorded with its members
cim_apply_cluster() {
  local rc=0
  cim_ansible_ready
  cim_discover_ensure
  PLAN_LINES=() PLAN_ADD=0 PLAN_CHANGE=0 PLAN_DESTROY=0
  if ! ${CLI_OPT[yes]:-false}; then
    CIM_PLAN_RUN="$([[ -t 0 ]] && echo true || echo false)" cim_plan_cluster
    cim_plan_print
    cim_plan_confirm cluster false
  fi
  CIM_LOG="$(cim_log_new apply-cluster)"
  CIM_LOG="$CIM_LOG" cim_playbook cluster apply-cluster -e "cluster_file=$SITE_CLUSTER" || rc=$?
  if (( rc != 0 )); then
    cim_record_apply cluster cluster failed
    anfs_fail "$rc" "the apply of the cluster failed: $(anfs_display "$CIM_LOG")"
  fi
  cim_record_apply cluster cluster passed "$(cim_cluster_fp)"
  cim_record_put cluster cluster members "$(cim_cluster_members | paste -sd' ' | sed 's/^$/-/')"
  cim_record_verify cluster cluster passed
}

# Apply a network or service entry: its fresh plan, else a new one; one member at a time when
# it has several (the backups first, the master last: a configuration that does not come up
# shows on a member carrying no traffic, and stops the rest)
cim_apply_entry() {
  local layer="$1" name="$2" fresh=false m ip out rc=0 label
  local -a members=()
  label="$(cim_entry_label "$layer" "$name")"
  cim_entry_problem "$layer" "$name"
  [[ -z "$REPLY" ]] || anfs_die "$REPLY"
  cim_tofu_render "$layer" "$name"
  cim_tofu_require_token
  cim_tofu_warn_local
  cim_agent_start
  cim_tofu_init "$layer" "$name"
  PLAN_LINES=() PLAN_ADD=0 PLAN_CHANGE=0 PLAN_DESTROY=0
  if cim_tofu_plan_fresh; then
    fresh=true
    echo "$label: the plan $(cim_layer_cmd "$layer" plan "$name") saved, made from what it is made of now" >&2
  else
    cim_tofu_plan "$layer" "$name" || { cim_record_apply "$layer" "$name" failed; cim_show_failure "$LAST_LOG"; anfs_die "the plan of $label failed"; }
  fi
  cim_tofu_plan_line "$layer" "$name"
  cim_plan_print
  (( ${#PLAN_LINES[@]} > 0 )) || echo "$label: no changes"
  cim_plan_confirm "$label" "$fresh"
  mapfile -t members < <(cim_entry_get "$layer" "$name" '.members // {} | keys | sort | reverse | .[]')
  if (( ${#members[@]} > 1 )); then
    for m in "${members[@]}"; do
      cim_tofu_run "$layer" "$name" "apply-$m" apply -input=false -auto-approve -target="module.entry.module.member[\"$m\"]" || rc=$?
      (( rc == 0 )) || { cim_record_apply "$layer" "$name" failed; rm -f "$WD/tfplan" "$WD/tfplan.fp"; anfs_die "$m failed; the members after it are untouched"; }
      out="$(cim_tofu_outputs)"
      ip="$(M="$m" yq -p=json -r '.members[strenv(M)].address // ""' <<< "$out" 2>/dev/null || true)"
      if [[ -n "$ip" ]] && ! cim_tofu_wait_ssh "$ip"; then
        cim_record_apply "$layer" "$name" failed
        rm -f "$WD/tfplan" "$WD/tfplan.fp"
        anfs_die "$m ($ip) does not answer on ssh after its rebuild; the members after it are untouched (its console: VM $(M="$m" yq -p=json -r '.members[strenv(M)].vm_id' <<< "$out") in the Proxmox UI)"
      fi
    done
    cim_tofu_run "$layer" "$name" apply apply -input=false -auto-approve || rc=$?
  else
    cim_tofu_run "$layer" "$name" apply apply -input=false tfplan || rc=$?
  fi
  rm -f "$WD/tfplan" "$WD/tfplan.fp"
  if (( rc != 0 )); then
    cim_record_apply "$layer" "$name" failed
    anfs_fail "$rc" "the apply of $label failed: $(anfs_display "$LAST_LOG")"
  fi
  cim_record_apply "$layer" "$name" passed "$FP"
  cim_lan_hosts_record "$(cim_tofu_outputs)"
  echo "$label: applied ($(cim_layer_cmd "$layer" show "$name") --json has what it publishes)" >&2
}

# Apply <layer>'s <names>, behind the gate. Usage: cim_apply_layer <layer> <name>...
cim_apply_layer() {
  local layer="$1" name
  shift
  cim_gate "$layer"
  case "$layer" in
    hosts) cim_apply_hosts "$@" ;;
    cluster) cim_apply_cluster ;;
    *) for name in "$@"; do cim_apply_entry "$layer" "$name"; done ;;
  esac
}

# A noun's apply: <layer>'s entries named, or all of them. Usage: cim_noun_apply <layer> [name...]
cim_noun_apply() {
  local layer="$1"
  shift
  cim_require_yq
  cim_site
  cim_layer_names "$layer" "$@"
  if (( ${#NAMES[@]} == 0 )); then
    if [[ "$layer" == hosts ]]; then echo "no hosts yet, nothing to apply: enroll the devices first (cim device list)" >&2
    else echo "$layer: nothing declared, nothing to apply ($(anfs_display "$(cim_layer_file "$layer")"))" >&2
    fi
    return 0
  fi
  cim_apply_layer "$layer" "${NAMES[@]}"
}

# The whole site: every layer in order, stopping at the first that is blocked or fails
cmd_apply() {
  local layer
  cim_require_yq
  cim_site
  for layer in $CIM_LAYERS; do
    cim_layer_names "$layer"
    (( ${#NAMES[@]} > 0 )) || continue
    cim_apply_layer "$layer" "${NAMES[@]}"
  done
}

# --- Verify ----------------------------------------------------------------------------------

# Verify a network or service entry: its kind's verify.sh (given the run directory), recorded;
# a kind with none has no checks of its own: its last apply is the answer
cim_verify_entry() {
  local layer="$1" name="$2" check rc=0 log label
  label="$(cim_entry_label "$layer" "$name")"
  cim_entry_problem "$layer" "$name"
  [[ -z "$REPLY" ]] || { echo "$label: $REPLY" >&2; return 1; }
  cim_tofu_render "$layer" "$name"
  check="$(cim_kind_dir "$KIND")/verify.sh"
  if [[ -x "$check" ]]; then
    log="$(cim_log_new "verify-$layer-$name")"
    printf '$ %s %s\n' "$(anfs_display "$check")" "$(anfs_display "$WD")" >&2
    "$check" "$WD" 2>&1 | tee "$log" || rc=$?
    if (( rc == 0 )); then cim_record_verify "$layer" "$name" passed; else cim_record_verify "$layer" "$name" failed; fi
    return "$rc"
  fi
  cim_record_stage "$layer" "$name" "$FP"
  echo "$label: no checks of its own (a $KIND): $STATUS, $DETAIL" >&2
  [[ "$STATUS" == ok ]]
}

# Verify <layer>'s <names>: 0 when every check passed. The cluster's checks are the site's
# (verify.yml): they run with no cluster.yml too. Usage: cim_verify_layer <layer> [name...]
cim_verify_layer() {
  local layer="$1" name r=0 become
  shift
  (( $# > 0 )) || [[ "$layer" == cluster ]] || return 0
  case "$layer" in
    hosts)
      become=false
      ! cim_hosts_backplane "$@" || become=true
      cim_ansible_ready
      cim_discover_ensure
      CIM_RECORD=verify CIM_BECOME="$become" cim_playbook host-verify "verify-hosts-$(cim_limit "$@" | tr , -)" -l "$(cim_limit "$@")" || r=$? ;;
    cluster)
      # read-only and here: no key needed, so it runs on a site not bootstrapped yet too
      cim_ansible_require
      cim_discover_ensure
      CIM_LOCAL=true cim_playbook verify verify-cluster || r=$?
      if [[ -f "$SITE_CLUSTER" ]]; then
        if (( r == 0 )); then cim_record_verify cluster cluster passed; else cim_record_verify cluster cluster failed; fi
      fi ;;
    *)
      for name in "$@"; do cim_verify_entry "$layer" "$name" || r=1; done ;;
  esac
  (( r == 0 ))
}

# A noun's verify: <layer>'s entries named, or all of them. Usage: cim_noun_verify <layer> [name...]
cim_noun_verify() {
  local layer="$1"
  shift
  cim_require_yq
  cim_site
  cim_layer_names "$layer" "$@"
  cim_verify_layer "$layer" ${NAMES[@]+"${NAMES[@]}"}
}

# The whole site's checks: every layer, in order, each whatever the one before said
cmd_verify() {
  local layer rc=0
  cim_require_yq
  cim_site
  for layer in $CIM_LAYERS; do
    cim_layer_names "$layer"
    cim_verify_layer "$layer" ${NAMES[@]+"${NAMES[@]}"} || rc=1
  done
  return "$rc"
}

# --- An entry: list, show, destroy -----------------------------------------------------------

# A network or service layer's entries, by their records (network list, service list)
cim_entries_list() {
  local layer="$1" name rows="" applied ekind
  cim_require_yq
  cim_site
  cim_site_say
  cim_entries_problem "$layer"
  [[ -z "$REPLY" ]] || anfs_die "$(anfs_display "$(cim_layer_file "$layer")"): $REPLY"
  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    cim_entry_stage "$layer" "$name"
    ekind="$(cim_entry_kind "$layer" "$name")"
    cim_record_get "$layer" "$name" applied
    applied="${REPLY%% *}"
    if [[ -n "$applied" ]]; then
      if anfs_json_on; then applied="$(date -u -d "@$applied" +%Y-%m-%dT%H:%M:%SZ)"; else applied="$(date -d "@$applied" '+%F %H:%M')"; fi
    fi
    rows+="$(anfs_row "$name" "$STATUS" "$NEXT" "$ekind" "$applied" "$DETAIL" \
      "$([[ "$STATUS" == invalid ]] || echo "$SITE_STATE/tofu/$layer/$name")")"$'\n'
  done < <(cim_layer_entries "$layer")
  printf '%s' "$rows" | ANFS_TABLE_TONES="ok=32 pending=36 changed=33 failed=31 invalid=31" anfs_table
  [[ -n "$rows" ]] || anfs_json_on || anfs_list_completing \
    || anfs_warn "$layer: nothing declared ($(anfs_display "$(cim_layer_file "$layer")"))"
}

# The record's facts, for a person: enrolled, applied, verified, updated, failed (and when)
cim_show_record() {
  local fact
  for fact in enrolled applied verified updated failed members; do
    cim_record_get "$1" "$2" "$fact"
    [[ -n "$REPLY" ]] || continue
    printf '  %-9s %s ago%s\n' "$fact" "$(cim_age_of "${REPLY%% *}")" "$( [[ "$REPLY" == *" "* && "${REPLY#* }" != - ]] && echo ": ${REPLY#* }" )"
  done
}

# NEXT, for a person: the command, and why after it
cim_next_said() {
  printf '%s%s\n' "${NEXT:--}" "${NEXT_WHY:+ ($NEXT_WHY)}"
}

cmd_cluster_show() {
  local fp applied
  cim_require_yq
  cim_site
  [[ -f "$SITE_CLUSTER" ]] || anfs_die "$SITE_NAME declares no cluster ($(anfs_display "$SITE_CLUSTER"))"
  cim_entry_stage cluster cluster
  fp="$(cim_cluster_fp)"
  cim_cluster_applied_members
  applied="$REPLY"
  if anfs_json_on; then
    anfs_result site "$SITE_NAME" status "$STATUS" next "$NEXT" reason "$NEXT_WHY" detail "$DETAIL" \
      definition "$SITE_CLUSTER" members "$(cim_cluster_members | paste -sd' ')" applied_members "$applied" \
      fingerprint "$fp" record "$(cim_record_file cluster cluster)" \
      playbook "$(cim_playbook_line cluster) -e cluster_file=$(anfs_display "$SITE_CLUSTER")"
    return 0
  fi
  printf '%-12s %s\n' status "$STATUS ($DETAIL)" next "$(cim_next_said)" \
    definition "$(anfs_display "$SITE_CLUSTER")" members "$(cim_cluster_members | paste -sd' ')" \
    applied "${applied:--}" fingerprint "$fp (cluster.yml, and each member's entry in hosts.yml)"
  printf '\nRecord (%s):\n' "$(anfs_display "$(cim_record_file cluster cluster)")"
  cim_show_record cluster cluster
  printf '\nBy hand:\n  %s -e cluster_file=%s\n' "$(cim_playbook_line cluster)" "$(anfs_display "$SITE_CLUSTER")"
}

# A network or service entry in full: its STATUS and NEXT, what its fingerprint is made from,
# its record, its run directory, its last run's log and the command to run it by hand
cim_show_entry() {
  local layer="$1" name="$2" log="" outputs=""
  cim_require_yq
  cim_site
  cim_layer_names "$layer" "$name"
  cim_entry_stage "$layer" "$name"
  # shellcheck disable=SC2012 # the newest by time; cim's own log names
  [[ "$STATUS" == invalid ]] || log="$(ls -1t "$SITE_LOGS"/runs/*-"$layer-$name"-{plan,apply,apply-*,destroy,plan-destroy}.log 2>/dev/null | head -1 || true)"
  if anfs_json_on; then
    [[ "$STATUS" == invalid ]] || cim_record_get "$layer" "$name" applied
    [[ "$STATUS" == invalid || -z "$REPLY" ]] || outputs="$(cim_tofu_outputs)"
    anfs_result entry "$name" layer "$layer" site "$SITE_NAME" kind "$(cim_entry_kind "$layer" "$name")" status "$STATUS" next "$NEXT" \
      reason "$NEXT_WHY" detail "$DETAIL" definition "$(cim_layer_file "$layer")" \
      dir "${WD:-}" fingerprint "${FP:-}" log "$log" outputs "${outputs:-}"
    return 0
  fi
  printf '%-11s %s\n' entry "$name" kind "$(cim_entry_kind "$layer" "$name")" status "$STATUS ($DETAIL)" \
    next "$(cim_next_said)" definition "$(anfs_display "$(cim_layer_file "$layer")") ($name)"
  [[ "$STATUS" != invalid ]] || return 0
  printf '%-11s %s\n' kind_dir "$(anfs_display "$(cim_kind_dir "$KIND")")" run "$(anfs_display "$WD")" \
    backend "$BACKEND" fingerprint "$FP (its entry, the site's facts, its kind's files)" log "${log:+$(anfs_display "$log")}"
  printf '\nRecord (%s):\n' "$(anfs_display "$(cim_record_file "$layer" "$name")")"
  cim_show_record "$layer" "$name"
  echo
  echo "By hand (where fnox sets CIM_PROXMOX_API_TOKEN):"
  cim_tofu_cmd
  echo "  PROXMOX_VE_API_TOKEN=\$CIM_PROXMOX_API_TOKEN ${TOFU[*]} -chdir=$(anfs_display "$WD") plan"
}

# Destroy a network or service entry, confirmed by typing its name
cim_destroy_entry() {
  local layer="$1" name="$2" answer label
  cim_require_yq
  cim_site
  cim_layer_names "$layer" "$name"
  label="$(cim_entry_label "$layer" "$name")"
  cim_entry_problem "$layer" "$name"
  [[ -z "$REPLY" ]] || anfs_die "$REPLY"
  cim_tofu_render "$layer" "$name"
  cim_tofu_require_token
  cim_agent_start
  cim_tofu_init "$layer" "$name"
  cim_tofu_run "$layer" "$name" plan-destroy plan -destroy -input=false -out=tfplan || { rm -f "$WD/tfplan" "$WD/tfplan.fp"; return 1; }
  rm -f "$WD/tfplan.fp"
  if [[ ! -t 0 ]]; then
    rm -f "$WD/tfplan"
    anfs_fail 77 "destroying $label is confirmed by typing its name, which needs a terminal"
  fi
  read -r -p "This removes everything $label made, above. Type $name to go on: " answer
  [[ "$answer" == "$name" ]] || { echo "cim: nothing done" >&2; rm -f "$WD/tfplan"; exit 1; }
  cim_tofu_run "$layer" "$name" destroy apply -input=false tfplan || { rm -f "$WD/tfplan"; cim_record_apply "$layer" "$name" failed; return 1; }
  rm -f "$WD/tfplan" "$WD/lan_hosts.yml"
  cim_record_forget "$layer" "$name"
  echo "$label: destroyed; its entry stays ($(cim_layer_cmd "$layer" apply "$name") makes it again)" >&2
}

# --- The nouns: cluster, network, service ------------------------------------------------------

# Completion: a network's or the services' entries, for the command being completed (cli.sh's
# _cli_complete has it in its local name: "network apply", "service show")
complete_entry() {
  local layer=network
  # shellcheck disable=SC2154 # name: _cli_complete's, the command being completed
  [[ "${name:-}" != service* ]] || layer=services
  cim_site 2>/dev/null || return 0
  cim_entry_names "$layer" 2>/dev/null || true
}

cmd_cluster_plan() { cim_noun_plan cluster; }
cmd_cluster_apply() { cim_noun_apply cluster; }
cmd_cluster_verify() { cim_noun_verify cluster; }

cmd_network_list() { cim_entries_list network; }
cmd_network_show() { cim_show_entry network "$1"; }
cmd_network_plan() { cim_noun_plan network "$@"; }
cmd_network_apply() { cim_noun_apply network "$@"; }
cmd_network_verify() { cim_noun_verify network "$@"; }
cmd_network_destroy() { cim_destroy_entry network "$1"; }

cmd_service_list() { cim_entries_list services; }
cmd_service_show() { cim_show_entry services "$1"; }
cmd_service_plan() { cim_noun_plan services "$@"; }
cmd_service_apply() { cim_noun_apply services "$@"; }
cmd_service_verify() { cim_noun_verify services "$@"; }
cmd_service_destroy() { cim_destroy_entry services "$1"; }

# --- Kinds ---------------------------------------------------------------------------------

cmd_kinds() {
  local k rows=""
  while IFS= read -r k; do
    rows+="$(anfs_row "$k" "$(cim_kind_description "$k")" "$(cim_kind_dir "$k")")"$'\n'
  done < <(cim_kinds)
  printf '%s' "$rows" | anfs_table
}
