# chm: the devices, as observed and as defined. `device discover` ARP-scans the site's LAN into
# $SITE_STATE/discovered.yml; `device ls` lists every device seen there or defined in hosts.yml,
# with its STATUS and NEXT (hoststate.sh). Once adopted, a device is a host (host.sh). Sourced
# by bin/chm; functions only.

# yq with ANFS's field separator in the environment, for rows that keep empty fields. No row is
# an empty line (yq prints one for an empty result, e.g. a site with no hosts yet).
chm_yq_rows() {
  US="$ANFS_US" yq -r "$@" | sed '/^$/d'
}

# The site's LAN (lan_cidr in group_vars/all.yml); dies when there is none
chm_site_lan() {
  REPLY="$(cm_yq .lan_cidr "$SITE_INV/group_vars/all.yml")"
  [[ -n "$REPLY" ]] || anfs_die "$SITE_NAME has no lan_cidr in $(anfs_display "$SITE_INV/group_vars/all.yml")"
}

# Seconds the site's discovery stays fresh (cm.yml discover.max_age_minutes, default 10)
chm_discover_max_age() {
  local m
  m="$(cm_conf .discover.max_age_minutes)"
  [[ "$m" =~ ^[0-9]+$ ]] || m=10
  echo $(( m * 60 ))
}

# True when the site's discovery is there and younger than its max age
chm_discover_fresh() {
  [[ -f "$SITE_DISCOVERED" ]] || return 1
  (( $(date +%s) - $(stat -c %Y "$SITE_DISCOVERED") < $(chm_discover_max_age) ))
}

# Say, for a person, when the discovery is old or missing (not in --json, not piped)
chm_discover_note() {
  [[ -t 2 ]] && ! anfs_json_on || return 0
  if [[ ! -f "$SITE_DISCOVERED" ]]; then
    anfs_warn "$SITE_NAME has not been discovered yet: chm device discover"
  elif ! chm_discover_fresh; then
    anfs_warn "the discovery is $(cm_age "$SITE_DISCOVERED") old: chm device discover for the current addresses"
  fi
}

# Run the discovery for the site (discover.sh). <from>: saved nmap output instead of a scan
chm_discover() {
  local from="${1:-}"
  cm_require_yq
  chm_site_lan
  [[ -f "$SITE_INV/hosts.yml" ]] || anfs_die "$SITE_NAME has no $(anfs_display "$SITE_INV/hosts.yml")"
  # nmap's ARP scan runs under sudo: that needs a person, unless sudo needs no password
  if [[ -z "$from" && $EUID -ne 0 ]] && ! sudo -n true 2>/dev/null && [[ ! -t 0 ]]; then
    anfs_fail 77 "device discover runs nmap under sudo, which needs a password: run it in a terminal"
  fi
  chm_discover_hosts "$SITE_INV/hosts.yml" "$SITE_DISCOVERED" "$REPLY" "$from"
  # ssh <host>.<site> follows the hosts to where they are now
  chm_ssh_config_write
}

cmd_device_discover() {
  chm_site
  chm_discover "${CLI_OPT[from]:-}"
  anfs_json_on || [[ ! -t 1 ]] || echo "chm device ls shows what was found and what to do next; chm host ls, the hosts" >&2
  if anfs_json_on; then cmd_device_list; fi
}

