# cim's declarative commands: plan, apply and test of a layer, for its noun (cim host apply
# node2, cim cluster plan, cim network apply router, cim service test) and for the whole site
# (cim plan, apply, test: every layer, in order); an entry's show and destroy; kinds. Sourced
# by bin/cim only (not cim.sh); functions only.
#
# What runs for each layer:
#   hosts     plan: site.yml --check --diff -l <hosts> (approximate); apply: site.yml -l
#             <hosts> (it ends with the hosts' checks); test: host-verify.yml -l <hosts>
#   cluster   plan: the members against the last apply's, and cluster.yml --check --diff;
#             apply: cluster.yml; test: verify.yml (here, read-only, no key)
#   network,  per entry, its run directory (tofu.sh): plan: plan -out (kept); apply: that plan
#   services  while it is fresh, else a new one; test: the kind's verify.sh, when it has one.
#             A kind that is a playbook (play.sh): plan: its check run; apply: its run; test:
#             its run with cim_verify

# --- Plans -----------------------------------------------------------------------------------

# A plan's lines are PLAN_LINES, "<sign> <layer> <entry> <what>" (+ create, ~ change, -
# destroy), with the counts PLAN_ADD PLAN_CHANGE PLAN_DESTROY
cim_plan_begin() {
  PLAN_LINES=() PLAN_ADD=0 PLAN_CHANGE=0 PLAN_DESTROY=0 APPROXIMATE=false PLAN_NOTES=()
}

# Say PLAN_LINES, aligned: "+ network router   1 to add, ..." (anfs_info: under an apply's
# --json each is a line of its own)
cim_plan_print() {
  local l sign layer entry what
  for l in ${PLAN_LINES[@]+"${PLAN_LINES[@]}"}; do
    read -r sign layer entry what <<< "$l"
    anfs_info "$(printf '%s %-20s %s' "$sign" "$(cim_entry_label "$layer" "$entry")" "$what")"
  done
}

# The plan, for a person (the lines, the counts, the notes) or --json
cim_plan_end() {
  local l sign layer entry what
  # --json: JSON Lines from the output helpers, an item per line ({"item":"network router",
  # "status":"create","detail":"1 to add, ..."}), the notes as warnings, the counts in the summary
  if anfs_json_on; then
    for l in ${PLAN_LINES[@]+"${PLAN_LINES[@]}"}; do
      read -r sign layer entry what <<< "$l"
      case "$sign" in +) sign=create ;; -) sign=destroy ;; *) sign=change ;; esac
      anfs_item "$(cim_entry_label "$layer" "$entry")" "$sign" "$what"
    done
    for l in ${PLAN_NOTES[@]+"${PLAN_NOTES[@]}"}; do anfs_warn "$l"; done
    anfs_summary "$(printf 'Plan: %d to create, %d to change, %d to destroy.%s' "$PLAN_ADD" "$PLAN_CHANGE" "$PLAN_DESTROY" \
      "$($APPROXIMATE && echo " (approximate)")")"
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

# A check run of site.yml for <hosts>: PLAN_LINES, one ~ line for each host it says would change,
# with the tasks that would
cim_plan_hosts() {
  local log host result changed tasks where rc=0
  cim_ansible_ready
  cim_discover_ensure
  log="$(cim_log_new "plan-hosts-$(cim_limit "$@" | tr , -)")"
  CIM_LOG="$log" CIM_QUIET=true CIM_CHECK=true CIM_BECOME="$(cim_hosts_backplane "$@" && echo true || echo false)" \
    cim_playbook site plan-hosts -l "$(cim_limit "$@")" || rc=$?
  while read -r host result changed; do
    [[ " $* " == *" $host "* ]] || continue
    if [[ "$result" != ok ]]; then
      # a plan's run is in its own log alone (the cache), an apply's in the host's log too
      if ${CIM_PLANNING:-false}; then where="its log: $(anfs_display "$log")"; else where="cim host log $host"; fi
      PLAN_LINES+=("~ hosts $host its check run failed: apply would find out (approximate; $where)")
      PLAN_CHANGE=$((PLAN_CHANGE + 1))
    elif (( changed > 0 )); then
      tasks="$(cim_changed_tasks "$log" "$host")"
      PLAN_LINES+=("~ hosts $host $changed task(s) would change (approximate)${tasks:+: $tasks}")
      PLAN_CHANGE=$((PLAN_CHANGE + 1))
    else
      cim_plan_hosts_unchanged "$host"
    fi
  done < <(cim_recap "$log")
  APPROXIMATE=true
  if (( rc != 0 )) && [[ -z "$(cim_recap "$log")" ]]; then
    cim_show_failure "$log"
    anfs_die "the check run of the hosts failed before it reached them"
  fi
  return 0
}

