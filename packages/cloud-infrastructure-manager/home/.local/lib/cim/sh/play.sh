# cim: a network or service entry whose kind is a playbook (lib/cim/kinds/<kind>/playbook.yml),
# not an OpenTofu module: what has no provider, such as a NAS reached through its own API. Its
# run directory, $SITE_STATE/runs/<layer>/<entry>/ (a plan's in the site's cache,
# $SITE_CACHE/runs/<layer>/<entry>/: a plan changes nothing in the state), is made again before
# every run:
#
#   entry.json     the entry, with its name
#   site.json      the site's facts (cim_site_json), with the storage network's (storage.cidr),
#                  the site's telemetry (telemetry: cim_telemetry_json) and the network entries'
#                  VMs that run node_exporter (lan_agents: cim_lan_agents_json)
#   entries.json   the pcm-dnsmasq kind's alone (its names): services.yml's and network.yml's
#                  entries, and the VMs the network entries put on the LAN (cim_lan_hosts:
#                  lan_hosts, [{name, address, entry}]); {"services": {}, "network": {}, ...}
#   plan.json      what the last run found to do, {"lines": [[<sign>, <what>], ...], "notes":
#                  [...]} (+ make, ~ change, - take away; a note for a person): the kind's
#                  playbook writes it, a check run's (plan) and a real one's (apply)
#   outputs.json   what it publishes, after a passing apply (cim service show --json)
#
# The playbook gets entry_dir (that directory), secrets_dir ($SITE_STATE/secrets/<layer>/<entry>,
# 0700: what the kind keeps that is secret, never in the site's repo), cluster_file and, for
# verify, cim_verify=true. plan is its check run (--check --diff), apply a run, verify a run with
# cim_verify; each through cim_playbook, as the hosts' and the cluster's (the site's agent, its
# key alone; the run logs). Sourced by cim.sh; functions only.

# Make an entry's run directory (cim_entry_problem first): in <root>'s runs/<layer>/<entry>/,
# root the site's state (the default), or its cache (a plan: cim_scratch), or - for none (a
# read: its fingerprint alone, nothing written). Sets WD (that directory; for -, the state's),
# STATE_WD (the state's: outputs.json), KIND and FP: the fingerprint of the entry, the site's
# facts, the cluster's members (where a kind's storage goes) and the kind's files (its README
# aside), the same wherever it is made. Usage: cim_play_render <layer> <name> [<root>|-]
# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
cim_play_render() {
  local layer="$1" name="$2" root="${3:-$SITE_STATE}" f
  KIND="$(cim_entry_kind "$layer" "$name")"
  ENGINE=ansible
  STATE_WD="$SITE_STATE/runs/$layer/$name"
  BACKEND=""
  if [[ "$root" == - ]]; then
    WD="$STATE_WD"
  else
    WD="$root/runs/$layer/$name"
    mkdir -p "$WD"
    for f in entry site entries; do
      rm -f "$WD/$f.json"
      [[ "$f" != entries || "$KIND" == pcm-dnsmasq ]] || continue
      cim_play_file "$layer" "$name" "$f" > "$WD/$f.json"
    done
  fi
  FP="$( { for f in entry site entries; do
             [[ "$f" != entries || "$KIND" == pcm-dnsmasq ]] || continue
             if [[ "$root" == - ]]; then cim_play_file "$layer" "$name" "$f"; else cat "$WD/$f.json"; fi
           done
           cim_cluster_members
           find "$(cim_kind_dir "$KIND")" -type f -not -path '*/tests/*' -not -path '*/__pycache__/*' -not -name '*.md' | sort | xargs cat
         } | sha256sum | cut -c1-16 )"
}

# One of a run directory's files, printed: entry (the entry, with its name), site (the site's
# facts, with the storage network's, the site's telemetry and the network entries' VMs that run
# node_exporter), entries (pcm-dnsmasq's: cim_play_entries_json).
# Usage: cim_play_file <layer> <name> entry|site|entries
cim_play_file() {
  case "$3" in
    entry) N="$2" yq -o=json -I=2 '.[strenv(N)] + {"name": strenv(N)}' "$(cim_layer_file "$1")" ;;
    site)
      cim_site_json | STORAGE="$(cim_yq .storage_cidr "$SITE_INV/group_vars/all.yml")" TELEMETRY="$(cim_telemetry_json)" \
        AGENTS="$(cim_lan_agents_json)" yq -p=json -o=json -I=2 '. + {"storage": {"cidr": strenv(STORAGE)},
          "telemetry": (strenv(TELEMETRY) | from_json), "lan_agents": (strenv(AGENTS) | from_json)}' ;;
    entries) cim_play_entries_json ;;
  esac
}

