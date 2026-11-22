# cim: running Ansible. One way for every command that runs a playbook: cim's own venv and
# collections, the site's inventory and discovery, an ssh-agent of its own holding only the site's
# key, the command printed, the output kept in the site's logs. Sourced by bin/cim; functions only.

# The environment a playbook runs in, as cim runs it (and `cim site show` prints for by hand)
cim_ansible_env() {
  export ANSIBLE_CONFIG="$CIM_LIB/ansible/ansible.cfg"
  export ANSIBLE_COLLECTIONS_PATH="$CIM_DATA_HOME/collections"
  export PATH="$CIM_VENV/bin:$PATH"
}

# Refuse to start what cannot work: no venv, no key, a key the site does not allow
cim_ansible_ready() {
  [[ -x "$CIM_VENV/bin/ansible-playbook" ]] || anfs_fail "$EX_UNAVAIL" "cim's Ansible is not set up: cim setup"
  cim_key_resolve
  [[ "$KEY_SOURCE" != none ]] || anfs_fail "$EX_UNAVAIL" "$SITE_NAME has no key: cim setup makes one (cim site key)"
  $KEY_AUTHORIZED || anfs_die "the key from $([[ "$KEY_SOURCE" == env ]] && echo CIM_SSH_PRIVATE_KEY || anfs_display "$KEY_FILE") is not in $SITE_NAME's ssh/authorized_keys: cim would lock itself out (cim site key)"
}

# A discovery no older than the site's max age: run again when it is not (live, so sudo)
cim_discover_ensure() {
  cim_discover_fresh && return 0
  if [[ -f "$SITE_DISCOVERED" ]]; then
    echo "The discovery is $(cim_age "$SITE_DISCOVERED") old: discovering again first" >&2
  else
    echo "$SITE_NAME has not been discovered yet: discovering first" >&2
  fi
  cim_discover ""
}

# The names given exist in hosts.yml and each has a role or an os in <kinds> (space-separated;
# "" for any): dies otherwise
cim_hosts_check() {
  local kinds="$1" host role os
  shift
  for host in "$@"; do
    HOST="$host" yq -e '.all.hosts | has(strenv(HOST))' "$SITE_INV/hosts.yml" >/dev/null 2>&1 \
      || anfs_die "$SITE_NAME has no host $host (cim host ls)"
    [[ -n "$kinds" ]] || continue
    role="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")"
    os="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].os' "$SITE_INV/hosts.yml")"
    [[ " $kinds " == *" $role "* || ( -n "$os" && " $kinds " == *" $os "* ) ]] \
      || anfs_die "$host is a $role${os:+ ($os)}: ${CIM_RUN_WHAT:-this} is for ${kinds// /, } hosts only, for now"
  done
}

# A run reaches the hosts through the site's agent (sshconfig.sh): only the site key, offered
# alone (IdentitiesOnly, its public half), never the operator's. Kept as a name for the callers.
cim_agent_start() {
  cim_agent_ensure
  export ANSIBLE_SSH_COMMON_ARGS="-o IdentitiesOnly=yes -o UserKnownHostsFile=$CIM_AGENT_DIR/known_hosts"
}

# True when <user>@<address> takes the site's key (a subshell with the run's agent)
cim_key_works() (
  cim_agent_start
  ssh -o BatchMode=yes -o ConnectTimeout=5 $PIKVM_SSH_OPTS "$1@$2" true 2>/dev/null
)

# A TrueNAS's first contact, by hand once, in its web UI: TrueNAS keeps its users and services in
# its own database, so the key, the sudo and the SSH service are set there (the UI's ssh-copy-id).
# Exits 75 (do this, then again) with the steps and the site's public key.
cim_first_contact_truenas() {
  local host="$1" ip="$2" user="$3" pub
  cim_agent_paths
  pub="$(cat "$CIM_SITE_PUB")"
  cat >&2 <<EOT
$host does not take the site's key yet. First contact is by hand, once, in its web UI:
https://$ip (log in as $user)

  1. Credentials > Users > $user > Edit:
     - Authorized Keys: paste the site's public key (below)
     - tick "Allow all sudo commands with no password"
     - Save
  2. System > Services > SSH: start it, and tick "Start Automatically"

Then run cim device adopt $host again: it makes the site's keys the only ones, and sets its
address and its storage port.

The site's public key ($SITE_NAME):
$pub
EOT
  anfs_fail 75 "$host: first contact, in its web UI (above)"
}