# A host whose check run found nothing to change is as its apply would leave it. When its record
# says changed (its last apply passed, made from another fingerprint: cim's plays upgraded, or a
# declaration that changes nothing on it), the layers above stay blocked until an apply records
# it with the fingerprint now: the plan says so and records nothing (a plan changes nothing).
cim_plan_hosts_unchanged() {
  local host="$1"
  cim_record_stage hosts "$host" "$(cim_host_fp "$host")"
  [[ "$STATUS" == changed ]] || return 0
  PLAN_NOTES+=("host $host: its plan found nothing to change, but its last apply was made from another fingerprint: cim host apply $host records it, changing nothing on it")
}

# The cluster's plan: a check run of cluster.yml, which looks at the members and leaves what runs
# (cim_cluster_plan_observed: an existing cluster that matches is no change, one that differs a
# ~ line per difference); without one (no check run, or a play that left nothing), the members
# against the last apply's (cim_cluster_plan), and a task the run says would change, with no line
# yet, a ~ line
cim_plan_cluster() {
  local log rc=0 changed=0 observed
  cim_cluster_problem
  [[ -z "$REPLY" ]] || anfs_die_next "$(cim_validate_site_cmd)" "$(anfs_display "$SITE_CLUSTER"): $REPLY"
  cim_ansible_ready
  cim_discover_ensure
  local -a lines=("${PLAN_LINES[@]+"${PLAN_LINES[@]}"}") notes=("${PLAN_NOTES[@]+"${PLAN_NOTES[@]}"}")
  local a=$PLAN_ADD c=$PLAN_CHANGE d=$PLAN_DESTROY
  observed="$(cim_cluster_observed_file)"
  rm -f "$observed" "$(cim_cluster_guests_file)" "$(cim_cluster_telemetry_file)" "$(cim_cluster_storage_file)" \
    "$(cim_cluster_token_plan_file)"
  if ${CIM_PLAN_RUN:-true}; then
    log="$(cim_log_new plan-cluster)"
    CIM_LOG="$log" CIM_QUIET=true CIM_CHECK=true cim_playbook cluster plan-cluster -e "cluster_file=$SITE_CLUSTER" || rc=$?
    changed="$(cim_recap "$log" | awk '{ n += $3 } END { print n + 0 }')"
    if (( rc != 0 )); then
      cim_show_failure "$log"
      anfs_die "the cluster's check run failed: cim cluster test says what is missing"
    fi
  fi
  PLAN_NOTES=()
  if [[ -f "$observed" ]]; then
    cim_cluster_plan_observed
  else
    cim_cluster_plan
    if (( changed > 0 )) && ! printf '%s\n' "${PLAN_LINES[@]+"${PLAN_LINES[@]}"}" | grep -q '^. cluster cluster '; then
      PLAN_LINES+=("~ cluster cluster $changed task(s) would change")
      PLAN_CHANGE=$((PLAN_CHANGE + 1))
    fi
  fi
  PLAN_LINES=("${lines[@]+"${lines[@]}"}" "${PLAN_LINES[@]+"${PLAN_LINES[@]}"}")
  PLAN_NOTES=("${notes[@]+"${notes[@]}"}" "${PLAN_NOTES[@]+"${PLAN_NOTES[@]}"}")
  PLAN_ADD=$((PLAN_ADD + a)) PLAN_CHANGE=$((PLAN_CHANGE + c)) PLAN_DESTROY=$((PLAN_DESTROY + d))
  APPROXIMATE=true
}

