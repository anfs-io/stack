# Shared by cim's tests (load helper): the ssh-agents a test starts never outlive it.
#
# A site's agent is meant to outlive cim (it keeps the key for CIM_AGENT_LIFETIME), so a test that
# runs cim site agent, host ssh, or a run through the agent leaves one behind unless its teardown
# stops it. cim_test_reap_agents stops every ssh-agent whose socket (-a) is under the test's own
# temp directory, and the one SSH_AGENT_PID names (setup unsets the person's, so it is the test's).
# An agent whose socket is anywhere else (the person's) is never touched.

# The pids of the ssh-agents whose socket is under <dir>, one per line. <dir> as given and as
# resolved (macOS's /var/folders is /private/var/folders), so either spelling is found.
cim_test_agent_pids() {
  local dir="${1%/}" real
  real="$(cd "$dir" 2>/dev/null && pwd -P)" || real="$dir"
  ps -A -ww -o pid= -o args= 2>/dev/null | awk -v a="$dir/" -v b="$real/" '
    { pid = $1; sub(/^[ \t]*[0-9]+[ \t]+/, ""); cmd = $0; sub(/^[^ ]*\//, "", cmd) }
    cmd ~ /^ssh-agent / {
      n = split(cmd, w, " ")
      for (i = 1; i < n; i++)
        if (w[i] == "-a" && (index(w[i + 1], a) == 1 || index(w[i + 1], b) == 1)) { print pid; break }
    }'
}

# Stop the agents this test started (its BATS_TEST_TMPDIR, or <dir>); 0 whether or not there were any
cim_test_reap_agents() {
  local dir="${1:-${BATS_TEST_TMPDIR:-}}" pid pids="" i
  [[ -n "$dir" ]] || return 0
  pids="$(cim_test_agent_pids "$dir")"
  # SSH_AGENT_PID, when the test started an agent of its own (setup unsets the person's)
  if [[ "${SSH_AGENT_PID:-}" =~ ^[0-9]+$ ]] && [[ "$(ps -p "$SSH_AGENT_PID" -o comm= 2>/dev/null)" == *ssh-agent ]]; then
    pids+=$'\n'"$SSH_AGENT_PID"
  fi
  for pid in $pids; do kill "$pid" 2>/dev/null || true; done
  # wait for them to go, so a check after this one sees none; then kill -9 what is left
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    for pid in $pids; do kill -0 "$pid" 2>/dev/null && break; pid=""; done
    [[ -n "${pid:-}" ]] || return 0
    sleep 0.1
  done
  for pid in $pids; do kill -9 "$pid" 2>/dev/null || true; done
  return 0
}
