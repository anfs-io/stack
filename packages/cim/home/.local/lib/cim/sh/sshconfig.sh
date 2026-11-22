# cim: ssh to a site's hosts. One agent per site, at a fixed socket in the runtime dir, holding
# only the site key for CIM_AGENT_LIFETIME; and the site's ssh config, ssh/config beside the agent
# (Host <host>.<site> and the
# FQDN), which ~/.ssh/config.d/05-cim.conf includes, pointing ssh at that agent and that key
# alone. Loading the key needs the secret (CIM_SSH_PRIVATE_KEY, or the key file); using it does
# not, so `ssh node2.sg` works from anywhere while the agent has it. Sourced by bin/cim.

# Where the sites' agents live (RUNTIME: sockets that die with the session): CIM_RUNTIME_DIR, else
# on Linux $XDG_RUNTIME_DIR/cim when that is a directory (per user, memory only, cleared at logout
# and boot), else /tmp/cim-<uid> (macOS: a socket path is capped at 104 bytes). Under bats the
# live directory is refused, set or defaulted: a test must never reach the operator's agents.
cim_runtime_dir() {
  local d="${CIM_RUNTIME_DIR:-}" live
  if [[ -z "$d" ]]; then
    if [[ "$(uname -s)" == Linux && -n "${XDG_RUNTIME_DIR:-}" && -d "$XDG_RUNTIME_DIR" ]]; then
      d="${XDG_RUNTIME_DIR%/}/cim"
    else
      d="/tmp/cim-$(id -u)"
    fi
  fi
  if [[ -n "${BATS_TEST_TMPDIR:-}" ]]; then
    for live in "/tmp/cim-$(id -u)" ${XDG_RUNTIME_DIR:+"${XDG_RUNTIME_DIR%/}/cim"}; do
      [[ "${d%/}" != "$live" ]] || anfs_die "refusing $live under a test: set CIM_RUNTIME_DIR to a directory of the test's"
    done
  fi
  printf '%s\n' "$d"
}

# The site's agent (RUNTIME) and its ssh files (STATE: the host entries, known_hosts, the key's
# public half)
cim_agent_paths() {
  local rt
  # a refusal in the substitution only ends the subshell: stop here too
  rt="$(cim_runtime_dir)" || exit 1
  [[ -n "$rt" ]] || exit 1
  CIM_AGENT_DIR="$SITE_STATE/ssh"
  CIM_AGENT_RUN="$rt/$SITE_NAME"
  CIM_AGENT_SOCK="$CIM_AGENT_RUN/agent.sock"
  CIM_AGENT_PID="$CIM_AGENT_RUN/agent.pid"
  CIM_AGENT_LOADED="$CIM_AGENT_RUN/agent.loaded"
  CIM_SITE_PUB="$CIM_AGENT_DIR/site.pub"
}

# The agent's state: running (with the site key), empty (running, no key: its lifetime ran out),
# none (not running). Into REPLY.
cim_agent_state() {
  local rc=0
  cim_agent_paths
  [[ -S "$CIM_AGENT_SOCK" ]] || { REPLY=none; return; }
  SSH_AUTH_SOCK="$CIM_AGENT_SOCK" ssh-add -l >/dev/null 2>&1 || rc=$?
  case $rc in
    0) REPLY=running ;;
    1) REPLY=empty ;;
    *) REPLY=none ;;
  esac
}

# Seconds the loaded key has left, from when it was loaded and the lifetime it got
cim_agent_left() {
  local at life
  [[ -f "$CIM_AGENT_LOADED" ]] || { echo 0; return; }
  read -r at life < "$CIM_AGENT_LOADED"
  echo $(( at + life - $(date +%s) ))
}

# CIM_AGENT_LIFETIME (8h, 30m, 3600) in seconds
cim_lifetime_seconds() {
  local t="$CIM_AGENT_LIFETIME"
  case "$t" in
    *h) echo $(( ${t%h} * 3600 )) ;;
    *m) echo $(( ${t%m} * 60 )) ;;
    *s) echo "${t%s}" ;;
    *) echo "$t" ;;
  esac
}