# A network or service entry's plan: made in its run directory in the site's cache (cim_scratch)
# and saved there, for apply; PLAN_LINES its line
cim_plan_entry() {
  local layer="$1" name="$2"
  cim_entry_problem "$layer" "$name"
  [[ -z "$REPLY" ]] || anfs_die_next "$(cim_validate_site_cmd)" "$REPLY"
  cim_entry_render "$layer" "$name" "$(cim_scratch)"
  if [[ "$ENGINE" == ansible ]]; then cim_play_plan "$layer" "$name"; return 0; fi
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
  # below is kept: cim_layer_ok sets REPLY too (the note named no layer)
  local below
  cim_layer_below "$layer"; below="$REPLY"
  if [[ -n "$below" ]] && ! cim_layer_ok "$below"; then
    PLAN_NOTES+=("$layer is blocked: $below, below it, is not all ok; apply would stop there (cim status)")
  fi
  case "$layer" in
    hosts) cim_plan_hosts "$@" ;;
    cluster) cim_plan_cluster ;;
    *) for name in "$@"; do cim_plan_entry "$layer" "$name"; done ;;
  esac
}

# A noun's plan: <layer>'s entries named, or all of them. It changes nothing in the site's state:
# its scratch, its logs and the plan apply uses go to the site's cache (CIM_PLANNING:
# cim_scratch); it takes the site's lock, for that plan. Usage: cim_noun_plan <layer> [name...]
cim_noun_plan() {
  local layer="$1"
  shift
  CIM_PLANNING=true
  cim_require_yq
  cim_site
  cim_site_lock
  cim_layer_names "$layer" "$@"
  cim_plan_begin
  cim_plan_layer "$layer" ${NAMES[@]+"${NAMES[@]}"}
  cim_plan_end
}

