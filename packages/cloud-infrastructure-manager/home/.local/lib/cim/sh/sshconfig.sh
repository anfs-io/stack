# cim: ssh to a site's hosts. The site's agent (agent.sh: one per site, holding only the site key
# for CIM_AGENT_LIFETIME), and what cim knows from the inventory: the ssh user of each host, and
# the host entries, $CIM_AGENT_DIR/config (Host <host>.<site> and the FQDN), which
# ~/.ssh/config.d/05-cim.conf includes, pointing ssh at that agent and that key alone. Sourced
# by cim.sh; functions only.

# The site's agent, running with the site key (cim_agent_ensure: started, loaded when it has to
# be; no key is 77), and what the tools a run uses need to reach the hosts with it alone:
# Ansible's key file (the key's public half, which pins ssh to it) and ssh options, and pikvm's
# (the stack tool a play runs). Exports them with SSH_AUTH_SOCK.
cim_agent_start() {
  cim_agent_ensure
  export ANSIBLE_PRIVATE_KEY_FILE="$CIM_SITE_PUB"
  export ANSIBLE_SSH_COMMON_ARGS="-o IdentitiesOnly=yes -o UserKnownHostsFile=$CIM_AGENT_DIR/known_hosts -o BatchMode=yes"
  export PIKVM_SSH_OPTS="-o IdentitiesOnly=yes -o IdentityFile=$CIM_SITE_PUB -o UserKnownHostsFile=$CIM_AGENT_DIR/known_hosts -o StrictHostKeyChecking=accept-new -o BatchMode=yes -o ConnectTimeout=10"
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

# The site's host entries ($CIM_AGENT_DIR/config): each host cim can ssh to, at the address the
# discovery last saw it at (its target when it was not seen), written atomically. Names:
# <host>.<site>, the FQDN. In BatchMode with a connect timeout; when the site's agent holds no
# key (not running: a reboot clears the runtime dir; or its lifetime ran out) ssh to them stops
# at once and says to run cim site agent, never falling back to site.pub or a prompt.
cim_ssh_config_write() {
  local name role os target user addr tmp out domain
  cim_agent_paths
  out="$CIM_AGENT_DIR/config"
  cim_site_vars
  cim_current_load
  domain="$SITE_DOMAIN"
  mkdir -p "$CIM_AGENT_DIR" && chmod 700 "$CIM_AGENT_DIR"
  tmp="$(mktemp "$out.XXXXXX")"
  {
    echo "# $SITE_NAME's hosts, made by cim from hosts.yml and the discovery: edit hosts.yml, not this."
    echo "# Included by ~/.ssh/config.d/05-cim.conf. The key: the site's agent (cim site agent)."
    while IFS="$ANFS_US" read -r name role os _ target; do
      user="$(cim_ssh_user "$role" "$os")"
      [[ -n "$user" ]] || continue
      addr="${CURRENT[$name]:-$target}"
      [[ -n "$addr" ]] || continue
      printf '\nHost %s.%s%s\n  HostName %s\n  User %s\n' "$name" "$SITE_NAME" "${domain:+ $name.$domain}" "$addr" "$user"
    done < <(cim_declared_rows)
    printf '\nMatch originalhost "*.%s%s" !exec "SSH_AUTH_SOCK=%s ssh-add -l >/dev/null 2>&1"\n' \
      "$SITE_NAME" "${domain:+,*.$domain}" "'$CIM_AGENT_SOCK'"
    printf "  ProxyCommand sh -c 'echo \"cim: the agent of site %s holds no key (not running, or its lifetime ran out): cim site agent\" >&2; exit 1'\n" "$SITE_NAME"
    printf '\nHost *.%s%s\n' "$SITE_NAME" "${domain:+ *.$domain}"
    printf '  IdentityAgent %s\n  IdentityFile %s\n  IdentitiesOnly yes\n' "$CIM_AGENT_SOCK" "$CIM_SITE_PUB"
    printf '  UserKnownHostsFile %s\n  StrictHostKeyChecking accept-new\n' "$CIM_AGENT_DIR/known_hosts"
    printf '  BatchMode yes\n  ConnectTimeout 10\n'
  } > "$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$out"
}
