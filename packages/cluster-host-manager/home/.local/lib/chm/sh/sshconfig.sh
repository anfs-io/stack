# chm: ssh to a site's hosts. The site's agent is cm's (cm_agent_ensure: one per site, holding
# only the site key for CM_AGENT_LIFETIME); what chm adds is what it knows from the inventory:
# the ssh user of each host, and the host entries, $CM_AGENT_DIR/config (Host <host>.<site> and
# the FQDN), which cm's ~/.ssh/config.d/05-cm.conf includes, pointing ssh at that agent and that
# key alone. Sourced by bin/chm; functions only.

# The site's agent, running with the site key (cm_agent_ensure: started, loaded when it has to
# be; no key is 69), and what the tools a run uses need to reach the hosts with it alone:
# Ansible's key file (the key's public half, which pins ssh to it) and ssh options, and pikvm's
# (the stack tool a play runs). Exports them with SSH_AUTH_SOCK.
chm_agent_start() {
  cm_agent_ensure
  export ANSIBLE_PRIVATE_KEY_FILE="$CM_SITE_PUB"
  export ANSIBLE_SSH_COMMON_ARGS="-o IdentitiesOnly=yes -o UserKnownHostsFile=$CM_AGENT_DIR/known_hosts"
  export PIKVM_SSH_OPTS="-o IdentitiesOnly=yes -o IdentityFile=$CM_SITE_PUB -o UserKnownHostsFile=$CM_AGENT_DIR/known_hosts -o StrictHostKeyChecking=accept-new"
}

# The ssh user a host is reached as: the automation account, root on a PiKVM, the NAS's
# bootstrap account; "" for a host chm does not ssh to (the backplane itself, unmanaged, JetKVM)
chm_ssh_user() {
  local role="$1" os="$2"
  case "$role:$os" in
    node:*) cm_yq .automation_user "$SITE_INV/group_vars/all.yml" ;;
    kvm:pikvm) echo root ;;
    nas:truenas) cm_yq .bootstrap_user "$SITE_INV/group_vars/truenas.yml" ;;
    *) ;;
  esac
}

# The site's host entries ($CM_AGENT_DIR/config): each host chm can ssh to, at the address the discovery last saw it at
# (its target when it was not seen), written atomically. Names: <host>.<site>, the FQDN.
chm_ssh_config_write() {
  local name role os mac target user addr tmp out domain
  cm_agent_paths
  out="$CM_AGENT_DIR/config"
  chm_site_vars
  chm_current_load
  domain="$SITE_DOMAIN"
  mkdir -p "$CM_AGENT_DIR" && chmod 700 "$CM_AGENT_DIR"
  tmp="$(mktemp "$out.XXXXXX")"
  {
    echo "# $SITE_NAME's hosts, made by chm from hosts.yml and the discovery: edit hosts.yml, not this."
    echo "# Included by ~/.ssh/config.d/05-cm.conf. The key: the site's agent (cm site agent)."
    while IFS="$ANFS_US" read -r name role os mac target; do
      user="$(chm_ssh_user "$role" "$os")"
      [[ -n "$user" ]] || continue
      addr="${CURRENT[$name]:-$target}"
      [[ -n "$addr" ]] || continue
      printf '\nHost %s.%s%s\n  HostName %s\n  User %s\n' "$name" "$SITE_NAME" "${domain:+ $name.$domain}" "$addr" "$user"
    done < <(chm_declared_rows)
    printf '\nHost *.%s%s\n' "$SITE_NAME" "${domain:+ *.$domain}"
    printf '  IdentityAgent %s\n  IdentityFile %s\n  IdentitiesOnly yes\n' "$CM_AGENT_SOCK" "$CM_SITE_PUB"
    printf '  UserKnownHostsFile %s\n  StrictHostKeyChecking accept-new\n' "$CM_AGENT_DIR/known_hosts"
  } > "$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$out"
}

cmd_host_ssh() {
  local host="$1"
  shift
  cm_require_yq
  chm_site
  chm_hosts_check "" "$host"
  cm_key_resolve
  $KEY_AUTHORIZED || anfs_die "the site key is not in $SITE_NAME's ssh/authorized_keys (cm site key)"
  chm_agent_start
  chm_ssh_config_write
  local role os user addr
  role="$(HOST="$host" cm_yq '.all.hosts[strenv(HOST)].role' "$SITE_INV/hosts.yml")"
  os="$(HOST="$host" cm_yq '.all.hosts[strenv(HOST)].os' "$SITE_INV/hosts.yml")"
  user="$(chm_ssh_user "$role" "$os")"
  [[ -n "$user" ]] || anfs_die "$host is a $role${os:+ ($os)}: chm does not ssh to it"
  addr="${CURRENT[$host]:-$(HOST="$host" cm_yq '.all.hosts[strenv(HOST)].target_ip' "$SITE_INV/hosts.yml")}"
  # The site's options given here too, so it works whether or not ~/.ssh/config includes
  # 05-cm.conf; `ssh <host>.<site>` is the same through the generated config
  local -a argv=(ssh -o "IdentityAgent=$CM_AGENT_SOCK" -o "IdentityFile=$CM_SITE_PUB" -o IdentitiesOnly=yes
    -o "UserKnownHostsFile=$CM_AGENT_DIR/known_hosts" -o StrictHostKeyChecking=accept-new "$user@$addr" "$@")
  printf '$ %s   (ssh %s.%s, through the site agent)\n' "$(chm_cmdline ssh "$user@$addr" "$@")" "$host" "$SITE_NAME" >&2
  exec "${argv[@]}"
}