# The whole site's plan: every layer, in order; as a noun's, it changes nothing in the state
cmd_plan() {
  local layer
  CIM_PLANNING=true
  cim_require_yq
  cim_site
  cim_site_lock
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

# Apply the cluster: cluster.yml, recorded with its members. The play refuses a cluster that
# differs from cluster.yml (and never re-creates one), plan or no plan.
cim_apply_cluster() {
  local rc=0
  cim_cluster_problem
  [[ -z "$REPLY" ]] || anfs_die_next "$(cim_validate_site_cmd)" "$(anfs_display "$SITE_CLUSTER"): $REPLY"
  cim_ansible_ready
  cim_discover_ensure
  PLAN_LINES=() PLAN_ADD=0 PLAN_CHANGE=0 PLAN_DESTROY=0
  # the plan's check run, terminal or not: what it finds (a guest's job cim made and no longer
  # declares) can be a - line, which needs a terminal or -y
  if ! ${CLI_OPT[yes]:-false}; then
    cim_plan_cluster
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

# An entry of several members, one member at a time (the backups first, the master last: a
# configuration that does not come up shows on a member carrying no traffic, and stops the rest),
# applying nothing but the plan that was confirmed. The confirmed plan's changes (tfplan, `tofu
# show -json`) are what may be done. Each member gets a plan of its own (-target, saved), which
# may hold only changes the confirmed plan has; it is applied as saved, never -auto-approve, and
# its address waited for on ssh. Then a last plan of whatever is left, held to the same rule.
# A plan that holds a change the confirmed plan did not (the state moved since, a destroy no one
# saw) stops there with nothing of it applied: its members before it stay applied, and the entry
# is failed. Usage: cim_apply_members <layer> <name> <member>... (WD, the run directory)
cim_apply_members() {
  local layer="$1" name="$2" m ip out allowed mine extra
  shift 2
  allowed="$(cim_tofu_changes tfplan)" || { cim_apply_stop "$layer" "$name" "the confirmed plan does not read (tofu show -json tfplan)"; }
  for m in "$@" ""; do
    # a member's plan, then the rest's ("": what no member holds)
    if [[ -n "$m" ]]; then
      CIM_QUIET=true cim_tofu_run "$layer" "$name" "plan-$m" plan -input=false -out=tfplan.step \
        -target="module.entry.module.member[\"$m\"]" \
        || cim_apply_stop "$layer" "$name" "the plan of $m failed: $(anfs_display "$LAST_LOG")"
    else
      CIM_QUIET=true cim_tofu_run "$layer" "$name" plan-rest plan -input=false -out=tfplan.step \
        || cim_apply_stop "$layer" "$name" "the plan of the rest failed: $(anfs_display "$LAST_LOG")"
    fi
    mine="$(cim_tofu_changes tfplan.step)" || cim_apply_stop "$layer" "$name" "the plan of ${m:-the rest} does not read"
    extra="$(comm -23 <(sed '/^$/d' <<< "$mine" | LC_ALL=C sort) <(sed '/^$/d' <<< "$allowed" | LC_ALL=C sort))"
    if [[ -n "$extra" ]]; then
      cim_apply_stop "$layer" "$name" "the plan of ${m:-the rest} holds what the confirmed plan did not, so nothing of it was applied: $(paste -sd';' <<< "$extra" | sed 's/;/; /g') ($(cim_layer_cmd "$layer" plan "$name") shows the plan now)"
    fi
    if [[ -z "$mine" ]]; then
      [[ -z "$m" ]] || anfs_item "$m" unchanged "nothing of it in the plan"
      continue
    fi
    cim_tofu_run "$layer" "$name" "apply-${m:-rest}" apply -input=false tfplan.step \
      || cim_apply_stop "$layer" "$name" "${m:-the rest} failed$([[ -z "$m" ]] || echo "; the members after it are untouched"): $(anfs_display "$LAST_LOG")"
    allowed="$(comm -23 <(sed '/^$/d' <<< "$allowed" | LC_ALL=C sort) <(sed '/^$/d' <<< "$mine" | LC_ALL=C sort))"
    [[ -n "$m" ]] || continue
    out="$(cim_tofu_outputs)"
    ip="$(M="$m" yq -p=json -oy -r '.members[strenv(M)].address // ""' <<< "$out" 2>/dev/null || true)"
    if [[ -n "$ip" ]] && ! cim_tofu_wait_ssh "$ip"; then
      cim_apply_stop "$layer" "$name" "$m ($ip) does not answer on ssh after its rebuild; the members after it are untouched (its console: VM $(M="$m" yq -p=json -oy -r '.members[strenv(M)].vm_id' <<< "$out") in the Proxmox UI)"
    fi
    anfs_item "$m" applied "${ip:+at $ip}"
  done
  rm -f "$WD/tfplan.step"
}

# Stop a member's apply: the entry failed, its plans gone, the reason said
cim_apply_stop() {
  cim_record_apply "$1" "$2" failed
  cim_tofu_plan_drop "$1" "$2"
  anfs_die "$(cim_entry_label "$1" "$2"): $3"
}

# Apply a network or service entry: its fresh plan, else a new one, confirmed, then applied as
# saved; an entry of several members one member at a time (cim_apply_members)
cim_apply_entry() {
  local layer="$1" name="$2" fresh=false rc=0 label
  local -a members=()
  label="$(cim_entry_label "$layer" "$name")"
  cim_entry_problem "$layer" "$name"
  [[ -z "$REPLY" ]] || anfs_die_next "$(cim_validate_site_cmd)" "$REPLY"
  cim_entry_render "$layer" "$name"
  if [[ "$ENGINE" == ansible ]]; then cim_play_apply "$layer" "$name"; return 0; fi
  cim_tofu_require_token
  cim_tofu_warn_local
  cim_agent_start
  cim_tofu_init "$layer" "$name"
  PLAN_LINES=() PLAN_ADD=0 PLAN_CHANGE=0 PLAN_DESTROY=0
  if cim_tofu_plan_fresh "$(cim_tofu_plan_dir "$layer" "$name")"; then
    # the plan cim plan kept is applied where it was made (the same backend, so the same state)
    fresh=true
    WD="$(cim_tofu_plan_dir "$layer" "$name")"
    anfs_note "$label: the plan $(cim_layer_cmd "$layer" plan "$name") saved, made from what it is made of now"
  else
    cim_tofu_plan "$layer" "$name" || { cim_record_apply "$layer" "$name" failed; cim_show_failure "$LAST_LOG"; anfs_die "the plan of $label failed"; }
  fi
  cim_tofu_plan_line "$layer" "$name"
  cim_plan_print
  (( ${#PLAN_LINES[@]} > 0 )) || anfs_info "$label: no changes"
  cim_plan_confirm "$label" "$fresh"
  mapfile -t members < <(cim_entry_get "$layer" "$name" '.members // {} | keys | sort | reverse | .[]')
  if (( ${#members[@]} > 1 )); then
    cim_apply_members "$layer" "$name" "${members[@]}"
  else
    cim_tofu_run "$layer" "$name" apply apply -input=false tfplan || rc=$?
  fi
  cim_tofu_plan_drop "$layer" "$name"
  if (( rc != 0 )); then
    cim_record_apply "$layer" "$name" failed
    anfs_fail "$rc" "the apply of $label failed: $(anfs_display "$LAST_LOG")"
  fi
  cim_record_apply "$layer" "$name" passed "$FP"
  local agents_was
  agents_was="$(cim_lan_agents_json)"
  cim_lan_hosts_record "$(cim_tofu_outputs)"
  anfs_item "$label" applied "$FP"
  cim_next_telemetry_scrape "$agents_was"
  anfs_next "$(cim_layer_cmd "$layer" show "$name") --json  # what it publishes"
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
  cim_site_lock
  cim_layer_names "$layer" "$@"
  if (( ${#NAMES[@]} == 0 )); then
    if [[ "$layer" == hosts ]]; then anfs_info "no hosts yet, nothing to apply: enroll the devices first (cim device list)"
    else anfs_info "$layer: nothing declared, nothing to apply ($(anfs_display "$(cim_layer_file "$layer")"))"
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
  cim_site_lock
  for layer in $CIM_LAYERS; do
    cim_layer_names "$layer"
    (( ${#NAMES[@]} > 0 )) || continue
    cim_apply_layer "$layer" "${NAMES[@]}"
  done
}

# --- Test ------------------------------------------------------------------------------------

# Test a network or service entry: its kind's verify.sh (given the run directory, with the
# entry's outputs in it as outputs.json, and the site's agent: CIM_SSH_OPTS), recorded; a kind
# with none has no checks of its own: its last apply is the answer
cim_test_entry() {
  local layer="$1" name="$2" check rc=0 log label
  label="$(cim_entry_label "$layer" "$name")"
  cim_entry_problem "$layer" "$name"
  [[ -z "$REPLY" ]] || { anfs_item "$label" invalid "$REPLY"; return 1; }
  cim_entry_render "$layer" "$name"
  if [[ "$ENGINE" == ansible ]]; then cim_play_verify "$layer" "$name"; return; fi
  check="$(cim_kind_dir "$KIND")/verify.sh"
  if [[ -x "$check" ]]; then
    cim_agent_start
    export CIM_SSH_OPTS
    cim_tofu_outputs > "$WD/outputs.json"
    log="$(cim_log_new "verify-$layer-$name")"
    printf '$ %s %s\n' "$(anfs_display "$check")" "$(anfs_display "$WD")" >&2
    "$check" "$WD" 2>&1 | tee "$log" >&"$(cim_out_fd)" || rc=$?
    if (( rc == 0 )); then cim_record_verify "$layer" "$name" passed; anfs_item "$label" verified
    else cim_record_verify "$layer" "$name" failed; anfs_item "$label" failed "$(anfs_display "$log")"
    fi
    return "$rc"
  fi
  cim_record_stage "$layer" "$name" "$FP"
  anfs_item "$label" "$STATUS" "no checks of its own (a $KIND): $DETAIL"
  [[ "$STATUS" == ok ]]
}

# Test <layer>'s <names>: 0 when every check passed. The cluster's checks are the site's
# (verify.yml): they run with no cluster.yml too. Usage: cim_test_layer <layer> [name...]
cim_test_layer() {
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
      if [[ -n "$(cim_cluster_members)" ]]; then
        # a cluster: its members' checks too (quorum, the members, the links), through the key
        cim_cluster_problem
        [[ -z "$REPLY" ]] || anfs_die_next "$(cim_validate_site_cmd)" "$(anfs_display "$SITE_CLUSTER"): $REPLY"
        cim_ansible_ready
        cim_discover_ensure
        cim_playbook verify verify-cluster -e "cluster_file=$SITE_CLUSTER" || r=$?
        # and cim's API token authenticates, from here, as the OpenTofu layers use it
        cim_cluster_token_verify || r=1
      else
        # read-only and here: no key needed, so it runs on a site not bootstrapped yet too
        cim_ansible_require
        cim_discover_ensure
        CIM_LOCAL=true cim_playbook verify verify-cluster || r=$?
      fi
      if [[ -f "$SITE_CLUSTER" ]]; then
        if (( r == 0 )); then cim_record_verify cluster cluster passed; else cim_record_verify cluster cluster failed; fi
      fi ;;
    *)
      for name in "$@"; do cim_test_entry "$layer" "$name" || r=1; done ;;
  esac
  (( r == 0 ))
}

# A noun's test: <layer>'s entries named, or all of them. Usage: cim_noun_test <layer> [name...]
cim_noun_test() {
  local layer="$1"
  shift
  cim_require_yq
  cim_site
  cim_site_lock
  cim_layer_names "$layer" "$@"
  cim_test_layer "$layer" ${NAMES[@]+"${NAMES[@]}"}
}

# The whole site's checks: every layer, in order, each whatever the one before said
cmd_test() {
  local layer rc=0
  cim_require_yq
  cim_site
  cim_site_lock
  for layer in $CIM_LAYERS; do
    cim_layer_names "$layer"
    cim_test_layer "$layer" ${NAMES[@]+"${NAMES[@]}"} || rc=1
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
  [[ -z "$REPLY" ]] || anfs_die_next "$(cim_validate_site_cmd)" "$(anfs_display "$(cim_layer_file "$layer")"): $REPLY"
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
      "$([[ "$STATUS" == invalid ]] || cim_entry_dir "$layer" "$name")")"$'\n'
  done < <(cim_layer_entries "$layer")
  printf '%s' "$rows" | ANFS_TABLE_TONES="ok=32 pending=36 changed=33 failed=31 invalid=31" anfs_table
  [[ -n "$rows" ]] || anfs_json_on || anfs_list_completing \
    || anfs_warn "$layer: nothing declared ($(anfs_display "$(cim_layer_file "$layer")"))"
}

# The record's facts (enrolled, applied, verified, updated, failed, members), into a detail
# view's facts list: the text "applied 2 h ago: <fingerprint>", the JSON {fact, at (ISO 8601,
# UTC), detail}. Usage: cim_detail_record <layer> <name>
cim_detail_record() {
  local fact at detail
  anfs_field record "$(cim_record_file "$1" "$2")"
  for fact in enrolled applied verified updated failed members; do
    cim_record_get "$1" "$2" "$fact"
    [[ -n "$REPLY" ]] || continue
    at="${REPLY%% *}" detail=""
    [[ "$REPLY" != *" "* || "${REPLY#* }" == - ]] || detail="${REPLY#* }"
    anfs_entry --text "$fact $(cim_age_of "$at") ago${detail:+: $detail}" facts "$fact" "" \
      at="$(date -u -d "@$at" +%Y-%m-%dT%H:%M:%SZ)" detail="$detail"
  done
}

# A detail view's Next: the command, and why after it; - and why when there is no command
# (JSON: null). Usage: cim_detail_next <next> <why>
cim_detail_next() {
  if [[ -z "$1" && -n "$2" ]]; then anfs_field --text - next "" "$2"
  else anfs_field next "$1" "$2"
  fi
}

# The cluster in full: a detail view (lib/anfs/detail.sh)
cmd_cluster_show() {
  local fp applied
  cim_require_yq
  cim_site
  [[ -f "$SITE_CLUSTER" ]] || anfs_die "$SITE_NAME declares no cluster ($(anfs_display "$SITE_CLUSTER"))"
  cim_entry_stage cluster cluster
  fp="$(cim_cluster_fp)"
  cim_cluster_applied_members
  applied="$REPLY"
  anfs_field cluster cluster
  anfs_field site "$SITE_NAME"
  anfs_field name "$(cim_yq .name "$SITE_CLUSTER")"
  # shellcheck disable=SC2046 # one link a word
  anfs_items links $(cim_cluster_links)
  anfs_field status "$STATUS" "$DETAIL"
  anfs_field detail "$DETAIL"
  cim_detail_next "$NEXT" "$NEXT_WHY"
  anfs_field reason "$NEXT_WHY"
  anfs_field definition "$SITE_CLUSTER"
  anfs_field fingerprint "$fp" "cluster.yml, and each member's entry in hosts.yml"
  # shellcheck disable=SC2046 # one member a word
  anfs_items members $(cim_cluster_members)
  # shellcheck disable=SC2086 # one member a word
  anfs_items --label "Members its last apply made" applied_members $applied
  cim_detail_record cluster cluster
  anfs_field playbook "$(cim_playbook_line cluster) -e cluster_file=$(anfs_display "$SITE_CLUSTER")"
  anfs_detail
}

# A network or service entry in full: its STATUS and NEXT, what its fingerprint is made from,
# its record, its run directory, its last run's log and the command to run it by hand; a detail
# view (lib/anfs/detail.sh), its list's keys first
cim_show_entry() {
  local layer="$1" name="$2" log="" outputs="" applied="" hand
  cim_require_yq
  cim_site
  cim_layer_names "$layer" "$name"
  cim_entry_stage "$layer" "$name"
  # shellcheck disable=SC2012 # the newest by time; cim's own log names (a plan's in the cache)
  [[ "$STATUS" == invalid ]] || log="$(ls -1t "$SITE_LOGS"/runs/*-"$layer-$name"-{plan,apply,apply-*,destroy,plan-destroy}.log \
    "$SITE_CACHE"/logs/runs/*-"$layer-$name"-plan.log 2>/dev/null | sed -n 1p || true)"
  if [[ "$STATUS" != invalid ]]; then
    cim_record_get "$layer" "$name" applied
    if [[ -n "$REPLY" ]]; then
      applied="${REPLY%% *}"
      if anfs_json_on; then
        applied="$(date -u -d "@$applied" +%Y-%m-%dT%H:%M:%SZ)"
        outputs="$(cim_entry_outputs)"
      else
        applied="$(date -d "@$applied" '+%F %H:%M')"
      fi
    fi
  fi
  anfs_field entry "$name"
  anfs_field status "$STATUS" "$DETAIL"
  cim_detail_next "$NEXT" "$NEXT_WHY"
  anfs_field kind "$(cim_entry_kind "$layer" "$name")"
  anfs_field applied "$applied"
  anfs_field detail "$DETAIL"
  anfs_field dir "${WD:-}"
  anfs_field layer "$layer"
  anfs_field site "$SITE_NAME"
  anfs_field reason "$NEXT_WHY"
  anfs_field --text "$(anfs_display "$(cim_layer_file "$layer")") ($name)" definition "$(cim_layer_file "$layer")"
  if [[ "$STATUS" != invalid ]]; then
    anfs_field kind_dir "$(cim_kind_dir "$KIND")"
    anfs_field backend "$BACKEND"
    anfs_field fingerprint "$FP" "its entry, the site's facts, its kind's files"
    anfs_field log "$log"
    cim_detail_record "$layer" "$name"
    if [[ "$ENGINE" == ansible ]]; then
      anfs_block --label "By hand (add --check --diff for its plan)" by_hand "$(cim_play_line "$layer" "$name")"
    else
      cim_tofu_cmd
      # its run directory once an apply made it; before, the one a plan made, in the cache
      hand="$WD"
      [[ -f "$WD/main.tf" || ! -f "$(cim_tofu_plan_dir "$layer" "$name")/main.tf" ]] || hand="$(cim_tofu_plan_dir "$layer" "$name")"
      anfs_block --label "By hand (the token: CIM_PROXMOX_API_TOKEN, else cim's own)" by_hand \
        "PROXMOX_VE_API_TOKEN=\${CIM_PROXMOX_API_TOKEN:-\$(cat $(anfs_display "$(cim_cluster_token_file)"))} ${TOFU[*]} -chdir=$(anfs_display "$hand") plan"
    fi
    [[ -z "$outputs" ]] || anfs_block outputs "$outputs" --json
  fi
  anfs_detail
}

# Destroy a network or service entry, confirmed by typing its name
cim_destroy_entry() {
  local layer="$1" name="$2" answer label
  cim_require_yq
  cim_site
  cim_site_lock
  cim_layer_names "$layer" "$name"
  label="$(cim_entry_label "$layer" "$name")"
  cim_entry_problem "$layer" "$name"
  [[ -z "$REPLY" ]] || anfs_die_next "$(cim_validate_site_cmd)" "$REPLY"
  cim_entry_render "$layer" "$name"
  # a playbook's kind makes what holds data (a NAS's datasets): cim does not take it away
  [[ "$ENGINE" != ansible ]] \
    || anfs_die "$label is a $KIND: cim does not destroy what it made (it holds data); take it out of $(anfs_display "$(cim_layer_file "$layer")") and remove it by hand ($(anfs_display "$(cim_kind_dir "$KIND")")/README.md)"
  cim_tofu_require_token
  cim_agent_start
  cim_tofu_init "$layer" "$name"
  # a plan cim plan kept would not hold once the state moves
  cim_tofu_plan_drop "$layer" "$name"
  cim_tofu_run "$layer" "$name" plan-destroy plan -destroy -input=false -out=tfplan || { rm -f "$WD/tfplan" "$WD/tfplan.fp"; return 1; }
  rm -f "$WD/tfplan.fp"
  if [[ ! -t 0 ]]; then
    rm -f "$WD/tfplan"
    anfs_fail 77 "destroying $label is confirmed by typing its name, which needs a terminal"
  fi
  read -r -p "This removes everything $label made, above. Type $name to go on: " answer
  [[ "$answer" == "$name" ]] || { rm -f "$WD/tfplan"; anfs_die "not confirmed: nothing done"; }
  cim_tofu_run "$layer" "$name" destroy apply -input=false tfplan || { rm -f "$WD/tfplan"; cim_record_apply "$layer" "$name" failed; return 1; }
  rm -f "$WD/tfplan" "$WD/lan_hosts.yml"
  cim_record_forget "$layer" "$name"
  anfs_item "$label" destroyed "its entry stays"
  anfs_next "$(cim_layer_cmd "$layer" apply "$name")  # makes it again"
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
cmd_cluster_test() { cim_noun_test cluster; }

cmd_network_list() { cim_entries_list network; }
cmd_network_show() { cim_show_entry network "$1"; }
cmd_network_plan() { cim_noun_plan network "$@"; }
cmd_network_apply() { cim_noun_apply network "$@"; }
cmd_network_test() { cim_noun_test network "$@"; }
cmd_network_destroy() { cim_destroy_entry network "$1"; }

cmd_service_list() { cim_entries_list services; }
cmd_service_show() { cim_show_entry services "$1"; }
cmd_service_plan() { cim_noun_plan services "$@"; }
cmd_service_apply() { cim_noun_apply services "$@"; }
cmd_service_test() { cim_noun_test services "$@"; }
cmd_service_destroy() { cim_destroy_entry services "$1"; }

# --- Kinds ---------------------------------------------------------------------------------

cmd_kinds() {
  local k rows=""
  while IFS= read -r k; do
    rows+="$(anfs_row "$k" "$(cim_kind_description "$k")" "$(cim_kind_dir "$k")")"$'\n'
  done < <(cim_kinds)
  printf '%s' "$rows" | anfs_table
}