# Every host in hosts.yml declares a role and an os cim knows (host.sh's kinds), or no play runs.
# zz-groups.yml's strict mode makes Ansible refuse a host missing either; this also catches a
# value that is there but wrong (os: debain), which Ansible would just make a group of.
cim_declarations_check() {
  local name role os kind roles=" " oses=" $CIM_NODE_OSES " bad=()
  for kind in "${!CIM_KINDS[@]}"; do
    read -r role os _ <<< "${CIM_KINDS[$kind]}"
    roles+="$role " oses+="$os "
  done
  while IFS="$ANFS_US" read -r name role os; do
    if [[ -z "$role" ]]; then
      bad+=("$name declares no role")
    elif [[ -z "$os" ]]; then
      bad+=("$name declares no os")
    elif [[ "$roles" != *" $role "* ]]; then
      bad+=("$name: role $role is not one cim knows ($(xargs -n1 <<< "$roles" | sort -u | paste -sd' '))")
    elif [[ "$oses" != *" $os "* ]]; then
      bad+=("$name: os $os is not one cim knows ($(xargs -n1 <<< "$oses" | sort -u | paste -sd' '))")
    fi
  done < <(cim_yq_rows '(.all.hosts // {}) | to_entries | .[] | [.key, .value.role // "", .value.os // ""] | join(strenv(US))' "$SITE_INV/hosts.yml")
  ((${#bad[@]} == 0)) && return 0
  printf '%s\n' "${bad[@]/#/  }" >&2
  anfs_die "$(anfs_display "$SITE_INV/hosts.yml"): every host declares a role and an os (a device cim never configures: role and os unmanaged)"
}

# Run a playbook for the site. Usage: cim_playbook <playbook> <log name> [ansible-playbook args...]
# With CIM_CHECK=true it is the dry run (--check --diff). The run gets an ssh-agent of its own with
# only the site's key, and ssh is pointed at that key (IdentitiesOnly, its public half), so the
# operator's own keys are never offered. Exits with ansible-playbook's status.
cim_playbook() (
  local play="$1" name="$2" log stamp pub rc
  shift 2
  cim_declarations_check
  local -a argv=(ansible-playbook -i "$SITE_INV")
  [[ ! -f "$SITE_DISCOVERED" ]] || argv+=(-i "$SITE_DISCOVERED")
  argv+=("$CIM_LIB/ansible/playbooks/$play.yml" "$@")
  ! ${CIM_CHECK:-false} || argv+=(--check --diff)
  # A run with sudo on the backplane (CIM_BECOME, set by the caller: the backplane is in it, or a
  # media play): Ansible asks for the password when sudo needs one (the operator's own sudo,
  # typed at the prompt; never kept)
  if ${CIM_BECOME:-false} && ! sudo -n true 2>/dev/null; then
    [[ -t 0 ]] || anfs_fail 77 "the $play play needs sudo on the backplane, which needs a password: run it in a terminal"
    argv+=(--ask-become-pass)
  fi

  cim_ansible_env
  cim_agent_start
  mkdir -p "$SITE_STATE/logs"

  stamp="$(date +%Y%m%d-%H%M%S)"
  log="$SITE_STATE/logs/$stamp-$name.log"
  {
    printf '# cim %s, %s\n' "$name" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '$ %s\n' "$(cim_cmdline "${argv[@]}")"
  } > "$log"
  printf '$ %s\n' "$(cim_cmdline "${argv[@]}")" >&2
  echo "  (cim's Ansible; $SITE_NAME's agent, its key alone: $KEY_FP; log: $(anfs_display "$log"))" >&2
  ! ${CIM_CHECK:-false} ||
    echo "  DRY RUN: nothing changes; 'changed' below means 'would change', with the diff" >&2
  [[ ! -t 1 ]] || export ANSIBLE_FORCE_COLOR=1
  set +e
  "${argv[@]}" 2>&1 | tee >(sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g' >> "$log")
  rc=${PIPESTATUS[0]}
  wait "$!" 2>/dev/null || true   # the log's writer (the process substitution) done
  set -e
  printf '# exit %s\n' "$rc" >> "$log"
  # What the run says about each host, for its STATUS (hoststate.sh): CIM_RECORD, the fact a
  # real run records (applied, verified); a dry run records nothing
  [[ -z "${CIM_RECORD:-}" ]] || ${CIM_CHECK:-false} || cim_state_record "$CIM_RECORD" "$log"
  exit "$rc"
)

# The hosts' names joined for --limit
cim_limit() {
  local IFS=,
  printf '%s\n' "$*"
}

# The account a node's first contact is as (bootstrap_user, root by default)
cim_bootstrap_user() {
  local u
  u="$(cim_yq .bootstrap_user "$SITE_INV/group_vars/all.yml")"
  echo "${u:-root}"
}

# True when a node runs its install already: at its target (where the discovery saw it, when it
# has), taking the site's key
cim_node_installed() {
  local host="$1" target
  target="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")"
  [[ ! -f "$SITE_DISCOVERED" || "${CURRENT[$host]:-}" == "$target" ]] || return 1
  cim_key_works "$(cim_bootstrap_user)" "$target"
}

# A node's install, from the boot media: its preseed made (media.yml), then the operator boots it
# from the KVM's drive. Erases the node's install_disk, so a typed confirmation (the host's name),
# -y or not. Exits 75 with the steps: adopt again once it runs Debian. -n: says what it would do.
cim_node_install() {
  local host="$1" dry="$2" reinstall="$3" disk target kvm kvm_ip ans
  disk="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].install_disk' "$SITE_INV/hosts.yml")"
  [[ -n "$disk" ]] || anfs_fail 75 "$host has no install_disk yet: cim device define $host -i (the disk its install takes, all of it)"
  target="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")"
  kvm="$(cim_yq '[.all.hosts | to_entries | .[] | select(.value.os == "pikvm")] | .[0].key' "$SITE_INV/hosts.yml")"
  [[ -n "$kvm" ]] || anfs_die "$host's install boots from a PiKVM's drive, and $SITE_NAME defines none (cim device define <ip> --role pikvm)"
  kvm_ip="${CURRENT[$kvm]:-$(HOST="$kvm" cim_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")}"
  echo "$host $($reinstall && echo "is to be reinstalled" || echo "does not run its install yet (not at $target with the site's key)"): Debian, unattended, onto $disk. ALL OF $disk IS ERASED." >&2
  if $dry; then
    echo "adopt would: make the boot media (cim media apply, $host's preseed), then say how to boot $host from $kvm's drive" >&2
    return 0
  fi
  [[ -t 0 ]] || anfs_fail 77 "$host's install erases $disk: adopt asks you to confirm it by name, run it in a terminal"
  printf 'Type %s to erase %s and install Debian on it: ' "$host" "$disk" >&2
  read -r ans || true
  [[ "$ans" == "$host" ]] || anfs_die "not confirmed: nothing done"
  if $reinstall; then
    # a host no more until it is adopted again; its old host key goes (the install makes a new one)
    rm -f "$SITE_STATE/hosts/$host.state"
    cim_agent_paths
    [[ ! -f "$CIM_AGENT_DIR/known_hosts" ]] || ssh-keygen -q -f "$CIM_AGENT_DIR/known_hosts" -R "$target" >/dev/null 2>&1 || true
  fi
  CIM_BECOME=true cim_playbook media media \
    || anfs_die "the boot media is not ready (above): fix that, then cim device adopt $host again"
  cat >&2 <<EOT

The boot media has $host's preseed. Now, with $kvm cabled to $host:

  1. pikvm msd connect --rw -H root@$kvm_ip           (the drive, to $host; read/write, or
                                                      Ventoy's Linux side finds no CD)
  2. Boot $host from the KVM's USB drive (https://$kvm_ip: power, then its boot menu)
  3. In Ventoy: the Debian ISO, Boot in normal mode, the template $host.cfg; then in Debian's
     menu, Install. The install runs unattended and reboots into Debian, at $target, with the
     site's keys.
  4. pikvm msd disconnect -H root@$kvm_ip
     cim device discover, then cim device adopt $host again: it finds $host at $target
     and finishes the adoption.
EOT
  anfs_fail 75 "$host: its install, from the boot media (above)"
}

cmd_device_adopt() {
  local dry="${CLI_OPT[dry-run]:-false}" reinstall="${CLI_OPT[reinstall]:-false}" host role os ip user
  local become=false install=""
  cim_require_yq
  cim_site
  CIM_RUN_WHAT="adopt" cim_hosts_check "node pikvm truenas backplane" "$@"
  if $reinstall; then
    (( $# == 1 )) || cli_usage_err "--reinstall takes one node"
    [[ "$(HOST="$1" cim_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")" == node ]] \
      || cli_usage_err "--reinstall is a node's: $1 is not one"
  fi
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
        if $reinstall; then
          install="$host"
        elif ! cim_node_installed "$host"; then
          cim_is_host "$host" && anfs_die "$host is a host, and the site key does not log in to it at its target: cim host show $host (--reinstall installs it again, erasing it)"
          install="$host"
        fi ;;
      nas)
        # a TrueNAS that does not take the key yet: the operator's first contact, in its UI
        ip="${CURRENT[$host]:-}"
        [[ -n "$ip" ]] || anfs_die "$host is not on the network (cim device ls)"
        user="$(cim_ssh_user nas truenas)"
        cim_key_works "$user" "$ip" || cim_first_contact_truenas "$host" "$ip" "$user" ;;
    esac
  done
  if [[ -n "$install" ]]; then
    (( $# == 1 )) || anfs_die "$install needs its install first: adopt it on its own (cim device adopt $install)"
    cim_node_install "$install" "$dry" "$reinstall"
    return 0
  fi
  $dry || anfs_confirm "adopt logs in to $* with the site's key, makes the site's keys the only ones, and sets each one's address" "Adopt $*?"
  # A PiKVM's root takes the site key before the play can: when it does not yet, the key is put
  # there once with pikvm copy-id, and the operator types root's password into ssh-copy-id. It
  # runs in the run's agent, which holds the site key alone: copy-id installs the agent's keys,
  # so no key file is needed (the private key may only be in CIM_SSH_PRIVATE_KEY)
  for host in "$@"; do
    os="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].os' "$SITE_INV/hosts.yml")"
    [[ "$os" == pikvm ]] || continue
    ip="${CURRENT[$host]:-}"
    [[ -n "$ip" ]] || anfs_die "$host is not on the network (cim device ls)"
    cim_key_works root "$ip" && continue
    if $dry; then
      echo "$host does not take the site's key yet: adopt would run pikvm copy-id -H root@$ip (the site key, from its agent)" >&2
      continue
    fi
    [[ -t 0 ]] || anfs_fail 77 "$host does not take the site's key yet: pikvm copy-id asks for root's password, run it in a terminal"
    ( cim_agent_start
      cim_run pikvm copy-id -H "root@$ip" ) \
      || anfs_die "pikvm copy-id could not put the site's key on $host"
  done
  CIM_RECORD=adopt CIM_BECOME="$become" CIM_CHECK="$dry" cim_playbook adopt "adopt-$(cim_limit "$@" | tr , -)" -l "$(cim_limit "$@")"
  $dry || anfs_json_on || echo "Adopted $*: hosts now (cim host ls). Next: cim host update $*" >&2
}

# True when any of the hosts is the backplane (its runs need sudo here)
cim_hosts_backplane() {
  local host
  for host in "$@"; do
    [[ "$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")" != backplane ]] || return 0
  done
  return 1
}

cmd_host_update() {
  local dry="${CLI_OPT[dry-run]:-false}" tags="${CLI_OPT[tags]:-}" become=false record=update
  local -a extra=()
  cim_require_yq
  cim_site
  cim_hosts_adopted "$@"
  ! cim_hosts_backplane "$@" || become=true
  cim_ansible_ready
  cim_discover_ensure
  # a run of some tags is not the host as defined: it records nothing
  [[ -z "$tags" ]] || { extra+=(--tags "$tags"); record=""; }
  $dry || anfs_confirm "update converges $* to their definitions in hosts.yml, then checks them" "Update $*?"
  CIM_RECORD="$record" CIM_BECOME="$become" CIM_CHECK="$dry" cim_playbook site "update-$(cim_limit "$@" | tr , -)" -l "$(cim_limit "$@")" "${extra[@]}"
}

cmd_host_verify() {
  local become=false
  cim_require_yq
  cim_site
  cim_hosts_adopted "$@"
  ! cim_hosts_backplane "$@" || become=true
  cim_ansible_ready
  cim_discover_ensure
  CIM_RECORD=verify CIM_BECOME="$become" cim_playbook host-verify "verify-$(cim_limit "$@" | tr , -)" -l "$(cim_limit "$@")"
}

cmd_host_upgrade() {
  local dry="${CLI_OPT[dry-run]:-false}"
  cim_require_yq
  cim_site
  cim_hosts_adopted "$@"
  CIM_RUN_WHAT="upgrade" cim_hosts_check "pikvm" "$@"
  cim_ansible_ready
  cim_discover_ensure
  $dry || anfs_confirm "upgrade brings $*'s packages up to date and reboots each one that needs it" "Upgrade $*?"
  CIM_CHECK="$dry" cim_playbook upgrade "upgrade-$(cim_limit "$@" | tr , -)" -l "$(cim_limit "$@")"
}

cmd_media_apply() {
  local dry="${CLI_OPT[dry-run]:-false}" what="this exports the boot media, mounts it on the PiKVMs and writes the image"
  local -a extra=()
  if ${CLI_OPT[boot-config]:-false}; then
    extra=(--tags boot-config)
    what="this writes the image's boot configuration (the preseeds, Debian's boot menu, ventoy.json)"
  fi
  cim_require_yq
  cim_site
  [[ -n "$(cim_yq '[.all.hosts | to_entries | .[] | select(.value.role == "backplane")] | .[0].key' "$SITE_INV/hosts.yml")" ]] \
    || anfs_die "$SITE_NAME defines no backplane (cim device define <ip> --role backplane)"
  cim_ansible_ready
  cim_discover_ensure
  $dry || anfs_confirm "$what" "Apply the boot media?"
  CIM_BECOME=true CIM_CHECK="$dry" cim_playbook media "media${extra:+-boot-config}" "${extra[@]}"
}

cmd_media_verify() {
  cim_require_yq
  cim_site
  [[ -n "$(cim_yq '[.all.hosts | to_entries | .[] | select(.value.role == "backplane")] | .[0].key' "$SITE_INV/hosts.yml")" ]] \
    || anfs_die "$SITE_NAME defines no backplane (cim device define <ip> --role backplane)"
  cim_ansible_ready
  cim_discover_ensure
  CIM_RECORD=verify CIM_BECOME=true cim_playbook host-verify media-verify
}

cmd_cluster_verify() {
  cim_require_yq
  cim_site
  [[ -x "$CIM_VENV/bin/ansible-playbook" ]] || anfs_fail "$EX_UNAVAIL" "cim's Ansible is not set up: cim setup"
  cim_discover_ensure
  # read-only and local: no key needed, so it runs on a site not bootstrapped yet too
  cim_playbook_local verify verify
}

# A local, read-only playbook: no agent, no key
cim_playbook_local() (
  local play="$1" name="$2" log rc
  cim_declarations_check
  local -a argv=(ansible-playbook -i "$SITE_INV")
  [[ ! -f "$SITE_DISCOVERED" ]] || argv+=(-i "$SITE_DISCOVERED")
  argv+=("$CIM_LIB/ansible/playbooks/$play.yml")
  cim_ansible_env
  mkdir -p "$SITE_STATE/logs"
  log="$SITE_STATE/logs/$(date +%Y%m%d-%H%M%S)-$name.log"
  printf '$ %s\n' "$(cim_cmdline "${argv[@]}")" | tee "$log" >&2
  [[ ! -t 1 ]] || export ANSIBLE_FORCE_COLOR=1
  set +e
  "${argv[@]}" 2>&1 | tee >(sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g' >> "$log")
  rc=${PIPESTATUS[0]}
  set -e
  printf '# exit %s\n' "$rc" >> "$log"
  exit "$rc"
)
