# cim: the devices as defined, and the hosts. inventory/hosts.yml says what each device is (role)
# and what it should run (os), with its identity (mac_address) and address (target_ip); the
# discovery says where it is now. `device define` puts a discovered device in hosts.yml; once
# `device enroll` passed it is a host (hoststate.sh). Sourced by cim.sh; functions only.

# --role KIND: what a kind of device declares. kind -> "role os prefix" (prefix: its name's, the
# index follows: node3). Every host declares both role and os (zz-groups.yml is strict); a device
# cim never configures is role and os unmanaged. Its address comes from the site's ip_blocks entry for its
# role (group_vars/all.yml): the IP plan is the site's data. A role with no block (unmanaged)
# keeps the address it has.
# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
declare -A CIM_DEVICE_KINDS=(
  [backplane]="backplane raspios bp"
  [pikvm]="kvm pikvm kvm"
  [jetkvm]="kvm jetkvm kvm"
  [truenas]="nas truenas nas"
  [node]="node debian node"
  [unmanaged]="unmanaged unmanaged gw"
)
CIM_DEVICE_KIND_ORDER="node backplane pikvm jetkvm truenas unmanaged"
CIM_NODE_OSES="debian proxmox"
# --os: the kinds that take one, and the oses each may be (the first is the kind's default). A
# backplane is a Raspberry Pi (raspios), or a Debian machine set up by hand (debian: the lab's
# node2, the machine pmm runs the lab on), whose network cim leaves as it is
declare -A CIM_KIND_OSES=([node]="$CIM_NODE_OSES" [backplane]="raspios debian")

# The os of the machine cim runs on, as a backplane's: raspios on a Raspberry Pi OS, else debian
cim_local_os() {
  if [[ -f /etc/rpi-issue ]]; then echo raspios; else echo debian; fi
}

# Read the site's settings the host commands need from group_vars/all.yml
cim_site_vars() {
  local all="$SITE_INV/group_vars/all.yml"
  SITE_LAN="$(cim_yq .lan_cidr "$all")"
  SITE_STORAGE="$(cim_yq .storage_cidr "$all")"
  SITE_POOL="$(cim_yq .lan_dhcp_pool "$all")"
  SITE_DOMAIN="$(cim_yq .site_domain "$all")"
}

# The storage address of a host: the storage network's, with the target's last octet (a host is
# .N on every network), for the roles that have a leg on it; "" otherwise
cim_storage_ip() {
  local role="$1" target="$2"
  [[ -n "$SITE_STORAGE" && -n "$target" && ( "$role" == node || "$role" == nas ) ]] || return 0
  cim_cidr_host "$SITE_STORAGE" "${target##*.}"
}

# The current address of each discovered host, by name: CURRENT[name]
declare -A CURRENT=()
cim_current_load() {
  local name ip
  CURRENT=()
  [[ -f "$SITE_DISCOVERED" ]] || return 0
  # shellcheck disable=SC2016
  while IFS="$ANFS_US" read -r name ip; do
    [[ -n "$name" ]] || continue   # yq prints an empty line for a site with no known host yet
    CURRENT[$name]="$ip"
  done < <(cim_yq_rows '(.all.hosts // {}) | to_entries | .[] | [.key, .value.ansible_host // ""] | join(strenv(US))' "$SITE_DISCOVERED")
}

