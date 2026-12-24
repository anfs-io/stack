# cim: the site's agent. One ssh-agent per site, at a fixed socket in the runtime dir
# ($CIM_RUNTIME/sites/<site>/), holding only the site key for CIM_AGENT_LIFETIME. Loading the key needs
# the secret (CIM_SSH_PRIVATE_KEY, or the key file); using it does not, so `ssh node2.sg`
# (through the host entries in $CIM_AGENT_DIR/config, which ~/.ssh/config.d/05-cim.conf
# includes) works from anywhere while the agent has it. Sourced by cim.sh; functions only.

# The site's agent (RUNTIME) and its ssh files (STATE, $SITE_STATE/ssh: known_hosts, the host
# entries' config, site.pub, the key's public half that pins ssh to the site key). cim_site
# first. Sets CIM_AGENT_DIR CIM_AGENT_RUN CIM_AGENT_SOCK CIM_AGENT_PID CIM_AGENT_LOADED
# CIM_SITE_PUB, and CIM_SSH_OPTS: ssh's options for the site key alone, in BatchMode with a
# connect timeout (a missing key or a host that does not answer fails at once, never a prompt).
# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
cim_agent_paths() {
  [[ -n "${SITE_STATE:-}" ]] || anfs_die "cim_agent_paths: no site (cim_site first)"
  [[ -n "${CIM_RUNTIME:-}" ]] || cim_paths
  cim_runtime_guard "$CIM_RUNTIME"
  CIM_AGENT_DIR="$SITE_STATE/ssh"
  CIM_AGENT_RUN="$CIM_RUNTIME/sites/$SITE_NAME"
  CIM_AGENT_SOCK="$CIM_AGENT_RUN/agent.sock"
  CIM_AGENT_PID="$CIM_AGENT_RUN/agent.pid"
  CIM_AGENT_LOADED="$CIM_AGENT_RUN/agent.loaded"
  CIM_SITE_PUB="$CIM_AGENT_DIR/site.pub"
  CIM_SSH_OPTS="-o IdentityAgent=$CIM_AGENT_SOCK -o IdentitiesOnly=yes -o IdentityFile=$CIM_SITE_PUB -o UserKnownHostsFile=$CIM_AGENT_DIR/known_hosts -o StrictHostKeyChecking=accept-new -o BatchMode=yes -o ConnectTimeout=10"
}

# The agent's state: running (with a key), empty (running, no key: its lifetime ran out), none
# (not running). Into REPLY.
cim_agent_state() {
  local rc=0
  cim_agent_paths
  [[ -S "$CIM_AGENT_SOCK" ]] || { REPLY=none; return 0; }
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
  local t="${CIM_AGENT_LIFETIME:-8h}"
  case "$t" in
    *h) echo $(( ${t%h} * 3600 )) ;;
    *m) echo $(( ${t%m} * 60 )) ;;
    *s) echo "${t%s}" ;;
    *) echo "$t" ;;
  esac
}

# The site's agent, running with the site key: started when it is not, the key loaded when it
# has none (or another one). No key is 77 (cim_key_require): the agent never makes one. Exports
# SSH_AUTH_SOCK; writes the key's public half to CIM_SITE_PUB when it is not there already.
cim_agent_ensure() {
  local life out
  cim_agent_paths
  cim_key_require
  life="$(cim_lifetime_seconds 2>/dev/null)" || life=""
  [[ "$life" =~ ^[0-9]+$ && "$life" -gt 0 ]] || anfs_die "CIM_AGENT_LIFETIME is $CIM_AGENT_LIFETIME: a time like 8h, 30m or 3600"
  mkdir -p "$CIM_AGENT_DIR" "$CIM_AGENT_RUN" && chmod 700 "$CIM_AGENT_DIR" "$CIM_AGENT_RUN" "$CIM_RUNTIME/sites" "$CIM_RUNTIME"
  cim_agent_state
  if [[ "$REPLY" == none ]]; then
    cim_agent_stop  # a stale socket, and an agent still holding it that no longer answers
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
  # written when it is not so already: a read that starts the agent (status) leaves it as it is.
  # 0600: ssh names it as the IdentityFile, and reads one others can read as an unprotected key
  [[ "$(cat "$CIM_SITE_PUB" 2>/dev/null)" == "$KEY_PUB cim@$SITE_NAME" ]] \
    || (umask 077 && printf '%s cim@%s\n' "$KEY_PUB" "$SITE_NAME" > "$CIM_SITE_PUB")
  [[ "$(stat -c %a "$CIM_SITE_PUB")" == 600 ]] || chmod 600 "$CIM_SITE_PUB"
}

# The pids of the ssh-agents serving <socket> (default CIM_AGENT_SOCK), one per line: found by
# the command line each was started with (ssh-agent -a <socket>), so a pid file that is missing,
# or names a pid since reused, neither hides an agent nor kills another process
cim_agent_pids() {
  local sock="${1:-$CIM_AGENT_SOCK}"
  ps -A -ww -o pid= -o args= 2>/dev/null | awk -v want="ssh-agent -a $sock" '
    { pid = $1; sub(/^[ \t]*[0-9]+[ \t]+/, "") }
    { cmd = $0; sub(/^[^ ]*\//, "", cmd) }   # /usr/bin/ssh-agent is ssh-agent
    index(cmd " ", want " ") == 1 { print pid }'
}

# Stop the site's agent: the key leaves memory. Every ssh-agent serving the socket, found by its
# command line (agent.pid alone could be missing, or name a reused pid); then the socket and the
# agent's files. Safe when none is running.
cim_agent_stop() {
  local pid
  cim_agent_paths
  while read -r pid; do
    kill "$pid" 2>/dev/null || true
  done < <(cim_agent_pids "$CIM_AGENT_SOCK")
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
