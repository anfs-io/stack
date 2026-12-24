# cim: the devices, as observed and as defined. `device discover` ARP-scans the site's LAN into
# $SITE_STATE/discovered.yml; `device ls` lists every device seen there or defined in hosts.yml,
# with its STATUS and NEXT (hoststate.sh). Once enrolled, a device is a host (host.sh). Sourced
# by cim.sh; functions only.

# The site's LAN (lan_cidr in group_vars/all.yml); dies when there is none
cim_site_lan() {
  REPLY="$(cim_yq .lan_cidr "$SITE_INV/group_vars/all.yml")"
  [[ -n "$REPLY" ]] || anfs_die "$SITE_NAME has no lan_cidr in $(anfs_display "$SITE_INV/group_vars/all.yml")"
}

# Seconds the site's discovery stays fresh (site.yml discover.max_age_minutes, default 10)
cim_discover_max_age() {
  local m
  m="$(cim_conf .discover.max_age_minutes)"
  [[ "$m" =~ ^[0-9]+$ ]] || m=10
  echo $(( m * 60 ))
}

# True when the site's discovery is there and younger than its max age
cim_discover_fresh() {
  [[ -f "$SITE_DISCOVERED" ]] || return 1
  (( $(date +%s) - $(stat -c %Y "$SITE_DISCOVERED") < $(cim_discover_max_age) ))
}

# Say, for a person, when the discovery is old or missing (not in --json, not piped)
cim_discover_note() {
  [[ -t 2 ]] && ! anfs_json_on || return 0
  if [[ ! -f "$SITE_DISCOVERED" ]]; then
    anfs_warn "$SITE_NAME has not been discovered yet: cim device discover"
  elif ! cim_discover_fresh; then
    anfs_warn "the discovery is $(cim_age "$SITE_DISCOVERED") old: cim device discover for the current addresses"
  fi
}

# Run the discovery for the site (discover.sh). <from>: saved nmap output instead of a scan
cim_discover() {
  local from="${1:-}"
  cim_require_yq
  cim_site_lan
  [[ -f "$SITE_INV/hosts.yml" ]] || anfs_die "$SITE_NAME has no $(anfs_display "$SITE_INV/hosts.yml")"
  # nmap's ARP scan runs under sudo: that needs a person, unless sudo needs no password
  if [[ -z "$from" && $EUID -ne 0 ]] && ! sudo -n true 2>/dev/null && [[ ! -t 0 ]]; then
    anfs_fail 77 "device discover runs nmap under sudo, which needs a password: run it in a terminal"
  fi
  cim_discover_hosts "$SITE_INV/hosts.yml" "$SITE_DISCOVERED" "$REPLY" "$from"
  # ssh <host>.<site> follows the hosts to where they are now
  cim_ssh_config_write
}

# A discovery no older than the site's max age: run again when it is not (live, so sudo)
cim_discover_ensure() {
  cim_discover_fresh && return 0
  # a plan changes nothing: it uses the discovery as it is (said once), and apply discovers
  if ${CIM_PLANNING:-false}; then
    [[ -z "${CIM_DISCOVER_SAID:-}" ]] || return 0
    CIM_DISCOVER_SAID=1
    if [[ -f "$SITE_DISCOVERED" ]]; then
      anfs_warn "the discovery is $(cim_age "$SITE_DISCOVERED") old: the plan uses it as it is (cim device discover, or apply, discovers again)"
    else
      anfs_warn "$SITE_NAME has not been discovered yet: the plan uses the inventory alone (cim device discover, or apply, discovers)"
    fi
    return 0
  fi
  if [[ -f "$SITE_DISCOVERED" ]]; then
    anfs_note "the discovery is $(cim_age "$SITE_DISCOVERED") old: discovering again first"
  else
    anfs_note "$SITE_NAME has not been discovered yet: discovering first"
  fi
  cim_discover ""
}

# The devices of the site's discovery, as rows: device, status, mac, ip, name, vendor, entry,
# address. A known device is its host's name (status known); a MAC a network or service entry
# put on the LAN (its lan_hosts, tofu.sh) is that entry's, by the name it gave (status
# published, entry its address, address the one it gave); an unknown one is its address (what
# cim device define takes; status unknown).
cim_network_rows() {
  local dev st mac ip name vendor entry paddr pname pmac pentry
  local -A pub_name=() pub_entry=() pub_addr=()
  [[ -f "$SITE_DISCOVERED" ]] || return 0
  while read -r pname paddr pmac pentry; do
    [[ -n "$pname" && -n "$pmac" && "$pmac" != - ]] || continue
    pub_name[${pmac^^}]="$pname" pub_entry[${pmac^^}]="$pentry" pub_addr[${pmac^^}]="${paddr#-}"
  done < <(cim_lan_hosts)
  # shellcheck disable=SC2016 # yq's strenv, not the shell's
  while IFS="$ANFS_US" read -r dev st mac ip name vendor; do
    entry="" paddr=""
    if [[ "$st" == unknown && -n "$mac" && -n "${pub_name[${mac^^}]:-}" ]]; then
      dev="${pub_name[${mac^^}]}" st=published entry="${pub_entry[${mac^^}]}" paddr="${pub_addr[${mac^^}]}"
    fi
    anfs_row "$dev" "$st" "$mac" "$ip" "$name" "$vendor" "$entry" "$paddr"
  done < <(cim_yq_rows '
    ((.all.hosts // {}) | to_entries | .[] |
       [.key, "known", .value.discovered_mac // "", .value.ansible_host // "",
        .value.discovered_name // "", .value.discovered_vendor // ""] | join(strenv(US))),
    ((.all.children.unknown.hosts // {}) | to_entries | .[] |
       [.value.ansible_host // "", "unknown", .value.discovered_mac // "", .value.ansible_host // "",
        .value.discovered_name // "", .value.discovered_vendor // ""] | join(strenv(US)))' "$SITE_DISCOVERED")
}

# Rows sorted by their address (the field <n>, 1-based), numerically, octet by octet
cim_sort_by_ip() {
  local n="$1"
  awk -F "$ANFS_US" -v n="$n" '{ split($n, o, "."); printf "%03d%03d%03d%03d%s%s\n", o[1], o[2], o[3], o[4], FS, $0 }' |
    LC_ALL=C sort -s -t "$ANFS_US" -k1,1 | cut -d "$ANFS_US" -f2-
}
