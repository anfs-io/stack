# cim: the layers, their entries and what cim records of each, the names that pick entries on
# the command line, and the gate between them. Sourced by cim.sh; functions only.
#
# A site converges in layers, in order, each declared in one file, each its own noun on the
# command line:
#
#   hosts     inventory/hosts.yml   one entry per host (a device enrolled)    cim host
#   cluster   cluster.yml           one entry, cluster itself                 cim cluster
#   network   network.yml           one entry per top-level key, its kind     cim network
#   services  services.yml          one entry per top-level key, its kind     cim service
#
# A noun's plan, apply and test take its entries' names (cim host apply node2 node3; none is
# every entry); cim plan, apply and test take none: every layer, in order.
#
# Every entry has a record, $SITE_STATE/entries/<layer>/<name>.state: one line per fact,
# "<fact> <epoch> <detail>", the newest of each fact only:
#
#   enrolled <epoch> <fp>         hosts: first contact passed (cim device enroll); a passing
#                                 enroll starts the record afresh
#   applied  <epoch> <fp>         the last apply passed, made from <fp> (the entry's fingerprint)
#   failed   <epoch> <run>...     the runs whose last one failed: apply, verify, update
#   verified <epoch> -            the last verify passed (an apply of hosts ends with its checks)
#   updated  <epoch> -            hosts: the last update passed (cim host update)
#   members  <epoch> <host>...    cluster: the members its last apply made
#
# Its STATUS (cim.md §4) follows from the record and its fingerprint now; NEXT is the command
# that takes it on, in full (cim_layer_cmd):
#
#   enrolled  a host no apply has passed on since its enroll      NEXT cim host apply <host>
#   pending   a cluster, network or service entry never applied   NEXT cim <noun> apply <entry>
#   ok        the last apply passed, fingerprint unchanged,       NEXT -
#             no run failed since
#   changed   its entry, the site's facts or its kind changed     NEXT cim <noun> plan <entry>
#   failed    its last apply or verify failed                     NEXT cim <noun> apply <entry>
#             (a host whose last update failed alone:             NEXT cim host update <host>)
#   missing   a host not on the LAN                               NEXT cim device discover
#   blocked   the layer below is not ok                           NEXT - (the layer below's)
#   invalid   a network or service entry cim cannot make          NEXT cim validate site <site>
#
# The gate: a layer is applied only while every entry of the layer below is ok by its record
# (cim_gate). It runs no check (that is test); an empty layer below blocks too, but for an
# empty network under the services, which stand on the cluster then (cim_layer_below).

# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
CIM_LAYERS="hosts cluster network services"

# The layer below <layer>, into REPLY ("" for hosts: devices do not gate). The services stand on
# the network, or on the cluster when the network declares nothing (a site with no router of
# cim's, such as a lab whose NAS is its first service): an empty network is passed over, never
# an empty cluster.
cim_layer_below() {
  case "$1" in
    hosts) REPLY="" ;;
    cluster) REPLY=hosts ;;
    network) REPLY=cluster ;;
    services)
      REPLY=network
      cim_entries_problem network
      [[ -n "$REPLY" || -n "$(cim_entry_names network)" ]] && REPLY=network || REPLY=cluster ;;
  esac
}

# The file that declares <layer>
cim_layer_file() {
  case "$1" in
    hosts) printf '%s\n' "$SITE_INV/hosts.yml" ;;
    cluster) printf '%s\n' "$SITE_CLUSTER" ;;
    network) printf '%s\n' "$SITE_NETWORK" ;;
    services) printf '%s\n' "$SITE_SERVICES" ;;
  esac
}

# The noun a layer is on the command line: host, cluster, network, service
cim_layer_noun() {
  case "$1" in
    hosts) REPLY=host ;;
    services) REPLY=service ;;
    *) REPLY="$1" ;;
  esac
  printf '%s\n' "$REPLY"
}

# The command that runs <verb> for an entry of <layer>: cim host apply node2, cim cluster plan
cim_layer_cmd() {
  local noun
  noun="$(cim_layer_noun "$1")"
  if [[ "$1" == cluster ]]; then printf 'cim cluster %s\n' "$2"
  else printf 'cim %s %s %s\n' "$noun" "$2" "$3"
  fi
}

# An entry for a person: "host node2", "cluster", "network router", "service telemetry"
cim_entry_label() {
  if [[ "$1" == cluster ]]; then echo cluster; else echo "$(cim_layer_noun "$1") $2"; fi
}