# The site's agent, running with the site key: started when it is not, the key loaded when it
# has none (or another one). Needs the key (cim_key_resolve first). Exports SSH_AUTH_SOCK, and
# ssh's options for the site key alone.
cim_agent_ensure() {
  local life out
  cim_agent_paths
  [[ "$KEY_SOURCE" != none ]] || anfs_fail "$EX_UNAVAIL" "$SITE_NAME has no key: cim setup makes one (cim site key)"
  life="$(cim_lifetime_seconds)"
  [[ "$life" =~ ^[0-9]+$ && "$life" -gt 0 ]] || anfs_die "CIM_AGENT_LIFETIME is $CIM_AGENT_LIFETIME: a time like 8h, 30m or 3600"
  mkdir -p "$CIM_AGENT_DIR" "$CIM_AGENT_RUN" && chmod 700 "$CIM_AGENT_DIR" "$CIM_AGENT_RUN" "${CIM_AGENT_RUN%/*}"
  # an agent from cim 0.1's first cut, whose socket was in the state directory, is stopped
  if [[ -f "$CIM_AGENT_DIR/agent.pid" ]]; then
    kill "$(cat "$CIM_AGENT_DIR/agent.pid")" 2>/dev/null || true
    rm -f "$CIM_AGENT_DIR/agent.sock" "$CIM_AGENT_DIR/agent.pid" "$CIM_AGENT_DIR/agent.loaded"
  fi
  cim_agent_state
  if [[ "$REPLY" == none ]]; then
    rm -f "$CIM_AGENT_SOCK"
    out="$(ssh-agent -a "$CIM_AGENT_SOCK" -s)" || anfs_die "could not start $SITE_NAME's ssh-agent"
    sed -n 's/^SSH_AGENT_PID=\([0-9]*\);.*/\1/p' <<< "$out" > "$CIM_AGENT_PID"
  fi
  export SSH_AUTH_SOCK="$CIM_AGENT_SOCK"
  # the site key alone: another key in it (the site key changed) is taken out
  if ! ssh-add -l 2>/dev/null | grep -q " $KEY_FP "; then
    ssh-add -D >/dev/null 2>&1 || true
    if [[ "$KEY_SOURCE" == env ]]; then
      ssh-add -q -t "$life" - <<< "$CIM_SSH_PRIVATE_KEY" 2>/dev/null || anfs_die "ssh-add refused CIM_SSH_PRIVATE_KEY"
    else
      ssh-add -q -t "$life" "$KEY_FILE" 2>/dev/null || anfs_die "ssh-add refused $(anfs_display "$KEY_FILE")"
    fi
    printf '%s %s\n' "$(date +%s)" "$life" > "$CIM_AGENT_LOADED"
  fi
  printf '%s cim@%s\n' "$KEY_PUB" "$SITE_NAME" > "$CIM_SITE_PUB"
  export ANSIBLE_PRIVATE_KEY_FILE="$CIM_SITE_PUB" ANSIBLE_SSH_COMMON_ARGS="-o IdentitiesOnly=yes"
  # what the stack tools a play runs use to reach the hosts (pikvm)
  export PIKVM_SSH_OPTS="-o IdentitiesOnly=yes -o IdentityFile=$CIM_SITE_PUB -o UserKnownHostsFile=$CIM_AGENT_DIR/known_hosts -o StrictHostKeyChecking=accept-new"
}

# Stop the site's agent: the key leaves memory now
cim_agent_stop() {
  local pid
  cim_agent_paths
  [[ ! -f "$CIM_AGENT_PID" ]] || pid="$(cat "$CIM_AGENT_PID")"
  [[ -z "${pid:-}" ]] || kill "$pid" 2>/dev/null || true
  rm -f "$CIM_AGENT_SOCK" "$CIM_AGENT_PID" "$CIM_AGENT_LOADED"
}

# One line on the agent, for a person
cim_agent_summary() {
  local left
  cim_agent_state
  case "$REPLY" in
    none) echo "not running: cim site agent loads the site key" ;;
    empty) echo "running, no key (its lifetime ran out): cim site agent loads it again" ;;
    running)
      left="$(cim_agent_left)"
      (( left > 0 )) || left=0
      printf 'the site key loaded, %dh %02dm left\n' $(( left / 3600 )) $(( left % 3600 / 60 )) ;;
  esac
}

