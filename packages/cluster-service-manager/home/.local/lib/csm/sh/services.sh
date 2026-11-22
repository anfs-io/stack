# csm: the site's services and what they are made from. A service is an entry in the site's
# services.yml (SITE_SERVICES, the cm library's), `services: {<name>: {kind: <kind>, ...}}`,
# naming a kind csm ships (lib/csm/tofu/services/<kind>/). A site without the file has no
# services. Each entry is its own service: rendered, fingerprinted and recorded on its own, so
# editing one changes only that service's STATUS. Sourced by bin/csm; functions only.

# Whether services.yml reads: into REPLY, why not ("" when it does, or is not there)
csm_services_problem() {
  REPLY=""
  [[ -f "$SITE_SERVICES" ]] || return 0
  if ! yq '.' "$SITE_SERVICES" >/dev/null 2>&1; then
    REPLY="services.yml does not read as YAML"
  elif ! yq -e '(.services // {}) | tag == "!!map"' "$SITE_SERVICES" >/dev/null 2>&1; then
    REPLY="services.yml's services: is not a map of <name>: {kind: ...}"
  fi
}

# The services, one name per line, in the file's order ("" when there is no services.yml);
# services.yml that does not read is fatal (csm_services_problem says why)
csm_services() {
  [[ -f "$SITE_SERVICES" ]] || return 0
  csm_services_problem
  [[ -z "$REPLY" ]] || anfs_die "$(anfs_display "$SITE_SERVICES"): $REPLY"
  yq -r '(.services // {}) | keys | .[]' "$SITE_SERVICES"
}

# A service's entry, as JSON ("" when there is none)
csm_entry_json() {
  [[ -f "$SITE_SERVICES" ]] || return 0
  N="$1" yq -o=json -I=2 '.services[strenv(N)] // ""' "$SITE_SERVICES" 2>/dev/null | grep -v '^""$' || true
}

# A value from a service's entry ("" when it is not there): csm_entry router .kind
csm_entry() {
  [[ -f "$SITE_SERVICES" ]] || return 0
  N="$1" yq -r ".services[strenv(N)] | select(tag == \"!!map\") | $2 // \"\"" "$SITE_SERVICES" 2>/dev/null || true
}

csm_has_service() {
  [[ -f "$SITE_SERVICES" ]] && N="$1" yq -e '.services | has(strenv(N))' "$SITE_SERVICES" >/dev/null 2>&1
}

# A service's kind, "" when its entry does not name one
csm_service_kind() { csm_entry "$1" .kind; }