# --- One run at a time, and what it tells the bus ---------------------------------------------

# One cim run at a time changes a site: its records, its run directories' plans (tfplan), its
# discovery, hosts.yml. The lock is lib/anfs/record.sh's ($SITE_STATE/run.lock: a mkdir, broken
# when its holder is gone; a child of the holder, a play's callback, passes), released when the
# run ends; another run is 75. A plan takes it too: it keeps the plan apply uses (in the cache).
# Reads (status, list, show) take none, and write nothing: an entry's fingerprint is made in
# memory, its run directory left to the runs that hold the lock. A tool without record.sh
# (a library user with an older core) runs unlocked.
cim_site_lock() {
  declare -F anfs_record_lock >/dev/null || return 0
  [[ -z "${CIM_LOCKED:-}" ]] || return 0
  mkdir -p "$SITE_STATE"
  if ! anfs_record_lock "$SITE_STATE/run.lock"; then
    anfs_fail 75 "another cim run is changing $SITE_NAME (pid $(cat "$SITE_STATE/run.lock/pid" 2>/dev/null || echo "?"), $(anfs_display "$SITE_STATE/run.lock")): run this again once it is done"
  fi
  CIM_LOCKED="$SITE_STATE/run.lock"
  if declare -F anfs_on_exit >/dev/null; then anfs_on_exit 'anfs_record_unlock "$CIM_LOCKED"'
  else trap 'anfs_record_unlock "$CIM_LOCKED"' EXIT
  fi
}

# An event (lib/anfs/events.sh): io.anfs.site.<verb>, about <layer>'s <entry> (none: the layer),
# subject <site>/<layer>[/<entry>], data site, layer, entry, cim's version and <key=value>s; into
# the space the site's directory is in, else the host's. Never fails the run.
#   site.applied   an entry's apply passed (fingerprint)
#   site.failed    an entry's apply failed (step: apply)
#   site.blocked   the gate refused a layer (below: the layer below; blocked_by: its entries)
# Usage: cim_event <verb> <layer> <entry|""> [key=value...]
cim_event() {
  local verb="$1" layer="$2" entry="$3"
  shift 3
  declare -F anfs_event_log >/dev/null || return 0
  anfs_event_log --at "$SITE_DIR" "site.$verb" "$SITE_NAME/$layer${entry:+/$entry}" \
    site="$SITE_NAME" layer="$layer" ${entry:+entry="$entry"} version="${CIM_VERSION:-}" "$@" >/dev/null || true
}

# --- Records -------------------------------------------------------------------------------

cim_record_file() {
  printf '%s\n' "$SITE_STATE/entries/$1/$2.state"
}

# A recorded fact: "<epoch> <detail>" into REPLY, "" when none. Usage: cim_record_get <layer> <name> <fact>
cim_record_get() {
  local f
  f="$(cim_record_file "$1" "$2")"
  REPLY=""
  [[ -f "$f" ]] || return 0
  REPLY="$(awk -v k="$3" '$1 == k { $1 = ""; sub(/^ /, ""); print }' "$f" | tail -n1)"
}

# Set (with a detail) or clear (no detail) a fact. Usage: cim_record_put <layer> <name> <fact> [detail]
cim_record_put() {
  local fact="$3" detail="${4:-}" f tmp
  f="$(cim_record_file "$1" "$2")"
  mkdir -p "${f%/*}"
  tmp="$(mktemp "$f.XXXXXX")"
  { [[ ! -f "$f" ]] || awk -v k="$fact" '$1 != k' "$f"
    [[ -z "$detail" ]] || printf '%s %s %s\n' "$fact" "$(date +%s)" "$detail"
  } > "$tmp"
  mv "$tmp" "$f"
}

# The runs a record says failed last ("" none), into REPLY, in precedence order: apply, verify, update
cim_record_failed() {
  local r out=""
  cim_record_get "$1" "$2" failed
  for r in apply verify update; do [[ " ${REPLY#* } " != *" $r "* ]] || out+="${out:+ }$r"; done
  REPLY="$out"
}

# Add runs to or drop them from the failed fact. Usage: cim_record_failed_set <layer> <name> add|drop <run>...
cim_record_failed_set() {
  local layer="$1" name="$2" op="$3" r now
  shift 3
  cim_record_failed "$layer" "$name"
  now=" $REPLY "
  for r in "$@"; do
    now="${now// $r / }"
    [[ "$op" != add ]] || now+="$r "
  done
  now="$(xargs <<< "$now")"
  # the order of precedence, whatever the order they came in
  local out=""
  for r in apply verify update; do [[ " $now " != *" $r "* ]] || out+="${out:+ }$r"; done
  cim_record_put "$layer" "$name" failed "$out"
}