# What a kind that names the site's services and network entries reads (pcm-dnsmasq): both
# layers' files, as JSON, and the VMs on the LAN they put there; {} for a layer with no file
cim_play_entries_json() {
  local svc="{}" net="{}" lan name address _mac entry rows=""
  [[ ! -f "$(cim_layer_file services)" ]] || svc="$(yq -o=json -I=0 '. // {}' "$(cim_layer_file services)")"
  [[ ! -f "$(cim_layer_file network)" ]] || net="$(yq -o=json -I=0 '. // {}' "$(cim_layer_file network)")"
  while read -r name address _mac entry; do
    [[ -n "$name" && "$address" != - ]] || continue
    rows+="$(N="$name" A="$address" E="$entry" yq -n -o=json -I=0 '{"name": strenv(N), "address": strenv(A), "entry": strenv(E)}'),"
  done < <(cim_lan_hosts)
  lan="[${rows%,}]"
  SVC="$svc" NET="$net" LAN="$lan" yq -n -o=json -I=2 '{"services": (strenv(SVC) | from_json),
    "network": (strenv(NET) | from_json), "lan_hosts": (strenv(LAN) | from_json)}'
}

# Where a playbook kind keeps its entry's secrets (an API key, a certificate's pin): made 0700,
# except by a plan (CIM_PLANNING), which reads what is there and makes nothing
cim_play_secrets() {
  local d="$SITE_STATE/secrets/$1/$2"
  if ! ${CIM_PLANNING:-false}; then
    (umask 077 && mkdir -p "$d")
    chmod 700 "$d"
  fi
  printf '%s\n' "$d"
}

