# chm: the devices as defined, and the hosts. inventory/hosts.yml says what each device is (role)
# and what it should run (os), with its identity (mac_address) and address (target_ip); the
# discovery says where it is now. `device define` puts a discovered device in hosts.yml; once
# `device adopt` passed it is a host (hoststate.sh). Sourced by
# bin/chm; functions only.

# --role KIND: what a kind of device declares. kind -> "role os prefix" (prefix: its name's, the
# index follows: node3). Every host declares both role and os (zz-groups.yml is strict); a device
# chm never configures is role and os unmanaged. Its address comes from the site's ip_blocks entry for its
# role (group_vars/all.yml): the IP plan is the site's data. A role with no block (unmanaged)
# keeps the address it has.
declare -A CHM_KINDS=(
  [backplane]="backplane raspios bp"
  [pikvm]="kvm pikvm kvm"
  [jetkvm]="kvm jetkvm kvm"
  [truenas]="nas truenas nas"
  [node]="node debian node"
  [unmanaged]="unmanaged unmanaged gw"
)
CHM_KIND_ORDER="node backplane pikvm jetkvm truenas unmanaged"
CHM_NODE_OSES="debian proxmox"

# Read the site's settings the host commands need from group_vars/all.yml
chm_site_vars() {
  local all="$SITE_INV/group_vars/all.yml"
  SITE_LAN="$(cm_yq .lan_cidr "$all")"
  SITE_STORAGE="$(cm_yq .storage_cidr "$all")"
  SITE_POOL="$(cm_yq .lan_dhcp_pool "$all")"
  SITE_DOMAIN="$(cm_yq .site_domain "$all")"
}

# The storage address of a host: the storage network's, with the target's last octet (a host is
# .N on every network), for the roles that have a leg on it; "" otherwise
chm_storage_ip() {
  local role="$1" target="$2"
  [[ -n "$SITE_STORAGE" && -n "$target" && ( "$role" == node || "$role" == nas ) ]] || return 0
  cm_cidr_host "$SITE_STORAGE" "${target##*.}"
}

# The current address of each discovered host, by name: CURRENT[name]
declare -A CURRENT=()
chm_current_load() {
  local name ip
  CURRENT=()
  [[ -f "$SITE_DISCOVERED" ]] || return 0
  # shellcheck disable=SC2016
  while IFS="$ANFS_US" read -r name ip; do
    [[ -n "$name" ]] || continue   # yq prints an empty line for a site with no known host yet
    CURRENT[$name]="$ip"
  done < <(chm_yq_rows '(.all.hosts // {}) | to_entries | .[] | [.key, .value.ansible_host // ""] | join(strenv(US))' "$SITE_DISCOVERED")
}

