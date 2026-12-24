# cim: running Ansible, for the hosts, the cluster and the boot media. One way for every playbook:
# cim's own venv and collections, the site's inventory and discovery, the site's agent holding
# only the site's key, the command printed, the output kept in a run log and each host's part of
# it in the host's log (logs.sh). Sourced by
# cim.sh; functions only.

# The environment a playbook runs in, as cim runs it (and the shows print for by hand):
# CIM_STATE is where the plays keep what they make for the site (the media role's staging);
# CIM_FOUND where the cluster's play leaves what it found, for cim cluster plan
# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
cim_ansible_env() {
  export ANSIBLE_CONFIG="$CIM_LIB_DIR/ansible/ansible.cfg"
  export ANSIBLE_COLLECTIONS_PATH="$CIM_COLLECTIONS"
  export CIM_STATE="$SITE_STATE"
  # where the cluster's play leaves what it found (a plan's in the cache: cim_cluster_found_dir)
  CIM_FOUND="$(cim_cluster_found_dir)"
  export CIM_FOUND
  export PATH="$CIM_VENV/bin:$PATH"
}

# The venv, else 69 (cim setup)
cim_ansible_require() {
  [[ -x "$CIM_VENV/bin/ansible-playbook" ]] || anfs_fail 69 "cim's toolchain is not set up here: cim setup"
}

# Refuse to start what cannot work: no venv (69), no key (77), a key the site does not allow (1)
cim_ansible_ready() {
  cim_ansible_require
  cim_key_resolve
  cim_key_require
  # the agent's paths here, in this shell: a refusal (the live runtime dir under a test) stops
  # the command, not only the subshell a key probe runs in
  cim_agent_paths
}

# The command that runs a playbook by hand for the site, as cim runs it: <playbook>, one of cim's
# by name (site, cluster, ...) or a kind's by its path
cim_playbook_line() {
  local inv
  inv="-i $(anfs_display "$SITE_INV")"
  [[ ! -f "$SITE_DISCOVERED" ]] || inv+=" -i $(anfs_display "$SITE_DISCOVERED")"
  printf 'CIM_STATE=%s ANSIBLE_CONFIG=%s ANSIBLE_COLLECTIONS_PATH=%s %s %s -e @%s -e @%s %s\n' \
    "$(anfs_display "$SITE_STATE")" \
    "$(anfs_display "$CIM_LIB_DIR/ansible/ansible.cfg")" "$(anfs_display "$CIM_COLLECTIONS")" \
    "$(anfs_display "$CIM_VENV/bin/ansible-playbook")" "$inv" "$(anfs_display "$SITE_STATE/telemetry.json")" \
    "$(anfs_display "$SITE_STATE/nfs-shares.json")" \
    "$(anfs_display "$(cim_playbook_file "${1:-site}")")"
}