csm_kinds() {
  local d
  for d in "$CSM_LIB"/tofu/services/*/; do
    [[ -f "$d/variables.tf" ]] && basename "$d"
  done
}

# A kind's one-line description: the first comment line of its main.tf, after "<kind>: "
csm_kind_description() {
  sed -n '1s/^# [a-z-]*: //p' "$CSM_LIB/tofu/services/$1/main.tf"
}

csm_require_service() {
  [[ "$1" =~ ^[a-z][a-z0-9-]*$ ]] || cli_usage_err "'$1' is not a service name"
  csm_services_problem
  [[ -z "$REPLY" ]] || anfs_die "$(anfs_display "$SITE_SERVICES"): $REPLY"
  csm_has_service "$1" || anfs_die "$SITE_NAME has no service $1 (csm service ls; it would be services.yml's services.$1)"
}

# Why a service cannot be made, into REPLY ("" when it can)
csm_service_problem() {
  local svc="$1" kind
  REPLY=""
  if [[ ! "$svc" =~ ^[a-z][a-z0-9-]*$ ]]; then
    REPLY="services.yml: '$svc' is not a service name (lowercase letters, digits and -)"; return
  fi
  if ! N="$svc" yq -e '.services[strenv(N)] | tag == "!!map"' "$SITE_SERVICES" >/dev/null 2>&1; then
    REPLY="services.yml: $svc is not a map ({kind: ..., ...})"; return
  fi
  kind="$(csm_service_kind "$svc")"
  if [[ -z "$kind" ]]; then REPLY="services.yml: $svc names no kind (csm service kinds)"
  elif [[ ! "$kind" =~ ^[a-z][a-z0-9-]*$ || ! -f "$CSM_LIB/tofu/services/$kind/variables.tf" ]]; then
    REPLY="services.yml: $svc's kind $kind is not one csm makes (csm service kinds)"
  fi
}

csm_complete_services() {
  ( cm_site >/dev/null 2>&1 && csm_services ) 2>/dev/null || true
}

csm_complete_members() {
  local svc="${CLI_ARGS[0]:-}"
  [[ -n "$svc" ]] || return 0
  ( cm_site >/dev/null 2>&1 && csm_entry "$svc" '.members // {} | keys | .[]' ) 2>/dev/null || true
}

# The site's facts every service gets, as JSON (the services' var.site): from its group_vars,
# hosts.yml (each host's target address, so a service can name a host) and authorized_keys.
# Never from chm's state.
csm_site_json() {
  local keys=""
  [[ -f "$SITE_INV/group_vars/all.yml" ]] || anfs_die "$SITE_NAME has no inventory/group_vars/all.yml"
  [[ ! -f "$SITE_DIR/ssh/authorized_keys" ]] || keys="$(grep -v -E '^[[:space:]]*(#|$)' "$SITE_DIR/ssh/authorized_keys" || true)"
  SITE="$SITE_NAME" KEYS="$keys" HOSTS="$SITE_INV/hosts.yml" yq -o=json -I=2 '{
    "name": strenv(SITE),
    "domain": (.site_domain // ""),
    "lan": {"cidr": .lan_cidr, "gateway": .lan_gateway, "dns": (.lan_dns // []), "mtu": (.lan_mtu // 1500)},
    "ip_blocks": (.ip_blocks // {}),
    "tenant_supernet": (.tenant_supernet // ""),
    "tenant_mtu": (.tenant_mtu // 1450),
    "automation_user": (.automation_user // "ansible"),
    "authorized_keys": (strenv(KEYS) | split("\n") | map(select(. != ""))),
    "hosts": ((load(strenv(HOSTS)).all.hosts // {}) | with_entries(select(.value.target_ip != null)) | map_values(.target_ip))
  }' "$SITE_INV/group_vars/all.yml"
}

# The published hosts (cm-plan §4): what a kind puts on the LAN is its tofu output lan_hosts,
# {<name>: {address, mac}}. After an apply csm records the service's in its run directory
# (lan_hosts.yml); after a destroy it forgets them. The union of every service's recorded hosts
# is published as $SITE_STATE/hosts.d/csm.yml (cm_hosts_publish), which chm's discovery reads.

# Record <service>'s lan_hosts from `tofu output -json service` (<json>), then publish
csm_hosts_record() {
  local svc="$1" json="${2:-}" dir
  dir="$CSM_STATE/$svc"
  [[ -n "$json" ]] || json="{}"
  mkdir -p "$dir"
  if ! yq -p=json -o=yaml '{"hosts": ((.lan_hosts // {}) | map_values({"address": (.address // ""), "mac": (.mac // "")}))}' \
      <<< "$json" > "$dir/lan_hosts.yml.new" 2>/dev/null; then
    rm -f "$dir/lan_hosts.yml.new"
    anfs_warn "$svc's outputs do not read: its hosts are not published (csm service show $svc --json)"
    return 0
  fi
  mv "$dir/lan_hosts.yml.new" "$dir/lan_hosts.yml"
  csm_hosts_union
}

# Forget <service>'s hosts (it was destroyed), then publish
csm_hosts_forget() {
  rm -f "$CSM_STATE/$1/lan_hosts.yml"
  csm_hosts_union
}

# Publish the union of every service's recorded hosts (an empty map when none has any). A name
# two services both claim is warned about; the later service (by name) wins.
csm_hosts_union() {
  local f svc union="$CSM_STATE/hosts.yml" dup
  printf 'hosts: {}\n' > "$union.new"
  for f in "$CSM_STATE"/*/lan_hosts.yml; do
    [[ -f "$f" ]] || continue
    svc="${f%/lan_hosts.yml}" svc="${svc##*/}"
    dup="$(F="$f" yq -r '(.hosts // {}) as $h | load(strenv(F)).hosts // {} | keys | .[] | select(. as $k | $h | has($k))' "$union.new" 2>/dev/null || true)"
    [[ -z "$dup" ]] || anfs_warn "${dup//$'\n'/, } published by more than one service; $svc's kept"
    F="$f" yq -i '.hosts = ((.hosts // {}) * (load(strenv(F)).hosts // {}))' "$union.new" \
      || anfs_warn "$(anfs_display "$f") does not read: left out of the published hosts"
  done
  mv "$union.new" "$union"
  cm_hosts_publish csm "$union"
}
