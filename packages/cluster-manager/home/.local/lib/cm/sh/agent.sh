# cm: the site's agent. One ssh-agent per site, at a fixed socket in the runtime dir
# ($CM_RUNTIME/<site>/), holding only the site key for CM_AGENT_LIFETIME. Loading the key needs
# the secret (CM_SSH_PRIVATE_KEY, or the key file); using it does not, so a tool (or `ssh
# node2.sg`, through the host entries chm writes into $CM_AGENT_DIR/config, which
# ~/.ssh/config.d/05-cm.conf includes) works from anywhere while the agent has it. Sourced by
# cm.sh; functions only.

# The site's agent (RUNTIME) and its ssh files (STATE, $SITE_STATE/ssh: known_hosts, the host
# entries' config, site.pub, the key's public half that pins ssh to the site key). cm_site first.
# Sets CM_AGENT_DIR CM_AGENT_RUN CM_AGENT_SOCK CM_AGENT_PID CM_AGENT_LOADED CM_SITE_PUB, and
# CM_SSH_OPTS: ssh's options for the site key alone, for a tool that runs ssh itself.
cm_agent_paths() {
  [[ -n "${SITE_STATE:-}" ]] || anfs_die "cm_agent_paths: no site (cm_site first)"
  [[ -n "${CM_RUNTIME:-}" ]] || cm_paths
  cm_runtime_guard "$CM_RUNTIME"
  CM_AGENT_DIR="$SITE_STATE/ssh"
  CM_AGENT_RUN="$CM_RUNTIME/$SITE_NAME"
  CM_AGENT_SOCK="$CM_AGENT_RUN/agent.sock"
  CM_AGENT_PID="$CM_AGENT_RUN/agent.pid"
  CM_AGENT_LOADED="$CM_AGENT_RUN/agent.loaded"
  CM_SITE_PUB="$CM_AGENT_DIR/site.pub"
  CM_SSH_OPTS="-o IdentityAgent=$CM_AGENT_SOCK -o IdentitiesOnly=yes -o IdentityFile=$CM_SITE_PUB -o UserKnownHostsFile=$CM_AGENT_DIR/known_hosts -o StrictHostKeyChecking=accept-new"
}

# The agent's state: running (with a key), empty (running, no key: its lifetime ran out), none
# (not running). Into REPLY.
cm_agent_state() {
  local rc=0
  cm_agent_paths
  [[ -S "$CM_AGENT_SOCK" ]] || { REPLY=none; return 0; }
  SSH_AUTH_SOCK="$CM_AGENT_SOCK" ssh-add -l >/dev/null 2>&1 || rc=$?
  case $rc in
    0) REPLY=running ;;
    1) REPLY=empty ;;
    *) REPLY=none ;;
  esac
}

# Seconds the loaded key has left, from when it was loaded and the lifetime it got
cm_agent_left() {
  local at life
  [[ -f "$CM_AGENT_LOADED" ]] || { echo 0; return; }
  read -r at life < "$CM_AGENT_LOADED"
  echo $(( at + life - $(date +%s) ))
}

# CM_AGENT_LIFETIME (8h, 30m, 3600) in seconds
cm_lifetime_seconds() {
  local t="${CM_AGENT_LIFETIME:-8h}"
  case "$t" in
    *h) echo $(( ${t%h} * 3600 )) ;;
    *m) echo $(( ${t%m} * 60 )) ;;
    *s) echo "${t%s}" ;;
    *) echo "$t" ;;
  esac
}

# The site's agent, running with the site key: started when it is not, the key loaded when it
# has none (or another one). Resolves the key when cm_key_resolve has not run; no key is 69.
# Exports SSH_AUTH_SOCK; writes the key's public half to CM_SITE_PUB.
cm_agent_ensure() {
  local life out
  cm_agent_paths
  [[ -n "${KEY_SOURCE:-}" ]] || cm_key_resolve
  [[ "$KEY_SOURCE" != none ]] || anfs_fail 69 "$SITE_NAME has no key: cm site key --generate makes one"
  life="$(cm_lifetime_seconds 2>/dev/null)" || life=""
  [[ "$life" =~ ^[0-9]+$ && "$life" -gt 0 ]] || anfs_die "CM_AGENT_LIFETIME is $CM_AGENT_LIFETIME: a time like 8h, 30m or 3600"
  mkdir -p "$CM_AGENT_DIR" "$CM_AGENT_RUN" && chmod 700 "$CM_AGENT_DIR" "$CM_AGENT_RUN" "${CM_AGENT_RUN%/*}"
  cm_agent_state
  if [[ "$REPLY" == none ]]; then
    rm -f "$CM_AGENT_SOCK"
    out="$(ssh-agent -a "$CM_AGENT_SOCK" -s)" || anfs_die "could not start $SITE_NAME's ssh-agent"
    sed -n 's/^SSH_AGENT_PID=\([0-9]*\);.*/\1/p' <<< "$out" > "$CM_AGENT_PID"
  fi
  export SSH_AUTH_SOCK="$CM_AGENT_SOCK"
  # the site key alone: another key in it (the site key changed) is taken out
  if ! ssh-add -l 2>/dev/null | grep -q " $KEY_FP "; then
    ssh-add -D >/dev/null 2>&1 || true
    if [[ "$KEY_SOURCE" == env ]]; then
      ssh-add -q -t "$life" - <<< "$CM_SSH_PRIVATE_KEY" 2>/dev/null || anfs_die "ssh-add refused CM_SSH_PRIVATE_KEY"
    else
      ssh-add -q -t "$life" "$KEY_FILE" 2>/dev/null || anfs_die "ssh-add refused $(anfs_display "$KEY_FILE")"
    fi
    printf '%s %s\n' "$(date +%s)" "$life" > "$CM_AGENT_LOADED"
  fi
  printf '%s cm@%s\n' "$KEY_PUB" "$SITE_NAME" > "$CM_SITE_PUB"
}

# The agent, loaded: for a tool that uses the key but never loads it (csm). Exports
# SSH_AUTH_SOCK; not loaded is 69, saying `cm site agent`.
cm_agent_require() {
  cm_agent_state
  case "$REPLY" in
    running) export SSH_AUTH_SOCK="$CM_AGENT_SOCK" ;;
    empty) anfs_fail 69 "$SITE_NAME's agent has no key (its lifetime ran out): cm site agent loads it again" ;;
    *) anfs_fail 69 "$SITE_NAME's agent is not running: cm site agent loads the site key" ;;
  esac
}

# Stop the site's agent: the key leaves memory now
cm_agent_stop() {
  local pid=""
  cm_agent_paths
  [[ ! -f "$CM_AGENT_PID" ]] || pid="$(cat "$CM_AGENT_PID")"
  [[ -z "$pid" ]] || kill "$pid" 2>/dev/null || true
  rm -f "$CM_AGENT_SOCK" "$CM_AGENT_PID" "$CM_AGENT_LOADED"
}

# One line on the agent, for a person
cm_agent_summary() {
  local left
  cm_agent_state
  case "$REPLY" in
    none) echo "not running: cm site agent loads the site key" ;;
    empty) echo "running, no key (its lifetime ran out): cm site agent loads it again" ;;
    running)
      left="$(cm_agent_left)"
      (( left > 0 )) || left=0
      printf 'the site key loaded, %dh %02dm left\n' $(( left / 3600 )) $(( left % 3600 / 60 )) ;;
  esac
}
