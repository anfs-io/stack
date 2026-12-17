# cim's device commands: discover, list, show, define, prepare, adopt, enroll, remove. The metal
# on its way to being a host: on the LAN (discover), into hosts.yml (define), its OS (prepare, a
# node) or the OS it has (adopt, a node installed already), first contact (enroll); and out
# again (remove). Sourced by bin/cim only (not cim.sh); functions
# only.

# Completion: the kinds whose values are fixed (fast: no files read)
complete_kind() { local k; for k in $CIM_DEVICE_KIND_ORDER; do echo "$k"; done; }
# Completion has no options parsed (--role is unknown then): every kind's OSes, once each
complete_os() { printf '%s\n' ${CIM_KIND_OSES[node]} ${CIM_KIND_OSES[backplane]} | awk '!seen[$0]++'; }

cmd_device_discover() {
  cim_site
  cim_site_lock
  cim_discover "${CLI_OPT[from]:-}"
  anfs_next "cim device list"
}

cmd_device_list() {
  cim_require_yq
  cim_site
  cim_site_say
  cim_current_load
  cim_device_rows | cim_device_table
  cim_discover_note
}

# A device by its name (defined) or its address (discovered): its STATUS and NEXT, and what
# hosts.yml and the discovery say; a detail view (lib/anfs/detail.sh), device list's keys first
cmd_device_show() {
  local ref="$1" role os target row
  cim_require_yq
  cim_site
  cim_current_load
  row="$(cim_device_rows | awk -F "$ANFS_US" -v r="$ref" '!found && $2 == r { print; found = 1 }')"
  [[ -n "$row" ]] || anfs_die "$SITE_NAME has no device $ref (cim device list)"
  local _k dev status next dmac ip vendor why entry
  IFS="$ANFS_US" read -r _k dev status next role os dmac ip target vendor entry why <<< "$row"
  anfs_field device "$dev"
  anfs_field status "$status"
  cim_detail_next "$next" "$why"
  anfs_field role "$role"
  anfs_field os "$os"
  anfs_field mac "$dmac"
  anfs_field ip "$ip"
  anfs_field target "$target"
  anfs_field vendor "$vendor"
  anfs_field entry "$entry" "${entry:+cim ${entry% *} show ${entry#* }: not a device for hosts.yml}"
  anfs_field reason "$why"
  if [[ -z "$entry" && "$status" != discovered ]]; then
    anfs_block --label "Defined ($(anfs_display "$SITE_INV/hosts.yml"))" definition \
      "$(HOST="$dev" yq '.all.hosts[strenv(HOST)]' "$SITE_INV/hosts.yml")" --yaml
  fi
  anfs_detail
  cim_discover_note
}

# -i's candidates for --install-disk: the host's disks, when cim can log in to it already (a node
# with its key, e.g. to replace one); none otherwise (a node being prepared: read them in its
# installer's shell, ls -l /dev/disk/by-id)
complete_disk() {
  local host="${CLI_COMPLETE_ARGS[1]:-${CLI_COMPLETE_ARGS[0]:-}}" ip user
  cim_site 2>/dev/null || return 0
  H="$host" yq -e '.all.hosts | has(strenv(H))' "$SITE_INV/hosts.yml" >/dev/null 2>&1 || return 0
  cim_current_load 2>/dev/null || return 0
  ip="${CURRENT[$host]:-}"
  [[ -n "$ip" ]] || return 0
  user="$(cim_ssh_user "$(H="$host" cim_yq '.all.hosts[strenv(H)].role' "$SITE_INV/hosts.yml")" \
                       "$(H="$host" cim_yq '.all.hosts[strenv(H)].os' "$SITE_INV/hosts.yml")")"
  [[ -n "$user" ]] || return 0
  ( cim_agent_start >/dev/null 2>&1
    # shellcheck disable=SC2086 # PIKVM_SSH_OPTS is words
    timeout 10 ssh -o BatchMode=yes -o ConnectTimeout=3 $PIKVM_SSH_OPTS "$user@$ip" \
      'ls -1 /dev/disk/by-id/ | grep -v -- "-part[0-9]*$" | sed "s|^|/dev/disk/by-id/|"' 2>/dev/null ) || true
}

