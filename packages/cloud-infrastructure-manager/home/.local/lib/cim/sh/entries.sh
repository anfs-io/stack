# cim: the network's and the services' entries, and the kinds they name. Each is a top-level key
# of the site's network.yml or services.yml, `<name>: {kind: <kind>, ...}`, naming a kind cim
# ships (lib/cim/kinds/<kind>/). A kind is made by OpenTofu (its variables.tf, the inputs: tofu.sh)
# or by Ansible (its playbook.yml: play.sh), its engine. A site without the file has none.
# Each entry is its own: rendered, fingerprinted and recorded on its own, so editing one changes
# only its STATUS. Sourced by cim.sh; functions only.

# Whether <layer>'s file reads: into REPLY, why not ("" when it does, or is not there)
# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
cim_entries_problem() {
  local file
  file="$(cim_layer_file "$1")"
  REPLY=""
  [[ -f "$file" ]] || return 0
  if ! yq '.' "$file" >/dev/null 2>&1; then
    REPLY="${file##*/} does not read as YAML"
  elif ! yq -e '(. // {}) | tag == "!!map"' "$file" >/dev/null 2>&1; then
    REPLY="${file##*/} is not a map of <name>: {kind: ...}"
  fi
}

# The entries of <layer> (network, services), one name per line, in the file's order; a file
# that does not read is fatal (cim_entries_problem says why)
cim_entry_names() {
  local file
  file="$(cim_layer_file "$1")"
  [[ -f "$file" ]] || return 0
  cim_entries_problem "$1"
  [[ -z "$REPLY" ]] || anfs_die_next "$(cim_validate_site_cmd)" "$(anfs_display "$file"): $REPLY"
  yq -r '(. // {}) | keys | .[]' "$file"
}

# A value from an entry ("" when it is not there): cim_entry_get network router .kind
cim_entry_get() {
  local file
  file="$(cim_layer_file "$1")"
  [[ -f "$file" ]] || return 0
  N="$2" yq -r ".[strenv(N)] | select(tag == \"!!map\") | $3 // \"\"" "$file" 2>/dev/null || true
}

# An entry's kind, "" when it names none
cim_entry_kind() { cim_entry_get "$1" "$2" .kind; }

# The kinds cim ships: each directory of lib/cim/kinds with a variables.tf or a playbook.yml, one
# per line
cim_kinds() {
  local d
  for d in "$CIM_LIB_DIR"/kinds/*/; do
    [[ -z "$(cim_kind_engine "$(basename "$d")")" ]] || basename "$d"
  done
}

cim_kind_dir() {
  printf '%s\n' "$CIM_LIB_DIR/kinds/$1"
}

# A kind's engine: tofu (a module: its variables.tf) or ansible (its playbook.yml: what has no
# OpenTofu provider, a NAS's API); "" when it is neither
cim_kind_engine() {
  local d
  d="$(cim_kind_dir "$1")"
  if [[ -f "$d/variables.tf" ]]; then echo tofu
  elif [[ -f "$d/playbook.yml" ]]; then echo ansible
  fi
}

# The file that says what a kind takes: its variables.tf, or its playbook.yml
cim_kind_file() {
  case "$(cim_kind_engine "$1")" in
    tofu) printf '%s\n' "$(cim_kind_dir "$1")/variables.tf" ;;
    ansible) printf '%s\n' "$(cim_kind_dir "$1")/playbook.yml" ;;
  esac
}

# A kind's one-line description: that file's first line, after "# <kind>: "
cim_kind_description() {
  sed -n '1s/^# [a-z-]*: //p' "$(cim_kind_file "$1")"
}

# An entry's run directory: $SITE_STATE/tofu/<layer>/<entry> (an OpenTofu kind's), else
# $SITE_STATE/runs/<layer>/<entry> (a playbook's). Usage: cim_entry_dir <layer> <name>
cim_entry_dir() {
  if [[ "$(cim_kind_engine "$(cim_entry_kind "$1" "$2")")" == ansible ]]; then
    printf '%s\n' "$SITE_STATE/runs/$1/$2"
  else
    printf '%s\n' "$SITE_STATE/tofu/$1/$2"
  fi
}

# Make an entry's run directory, by its kind's engine: WD, STATE_WD, KIND, ENGINE and FP (its
# fingerprint). <root>: the site's state (the default), its cache (a plan's: cim_scratch), or -
# (a read's: the fingerprint alone, nothing written). Usage: cim_entry_render <layer> <name> [<root>|-]
cim_entry_render() {
  ENGINE="$(cim_kind_engine "$(cim_entry_kind "$1" "$2")")"
  if [[ "$ENGINE" == ansible ]]; then cim_play_render "$@"
  else cim_tofu_render "$@"
  fi
}

# What an applied entry publishes, as JSON ("" when nothing): an OpenTofu kind's outputs, a
# playbook's outputs.json (after cim_entry_render)
cim_entry_outputs() {
  if [[ "$ENGINE" == ansible ]]; then
    [[ ! -f "$WD/outputs.json" ]] || cat "$WD/outputs.json"
  else
    cim_tofu_outputs
  fi
}

# Why an entry cannot be made, into REPLY ("" when it can)
cim_entry_problem() {
  local layer="$1" name="$2" kind file
  file="$(cim_layer_file "$layer")"
  REPLY=""
  if [[ ! "$name" =~ ^[a-z][a-z0-9-]*$ ]]; then
    REPLY="${file##*/}: '$name' is not an entry's name (lowercase letters, digits and -)"; return
  fi
  if ! N="$name" yq -e '.[strenv(N)] | tag == "!!map"' "$file" >/dev/null 2>&1; then
    REPLY="${file##*/}: $name is not a map ({kind: ..., ...})"; return
  fi
  kind="$(cim_entry_kind "$layer" "$name")"
  if [[ -z "$kind" ]]; then REPLY="${file##*/}: $name names no kind (cim kinds)"
  elif [[ ! "$kind" =~ ^[a-z][a-z0-9-]*$ || "$kind" == modules || -z "$(cim_kind_engine "$kind")" ]]; then
    REPLY="${file##*/}: $name's kind $kind is not one cim makes (cim kinds)"
  fi
}