cmd_site_agent() {
  cim_require_yq
  cim_site "${1:-}"
  if ${CLI_OPT[stop]:-false}; then
    cim_agent_stop
    anfs_json_on || anfs_info "$SITE_NAME: agent stopped, the key is out of memory"
    anfs_result site "$SITE_NAME" agent none
    return 0
  fi
  if ! ${CLI_OPT[status]:-false}; then
    cim_key_resolve
    cim_agent_ensure
    cim_ssh_config_write
  fi
  cim_agent_state
  if anfs_json_on; then
    anfs_result site "$SITE_NAME" agent "$REPLY" socket "$CIM_AGENT_SOCK" left "$([[ "$REPLY" == running ]] && cim_agent_left || echo 0)"
  else
    anfs_info "$SITE_NAME: $(cim_agent_summary)"
    [[ "$REPLY" != running ]] || anfs_info "  ssh <host>.$SITE_NAME works from anywhere until then (cim site agent --stop ends it)"
  fi
  [[ "$REPLY" == running ]]
}

# The ssh user a host is reached as: the automation account, root on a PiKVM, the NAS's
# bootstrap account; "" for a host cim does not ssh to (the backplane itself, unmanaged, JetKVM)
cim_ssh_user() {
  local role="$1" os="$2"
  case "$role:$os" in
    node:*) cim_yq .automation_user "$SITE_INV/group_vars/all.yml" ;;
    kvm:pikvm) echo root ;;
    nas:truenas) cim_yq .bootstrap_user "$SITE_INV/group_vars/truenas.yml" ;;
    *) ;;
  esac
}

# The site's ssh config (ssh/config): each host it can ssh to, at the address the discovery last saw it at
# (its target when it was not seen), written atomically. Names: <host>.<site>, the FQDN.
cim_ssh_config_write() {
  local name role os mac target user addr tmp out domain
  cim_agent_paths
  out="$CIM_AGENT_DIR/config"
  cim_site_vars
  cim_current_load
  domain="$SITE_DOMAIN"
  mkdir -p "$CIM_AGENT_DIR" && chmod 700 "$CIM_AGENT_DIR"
  rm -f "$SITE_STATE/ssh_config"   # where cim 0.1 kept it, for a while
  tmp="$(mktemp "$out.XXXXXX")"
  {
    echo "# $SITE_NAME's hosts, made by cim from hosts.yml and the discovery: edit hosts.yml, not this."
    echo "# Included by ~/.ssh/config.d/05-cim.conf. The key: the site's agent (cim site agent)."
    while IFS="$ANFS_US" read -r name role os mac target; do
      user="$(cim_ssh_user "$role" "$os")"
      [[ -n "$user" ]] || continue
      addr="${CURRENT[$name]:-$target}"
      [[ -n "$addr" ]] || continue
      printf '\nHost %s.%s%s\n  HostName %s\n  User %s\n' "$name" "$SITE_NAME" "${domain:+ $name.$domain}" "$addr" "$user"
    done < <(cim_declared_rows)
    printf '\nHost *.%s%s\n' "$SITE_NAME" "${domain:+ *.$domain}"
    printf '  IdentityAgent %s\n  IdentityFile %s\n  IdentitiesOnly yes\n' "$CIM_AGENT_SOCK" "$CIM_SITE_PUB"
    printf '  UserKnownHostsFile %s\n  StrictHostKeyChecking accept-new\n' "$CIM_AGENT_DIR/known_hosts"
  } > "$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$out"
}

cmd_host_ssh() {
  local host="$1"
  shift
  cim_require_yq
  cim_site
  cim_hosts_check "" "$host"
  cim_key_resolve
  $KEY_AUTHORIZED || anfs_die "the site key is not in $SITE_NAME's ssh/authorized_keys (cim site key)"
  cim_agent_ensure
  cim_ssh_config_write
  local role os user addr
  role="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")"
  os="$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].os' "$SITE_INV/hosts.yml")"
  user="$(cim_ssh_user "$role" "$os")"
  [[ -n "$user" ]] || anfs_die "$host is a $role${os:+ ($os)}: cim does not ssh to it"
  addr="${CURRENT[$host]:-$(HOST="$host" cim_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")}"
  # The site's options given here too, so it works whether or not ~/.ssh/config includes
  # 05-cim.conf; `ssh <host>.<site>` is the same through the generated config
  local -a argv=(ssh -o "IdentityAgent=$CIM_AGENT_SOCK" -o "IdentityFile=$CIM_SITE_PUB" -o IdentitiesOnly=yes
    -o "UserKnownHostsFile=$CIM_AGENT_DIR/known_hosts" -o StrictHostKeyChecking=accept-new "$user@$addr" "$@")
  printf '$ %s   (ssh %s.%s, through the site agent)\n' "$(cim_cmdline ssh "$user@$addr" "$@")" "$host" "$SITE_NAME" >&2
  exec "${argv[@]}"
}