cmd_device_define() {
  local ref="$1" name="${2:-}" kind="${CLI_OPT[role]:-}" os="${CLI_OPT[os]:-}" target="${CLI_OPT[target-ip]:-}"
  local disk="${CLI_OPT[install-disk]:-}" dry="${CLI_OPT[dry-run]:-false}"
  local mac="" current="" device="" dstatus drow role prefix w
  local -a parts=() changes=()
  cim_require_yq
  cim_site
  cim_site_vars
  [[ -n "$SITE_LAN" ]] || anfs_die "$SITE_NAME has no lan_cidr in group_vars/all.yml"
  ADD_WARNINGS=()
  [[ -z "$disk" ]] || cim_validate_disk "$disk"

  # A defined device by its name: what it lacks is filled in (its MAC, its install disk)
  local declared=false dmac ddisk
  if [[ -z "$name" ]] && H="$ref" yq -e '.all.hosts | has(strenv(H))' "$SITE_INV/hosts.yml" >/dev/null 2>&1; then
    name="$ref" ref=""
  fi

  # The device: a discovered one, by its address or MAC; or a MAC alone (a device not on now)
  if [[ -n "$ref" ]]; then
    local is_mac=false
    [[ ! "$ref" =~ ^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}$ ]] || is_mac=true
    drow="$(cim_network_rows | awk -F "$ANFS_US" -v r="$ref" -v m="${ref^^}" '!found && ($4 == r || toupper($3) == m) { print; found = 1 }')"
    if [[ -n "$drow" ]]; then
      IFS="$ANFS_US" read -r device dstatus mac current _ <<< "$drow"
      [[ "$dstatus" != published ]] \
        || anfs_fail 73 "$ref is $device, put on the LAN by $(awk -F "$ANFS_US" '{ split($7, e, "/"); print e[1] == "services" ? "service " e[2] : e[1] " " e[2] }' <<< "$drow"): that entry's, not a device for hosts.yml"
      [[ "$dstatus" != known || "$device" == "$name" ]] || anfs_fail 73 "$ref is $device already, in hosts.yml"
      [[ "$dstatus" == known ]] && device="" || device="host_${current//./_}"
    elif $is_mac; then
      mac="${ref^^}"
    else
      anfs_die "no discovered device at $ref (cim device discover; or give its MAC to define a device that is off)"
    fi
  fi

  if [[ -n "$name" ]] && H="$name" yq -e '.all.hosts | has(strenv(H))' "$SITE_INV/hosts.yml" >/dev/null 2>&1; then
    declared=true
    [[ -z "$kind$os$target" ]] || cli_usage_err "$name is defined already: define fills in its MAC and install disk (edit hosts.yml for the rest)"
    dmac="$(H="$name" cim_yq '.all.hosts[strenv(H)].mac_address' "$SITE_INV/hosts.yml")"
    ddisk="$(H="$name" cim_yq '.all.hosts[strenv(H)].install_disk' "$SITE_INV/hosts.yml")"
    role="$(H="$name" cim_yq '.all.hosts[strenv(H)].role' "$SITE_INV/hosts.yml")"
    if [[ -n "$mac" && "${mac^^}" != "${dmac^^}" ]]; then
      [[ -z "$dmac" ]] || anfs_fail 73 "$name is defined already, with MAC $dmac"
      changes+=(mac_address "$mac")
    fi
    if [[ -n "$disk" && "$disk" != "$ddisk" ]]; then
      [[ "$role" == node ]] || cli_usage_err "--install-disk is a node's (the disk its unattended install takes); $name is a $role"
      changes+=(install_disk "$disk")
    fi
    ((${#changes[@]})) || cli_usage_err "$name is defined already, with nothing to fill in: give its MAC (a device), or --install-disk (-i asks)"
    target="$(H="$name" cim_yq '.all.hosts[strenv(H)].target_ip' "$SITE_INV/hosts.yml")"
    [[ -z "$target" ]] || cim_validate_target "$name" "$target" "$device"
  else
    [[ -n "$mac" ]] || cli_usage_err "$ref: a new device is defined from a discovered one (its address or MAC)"
    [[ -n "$kind" ]] || cli_usage_err "--role is needed for a new device: $CIM_DEVICE_KIND_ORDER"
    [[ -n "${CIM_DEVICE_KINDS[$kind]:-}" ]] || cli_usage_err "--role $kind is not a kind: $CIM_DEVICE_KIND_ORDER"
    read -ra parts <<< "${CIM_DEVICE_KINDS[$kind]}"
    role="${parts[0]}" prefix="${parts[2]}"
    if [[ -n "$os" ]]; then
      [[ -n "${CIM_KIND_OSES[$kind]:-}" ]] \
        || cli_usage_err "--os is a node's ($CIM_NODE_OSES) or a backplane's (${CIM_KIND_OSES[backplane]}); a $kind is ${parts[1]}"
      [[ " ${CIM_KIND_OSES[$kind]} " == *" $os "* ]] || cli_usage_err "--os for a $kind: ${CIM_KIND_OSES[$kind]}"
    else
      os="${parts[1]}"
    fi
    [[ -z "$disk" || "$role" == node ]] || cli_usage_err "--install-disk is a node's (the disk its unattended install takes)"
    [[ -n "$name" ]] || name="$(cim_next_name "$prefix")"
    [[ "$name" =~ ^[a-z][a-z0-9-]*$ ]] || cli_usage_err "$name: a host name is lowercase letters, digits and - (a DNS label)"
    if [[ -z "$target" && "$role" == backplane && "$os" == debian ]]; then
      # a Debian backplane's network is its own (cim never moves it): its target is where it is
      [[ -n "$current" ]] || cli_usage_err "a Debian backplane keeps the address it has, and this device is not on the network: give --target-ip"
      target="$current"
    elif [[ -z "$target" ]]; then
      if cim_has_block "$role"; then
        cim_target_for "$role" "$name"
        target="$REPLY"
      else
        # no block for the role: the device keeps the address it has
        [[ -n "$current" ]] || cli_usage_err "the site's IP plan has no block for $role (ip_blocks.$role), and the device is not on the network: give --target-ip"
        target="$current"
      fi
    fi
    cim_validate_target "$name" "$target" "$device"
    changes=(mac_address "$mac" target_ip "$target" role "$role" os "$os" install_disk "$disk")
  fi

  # The plan
  if $declared; then
    anfs_info "Fill in $name's definition in $(anfs_display "$SITE_INV/hosts.yml")${current:+ (now at $current)}:"
  else
    anfs_info "Define in $(anfs_display "$SITE_INV/hosts.yml")${current:+ (the device now at $current)}:"
    anfs_info "  $name:"
  fi
  local i
  for (( i = 0; i < ${#changes[@]}; i += 2 )); do
    [[ -z "${changes[i+1]}" ]] || anfs_info "    ${changes[i]}: $(cim_hosts_scalar "${changes[i+1]}")"
  done
  for w in ${ADD_WARNINGS[@]+"${ADD_WARNINGS[@]}"}; do anfs_warn "$w"; done
  if $dry; then
    anfs_result device "$name" mac "${mac:-$dmac}" target "$target" role "${role:-}" os "${os:-}" install_disk "${disk:-${ddisk:-}}" current "$current" action "would define"
    return 0
  fi
  cim_site_lock
  anfs_confirm "this changes the site's hosts.yml" "$($declared && echo "Fill in $name?" || echo "Define $name?")"

  if $declared; then
    for (( i = 0; i < ${#changes[@]}; i += 2 )); do cim_hosts_set "$name" "${changes[i]}" "${changes[i+1]}"; done
  else
    cim_hosts_add "$name" "${changes[@]}"
  fi
  # The device's discovery entry moves from unknown to its name, so ls shows it at once
  if [[ -n "$device" && -f "$SITE_DISCOVERED" ]]; then
    NAME="$name" OLD="$device" yq -i '.all.hosts[strenv(NAME)] = .all.children.unknown.hosts[strenv(OLD)]
      | del(.all.children.unknown.hosts[strenv(OLD)])' "$SITE_DISCOVERED"
  fi
  cim_ssh_config_write
  local said=""
  for (( i = 0; i < ${#changes[@]}; i += 2 )); do
    [[ -z "${changes[i+1]}" ]] || said+="${said:+, }${changes[i]} ${changes[i+1]}"
  done
  cim_host_log_event "$name" "$($declared && echo "filled in" || echo defined): $said"
  anfs_result device "$name" mac "${mac:-$dmac}" target "$target" role "${role:-}" os "${os:-}" install_disk "${disk:-${ddisk:-}}" current "$current" action "$($declared && echo filled || echo defined)"
  anfs_item "$name" "$($declared && echo "filled in" || echo defined)" "commit $(anfs_display "$SITE_INV/hosts.yml")"
  anfs_next "cim device list"
}

# A node's OS, from the boot media: its preseed made (media.yml), then the operator boots it from
# the KVM's drive. Erases the node's install_disk, so a typed confirmation (the host's name), -y
# or not. Usage: cim_node_prepare <host> <erase: true|false>
cim_node_prepare() {
  local host="$1" erase="$2" disk target ans
  disk="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].install_disk' "$SITE_INV/hosts.yml")"
  [[ -n "$disk" ]] || anfs_fail 75 "$host has no install_disk yet: cim device define $host -i (the disk its install takes, all of it)"
  target="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")"
  cim_site_kvm
  echo "$host $($erase && echo "is to be prepared again" || echo "is to be prepared"): Debian, unattended, onto $disk, at $target. ALL OF $disk IS ERASED." >&2
  [[ -t 0 ]] || anfs_fail 77 "$host's install erases $disk: you confirm it by typing its name, which needs a terminal"
  printf 'Type %s to erase %s and install Debian on it: ' "$host" "$disk" >&2
  read -r ans || true
  [[ "$ans" == "$host" ]] || anfs_die "not confirmed: nothing done"
  if $erase; then
    # a host no more until it is enrolled again; its old host key goes (the install makes a new one)
    cim_record_forget hosts "$host"
    cim_agent_paths
    [[ ! -f "$CIM_AGENT_DIR/known_hosts" ]] || ssh-keygen -q -f "$CIM_AGENT_DIR/known_hosts" -R "$target" >/dev/null 2>&1 || true
  fi
  CIM_BECOME=true cim_playbook media media \
    || anfs_die "the boot media is not ready (above): fix that, then cim device prepare $host again"
  cim_host_log_event "$host" "prepared$($erase && echo ", erasing it (its record forgotten)"): its preseed is on the boot media, for $disk at $target; the boot steps printed"
  cat >&2 <<EOT

The boot media has $host's preseed. Now, with $KVM cabled to $host:

  1. cim media attach $host                  (the drive, to $host, through $KVM)
  2. Boot $host from the KVM's USB drive (https://$KVM_IP: power, then its boot menu)
  3. In Ventoy: the Debian ISO, Boot in normal mode, the template $host.cfg; then in Debian's
     menu, Install. The install runs unattended and reboots into Debian, at $target, with the
     site's keys.
  4. cim media detach
     cim device discover, then cim device enroll $host: it finds $host at $target.
EOT
}

cmd_device_prepare() {
  local host="$1" erase="${CLI_OPT[erase]:-false}" role
  cim_require_yq
  cim_site
  cim_site_lock
  cim_hosts_check "" "$host"
  role="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")"
  [[ "$role" == node ]] || cli_usage_err "prepare is a node's (an unattended Debian, from the boot media): $host is a $role"
  [[ -n "$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].mac_address' "$SITE_INV/hosts.yml")" ]] \
    || anfs_die "$host has no MAC yet: cim device define <its MAC> $host"
  cim_ansible_ready
  cim_discover_ensure
  cim_current_load
  if cim_is_host "$host" || cim_node_prepared "$host"; then
    $erase || anfs_fail 73 "$host is prepared already ($(cim_is_host "$host" && echo "a host" || echo "at its target, taking the site's key")): --erase prepares it again, erasing it"
  fi
  cim_node_prepare "$host" "$erase"
}

# A node installed already (by hand, by pmm, by another tool), taken as it is: nothing erased,
# nothing reinstalled, no install_disk needed. It has to be at its target, and to take the site's
# key as bootstrap_user (root) there: first contact is by the key, never a password, so a node
# that does not yet is 75 with how to put it there (by hand, once; in the lab, pmm exec). Then
# enroll, as for a prepared node.
cmd_device_adopt() {
  local host target ip user
  local -a nokey=()
  cim_require_yq
  cim_site
  cim_site_lock
  CIM_RUN_WHAT="adopt" cim_hosts_check "node" "$@"
  cim_ansible_ready
  cim_discover_ensure
  cim_current_load
  user="$(cim_bootstrap_user)"
  for host in "$@"; do
    [[ -n "$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].mac_address' "$SITE_INV/hosts.yml")" ]] \
      || anfs_die "$host has no MAC yet: cim device define <its MAC> $host"
    ! cim_is_host "$host" || anfs_fail 73 "$host is a host already (cim host show $host): adopt is for an installed node cim has not enrolled"
    target="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")"
    ip="${CURRENT[$host]:-}"
    [[ -n "$ip" ]] || anfs_die "$host is not on the network (cim device discover; off? power it on)"
    [[ "$ip" == "$target" ]] \
      || anfs_die "$host is at $ip, not its target $target: adopt takes a node as it is, so its target_ip in hosts.yml is where it is ($ip), or it is moved there by hand first"
    cim_key_works "$user" "$target" || nokey+=("$host")
  done
  ((${#nokey[@]} == 0)) || cim_adopt_first_contact "$user" "${nokey[@]}"
  for host in "$@"; do
    cim_host_log_event "$host" "adopted: installed already, at its target, taking the site's key as $user; taken as it is (nothing erased), enroll next"
  done
  anfs_note "adopting $*: installed already, taken as it is (nothing erased or reinstalled); enroll next"
  cmd_device_enroll "$@"
}

# The steps for nodes to adopt that do not take the site's key yet: by hand, once, or the lab's
# pmm exec; then 75. Usage: cim_adopt_first_contact <user> <host>...
cim_adopt_first_contact() {
  local user="$1" pub host home=/root
  shift
  [[ "$user" == root ]] || home="/home/$user"
  cim_key_resolve
  pub="$KEY_PUB cim@$SITE_NAME"
  cat >&2 <<EOT
$* $( (( $# == 1 )) && echo "does" || echo "do") not take the site's key as $user yet. cim never uses a password: put the
site's public key (below) in $user's authorized_keys on each, once, from a console or an ssh you
have already:

  echo '$pub' >> $home/.ssh/authorized_keys

On Proxmox VE, root's authorized_keys is /etc/pve/priv/authorized_keys, which the cluster
shares: on a node that is in a cluster already, one append is every member's.

In a pmm lab, from the machine pmm runs on (pmm exec runs it as the machine's own user, through
its own key):

$(for host in "$@"; do printf "  pmm exec %s -- sudo sh -c \"echo '%s' >> %s/.ssh/authorized_keys\"\n" "$host" "$pub" "$home"; done)

Then: cim device adopt $*
EOT
  anfs_fail 75 "$*: the site's key first (above)"
}

cmd_device_enroll() {
  local host role os ip user become=false
  cim_require_yq
  cim_site
  cim_site_lock
  CIM_RUN_WHAT="enroll" cim_hosts_check "node pikvm truenas backplane" "$@"
  cim_ansible_ready
  cim_discover_ensure
  cim_current_load
  for host in "$@"; do
    role="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")"
    os="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].os' "$SITE_INV/hosts.yml")"
    [[ -n "$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].mac_address' "$SITE_INV/hosts.yml")" ]] \
      || anfs_die "$host has no MAC yet: cim device define <its MAC> $host"
    case "$role" in
      backplane) become=true ;;
      node)
        # enroll never prepares: a node that is not prepared yet is cim device prepare's
        if ! cim_node_prepared "$host"; then
          cim_is_host "$host" && anfs_die "$host is a host, and the site key does not log in to it at its target: cim host show $host (cim device prepare $host --erase prepares it again, erasing it)"
          anfs_fail 75 "$host is not prepared yet (not at its target with the site's key): cim device prepare $host first (installed already? cim device adopt $host)"
        fi ;;
      nas)
        # a TrueNAS that does not take the key yet: the operator's first contact, in its UI
        ip="${CURRENT[$host]:-}"
        [[ -n "$ip" ]] || anfs_die "$host is not on the network (cim device list)"
        user="$(cim_ssh_user nas truenas)"
        cim_key_works "$user" "$ip" || cim_first_contact_truenas "$host" "$ip" "$user" ;;
    esac
  done
  anfs_confirm "enroll logs in to $* with the site's key, makes the site's keys the only ones, and sets each one's address" "Enroll $*?"
  # A PiKVM's root takes the site key before the play can: when it does not yet, the key is put
  # there once with pikvm copy-id, and the operator types root's password into it. It runs in the
  # site's agent, which holds the site key alone: copy-id installs the agent's keys, so no key
  # file is needed (the private key may only be in CIM_SSH_PRIVATE_KEY)
  for host in "$@"; do
    os="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].os' "$SITE_INV/hosts.yml")"
    [[ "$os" == pikvm ]] || continue
    ip="${CURRENT[$host]:-}"
    [[ -n "$ip" ]] || anfs_die "$host is not on the network (cim device list)"
    cim_key_works root "$ip" && continue
    [[ -t 0 ]] || anfs_fail 77 "$host does not take the site's key yet: pikvm copy-id asks for root's password, run it in a terminal"
    ( cim_agent_start
      cim_run pikvm copy-id -H "root@$ip" ) \
      || anfs_die "pikvm copy-id could not put the site's key on $host"
  done
  CIM_RECORD=enroll CIM_BECOME="$become" cim_playbook enroll "enroll-$(cim_limit "$@" | tr , -)" -l "$(cim_limit "$@")"
  anfs_next "cim host apply $*"
}

# Out of hosts.yml: its block, its record, its host key (its log stays, its history). Only once
# it is out of the cluster:
# neither in cluster.yml's members nor in those the cluster's last apply made.
cmd_device_remove() {
  local dev="$1" target addr
  cim_require_yq
  cim_site
  cim_site_lock
  cim_hosts_check "" "$dev"
  if grep -qxF -- "$dev" <<< "$(cim_cluster_members)"; then
    anfs_die "$dev is a member of the cluster (cluster.yml): take it out there, cim cluster plan, cim cluster apply, then remove it"
  fi
  cim_cluster_applied_members
  [[ " $REPLY " != *" $dev "* ]] \
    || anfs_die "$dev is still in the cluster its last apply made: cim cluster apply takes it out first (cim cluster plan shows it)"
  target="$(HOST="$dev" cim_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")"
  cim_current_load
  anfs_confirm "remove takes $dev out of hosts.yml, and forgets its record and its host key" "Remove $dev?"
  cim_hosts_remove "$dev"
  cim_record_forget hosts "$dev"
  cim_agent_paths
  for addr in "$target" "${CURRENT[$dev]:-}"; do
    [[ -n "$addr" && -f "$CIM_AGENT_DIR/known_hosts" ]] || continue
    ssh-keygen -q -f "$CIM_AGENT_DIR/known_hosts" -R "$addr" >/dev/null 2>&1 || true
  done
  cim_ssh_config_write
  cim_host_log_event "$dev" "removed: out of hosts.yml, its record and its host key forgotten (this log is kept)"
  anfs_item "$dev" removed "commit $(anfs_display "$SITE_INV/hosts.yml")"
  anfs_result device "$dev" action removed
}