# An apply's result: a pass clears a failed apply and verify (an apply ends with the checks).
# Usage: cim_record_apply <layer> <name> passed|failed [fp]
cim_record_apply() {
  if [[ "$3" == passed ]]; then
    cim_record_failed_set "$1" "$2" drop apply verify
    cim_record_put "$1" "$2" applied "$4"
    cim_event applied "$1" "$2" fingerprint="${4:-}"
  else
    cim_record_failed_set "$1" "$2" add apply
    cim_event failed "$1" "$2" step=apply
  fi
}

# A verify's result: a pass clears a failed verify, never a failed apply.
# Usage: cim_record_verify <layer> <name> passed|failed
cim_record_verify() {
  if [[ "$3" == passed ]]; then
    cim_record_put "$1" "$2" verified "-"
    cim_record_failed_set "$1" "$2" drop verify
  else
    cim_record_failed_set "$1" "$2" add verify
  fi
}

# An update's result (hosts): a pass clears a failed update alone. Usage: cim_record_update <host> passed|failed
cim_record_update() {
  if [[ "$2" == passed ]]; then
    cim_record_put hosts "$1" updated "-"
    cim_record_failed_set hosts "$1" drop update
  else
    cim_record_failed_set hosts "$1" add update
  fi
}

# Forget an entry's record (a destroyed entry, a removed host, a host enrolled afresh)
cim_record_forget() {
  rm -f "$(cim_record_file "$1" "$2")"
}

# The STATUS a record gives an entry whose fingerprint now is <fp>: STATUS (enrolled for a
# host, pending for the others; failed, changed, ok), DETAIL for a person, and FAILED_RUNS (the
# runs that failed last: apply, verify, update). Usage: cim_record_stage <layer> <name> <fp>
cim_record_stage() {
  local applied failed at fp_applied at_failed
  cim_record_get "$1" "$2" applied; applied="$REPLY"
  cim_record_get "$1" "$2" failed; failed="$REPLY"
  read -r at fp_applied <<< "$applied"
  at_failed="${failed%% *}"
  cim_record_failed "$1" "$2"
  FAILED_RUNS="$REPLY"
  if [[ -n "$FAILED_RUNS" ]]; then
    STATUS=failed DETAIL="its last ${FAILED_RUNS// / and } failed ($(cim_age_of "$at_failed") ago)"
  elif [[ -z "$applied" && "$1" == hosts ]]; then
    STATUS=enrolled DETAIL="enrolled; no apply has passed since"
  elif [[ -z "$applied" ]]; then
    STATUS=pending DETAIL="never applied"
  elif [[ "$fp_applied" != "$3" ]]; then
    STATUS=changed DETAIL="what it is made from changed since its last apply"
  else
    STATUS=ok DETAIL="as declared since $(date -d "@$at" '+%F %H:%M' 2>/dev/null || echo "$at")"
  fi
}

# --- Entries ---------------------------------------------------------------------------------

# The entries of <layer>, one name per line, in their file's order
cim_layer_entries() {
  case "$1" in
    hosts) cim_hosts_enrolled_names ;;
    cluster) [[ ! -f "$SITE_CLUSTER" ]] || echo cluster ;;
    network|services) cim_entry_names "$1" ;;
  esac
}

# An entry's STATUS, NEXT (the command that takes it on, or -), NEXT_WHY (why, for a person; ""
# when it says itself) and DETAIL by its record alone (the gate's view: no probe, no discovery).
# Usage: cim_entry_stage <layer> <name>
cim_entry_stage() {
  local layer="$1" name="$2"
  NEXT="" NEXT_WHY=""
  case "$layer" in
    hosts) cim_record_stage hosts "$name" "$(cim_host_fp "$name")" ;;
    cluster) cim_record_stage cluster cluster "$(cim_cluster_fp)" ;;
    network|services)
      cim_entry_problem "$layer" "$name"
      if [[ -n "$REPLY" ]]; then
        STATUS=invalid DETAIL="$REPLY" NEXT="$(cim_validate_site_cmd)" NEXT_WHY="$REPLY" FAILED_RUNS=""
        return 0
      fi
      # a read: the fingerprint alone, its run directory left as it is (an apply may hold it)
      cim_entry_render "$layer" "$name" -
      cim_record_stage "$layer" "$name" "$FP" ;;
  esac
  case "$STATUS" in
    enrolled|pending) NEXT="$(cim_layer_cmd "$layer" apply "$name")" ;;
    failed)
      if [[ "$FAILED_RUNS" == update ]]; then NEXT="$(cim_layer_cmd "$layer" update "$name")"
      else NEXT="$(cim_layer_cmd "$layer" apply "$name")"
      fi
      NEXT_WHY="$DETAIL" ;;
    changed) NEXT="$(cim_layer_cmd "$layer" plan "$name")" NEXT_WHY="$DETAIL" ;;
  esac
}