# The site's facts every entry gets, as JSON (the kinds' var.site): from its group_vars,
# hosts.yml (each host's target address, so an entry can name a host), authorized_keys,
# site.yml's environment (lab, staging, production: telemetry's deployment.environment; "" none)
# and the guests' datastore (all.yml's guest_datastore: where a kind's VM disks go; "" is the
# kind's default, local-zfs)
cim_site_json() {
  local keys=""
  [[ -f "$SITE_INV/group_vars/all.yml" ]] || anfs_die "$SITE_NAME has no inventory/group_vars/all.yml"
  [[ ! -f "$SITE_DIR/ssh/authorized_keys" ]] || keys="$(grep -v -E '^[[:space:]]*(#|$)' "$SITE_DIR/ssh/authorized_keys" || true)"
  SITE="$SITE_NAME" KEYS="$keys" HOSTS="$SITE_INV/hosts.yml" ENV="$(cim_yq .environment "$SITE_CONF")" yq -o=json -I=2 '{
    "name": strenv(SITE),
    "environment": strenv(ENV),
    "domain": (.site_domain // ""),
    "lan": {"cidr": .lan_cidr, "gateway": .lan_gateway, "dns": (.lan_dns // []), "mtu": (.lan_mtu // 1500)},
    "ip_blocks": (.ip_blocks // {}),
    "tenant_supernet": (.tenant_supernet // ""),
    "tenant_mtu": (.tenant_mtu // 1450),
    "datastore": (.guest_datastore // ""),
    "automation_user": (.automation_user // "ansible"),
    "authorized_keys": (strenv(KEYS) | split("\n") | map(select(. != ""))),
    "hosts": ((load(strenv(HOSTS)).all.hosts // {}) | with_entries(select(.value.target_ip != null)) | map_values(.target_ip))
  }' "$SITE_INV/group_vars/all.yml"
}

# What an entry puts on the LAN is its kind's output lan_hosts, {<name>: {address, mac}}: kept
# in its run directory (lan_hosts.yml) after each apply, gone after a destroy, so discovery
# knows those MACs. Every entry's, one line each: "name address mac <layer>/<entry>", an empty
# field as -.
cim_lan_hosts() {
  local f rel out line
  for f in "$SITE_STATE"/tofu/*/*/lan_hosts.yml; do
    [[ -f "$f" ]] || continue
    rel="${f%/lan_hosts.yml}" rel="${rel#"$SITE_STATE/tofu/"}"
    if ! out="$(E="$rel" yq -r '(.hosts // {}) | to_entries | .[] |
      [.key, ((.value.address // "") | select(. != "") // "-"), ((.value.mac // "") | select(. != "") // "-"), strenv(E)] | join(" ")' \
      "$f" 2>/dev/null)"; then
      anfs_warn "$(anfs_display "$f") does not read: left out"
      continue
    fi
    while IFS= read -r line; do [[ -z "$line" ]] || printf '%s\n' "$line"; done <<< "$out"
  done
}

# The VMs network entries put on the LAN that run node_exporter (a router with the site's
# telemetry: its lan_hosts' node_exporter port), for the telemetry's scrape: a JSON list of
# {name, address, port, entry} ([] when none)
cim_lan_agents_json() {
  local f rel
  {
    for f in "$SITE_STATE"/tofu/*/*/lan_hosts.yml; do
      [[ -f "$f" ]] || continue
      rel="${f%/lan_hosts.yml}" rel="${rel#"$SITE_STATE/tofu/"}"
      E="$rel" yq -o=json -I=0 '[(.hosts // {}) | to_entries | .[] | select((.value.node_exporter // 0) > 0)]
        | map({"name": .key, "address": .value.address, "port": .value.node_exporter, "entry": strenv(E)})' "$f" 2>/dev/null || echo '[]'
    done
    echo '[]'
  } | yq -p=json -o=json -I=0 ea '[.[]]'
}

# Keep an entry's lan_hosts from its outputs (`tofu output -json entry`, <json>), in its run
# directory in the state (STATE_WD), wherever tofu ran
cim_lan_hosts_record() {
  local json="${1:-}"
  [[ -n "$json" ]] || json="{}"
  if ! yq -p=json -o=yaml '{"hosts": ((.lan_hosts // {}) | map_values({"address": (.address // ""), "mac": (.mac // "")}
      + (select((.node_exporter // 0) > 0) | {"node_exporter": .node_exporter} // {})))}' \
      <<< "$json" > "$STATE_WD/lan_hosts.yml.new" 2>/dev/null; then
    rm -f "$STATE_WD/lan_hosts.yml.new"
    anfs_warn "the outputs do not read: what it put on the LAN is not known to discovery (cim network show <entry> --json)"
    return 0
  fi
  mv "$STATE_WD/lan_hosts.yml.new" "$STATE_WD/lan_hosts.yml"
}
