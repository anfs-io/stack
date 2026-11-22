# chm: running Ansible. One way for every command that runs a playbook: chm's own venv and
# collections, the site's inventory and discovery, the site's agent (cm's) holding only the site's
# key, the command printed, the output kept in chm's logs for the site. Sourced by bin/chm; functions only.

# The environment a playbook runs in, as chm runs it (and chm host show prints for by hand):
# CHM_STATE is where the plays keep what they make for the site (the media role's staging)
chm_ansible_env() {
  export ANSIBLE_CONFIG="$CHM_LIB/ansible/ansible.cfg"
  export ANSIBLE_COLLECTIONS_PATH="$CHM_COLLECTIONS"
  export CHM_STATE
  export PATH="$CHM_VENV/bin:$PATH"
}

# Refuse to start what cannot work: no venv, no key, a key the site does not allow
chm_ansible_ready() {
  [[ -x "$CHM_VENV/bin/ansible-playbook" ]] || anfs_fail "$EX_UNAVAIL" "chm's Ansible is not set up: chm setup"
  cm_key_resolve
  [[ "$KEY_SOURCE" != none ]] || anfs_fail "$EX_UNAVAIL" "$SITE_NAME has no key: cm site key --generate makes one (or chm setup)"
  $KEY_AUTHORIZED || anfs_die "the key from $([[ "$KEY_SOURCE" == env ]] && echo CM_SSH_PRIVATE_KEY || anfs_display "$KEY_FILE") is not in $SITE_NAME's ssh/authorized_keys: chm would lock itself out (cm site key)"
  # the agent's paths here, in this shell: a refusal (the live runtime dir under a test) stops
  # the command, not only the subshell a key probe runs in
  cm_agent_paths
}

# A discovery no older than the site's max age: run again when it is not (live, so sudo)
chm_discover_ensure() {
  chm_discover_fresh && return 0
  if [[ -f "$SITE_DISCOVERED" ]]; then
    echo "The discovery is $(cm_age "$SITE_DISCOVERED") old: discovering again first" >&2
  else
    echo "$SITE_NAME has not been discovered yet: discovering first" >&2
  fi
  chm_discover ""
}

# The names given exist in hosts.yml and each has a role or an os in <kinds> (space-separated;
# "" for any): dies otherwise
chm_hosts_check() {
  local kinds="$1" host role os
  shift
  for host in "$@"; do
    HOST="$host" yq -e '.all.hosts | has(strenv(HOST))' "$SITE_INV/hosts.yml" >/dev/null 2>&1 \
      || anfs_die "$SITE_NAME has no host $host (chm host ls)"
    [[ -n "$kinds" ]] || continue
    role="$(HOST="$host" cm_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")"
    os="$(HOST="$host" cm_yq '.all.hosts[strenv(HOST)].os' "$SITE_INV/hosts.yml")"
    [[ " $kinds " == *" $role "* || ( -n "$os" && " $kinds " == *" $os "* ) ]] \
      || anfs_die "$host is a $role${os:+ ($os)}: ${CHM_RUN_WHAT:-this} is for ${kinds// /, } hosts only, for now"
  done
}

# True when <user>@<address> takes the site's key (a subshell with the run's agent)
chm_key_works() (
  chm_agent_start
  ssh -o BatchMode=yes -o ConnectTimeout=5 $PIKVM_SSH_OPTS "$1@$2" true 2>/dev/null
)

# A TrueNAS's first contact, by hand once, in its web UI: TrueNAS keeps its users and services in
# its own database, so the key, the sudo and the SSH service are set there (the UI's ssh-copy-id).
# Exits 75 (do this, then again) with the steps and the site's public key.
chm_first_contact_truenas() {
  local host="$1" ip="$2" user="$3" pub
  cm_agent_paths
  pub="$(cat "$CM_SITE_PUB")"
  cat >&2 <<EOT
$host does not take the site's key yet. First contact is by hand, once, in its web UI:
https://$ip (log in as $user)

  1. Credentials > Users > $user > Edit:
     - Authorized Keys: paste the site's public key (below)
     - tick "Allow all sudo commands with no password"
     - Save
  2. System > Services > SSH: start it, and tick "Start Automatically"

Then run chm device adopt $host again: it makes the site's keys the only ones, and sets its
address and its storage port.

The site's public key ($SITE_NAME):
$pub
EOT
  anfs_fail 75 "$host: first contact, in its web UI (above)"
}

