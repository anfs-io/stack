# cim: the cluster, the cluster layer's one entry (cim cluster), declared in
# cluster.yml: its name, its members (hosts), its corosync links (the site's networks), its
# qdevice, the guests' storage replication and HA. Its fingerprint is cluster.yml and each member's entry in hosts.yml; its
# record (layers.sh) keeps the members its last apply made, so taking one out is a plan line,
# never a side effect. The plan's check run of cluster.yml looks at the members and leaves what
# runs in $SITE_STATE/cluster/observed.json (the cluster role's compare): with it, the plan is
# the cluster that runs against cluster.yml (an existing cluster that matches is no change: apply
# adopts it); without it (no check run), the members against the last apply's. Sourced by
# cim.sh; functions only.

# The members cluster.yml declares, one per line
# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
cim_cluster_members() {
  [[ -f "$SITE_CLUSTER" ]] || return 0
  yq -r '(.members // [])[]' "$SITE_CLUSTER" 2>/dev/null || true
}

# cluster.yml's links, in corosync's order (link0 first), one per line: compute when it names none
cim_cluster_links() {
  [[ -f "$SITE_CLUSTER" ]] || return 0
  yq -r '(.links // ["compute"])[]' "$SITE_CLUSTER" 2>/dev/null || true
}

# What is wrong with cluster.yml, into REPLY ("" when nothing): it reads, and once it names
# members, its name is one pvecm takes and its links are the site's networks, each once (storage
# only where group_vars/all.yml has a storage_cidr). The play checks the same before it runs.
cim_cluster_problem() {
  local name link n=0 seen=" "
  REPLY=""
  [[ -f "$SITE_CLUSTER" ]] || return 0
  yq '.' "$SITE_CLUSTER" >/dev/null 2>&1 || { REPLY="it does not read as YAML"; return 0; }
  [[ -n "$(cim_cluster_members)" ]] || return 0
  name="$(cim_yq .name "$SITE_CLUSTER")"
  if [[ ! "$name" =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,14}$ ]]; then
    REPLY="name: ${name:-(none)} is not a cluster's name: up to 15 letters, digits and -, e.g. name: rws-lab (an existing cluster's, to adopt it)"
    return 0
  fi
  [[ "$(yq '.links // [] | tag' "$SITE_CLUSTER")" == '!!seq' ]] || { REPLY="links: a list of the site's networks, e.g. links: [storage, compute]"; return 0; }
  while IFS= read -r link; do
    n=$((n + 1))
    case "$link" in
      compute) ;;
      storage)
        [[ -n "$(cim_yq .storage_cidr "$SITE_INV/group_vars/all.yml")" ]] \
          || { REPLY="links: storage, and the site has no storage network (storage_cidr in group_vars/all.yml)"; return 0; } ;;
      *) REPLY="links: $link is not one of the site's networks: compute (lan_cidr), storage (storage_cidr)"; return 0 ;;
    esac
    [[ "$seen" != *" $link "* ]] || { REPLY="links: $link twice (each network is one link)"; return 0; }
    seen+="$link "
  done < <(cim_cluster_links)
  (( n <= 8 )) || { REPLY="links: $n of them, corosync takes 8"; return 0; }
  cim_cluster_guests_problem
}

# What is wrong with cluster.yml's replication and ha, into REPLY ("" when nothing):
#   replication: {schedule: "*/15", rate: <MB/s>, guests: [tag:cim, tag:ctm]}  (each key optional)
#   ha: true  (HA for the replicated guests: on local ZFS a guest restarts only where its replica is)
cim_cluster_guests_problem() {
  local t g
  REPLY=""
  t="$(yq '.replication | tag' "$SITE_CLUSTER")"
  case "$t" in
    '!!null') ;;
    '!!map')
      t="$(yq '.replication.schedule | tag' "$SITE_CLUSTER")"
      [[ "$t" == '!!null' || "$t" == '!!str' ]] \
        || { REPLY='replication.schedule: a calendar event of pvesr'"'"'s, quoted, e.g. schedule: "*/15" (every 15 minutes)'; return 0; }
      [[ "$(yq '.replication.schedule // "x" | length' "$SITE_CLUSTER")" -gt 0 ]] || { REPLY="replication.schedule: empty"; return 0; }
      t="$(yq '.replication.rate | tag' "$SITE_CLUSTER")"
      [[ "$t" == '!!null' || "$t" == '!!int' || "$t" == '!!float' ]] || { REPLY="replication.rate: MB/s, a number"; return 0; }
      t="$(yq '.replication.guests | tag' "$SITE_CLUSTER")"
      case "$t" in
        '!!null') ;;
        '!!str') [[ "$(yq -r '.replication.guests' "$SITE_CLUSTER")" == all ]] \
                   || { REPLY="replication.guests: all, or a list of tag:<tag>, VM IDs and names"; return 0; } ;;
        '!!seq')
          while IFS= read -r g; do
            [[ "$g" =~ ^(all|tag:[A-Za-z0-9_.+-]+|[0-9]+|[A-Za-z0-9][A-Za-z0-9.-]*)$ ]] \
              || { REPLY="replication.guests: $g is not all, tag:<tag>, a VM ID or a guest's name"; return 0; }
          done < <(yq -r '.replication.guests[]' "$SITE_CLUSTER") ;;
        *) REPLY="replication.guests: all, or a list of tag:<tag>, VM IDs and names (default [tag:cim, tag:ctm])"; return 0 ;;
      esac ;;
    *) REPLY='replication: a map, e.g. replication: {schedule: "*/15"} (each guest cim or ctm makes, to every other member)'; return 0 ;;
  esac
  t="$(yq '.ha | tag' "$SITE_CLUSTER")"
  [[ "$t" == '!!null' || "$t" == '!!bool' ]] || { REPLY="ha: true or false (HA for the replicated guests)"; return 0; }
  if [[ "$(yq '.ha' "$SITE_CLUSTER")" == true && "$(yq '.replication | tag' "$SITE_CLUSTER")" == '!!null' ]]; then
    REPLY="ha: true needs replication: on local ZFS a guest can only be restarted where a replica of its disks is"
  fi
}