# A playbook's file: one of cim's by name (playbooks/<name>.yml), or a path as it is (a kind's)
cim_playbook_file() {
  if [[ "$1" == /* ]]; then printf '%s\n' "$1"
  else printf '%s\n' "$CIM_LIB_DIR/ansible/playbooks/$1.yml"
  fi
}

# The names given exist in hosts.yml and each has a role or an os in <kinds> (space-separated;
# "" for any): dies otherwise
cim_hosts_check() {
  local kinds="$1" host role os
  shift
  for host in "$@"; do
    cim_hosts_declared "$host" || anfs_die "$SITE_NAME has no host $host (cim host list)"
    [[ -n "$kinds" ]] || continue
    role="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")"
    os="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].os' "$SITE_INV/hosts.yml")"
    [[ " $kinds " == *" $role "* || ( -n "$os" && " $kinds " == *" $os "* ) ]] \
      || anfs_die "$host is a $role${os:+ ($os)}: ${CIM_RUN_WHAT:-this} is for ${kinds// /, } hosts only, for now"
  done
}

# True when <user>@<address> takes the site's key (a subshell with the run's agent)
cim_key_works() (
  cim_agent_start
  # shellcheck disable=SC2086 # PIKVM_SSH_OPTS is words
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

Then run cim device enroll $host again: it makes the site's keys the only ones, and sets its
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
  for kind in "${!CIM_DEVICE_KINDS[@]}"; do
    read -r role os _ <<< "${CIM_DEVICE_KINDS[$kind]}"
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
# (<playbook>: one of cim's by name, or a kind's by its path)
# With CIM_CHECK=true it is the dry run (--check --diff). The run uses the site's agent, with
# only the site's key, and ssh is pointed at that key (IdentitiesOnly, its public half), so the
# operator's own keys are never offered; CIM_LOCAL=true runs it with no agent and no key (a
# read-only play on this machine). The output is kept in CIM_LOG (a new run log when unset), and
# with CIM_QUIET=true only there (a plan's run). After the run, each host its PLAY RECAP names
# gets its part in its own log (a check run's marked a plan); after a real run, CIM_RECORD
# (enroll, apply, verify, update) is recorded for each host from the PLAY RECAP. Exits with
# ansible-playbook's status.
cim_playbook() (
  local play="$1" name="$2" log rc
  shift 2
  cim_declarations_check
  local -a argv=(ansible-playbook -i "$SITE_INV")
  [[ ! -f "$SITE_DISCOVERED" ]] || argv+=(-i "$SITE_DISCOVERED")
  # the site's telemetry (sh/telemetry.sh), for the plays that send to it: cim_telemetry
  # and the NAS's shares (sh/mounts.sh), for the hosts' NFS mounts: cim_nfs_shares
  argv+=(-e "@$(cim_telemetry_vars)" -e "@$(cim_nfs_shares_vars)" "$(cim_playbook_file "$play")" "$@")
  ! ${CIM_CHECK:-false} || argv+=(--check --diff)
  # A run with sudo on the backplane (CIM_BECOME, set by the caller: the backplane is in it, or a
  # media play): Ansible asks for the password when sudo needs one (the operator's own sudo,
  # typed at the prompt; never kept)
  if ${CIM_BECOME:-false} && ! sudo -n true 2>/dev/null; then
    [[ -t 0 ]] || anfs_fail 77 "the $play play needs sudo on the backplane, which needs a password: run it in a terminal"
    argv+=(--ask-become-pass)
  fi

  cim_ansible_env
  ${CIM_LOCAL:-false} || cim_agent_start
  log="${CIM_LOG:-$(cim_log_new "$name")}"
  mkdir -p "${log%/*}"
  {
    printf '# cim %s, %s\n' "$name" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '$ %s\n' "$(cim_cmdline "${argv[@]}")"
  } > "$log"
  printf '$ %s\n' "$(cim_cmdline "${argv[@]}")" >&2
  if ${CIM_LOCAL:-false}; then
    echo "  (cim's toolchain, here, read-only; log: $(anfs_display "$log"))" >&2
  else
    echo "  (cim's toolchain; $SITE_NAME's agent, its key alone: $KEY_FP; log: $(anfs_display "$log"))" >&2
  fi
  ! ${CIM_CHECK:-false} ||
    echo "  A CHECK RUN: nothing changes; 'changed' below means 'would change', with the diff" >&2
  [[ ! -t 1 ]] || ${CIM_QUIET:-false} || export ANSIBLE_FORCE_COLOR=1
  # CIM_MASK: the names of the caller's variables whose values are masked in the run's output and
  # log (core's anfs_run_masked: a playbook kind's secrets, cim_play_run)
  local -a mask=()
  if [[ -n "${CIM_MASK:-}" ]]; then
    declare -F anfs_run_masked >/dev/null ||
      anfs_die_next "anfs source update anfs/kernel" "cim needs anfs/core 0.45.0 or newer (anfs_run_masked, to keep a kind's secrets out of its output)"
    read -ra mask <<< "$CIM_MASK"
    argv=(anfs_run_masked "${mask[@]}" -- "${argv[@]}")
  fi
  set +e
  if ${CIM_QUIET:-false}; then
    # a plan's run: its output in the log alone, the plan says what it found
    "${argv[@]}" 2>&1 | sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g' >> "$log"
    rc=${PIPESTATUS[0]}
  else
    "${argv[@]}" 2>&1 | tee >(sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g' >> "$log") >&"$(cim_out_fd)"
    rc=${PIPESTATUS[0]}
    wait "$!" 2>/dev/null || true   # the log's writer (the process substitution) done
  fi
  set -e
  printf '# exit %s\n' "$rc" >> "$log"
  cim_host_logs_split "$log" "${CIM_CHECK:-false}"
  [[ -z "${CIM_RECORD:-}" ]] || ${CIM_CHECK:-false} || cim_hosts_record "$CIM_RECORD" "$log"
  exit "$rc"
)

# A run's PLAY RECAP: one line per host, "<host> ok|failed <changed>". A host passed when it
# had no failed or unreachable task.
cim_recap() {
  awk '/^PLAY RECAP/ { r = 1; next }
    r && $2 == ":" {
      ok = ($0 ~ /unreachable=0( |$)/ && $0 ~ /failed=0( |$)/) ? "ok" : "failed"
      c = 0; if (match($0, /changed=[0-9]+/)) c = substr($0, RSTART + 8, RLENGTH - 8)
      print $1, ok, c }' "$1"
}

# The tasks a run's log says changed on <host> (a check run: would change), in order, once each,
# joined by ", ": "resolvers : The site's resolvers, through Proxmox (would set)"
# Usage: cim_changed_tasks <log> <host>
cim_changed_tasks() {
  awk -v h="changed: [$2]" '
    /^TASK \[/ { t = $0; sub(/^TASK \[/, "", t); sub(/\] \**$/, "", t); next }
    index($0, h) == 1 && !(t in seen) { seen[t] = 1; out = out (out == "" ? "" : ", ") t }
    END { print out }' "$1"
}

# The hosts' names joined for --limit
cim_limit() {
  local IFS=,
  printf '%s\n' "$*"
}

# True when any of the hosts is the backplane (its runs need sudo here)
cim_hosts_backplane() {
  local host
  for host in "$@"; do
    [[ "$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")" != backplane ]] || return 0
  done
  return 1
}

# The account a node's first contact is as (bootstrap_user, root by default)
cim_bootstrap_user() {
  local u
  u="$(cim_yq .bootstrap_user "$SITE_INV/group_vars/all.yml")"
  echo "${u:-root}"
}

# True when a node is prepared already (it runs its OS): at its target (where the discovery saw
# it, when it has), taking the site's key
cim_node_prepared() {
  local host="$1" target
  target="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")"
  [[ ! -f "$SITE_DISCOVERED" || "${CURRENT[$host]:-}" == "$target" ]] || return 1
  cim_key_works "$(cim_bootstrap_user)" "$target"
}

# The site's PiKVM (the first in hosts.yml) and its address now: KVM, KVM_IP; dies when none
cim_site_kvm() {
  KVM="$(cim_yq '[.all.hosts | to_entries | .[] | select(.value.os == "pikvm")] | .[0].key' "$SITE_INV/hosts.yml")"
  [[ -n "$KVM" ]] || anfs_die "$SITE_NAME defines no PiKVM, which presents the boot media (cim device define <ip> --role pikvm)"
  KVM_IP="${CURRENT[$KVM]:-$(HOST="$KVM" cim_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")}"
}

# True when the site defines a backplane
cim_site_has_backplane() {
  [[ -n "$(cim_yq '[.all.hosts | to_entries | .[] | select(.value.role == "backplane")] | .[0].key' "$SITE_INV/hosts.yml")" ]]
}