# Every host in hosts.yml declares a role and an os chm knows (host.sh's kinds), or no play runs.
# zz-groups.yml's strict mode makes Ansible refuse a host missing either; this also catches a
# value that is there but wrong (os: debain), which Ansible would just make a group of.
chm_declarations_check() {
  local name role os kind roles=" " oses=" $CHM_NODE_OSES " bad=()
  for kind in "${!CHM_KINDS[@]}"; do
    read -r role os _ <<< "${CHM_KINDS[$kind]}"
    roles+="$role " oses+="$os "
  done
  while IFS="$ANFS_US" read -r name role os; do
    if [[ -z "$role" ]]; then
      bad+=("$name declares no role")
    elif [[ -z "$os" ]]; then
      bad+=("$name declares no os")
    elif [[ "$roles" != *" $role "* ]]; then
      bad+=("$name: role $role is not one chm knows ($(xargs -n1 <<< "$roles" | sort -u | paste -sd' '))")
    elif [[ "$oses" != *" $os "* ]]; then
      bad+=("$name: os $os is not one chm knows ($(xargs -n1 <<< "$oses" | sort -u | paste -sd' '))")
    fi
  done < <(chm_yq_rows '(.all.hosts // {}) | to_entries | .[] | [.key, .value.role // "", .value.os // ""] | join(strenv(US))' "$SITE_INV/hosts.yml")
  ((${#bad[@]} == 0)) && return 0
  printf '%s\n' "${bad[@]/#/  }" >&2
  anfs_die "$(anfs_display "$SITE_INV/hosts.yml"): every host declares a role and an os (a device chm never configures: role and os unmanaged)"
}

# Run a playbook for the site. Usage: chm_playbook <playbook> <log name> [ansible-playbook args...]
# With CHM_CHECK=true it is the dry run (--check --diff). The run gets an ssh-agent of its own with
# only the site's key, and ssh is pointed at that key (IdentitiesOnly, its public half), so the
# operator's own keys are never offered. Exits with ansible-playbook's status.
chm_playbook() (
  local play="$1" name="$2" log stamp pub rc
  shift 2
  chm_declarations_check
  local -a argv=(ansible-playbook -i "$SITE_INV")
  [[ ! -f "$SITE_DISCOVERED" ]] || argv+=(-i "$SITE_DISCOVERED")
  argv+=("$CHM_LIB/ansible/playbooks/$play.yml" "$@")
  ! ${CHM_CHECK:-false} || argv+=(--check --diff)
  # A run with sudo on the backplane (CHM_BECOME, set by the caller: the backplane is in it, or a
  # media play): Ansible asks for the password when sudo needs one (the operator's own sudo,
  # typed at the prompt; never kept)
  if ${CHM_BECOME:-false} && ! sudo -n true 2>/dev/null; then
    [[ -t 0 ]] || anfs_fail 77 "the $play play needs sudo on the backplane, which needs a password: run it in a terminal"
    argv+=(--ask-become-pass)
  fi

  chm_ansible_env
  chm_agent_start
  mkdir -p "$CHM_STATE/logs"

  stamp="$(date +%Y%m%d-%H%M%S)"
  log="$CHM_STATE/logs/$stamp-$name.log"
  {
    printf '# chm %s, %s\n' "$name" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '$ %s\n' "$(chm_cmdline "${argv[@]}")"
  } > "$log"
  printf '$ %s\n' "$(chm_cmdline "${argv[@]}")" >&2
  echo "  (chm's Ansible; $SITE_NAME's agent, its key alone: $KEY_FP; log: $(anfs_display "$log"))" >&2
  ! ${CHM_CHECK:-false} ||
    echo "  DRY RUN: nothing changes; 'changed' below means 'would change', with the diff" >&2
  [[ ! -t 1 ]] || export ANSIBLE_FORCE_COLOR=1
  set +e
  "${argv[@]}" 2>&1 | tee >(sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g' >> "$log")
  rc=${PIPESTATUS[0]}
  wait "$!" 2>/dev/null || true   # the log's writer (the process substitution) done
  set -e
  printf '# exit %s\n' "$rc" >> "$log"
  # What the run says about each host, for its STATUS (hoststate.sh): CHM_RECORD, the fact a
  # real run records (applied, verified); a dry run records nothing
  [[ -z "${CHM_RECORD:-}" ]] || ${CHM_CHECK:-false} || chm_state_record "$CHM_RECORD" "$log"
  exit "$rc"
)

# The hosts' names joined for --limit
chm_limit() {
  local IFS=,
  printf '%s\n' "$*"
}

# The account a node's first contact is as (bootstrap_user, root by default)
chm_bootstrap_user() {
  local u
  u="$(cm_yq .bootstrap_user "$SITE_INV/group_vars/all.yml")"
  echo "${u:-root}"
}

# True when a node runs its install already: at its target (where the discovery saw it, when it
# has), taking the site's key
chm_node_installed() {
  local host="$1" target
  target="$(HOST="$host" cm_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")"
  [[ ! -f "$SITE_DISCOVERED" || "${CURRENT[$host]:-}" == "$target" ]] || return 1
  chm_key_works "$(chm_bootstrap_user)" "$target"
}

# A node's install, from the boot media: its preseed made (media.yml), then the operator boots it
# from the KVM's drive. Erases the node's install_disk, so a typed confirmation (the host's name),
# -y or not. Exits 75 with the steps: adopt again once it runs Debian. -n: says what it would do.
chm_node_install() {
  local host="$1" dry="$2" reinstall="$3" disk target kvm kvm_ip ans
  disk="$(HOST="$host" cm_yq '.all.hosts[strenv(HOST)].install_disk' "$SITE_INV/hosts.yml")"
  [[ -n "$disk" ]] || anfs_fail 75 "$host has no install_disk yet: chm device define $host -i (the disk its install takes, all of it)"
  target="$(HOST="$host" cm_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")"
  kvm="$(cm_yq '[.all.hosts | to_entries | .[] | select(.value.os == "pikvm")] | .[0].key' "$SITE_INV/hosts.yml")"
  [[ -n "$kvm" ]] || anfs_die "$host's install boots from a PiKVM's drive, and $SITE_NAME defines none (chm device define <ip> --role pikvm)"
  kvm_ip="${CURRENT[$kvm]:-$(HOST="$kvm" cm_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")}"
  echo "$host $($reinstall && echo "is to be reinstalled" || echo "does not run its install yet (not at $target with the site's key)"): Debian, unattended, onto $disk. ALL OF $disk IS ERASED." >&2
  if $dry; then
    echo "adopt would: make the boot media (chm media apply, $host's preseed), then say how to boot $host from $kvm's drive" >&2
    return 0
  fi
  [[ -t 0 ]] || anfs_fail 77 "$host's install erases $disk: adopt asks you to confirm it by name, run it in a terminal"
  printf 'Type %s to erase %s and install Debian on it: ' "$host" "$disk" >&2
  read -r ans || true
  [[ "$ans" == "$host" ]] || anfs_die "not confirmed: nothing done"
  if $reinstall; then
    # a host no more until it is adopted again; its old host key goes (the install makes a new one)
    rm -f "$SITE_STATE/hosts/$host.state"
    cm_agent_paths
    [[ ! -f "$CM_AGENT_DIR/known_hosts" ]] || ssh-keygen -q -f "$CM_AGENT_DIR/known_hosts" -R "$target" >/dev/null 2>&1 || true
  fi
  CHM_BECOME=true chm_playbook media media \
    || anfs_die "the boot media is not ready (above): fix that, then chm device adopt $host again"
  cat >&2 <<EOT

The boot media has $host's preseed. Now, with $kvm cabled to $host:

  1. pikvm msd connect --rw -H root@$kvm_ip           (the drive, to $host; read/write, or
                                                      Ventoy's Linux side finds no CD)
  2. Boot $host from the KVM's USB drive (https://$kvm_ip: power, then its boot menu)
  3. In Ventoy: the Debian ISO, Boot in normal mode, the template $host.cfg; then in Debian's
     menu, Install. The install runs unattended and reboots into Debian, at $target, with the
     site's keys.
  4. pikvm msd disconnect -H root@$kvm_ip
     chm device discover, then chm device adopt $host again: it finds $host at $target
     and finishes the adoption.
EOT
  anfs_fail 75 "$host: its install, from the boot media (above)"
}

cmd_device_adopt() {
  local dry="${CLI_OPT[dry-run]:-false}" reinstall="${CLI_OPT[reinstall]:-false}" host role os ip user
  local become=false install=""
  cm_require_yq
  chm_site
  CHM_RUN_WHAT="adopt" chm_hosts_check "node pikvm truenas backplane" "$@"
  if $reinstall; then
    (( $# == 1 )) || cli_usage_err "--reinstall takes one node"
    [[ "$(HOST="$1" cm_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")" == node ]] \
      || cli_usage_err "--reinstall is a node's: $1 is not one"
  fi
  chm_ansible_ready
  chm_discover_ensure
  chm_current_load
  for host in "$@"; do
    role="$(HOST="$host" cm_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")"
    os="$(HOST="$host" cm_yq '.all.hosts[strenv(HOST)].os' "$SITE_INV/hosts.yml")"
    [[ -n "$(HOST="$host" cm_yq '.all.hosts[strenv(HOST)].mac_address' "$SITE_INV/hosts.yml")" ]] \
      || anfs_die "$host has no MAC yet: chm device define <its MAC> $host"
    case "$role" in
      backplane) become=true ;;
      node)
        if $reinstall; then
          install="$host"
        elif ! chm_node_installed "$host"; then
          chm_is_host "$host" && anfs_die "$host is a host, and the site key does not log in to it at its target: chm host show $host (--reinstall installs it again, erasing it)"
          install="$host"
        fi ;;
      nas)
        # a TrueNAS that does not take the key yet: the operator's first contact, in its UI
        ip="${CURRENT[$host]:-}"
        [[ -n "$ip" ]] || anfs_die "$host is not on the network (chm device ls)"
        user="$(chm_ssh_user nas truenas)"
        chm_key_works "$user" "$ip" || chm_first_contact_truenas "$host" "$ip" "$user" ;;
    esac
  done
  if [[ -n "$install" ]]; then
    (( $# == 1 )) || anfs_die "$install needs its install first: adopt it on its own (chm device adopt $install)"
    chm_node_install "$install" "$dry" "$reinstall"
    return 0
  fi
  $dry || anfs_confirm "adopt logs in to $* with the site's key, makes the site's keys the only ones, and sets each one's address" "Adopt $*?"
  # A PiKVM's root takes the site key before the play can: when it does not yet, the key is put
  # there once with pikvm copy-id, and the operator types root's password into ssh-copy-id. It
  # runs in the run's agent, which holds the site key alone: copy-id installs the agent's keys,
  # so no key file is needed (the private key may only be in CM_SSH_PRIVATE_KEY)
  for host in "$@"; do
    os="$(HOST="$host" cm_yq '.all.hosts[strenv(HOST)].os' "$SITE_INV/hosts.yml")"
    [[ "$os" == pikvm ]] || continue
    ip="${CURRENT[$host]:-}"
    [[ -n "$ip" ]] || anfs_die "$host is not on the network (chm device ls)"
    chm_key_works root "$ip" && continue
    if $dry; then
      echo "$host does not take the site's key yet: adopt would run pikvm copy-id -H root@$ip (the site key, from its agent)" >&2
      continue
    fi
    [[ -t 0 ]] || anfs_fail 77 "$host does not take the site's key yet: pikvm copy-id asks for root's password, run it in a terminal"
    ( chm_agent_start
      chm_run pikvm copy-id -H "root@$ip" ) \
      || anfs_die "pikvm copy-id could not put the site's key on $host"
  done
  CHM_RECORD=adopt CHM_BECOME="$become" CHM_CHECK="$dry" chm_playbook adopt "adopt-$(chm_limit "$@" | tr , -)" -l "$(chm_limit "$@")"
  $dry || anfs_json_on || echo "Adopted $*: hosts now (chm host ls). Next: chm host update $*" >&2
}

# True when any of the hosts is the backplane (its runs need sudo here)
chm_hosts_backplane() {
  local host
  for host in "$@"; do
    [[ "$(HOST="$host" cm_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")" != backplane ]] || return 0
  done
  return 1
}

cmd_host_update() {
  local dry="${CLI_OPT[dry-run]:-false}" tags="${CLI_OPT[tags]:-}" become=false record=update
  local -a extra=()
  cm_require_yq
  chm_site
  chm_hosts_adopted "$@"
  ! chm_hosts_backplane "$@" || become=true
  chm_ansible_ready
  chm_discover_ensure
  # a run of some tags is not the host as defined: it records nothing
  [[ -z "$tags" ]] || { extra+=(--tags "$tags"); record=""; }
  $dry || anfs_confirm "update converges $* to their definitions in hosts.yml, then checks them" "Update $*?"
  CHM_RECORD="$record" CHM_BECOME="$become" CHM_CHECK="$dry" chm_playbook site "update-$(chm_limit "$@" | tr , -)" -l "$(chm_limit "$@")" "${extra[@]}"
}

cmd_host_verify() {
  local become=false
  cm_require_yq
  chm_site
  chm_hosts_adopted "$@"
  ! chm_hosts_backplane "$@" || become=true
  chm_ansible_ready
  chm_discover_ensure
  CHM_RECORD=verify CHM_BECOME="$become" chm_playbook host-verify "verify-$(chm_limit "$@" | tr , -)" -l "$(chm_limit "$@")"
}

cmd_host_upgrade() {
  local dry="${CLI_OPT[dry-run]:-false}"
  cm_require_yq
  chm_site
  chm_hosts_adopted "$@"
  CHM_RUN_WHAT="upgrade" chm_hosts_check "pikvm" "$@"
  chm_ansible_ready
  chm_discover_ensure
  $dry || anfs_confirm "upgrade brings $*'s packages up to date and reboots each one that needs it" "Upgrade $*?"
  CHM_CHECK="$dry" chm_playbook upgrade "upgrade-$(chm_limit "$@" | tr , -)" -l "$(chm_limit "$@")"
}

cmd_media_apply() {
  local dry="${CLI_OPT[dry-run]:-false}" what="this exports the boot media, mounts it on the PiKVMs and writes the image"
  local -a extra=()
  if ${CLI_OPT[boot-config]:-false}; then
    extra=(--tags boot-config)
    what="this writes the image's boot configuration (the preseeds, Debian's boot menu, ventoy.json)"
  fi
  cm_require_yq
  chm_site
  [[ -n "$(cm_yq '[.all.hosts | to_entries | .[] | select(.value.role == "backplane")] | .[0].key' "$SITE_INV/hosts.yml")" ]] \
    || anfs_die "$SITE_NAME defines no backplane (chm device define <ip> --role backplane)"
  chm_ansible_ready
  chm_discover_ensure
  $dry || anfs_confirm "$what" "Apply the boot media?"
  CHM_BECOME=true CHM_CHECK="$dry" chm_playbook media "media${extra:+-boot-config}" "${extra[@]}"
}

cmd_media_verify() {
  cm_require_yq
  chm_site
  [[ -n "$(cm_yq '[.all.hosts | to_entries | .[] | select(.value.role == "backplane")] | .[0].key' "$SITE_INV/hosts.yml")" ]] \
    || anfs_die "$SITE_NAME defines no backplane (chm device define <ip> --role backplane)"
  chm_ansible_ready
  chm_discover_ensure
  CHM_RECORD=verify CHM_BECOME=true chm_playbook host-verify media-verify
}

cmd_cluster_verify() {
  cm_require_yq
  chm_site
  [[ -x "$CHM_VENV/bin/ansible-playbook" ]] || anfs_fail "$EX_UNAVAIL" "chm's Ansible is not set up: chm setup"
  chm_discover_ensure
  # read-only and local: no key needed, so it runs on a site not bootstrapped yet too
  chm_playbook_local verify verify
}

# A local, read-only playbook: no agent, no key
chm_playbook_local() (
  local play="$1" name="$2" log rc
  chm_declarations_check
  local -a argv=(ansible-playbook -i "$SITE_INV")
  [[ ! -f "$SITE_DISCOVERED" ]] || argv+=(-i "$SITE_DISCOVERED")
  argv+=("$CHM_LIB/ansible/playbooks/$play.yml")
  chm_ansible_env
  mkdir -p "$CHM_STATE/logs"
  log="$CHM_STATE/logs/$(date +%Y%m%d-%H%M%S)-$name.log"
  printf '$ %s\n' "$(chm_cmdline "${argv[@]}")" | tee "$log" >&2
  [[ ! -t 1 ]] || export ANSIBLE_FORCE_COLOR=1
  set +e
  "${argv[@]}" 2>&1 | tee >(sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g' >> "$log")
  rc=${PIPESTATUS[0]}
  set -e
  printf '# exit %s\n' "$rc" >> "$log"
  exit "$rc"
)