# Where the cluster's check run leaves what it found (the files below; CIM_FOUND, for the play):
# the site's state's cluster/, a plan's in the cache (cim_scratch)
cim_cluster_found_dir() {
  printf '%s\n' "$(cim_scratch)/cluster"
}

# What the last check run found on the members (the cluster role's compare), "" when none
cim_cluster_observed_file() {
  printf '%s\n' "$(cim_cluster_found_dir)/observed.json"
}

# What the last check run found to do for the guests' replication and HA (the cluster role's
# guests.yml): {lines: [[sign, what]...], notes: [...]}; none when the cluster does not run yet
cim_cluster_guests_file() {
  printf '%s\n' "$(cim_cluster_found_dir)/guests.json"
}

# What the last check run found to do for the site's telemetry (the cluster role's telemetry.yml):
# Proxmox's metric server and notification webhook, {lines, notes} as guests.json's
cim_cluster_telemetry_file() {
  printf '%s\n' "$(cim_cluster_found_dir)/telemetry.json"
}

# What the last check run found to do for Proxmox's local storage (the cluster role's
# storage.yml): the content types cim's kinds need on it, {lines, notes} as guests.json's
cim_cluster_storage_file() {
  printf '%s\n' "$(cim_cluster_found_dir)/storage.json"
}

# What the last check run found to do for cim's own API token (the cluster role's token.yml):
# {lines, notes} as guests.json's
cim_cluster_token_plan_file() {
  printf '%s\n' "$(cim_cluster_found_dir)/token.json"
}

# Where cim keeps its API token's secret (user@realm!name=secret), which the cluster layer makes
# (token.yml) and the OpenTofu layers use when the environment has none (cim_tofu_require_token):
# 0600, in the site's secrets (0700); recreated, never recovered, on a restore (anfs-j0v8)
cim_cluster_token_file() {
  printf '%s\n' "$SITE_STATE/secrets/cluster/proxmox-api-token"
}

# The cluster's API endpoint, as the OpenTofu layers reach it: site.yml's proxmox.endpoint, else
# the cluster address (the node block's first, keepalived) on 8006. Printed.
cim_cluster_endpoint() {
  local ep cidr first
  ep="$(cim_conf '.proxmox.endpoint')"
  if [[ -z "$ep" ]]; then
    cidr="$(cim_yq .lan_cidr "$SITE_INV/group_vars/all.yml")"
    first="$(cim_yq '.ip_blocks.node[0]' "$SITE_INV/group_vars/all.yml")"
    ep="https://$(cim_cidr_host "$cidr" "$first"):8006/"
  fi
  printf '%s\n' "${ep%/}"
}

# Whether the token cim keeps authenticates: from here, a GET of /api2/json/version with it, TLS
# as the OpenTofu layers take it (site.yml's proxmox.insecure, default true: not checked). The
# secret goes to curl on its stdin, never in an argument. Says what it found; 0 when it does.
cim_cluster_token_verify() {
  local f url code
  f="$(cim_cluster_token_file)"
  url="$(cim_cluster_endpoint)/api2/json/version"
  if [[ ! -s "$f" ]]; then
    anfs_warn "cim's API token: none kept ($(anfs_display "$f")): cim cluster apply makes it"
    return 1
  fi
  local -a k=()
  [[ "$(yq -r '.proxmox.insecure | tostring' "$SITE_CONF" 2>/dev/null)" == false ]] || k=(-k)
  code="$(printf 'header = "Authorization: PVEAPIToken=%s"\n' "$(head -n1 "$f")" \
    | curl -sS -o /dev/null -w '%{http_code}' --max-time 10 ${k[@]+"${k[@]}"} -K - "$url" 2>/dev/null)" || code="${code:-000}"
  if [[ "$code" == 200 ]]; then
    echo "  ok: cim's API token (cim@pve!cim) authenticates at $url" >&2
    return 0
  fi
  case "$code" in
    401) anfs_warn "cim's API token is refused at $url (401): take $(anfs_display "$f") away, then cim cluster apply makes it again" ;;
    000) anfs_warn "cim's API token: $url does not answer" ;;
    *)   anfs_warn "cim's API token: $url answers $code" ;;
  esac
  return 1
}