# The declared hosts as rows: name, role, os, mac, target_ip (hosts.yml's order)
chm_declared_rows() {
  # shellcheck disable=SC2016
  chm_yq_rows '(.all.hosts // {}) | to_entries | .[] |
    [.key, .value.role // "", .value.os // "", .value.mac_address // "", .value.target_ip // ""] | join(strenv(US))' \
    "$SITE_INV/hosts.yml"
}

# A host's STATUS and NEXT: hoststate.sh

cmd_host_list() {
  cm_require_yq
  chm_site
  chm_site_vars
  chm_current_load
  chm_probe_hosts
  chm_host_rows | chm_host_table
  chm_discover_note
  if [[ -t 2 ]] && ! anfs_json_on; then
    $CHM_PROBED || anfs_warn "no site key here: chm cannot tell which hosts it reaches (cm site key)"
    local n
    n="$(chm_device_rows | awk -F "$ANFS_US" '$4 != "-" && $3 != "adopted"' | grep -c . || true)"
    [[ "$n" -eq 0 ]] || echo "$n device(s) on their way: chm device ls" >&2
  fi
}

# Dies unless each name is a host: adopted
chm_hosts_adopted() {
  local host
  for host in "$@"; do
    chm_hosts_check "" "$host"
    chm_is_host "$host" || anfs_die "$host is not a host yet: chm device show $host (its next step)"
  done
}

cmd_host_show() {
  local host="$1" role os mac target atx
  cm_require_yq
  chm_site
  chm_site_vars
  chm_current_load
  chm_hosts_adopted "$host"
  # shellcheck disable=SC2016
  IFS="$ANFS_US" read -r role os mac target atx < <(HOST="$host" chm_yq_rows '.all.hosts[strenv(HOST)] |
    [.role // "", .os // "", .mac_address // "", .target_ip // "", .atx // ""] | join(strenv(US))' "$SITE_INV/hosts.yml")
  chm_probe_hosts
  chm_host_stage "$host" "$role" "$os" "$mac" "$target"
  if anfs_json_on; then
    anfs_result host "$host" status "$STATUS" next "$NEXT" next_command "$NEXT_CMD" role "$role" os "$os" mac "$mac" current "${CURRENT[$host]:-}" \
      target "$target" storage "$(chm_storage_ip "$role" "$target")" fqdn "${SITE_DOMAIN:+$host.$SITE_DOMAIN}" \
      atx "$atx" playbook "$(chm_playbook_line) -l $host"
    return 0
  fi
  printf '%-9s %s\n' Host: "$host${SITE_DOMAIN:+ ($host.$SITE_DOMAIN)}" Status: "$STATUS" Next: "${NEXT_CMD:--}" \
    Role: "$role" OS: "${os:--}" MAC: "${mac:--}" Current: "${CURRENT[$host]:--}" Target: "${target:--}"
  [[ -z "$(chm_storage_ip "$role" "$target")" ]] || printf '%-9s %s\n' Storage: "$(chm_storage_ip "$role" "$target")"
  printf '\nDefined (%s):\n' "$(anfs_display "$SITE_INV/hosts.yml")"
  HOST="$host" yq '.all.hosts[strenv(HOST)]' "$SITE_INV/hosts.yml" | sed 's/^/  /'
  printf '\nBy hand:\n  %s -l %s\n' "$(chm_playbook_line)" "$host"
  chm_discover_note
}

# --- add ---------------------------------------------------------------------------------------

# The index a name ends in (node3 -> 3), into REPLY; 1 for none
chm_name_index() {
  [[ "$1" =~ ([0-9]+)$ ]] || return 1
  REPLY=$(( 10#${BASH_REMATCH[1]} ))
}

# The next free name of a kind: its prefix and the lowest index no host has (node4)
chm_next_name() {
  local prefix="$1" i=1
  local -A used=()
  local name
  while IFS="$ANFS_US" read -r name _; do
    [[ "$name" =~ ^${prefix}([0-9]+)$ ]] && used[$(( 10#${BASH_REMATCH[1]} ))]=1
  done < <(chm_declared_rows)
  while [[ -n "${used[$i]:-}" ]]; do i=$((i + 1)); done
  printf '%s%d\n' "$prefix" "$i"
}

# True when the site's IP plan has a block for <role> (ip_blocks.<role> in group_vars/all.yml)
chm_has_block() {
  ROLE="$1" yq -e '.ip_blocks | has(strenv(ROLE))' "$SITE_INV/group_vars/all.yml" >/dev/null 2>&1
}

# The target address of <name> in <role>'s block: the LAN's network + the block's start + the
# name's index (node3 in node: [100, 119] -> .103), into REPLY
chm_target_for() {
  local block="$1" name="$2" lo hi idx
  lo="$(BLOCK="$block" cm_yq '.ip_blocks[strenv(BLOCK)][0]' "$SITE_INV/group_vars/all.yml")"
  hi="$(BLOCK="$block" cm_yq '.ip_blocks[strenv(BLOCK)][1]' "$SITE_INV/group_vars/all.yml")"
  [[ "$lo" =~ ^[0-9]+$ && "$hi" =~ ^[0-9]+$ ]] || anfs_die "ip_blocks.$block in $SITE_NAME's group_vars/all.yml is not [first, last]: fix it, or give --target-ip"
  chm_name_index "$name" || cli_usage_err "$name has no index (e.g. ${name}1): give --target-ip"
  idx="$REPLY"
  (( idx >= 1 && lo + idx <= hi )) || anfs_die "index $idx is outside the $block block .$lo-.$hi: give --target-ip"
  REPLY="$(cm_cidr_host "$SITE_LAN" $(( lo + idx )))"
}

# Refuse a target that breaks the plan; ADD_WARNINGS for softer problems. <device>: the
# discovered entry being added (its own address is no conflict)
ADD_WARNINGS=()
chm_validate_target() {
  local name="$1" ip="$2" device="${3:-}" a b other otarget dname dip
  cm_ip2int "$ip" || cli_usage_err "$ip is not an IPv4 address"
  cm_cidr "$SITE_LAN" || anfs_die "lan_cidr $SITE_LAN is not a CIDR"
  cm_ip2int "$ip"
  (( REPLY > CIDR_NET && REPLY < CIDR_BCAST )) || anfs_die "$ip is not a usable address in $SITE_LAN"
  if [[ "$SITE_POOL" == *-* ]]; then
    a="${SITE_POOL%%-*}" b="${SITE_POOL#*-}"
    local n="$REPLY" lo hi
    cm_ip2int "${a// /}" && lo="$REPLY"
    cm_ip2int "${b// /}" && hi="$REPLY"
    if [[ -n "${lo:-}" && -n "${hi:-}" ]] && (( n >= lo && n <= hi )); then
      anfs_die "$ip is inside the DHCP pool $SITE_POOL"
    fi
  fi
  while IFS="$ANFS_US" read -r other _ _ _ otarget; do
    [[ "$other" == "$name" || "$otarget" != "$ip" ]] || anfs_fail "$EX_EXISTS" "$ip is already the target of $other"
  done < <(chm_declared_rows)
  while IFS="$ANFS_US" read -r dname _ _ dip _; do
    [[ "$dip" == "$ip" && "$dname" != "$name" && "$dname" != "$device" ]] || continue
    ADD_WARNINGS+=("$ip is in use now by $dname")
  done < <(chm_network_rows)
}

# A disk for a node's unattended install: a /dev path; a /dev/disk/by-id/ name is the stable kind
chm_validate_disk() {
  [[ "$1" == /dev/* ]] || cli_usage_err "--install-disk $1: a /dev path, e.g. /dev/disk/by-id/nvme-..."
  [[ "$1" == /dev/disk/by-id/* ]] \
    || ADD_WARNINGS+=("$1 is not a /dev/disk/by-id/ name: a /dev/sdX or nvmeXnY name can be another disk on another boot (the Ventoy drive)")
}

# -i's candidates for --install-disk: the host's disks, when chm can log in to it already (a node
# with its key, e.g. to replace one); none otherwise (a node being installed: read them in its
# installer's shell, ls -l /dev/disk/by-id)
complete_disk() {
  local host="${CLI_COMPLETE_ARGS[1]:-${CLI_COMPLETE_ARGS[0]:-}}" ip user
  chm_site 2>/dev/null || return 0
  H="$host" yq -e '.all.hosts | has(strenv(H))' "$SITE_INV/hosts.yml" >/dev/null 2>&1 || return 0
  chm_current_load 2>/dev/null || return 0
  ip="${CURRENT[$host]:-}"
  [[ -n "$ip" ]] || return 0
  user="$(chm_ssh_user "$(H="$host" cm_yq '.all.hosts[strenv(H)].role' "$SITE_INV/hosts.yml")" \
                       "$(H="$host" cm_yq '.all.hosts[strenv(H)].os' "$SITE_INV/hosts.yml")")"
  [[ -n "$user" ]] || return 0
  ( chm_agent_start >/dev/null 2>&1
    timeout 10 ssh -o BatchMode=yes -o ConnectTimeout=3 $PIKVM_SSH_OPTS "$user@$ip" \
      'ls -1 /dev/disk/by-id/ | grep -v -- "-part[0-9]*$" | sed "s|^|/dev/disk/by-id/|"' 2>/dev/null ) || true
}

cmd_device_define() {
  local ref="$1" name="${2:-}" kind="${CLI_OPT[role]:-}" os="${CLI_OPT[os]:-}" target="${CLI_OPT[target-ip]:-}"
  local disk="${CLI_OPT[install-disk]:-}" dry="${CLI_OPT[dry-run]:-false}"
  local mac="" current="" device="" dstatus drow role prefix w
  local -a parts=() changes=()
  cm_require_yq
  chm_site
  chm_site_vars
  [[ -n "$SITE_LAN" ]] || anfs_die "$SITE_NAME has no lan_cidr in group_vars/all.yml"
  ADD_WARNINGS=()
  [[ -z "$disk" ]] || chm_validate_disk "$disk"

  # A defined device by its name: what it lacks is filled in (its MAC, its install disk)
  local declared=false dmac ddisk
  if [[ -z "$name" ]] && H="$ref" yq -e '.all.hosts | has(strenv(H))' "$SITE_INV/hosts.yml" >/dev/null 2>&1; then
    name="$ref" ref=""
  fi

  # The device: a discovered one, by its address or MAC; or a MAC alone (a device not on now)
  if [[ -n "$ref" ]]; then
    local is_mac=false
    [[ ! "$ref" =~ ^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}$ ]] || is_mac=true
    drow="$(chm_network_rows | awk -F "$ANFS_US" -v r="$ref" -v m="${ref^^}" '$4 == r || toupper($3) == m { print; exit }')"
    if [[ -n "$drow" ]]; then
      IFS="$ANFS_US" read -r device dstatus mac current _ <<< "$drow"
      [[ "$dstatus" != published ]] \
        || anfs_fail "$EX_EXISTS" "$ref is $device, which $(awk -F "$ANFS_US" '{ print $7 }' <<< "$drow") published (cm's hosts.d): that tool's, not a device for hosts.yml"
      [[ "$dstatus" != known || "$device" == "$name" ]] || anfs_fail "$EX_EXISTS" "$ref is $device already, in hosts.yml"
      [[ "$dstatus" == known ]] && device="" || device="host_${current//./_}"
    elif $is_mac; then
      mac="${ref^^}"
    else
      anfs_die "no discovered device at $ref (chm device discover; or give its MAC to define a device that is off)"
    fi
  fi

  if [[ -n "$name" ]] && H="$name" yq -e '.all.hosts | has(strenv(H))' "$SITE_INV/hosts.yml" >/dev/null 2>&1; then
    declared=true
    [[ -z "$kind$os$target" ]] || cli_usage_err "$name is defined already: define fills in its MAC and install disk (edit hosts.yml for the rest)"
    dmac="$(H="$name" cm_yq '.all.hosts[strenv(H)].mac_address' "$SITE_INV/hosts.yml")"
    ddisk="$(H="$name" cm_yq '.all.hosts[strenv(H)].install_disk' "$SITE_INV/hosts.yml")"
    role="$(H="$name" cm_yq '.all.hosts[strenv(H)].role' "$SITE_INV/hosts.yml")"
    if [[ -n "$mac" && "${mac^^}" != "${dmac^^}" ]]; then
      [[ -z "$dmac" ]] || anfs_fail "$EX_EXISTS" "$name is defined already, with MAC $dmac"
      changes+=(mac_address "$mac")
    fi
    if [[ -n "$disk" && "$disk" != "$ddisk" ]]; then
      [[ "$role" == node ]] || cli_usage_err "--install-disk is a node's (the disk its unattended install takes); $name is a $role"
      changes+=(install_disk "$disk")
    fi
    ((${#changes[@]})) || cli_usage_err "$name is defined already, with nothing to fill in: give its MAC (a device), or --install-disk (-i asks)"
    target="$(H="$name" cm_yq '.all.hosts[strenv(H)].target_ip' "$SITE_INV/hosts.yml")"
    [[ -z "$target" ]] || chm_validate_target "$name" "$target" "$device"
  else
    [[ -n "$mac" ]] || cli_usage_err "$ref: a new device is defined from a discovered one (its address or MAC)"
    [[ -n "$kind" ]] || cli_usage_err "--role is needed for a new device: $CHM_KIND_ORDER"
    [[ -n "${CHM_KINDS[$kind]:-}" ]] || cli_usage_err "--role $kind is not a kind: $CHM_KIND_ORDER"
    read -ra parts <<< "${CHM_KINDS[$kind]}"
    role="${parts[0]}" prefix="${parts[2]}"
    if [[ -n "$os" ]]; then
      [[ "$kind" == node && " $CHM_NODE_OSES " == *" $os "* ]] || cli_usage_err "--os is a node's: $CHM_NODE_OSES"
    else
      os="${parts[1]}"
    fi
    [[ -z "$disk" || "$role" == node ]] || cli_usage_err "--install-disk is a node's (the disk its unattended install takes)"
    [[ -n "$name" ]] || name="$(chm_next_name "$prefix")"
    [[ "$name" =~ ^[a-z][a-z0-9-]*$ ]] || cli_usage_err "$name: a host name is lowercase letters, digits and - (a DNS label)"
    if [[ -z "$target" ]]; then
      if chm_has_block "$role"; then
        chm_target_for "$role" "$name"
        target="$REPLY"
      else
        # no block for the role: the device keeps the address it has
        [[ -n "$current" ]] || cli_usage_err "the site's IP plan has no block for $role (ip_blocks.$role), and the device is not on the network: give --target-ip"
        target="$current"
      fi
    fi
    chm_validate_target "$name" "$target" "$device"
    changes=(mac_address "$mac" target_ip "$target" role "$role" os "$os" install_disk "$disk")
  fi

  # The plan
  if ! anfs_json_on; then
    if $declared; then
      echo "Fill in $name's definition in $(anfs_display "$SITE_INV/hosts.yml")${current:+ (now at $current)}:"
    else
      echo "Define in $(anfs_display "$SITE_INV/hosts.yml")${current:+ (the device now at $current)}:"
      printf '  %s:\n' "$name"
    fi
    local i
    for (( i = 0; i < ${#changes[@]}; i += 2 )); do
      [[ -z "${changes[i+1]}" ]] || printf '    %s: %s\n' "${changes[i]}" "$(chm_hosts_scalar "${changes[i+1]}")"
    done
    for w in ${ADD_WARNINGS[@]+"${ADD_WARNINGS[@]}"}; do anfs_warn "$w"; done
  fi
  if $dry; then
    anfs_result device "$name" mac "${mac:-$dmac}" target "$target" role "${role:-}" os "${os:-}" install_disk "${disk:-${ddisk:-}}" current "$current" action "would define"
    return 0
  fi
  anfs_confirm "this changes the site's hosts.yml" "$($declared && echo "Fill in $name?" || echo "Define $name?")"

  if $declared; then
    for (( i = 0; i < ${#changes[@]}; i += 2 )); do chm_hosts_set "$name" "${changes[i]}" "${changes[i+1]}"; done
  else
    chm_hosts_add "$name" "${changes[@]}"
  fi
  # The device's discovery entry moves from unknown to its name, so ls shows it at once
  if [[ -n "$device" && -f "$SITE_DISCOVERED" ]]; then
    NAME="$name" OLD="$device" yq -i '.all.hosts[strenv(NAME)] = .all.children.unknown.hosts[strenv(OLD)]
      | del(.all.children.unknown.hosts[strenv(OLD)])' "$SITE_DISCOVERED"
  fi
  chm_ssh_config_write
  anfs_result device "$name" mac "${mac:-$dmac}" target "$target" role "${role:-}" os "${os:-}" install_disk "${disk:-${ddisk:-}}" current "$current" action "$($declared && echo filled || echo defined)"
  anfs_json_on || echo "$($declared && echo Filled in || echo Defined) $name. chm device ls shows it and its next step; commit $(anfs_display "$SITE_INV/hosts.yml")." >&2
}