# Run an entry's playbook: <layer> <name> <run> [ansible-playbook args...]; CIM_CHECK, CIM_QUIET
# as cim_playbook's. LAST_LOG is its log; returns its status. What the entry keeps in its
# secrets (each file: the NAS's API key, Grafana's admin password and token) is masked in the
# run's output and log, as <CIM_SECRET_<FILE>> (anfs_run_masked; the plays' no_log aside, a
# module's error may quote one). A secret the run makes is masked from the next run on.
cim_play_run() {
  local layer="$1" name="$2" run="$3" rc=0 secrets f var
  local -a mask=()
  shift 3
  secrets="$(cim_play_secrets "$layer" "$name")"
  for f in "$secrets"/*; do
    [[ -f "$f" ]] || continue
    var="CIM_SECRET_$(basename "$f" | tr '[:lower:]' '[:upper:]' | tr -c 'A-Z0-9\n' '_')"
    [[ "$var" =~ ^[A-Z_][A-Z0-9_]*$ ]] || continue
    local "$var"
    IFS= read -r -d '' "$var" < "$f" || true
    printf -v "$var" '%s' "${!var%$'\n'}"
    mask+=("$var")
  done
  LAST_LOG="$(cim_log_new "$layer-$name-$run")"
  CIM_MASK="${mask[*]}" CIM_LOG="$LAST_LOG" cim_playbook "$(cim_kind_dir "$KIND")/playbook.yml" "$layer-$name-$run" \
    -e "entry_dir=$WD" -e "secrets_dir=$secrets" -e "cluster_file=$SITE_CLUSTER" "$@" || rc=$?
  return "$rc"
}

# The lines plan.json holds, into PLAN_LINES ("<sign> <layer> <entry> <what>") and the counts
cim_play_plan_lines() {
  local layer="$1" name="$2" sign what
  PLAN_ADD=0 PLAN_CHANGE=0 PLAN_DESTROY=0
  [[ -f "$WD/plan.json" ]] || return 0
  while IFS=$'\t' read -r sign what; do
    [[ -n "$sign" ]] || continue
    case "$sign" in
      +) PLAN_ADD=$((PLAN_ADD + 1)) ;;
      -) PLAN_DESTROY=$((PLAN_DESTROY + 1)) ;;
      *) sign="~" PLAN_CHANGE=$((PLAN_CHANGE + 1)) ;;
    esac
    PLAN_LINES+=("$sign $layer $name $what")
  done < <(yq -p=json -oy -r '(.lines // [])[] | .[0] + "\t" + .[1]' "$WD/plan.json")
  while IFS= read -r what; do
    [[ -z "$what" ]] || PLAN_NOTES+=("$(cim_entry_label "$layer" "$name"): $what")
  done < <(yq -p=json -oy -r '(.notes // [])[]' "$WD/plan.json")
}

# An entry's plan: its playbook's check run, what it would do from plan.json. Exact as far as the
# kind's tasks can tell; a run that fails is said with its log
cim_play_plan() {
  local layer="$1" name="$2" a=$PLAN_ADD c=$PLAN_CHANGE d=$PLAN_DESTROY
  cim_ansible_ready
  cim_discover_ensure
  rm -f "$WD/plan.json"
  if ! CIM_QUIET=true CIM_CHECK=true cim_play_run "$layer" "$name" plan; then
    cim_show_failure "$LAST_LOG"
    anfs_die "the plan of $(cim_entry_label "$layer" "$name") failed"
  fi
  [[ -f "$WD/plan.json" ]] || anfs_die "the plan of $(cim_entry_label "$layer" "$name") left no plan.json: $(anfs_display "$LAST_LOG")"
  cim_play_plan_lines "$layer" "$name"
  PLAN_ADD=$((PLAN_ADD + a)) PLAN_CHANGE=$((PLAN_CHANGE + c)) PLAN_DESTROY=$((PLAN_DESTROY + d))
}

# Apply an entry by its playbook: the plan first when someone is there to read it and no -y
# (as the cluster's), then the run, recorded; outputs.json is what it publishes
cim_play_apply() {
  local layer="$1" name="$2" label rc=0
  label="$(cim_entry_label "$layer" "$name")"
  cim_ansible_ready
  cim_discover_ensure
  PLAN_LINES=() PLAN_ADD=0 PLAN_CHANGE=0 PLAN_DESTROY=0
  if ! ${CLI_OPT[yes]:-false} && [[ -t 0 ]]; then
    cim_play_plan "$layer" "$name"
    cim_plan_print
    (( ${#PLAN_LINES[@]} > 0 )) || anfs_info "$label: no changes"
    cim_plan_confirm "$label" false
  fi
  rm -f "$WD/plan.json"
  cim_play_run "$layer" "$name" apply || rc=$?
  if (( rc != 0 )); then
    cim_record_apply "$layer" "$name" failed
    anfs_fail "$rc" "the apply of $label failed: $(anfs_display "$LAST_LOG")"
  fi
  cim_record_apply "$layer" "$name" passed "$FP"
  anfs_item "$label" applied "$FP"
  anfs_next "$(cim_layer_cmd "$layer" show "$name") --json  # what it publishes"
}

# Verify an entry by its playbook (cim_verify=true): read-only, recorded
cim_play_verify() {
  local layer="$1" name="$2" label rc=0
  label="$(cim_entry_label "$layer" "$name")"
  cim_ansible_ready
  cim_discover_ensure
  cim_play_run "$layer" "$name" verify -e cim_verify=true || rc=$?
  if (( rc == 0 )); then cim_record_verify "$layer" "$name" passed; anfs_item "$label" verified
  else cim_record_verify "$layer" "$name" failed; anfs_item "$label" failed "$(anfs_display "$LAST_LOG")"
  fi
  return "$rc"
}

# The line that runs an entry's playbook by hand (cim service show)
cim_play_line() {
  printf '%s -e entry_dir=%s -e secrets_dir=%s -e cluster_file=%s\n' \
    "$(cim_playbook_line "$(cim_kind_dir "$KIND")/playbook.yml")" \
    "$(anfs_display "$WD")" "$(anfs_display "$SITE_STATE/secrets/$1/$2")" "$(anfs_display "$SITE_CLUSTER")"
}