# The devices of the site's discovery, as rows: device, status, mac, ip, name, vendor, tool,
# address. A
# known device is its host's name (status known); a MAC another tool published (cm's hosts.d:
# csm's VMs) is that tool's, by the name it gave (status published, tool its name, address the
# one it published); an unknown one
# is its address (what chm device define takes; status unknown).
chm_network_rows() {
  local dev st mac ip name vendor tool pname paddr pmac ptool
  local -A pub_name=() pub_tool=() pub_addr=()
  [[ -f "$SITE_DISCOVERED" ]] || return 0
  while read -r pname paddr pmac ptool; do
    [[ -n "$pname" && -n "$pmac" && "$pmac" != - ]] || continue
    pub_name[${pmac^^}]="$pname" pub_tool[${pmac^^}]="$ptool" pub_addr[${pmac^^}]="${paddr#-}"
  done < <(cm_hosts_published)
  # shellcheck disable=SC2016 # yq's strenv, not the shell's
  while IFS="$ANFS_US" read -r dev st mac ip name vendor; do
    tool="" paddr=""
    if [[ "$st" == unknown && -n "$mac" && -n "${pub_name[${mac^^}]:-}" ]]; then
      dev="${pub_name[${mac^^}]}" st=published tool="${pub_tool[${mac^^}]}" paddr="${pub_addr[${mac^^}]}"
    fi
    anfs_row "$dev" "$st" "$mac" "$ip" "$name" "$vendor" "$tool" "$paddr"
  done < <(chm_yq_rows '
    ((.all.hosts // {}) | to_entries | .[] |
       [.key, "known", .value.discovered_mac // "", .value.ansible_host // "",
        .value.discovered_name // "", .value.discovered_vendor // ""] | join(strenv(US))),
    ((.all.children.unknown.hosts // {}) | to_entries | .[] |
       [.value.ansible_host // "", "unknown", .value.discovered_mac // "", .value.ansible_host // "",
        .value.discovered_name // "", .value.discovered_vendor // ""] | join(strenv(US)))' "$SITE_DISCOVERED")
}

# Rows sorted by their address (the field <n>, 1-based), numerically, octet by octet
chm_sort_by_ip() {
  local n="$1"
  awk -F "$ANFS_US" -v n="$n" '{ split($n, o, "."); printf "%03d%03d%03d%03d%s%s\n", o[1], o[2], o[3], o[4], FS, $0 }' |
    LC_ALL=C sort -s -t "$ANFS_US" -k1,1 | cut -d "$ANFS_US" -f2-
}

cmd_device_list() {
  local only_unknown="${CLI_OPT[unknown]:-false}" pending="${CLI_OPT[pending]:-false}"
  cm_require_yq
  chm_site
  chm_current_load
  chm_device_rows | awk -F "$ANFS_US" -v u="$only_unknown" -v p="$pending" \
      '(u != "true" || $3 == "discovered") && (p != "true" || $3 != "adopted")' |
    chm_device_table
  chm_discover_note
}

# A device by its name (defined) or its address (discovered): its STATUS and NEXT, and what
# hosts.yml and the discovery say
cmd_device_show() {
  local ref="$1" name role os mac target row
  cm_require_yq
  chm_site
  chm_current_load
  row="$(chm_device_rows | awk -F "$ANFS_US" -v r="$ref" '$2 == r' | head -n1)"
  [[ -n "$row" ]] || anfs_die "$SITE_NAME has no device $ref (chm device ls)"
  local _k dev status next dmac ip vendor cmd tool
  IFS="$ANFS_US" read -r _k dev status next role os dmac ip target vendor cmd tool <<< "$row"
  if anfs_json_on; then
    anfs_result device "$dev" status "$status" next "$next" next_command "$cmd" role "$role" os "$os" \
      mac "$dmac" ip "$ip" target "$target" vendor "$vendor" tool "$tool"
    return 0
  fi
  printf '%-9s %s\n' Device: "$dev" Status: "$status" Next: "${cmd:--}" Role: "${role:--}" OS: "${os:--}" \
    MAC: "${dmac:--}" IP: "${ip:--}" Target: "${target:--}" Vendor: "${vendor:--}"
  if [[ -n "$tool" ]]; then
    printf '\nPublished by %s (cm'"'"'s hosts.d): chm does not manage it\n' "$tool"
  elif [[ "$status" != discovered ]]; then
    printf '\nDefined (%s):\n' "$(anfs_display "$SITE_INV/hosts.yml")"
    HOST="$dev" yq '.all.hosts[strenv(HOST)]' "$SITE_INV/hosts.yml" | sed 's/^/  /'
  fi
  chm_discover_note
}