# The guests' lines (cim_cluster_guests_file), the telemetry's (cim_cluster_telemetry_file), the
# local storage's (cim_cluster_storage_file) and the API token's (cim_cluster_token_plan_file),
# added to PLAN_LINES, the counts and PLAN_NOTES
cim_cluster_plan_guests() {
  local f
  for f in "$(cim_cluster_guests_file)" "$(cim_cluster_telemetry_file)" "$(cim_cluster_storage_file)" "$(cim_cluster_token_plan_file)"; do
    cim_cluster_plan_file "$f"
  done
}

# One check run's file of lines and notes, added to PLAN_LINES, the counts and PLAN_NOTES
cim_cluster_plan_file() {
  local f="$1" sign what
  [[ -f "$f" ]] || return 0
  while IFS=$'\t' read -r sign what; do
    [[ -n "$sign" ]] || continue
    PLAN_LINES+=("$sign cluster cluster $what")
    case "$sign" in
      +) PLAN_ADD=$((PLAN_ADD + 1)) ;;
      -) PLAN_DESTROY=$((PLAN_DESTROY + 1)) ;;
      *) PLAN_CHANGE=$((PLAN_CHANGE + 1)) ;;
    esac
  done < <(yq -p=json -oy -r '(.lines // [])[] | .[0] + "\t" + .[1]' "$f")
  while IFS= read -r what; do
    [[ -z "$what" ]] || PLAN_NOTES+=("$what")
  done < <(yq -p=json -oy -r '(.notes // [])[]' "$f")
}

# The plan from what runs (cim_cluster_observed_file): PLAN_LINES and the counts, as
# cim_cluster_plan's, and PLAN_NOTES. none: + create (then the joins); join: ~ a line per member
# to join; differs: ~ a line per difference, which apply refuses; matches: nothing (a cluster
# that runs as declared, never applied: apply adopts it, recording it)
cim_cluster_plan_observed() {
  local f state name via m d joins
  f="$(cim_cluster_observed_file)"
  PLAN_LINES=() PLAN_ADD=0 PLAN_CHANGE=0 PLAN_DESTROY=0
  state="$(yq -p=json -oy -r '.state // ""' "$f")"
  name="$(yq -p=json -oy -r '.name // ""' "$f")"
  via="$(yq -p=json -oy -r '.via // ""' "$f")"
  joins="$(yq -p=json -oy -r '(.join // [])[]' "$f" | paste -sd, - | sed 's/,/, /g')"
  case "$state" in
    none)
      PLAN_LINES+=("+ cluster cluster create $name on $via${joins:+, then join $joins}")
      PLAN_ADD=1 ;;
    join)
      while IFS= read -r m; do
        [[ -n "$m" ]] || continue
        PLAN_LINES+=("~ cluster cluster join $m to $name (through $via)")
        PLAN_CHANGE=$((PLAN_CHANGE + 1))
      done < <(yq -p=json -oy -r '(.join // [])[]' "$f") ;;
    differs)
      while IFS= read -r d; do
        [[ -n "$d" ]] || continue
        PLAN_LINES+=("~ cluster cluster differs: $d")
        PLAN_CHANGE=$((PLAN_CHANGE + 1))
      done < <(yq -p=json -oy -r '(.differences // [])[]' "$f")
      PLAN_NOTES+=("the cluster that runs differs from cluster.yml: apply refuses it, and cim never re-creates, renames or takes a member out of a cluster by itself; make cluster.yml say what runs, or change the cluster by hand (pvecm)") ;;
    matches)
      cim_record_get cluster cluster applied
      if [[ -z "$REPLY" ]]; then
        PLAN_NOTES+=("$name runs as cluster.yml declares it: cim cluster apply adopts it (records it, changes nothing)")
      elif [[ "${REPLY#* }" != "$(cim_cluster_fp)" ]]; then
        PLAN_NOTES+=("$name runs as cluster.yml declares it; cluster.yml or a member's entry changed since its last apply: cim cluster apply records it")
      fi ;;
    *) anfs_die "$(anfs_display "$f") does not say what runs (state: ${state:-none}): cim cluster plan again" ;;
  esac
  cim_cluster_plan_guests
}

# The cluster's fingerprint: cluster.yml as data (not its comments), each member's entry, and
# where its metric server and webhook send (services.yml's receiver: cim_telemetry_cluster_fp)
cim_cluster_fp() {
  local m
  { yq -o=json -I=0 '.' "$SITE_CLUSTER" 2>/dev/null || cat "$SITE_CLUSTER"
    while IFS= read -r m; do
      [[ -n "$m" ]] || continue
      printf '%s %s\n' "$m" "$(cim_host_entry_fp "$m" 2>/dev/null)"
    done < <(cim_cluster_members)
    printf 'telemetry %s\n' "$(cim_telemetry_cluster_fp)"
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