# --- Names on the command line -------------------------------------------------------------

# The entries of <layer> a noun's command names: NAMES, every entry when none is given, else
# those, each checked (an unknown one is 64, listing what exists). A layer's file that does not
# read is said now, not taken for an empty layer. Usage: cim_layer_names <layer> [name...]
NAMES=()
cim_layer_names() {
  local layer="$1" name l known noun
  shift
  if [[ "$layer" == network || "$layer" == services ]]; then
    cim_entries_problem "$layer"
    [[ -z "$REPLY" ]] || anfs_die_next "$(cim_validate_site_cmd)" "$(anfs_display "$(cim_layer_file "$layer")"): $REPLY"
  fi
  l="$(cim_layer_entries "$layer")"
  if (( $# == 0 )); then
    mapfile -t NAMES < <(sed '/^$/d' <<< "$l")
    return 0
  fi
  NAMES=()
  noun="$(cim_layer_noun "$layer")"
  known="$(sed '/^$/d' <<< "$l" | paste -sd' ')"
  for name in "$@"; do
    if ! grep -qxF -- "$name" <<< "$l"; then
      if [[ "$layer" == hosts ]] && cim_hosts_declared "$name"; then
        cli_usage_err "$name is not a host yet (cim device show $name has its next step); the hosts: ${known:-none}"
      fi
      cli_usage_err "$SITE_NAME has no $noun $name; its ${noun}s: ${known:-none ($(anfs_display "$(cim_layer_file "$layer")"))}"
    fi
    [[ " ${NAMES[*]} " == *" $name "* ]] || NAMES+=("$name")
  done
}

# --- The gate --------------------------------------------------------------------------------

# Whether every entry of <layer> is ok by its record: true, or false with GATE_BLOCKERS (one line
# each: "<entry> <status>: <next command>"). An empty layer is not ok: there is nothing to
# stand on.
cim_layer_ok() {
  local layer="$1" name n=0
  GATE_BLOCKERS=""
  if [[ "$layer" == network || "$layer" == services ]]; then
    cim_entries_problem "$layer"
    if [[ -n "$REPLY" ]]; then GATE_BLOCKERS="$(anfs_display "$(cim_layer_file "$layer")") does not read: $REPLY: $(cim_validate_site_cmd)"$'\n'; return 1; fi
  fi
  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    n=$((n + 1))
    cim_entry_stage "$layer" "$name"
    [[ "$STATUS" != ok ]] || continue
    GATE_BLOCKERS+="$(cim_entry_label "$layer" "$name") $STATUS: $NEXT"$'\n'
  done < <(cim_layer_entries "$layer")
  if (( n == 0 )); then
    if [[ "$layer" == hosts ]]; then GATE_BLOCKERS="no hosts yet: enroll the devices first (cim device list)"$'\n'
    else GATE_BLOCKERS="$layer: nothing declared ($(anfs_display "$(cim_layer_file "$layer")"))"$'\n'
    fi
  fi
  [[ -z "$GATE_BLOCKERS" ]]
}

# The gate before applying <layer>: the layer below ok, or exit 75 with what blocks it
cim_gate() {
  local below line
  cim_layer_below "$1"
  below="$REPLY"
  [[ -n "$below" ]] || return 0
  cim_layer_ok "$below" && return 0
  cim_event blocked "$1" "" below="$below" \
    blocked_by="$(sed '/^$/d; s/:.*//' <<< "$GATE_BLOCKERS" | paste -sd, - | sed 's/,/, /g')"
  {
    echo "$1 is not applied: $below, below it, is not all ok (by the records; cim $(cim_layer_noun "$below") test checks):"
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      printf '  %s\n' "$line"
    done <<< "$GATE_BLOCKERS"
  } >&2
  anfs_fail 75 "fix $below first; there is no override"
}