# The declared hosts as rows: name, role, os, mac, target_ip (hosts.yml's order)
cim_declared_rows() {
  # shellcheck disable=SC2016
  cim_yq_rows '(.all.hosts // {}) | to_entries | .[] |
    [.key, .value.role // "", .value.os // "", .value.mac_address // "", .value.target_ip // ""] | join(strenv(US))' \
    "$SITE_INV/hosts.yml"
}

# Dies unless each name is a host: enrolled
cim_hosts_enrolled() {
  local host
  for host in "$@"; do
    cim_hosts_check "" "$host"
    cim_is_host "$host" || anfs_die "$host is not a host yet: cim device show $host (its next step)"
  done
}

# --- define ---------------------------------------------------------------------------------------

# The index a name ends in (node3 -> 3), into REPLY; 1 for none
cim_name_index() {
  [[ "$1" =~ ([0-9]+)$ ]] || return 1
  REPLY=$(( 10#${BASH_REMATCH[1]} ))
}

# The next free name of a kind: its prefix and the lowest index no host has (node4)
cim_next_name() {
  local prefix="$1" i=1
  local -A used=()
  local name
  while IFS="$ANFS_US" read -r name _; do
    [[ "$name" =~ ^${prefix}([0-9]+)$ ]] && used[$(( 10#${BASH_REMATCH[1]} ))]=1
  done < <(cim_declared_rows)
  while [[ -n "${used[$i]:-}" ]]; do i=$((i + 1)); done
  printf '%s%d\n' "$prefix" "$i"
}

# True when the site's IP plan has a block for <role> (ip_blocks.<role> in group_vars/all.yml)
cim_has_block() {
  ROLE="$1" yq -e '.ip_blocks | has(strenv(ROLE))' "$SITE_INV/group_vars/all.yml" >/dev/null 2>&1
}

# The target address of <name> in <role>'s block: the LAN's network + the block's start + the
# name's index (node3 in node: [100, 119] -> .103), into REPLY
cim_target_for() {
  local block="$1" name="$2" lo hi idx
  lo="$(BLOCK="$block" cim_yq '.ip_blocks[strenv(BLOCK)][0]' "$SITE_INV/group_vars/all.yml")"
  hi="$(BLOCK="$block" cim_yq '.ip_blocks[strenv(BLOCK)][1]' "$SITE_INV/group_vars/all.yml")"
  [[ "$lo" =~ ^[0-9]+$ && "$hi" =~ ^[0-9]+$ ]] || anfs_die "ip_blocks.$block in $SITE_NAME's group_vars/all.yml is not [first, last]: fix it, or give --target-ip"
  cim_name_index "$name" || cli_usage_err "$name has no index (e.g. ${name}1): give --target-ip"
  idx="$REPLY"
  (( idx >= 1 && lo + idx <= hi )) || anfs_die "index $idx is outside the $block block .$lo-.$hi: give --target-ip"
  REPLY="$(cim_cidr_host "$SITE_LAN" $(( lo + idx )))"
}

# Refuse a target that breaks the plan; ADD_WARNINGS for softer problems. <device>: the
# discovered entry being added (its own address is no conflict)
ADD_WARNINGS=()
cim_validate_target() {
  local name="$1" ip="$2" device="${3:-}" a b other otarget dname dip
  cim_ip2int "$ip" || cli_usage_err "$ip is not an IPv4 address"
  cim_cidr "$SITE_LAN" || anfs_die "lan_cidr $SITE_LAN is not a CIDR"
  cim_ip2int "$ip"
  (( REPLY > CIDR_NET && REPLY < CIDR_BCAST )) || anfs_die "$ip is not a usable address in $SITE_LAN"
  if [[ "$SITE_POOL" == *-* ]]; then
    a="${SITE_POOL%%-*}" b="${SITE_POOL#*-}"
    local n="$REPLY" lo hi
    cim_ip2int "${a// /}" && lo="$REPLY"
    cim_ip2int "${b// /}" && hi="$REPLY"
    if [[ -n "${lo:-}" && -n "${hi:-}" ]] && (( n >= lo && n <= hi )); then
      anfs_die "$ip is inside the DHCP pool $SITE_POOL"
    fi
  fi
  while IFS="$ANFS_US" read -r other _ _ _ otarget; do
    [[ "$other" == "$name" || "$otarget" != "$ip" ]] || anfs_fail 73 "$ip is already the target of $other"
  done < <(cim_declared_rows)
  while IFS="$ANFS_US" read -r dname _ _ dip _; do
    [[ "$dip" == "$ip" && "$dname" != "$name" && "$dname" != "$device" ]] || continue
    ADD_WARNINGS+=("$ip is in use now by $dname")
  done < <(cim_network_rows)
}

# A disk for a node's unattended install: a /dev path; a /dev/disk/by-id/ name is the stable kind
cim_validate_disk() {
  [[ "$1" == /dev/* ]] || cli_usage_err "--install-disk $1: a /dev path, e.g. /dev/disk/by-id/nvme-..."
  [[ "$1" == /dev/disk/by-id/* ]] \
    || ADD_WARNINGS+=("$1 is not a /dev/disk/by-id/ name: a /dev/sdX or nvmeXnY name can be another disk on another boot (the Ventoy drive)")
}
