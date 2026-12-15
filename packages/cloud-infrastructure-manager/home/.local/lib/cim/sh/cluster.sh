# cim: the cluster, the cluster layer's one entry (cim cluster), declared in
# cluster.yml: its members (hosts), its corosync links, its qdevice, its storage. Its fingerprint
# is cluster.yml and each member's entry in hosts.yml; its record (layers.sh) keeps the members
# its last apply made, so taking one out is a plan line, never a side effect. Sourced by cim.sh;
# functions only.

# The members cluster.yml declares, one per line
# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
cim_cluster_members() {
  [[ -f "$SITE_CLUSTER" ]] || return 0
  yq -r '(.members // [])[]' "$SITE_CLUSTER" 2>/dev/null || true
}

# The cluster's fingerprint: cluster.yml as data (not its comments), and each member's entry
cim_cluster_fp() {
  local m
  { yq -o=json -I=0 '.' "$SITE_CLUSTER" 2>/dev/null || cat "$SITE_CLUSTER"
    while IFS= read -r m; do
      [[ -n "$m" ]] || continue
      printf '%s %s\n' "$m" "$(cim_host_entry_fp "$m" 2>/dev/null)"
    done < <(cim_cluster_members)
  } | sha256sum | cut -c1-16
}

# The members the last apply made, space-separated ("" when never applied)
cim_cluster_applied_members() {
  cim_record_get cluster cluster members
  REPLY="${REPLY#* }"
  [[ "$REPLY" != "-" ]] || REPLY=""
}

# What a plan of the cluster says, as cim decides it before any play: PLAN_LINES ("<sign>
# cluster cluster <what>", + create, ~ change, - destroy) and the counts PLAN_ADD PLAN_CHANGE
# PLAN_DESTROY. A member gone from cluster.yml is a - line: apply asks.
cim_cluster_plan() {
  local m have now fp
  PLAN_LINES=() PLAN_ADD=0 PLAN_CHANGE=0 PLAN_DESTROY=0
  now=" $(cim_cluster_members | paste -sd' ') "
  cim_record_get cluster cluster applied
  if [[ -z "$REPLY" ]]; then
    PLAN_LINES+=("+ cluster cluster the cluster:$(cim_cluster_members | sed 's/^/ /' | paste -sd',')")
    PLAN_ADD=1
    return 0
  fi
  read -r _ fp <<< "$REPLY"
  cim_cluster_applied_members
  have=" $REPLY "
  for m in $have; do
    [[ "$now" == *" $m "* ]] && continue
    PLAN_LINES+=("- cluster cluster remove $m from the cluster")
    PLAN_DESTROY=$((PLAN_DESTROY + 1))
  done
  for m in $now; do
    [[ "$have" == *" $m "* ]] && continue
    PLAN_LINES+=("~ cluster cluster add $m to the cluster")
    PLAN_CHANGE=$((PLAN_CHANGE + 1))
  done
  if (( PLAN_DESTROY + PLAN_CHANGE == 0 )) && [[ "$fp" != "$(cim_cluster_fp)" ]]; then
    PLAN_LINES+=("~ cluster cluster cluster.yml, or a member's entry, changed")
    PLAN_CHANGE=1
  fi
}
