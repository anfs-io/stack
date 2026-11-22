# cm: the paths every cluster tool shares, and cm's settings. Sourced by cm.sh; functions only.
#
#   CM_STATE    ~/.local/state/cm: per site, what the tools record (discovered.yml, hosts/, ssh/,
#               hosts.d/, and <tool>/ for a tool's own)
#   CM_DATA     ~/.local/share/cm: per site, the key (<site>/ssh/); per tool, its toolchain (<tool>/)
#   CM_RUNTIME  the sites' agents: $CM_RUNTIME_DIR, else $XDG_RUNTIME_DIR/cm (Linux, when it is a
#               directory: per user, memory only), else /tmp/cm-<uid> (macOS: a socket path is
#               capped at 104 bytes). Under bats the live one is refused when an agent is used
#               (cm_agent_paths): a test must never reach the operator's agents.

# The live runtime directories, the ones a test must never use: one per line
cm_runtime_live() {
  printf '%s\n' "/tmp/cm-$(id -u)"
  [[ -z "${XDG_RUNTIME_DIR:-}" ]] || printf '%s\n' "${XDG_RUNTIME_DIR%/}/cm"
}

# cm's settings and the shared paths. cm's settings are read for a tool that sources the library
# too (chm, csm): the environment, else ~/.config/cm/cm.local.env, else cm.env (anfs_conf_value),
# else the default. Safe to call again.
cm_paths() {
  local name
  for name in CM_SITES_DIR CM_SITE CM_AGENT_LIFETIME; do
    [[ -z "${!name:-}" ]] || continue
    if declare -F anfs_conf_value >/dev/null && anfs_conf_value cm "$name"; then
      printf -v "$name" '%s' "$REPLY"
    else
      printf -v "$name" '%s' ""
    fi
  done
  [[ -n "$CM_AGENT_LIFETIME" ]] || CM_AGENT_LIFETIME=8h
  CM_STATE="${CM_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/cm}"
  CM_DATA="${CM_DATA_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/cm}"
  CM_RUNTIME="${CM_RUNTIME_DIR:-}"
  if [[ -z "$CM_RUNTIME" ]]; then
    if [[ "$(uname -s)" == Linux && -n "${XDG_RUNTIME_DIR:-}" && -d "$XDG_RUNTIME_DIR" ]]; then
      CM_RUNTIME="${XDG_RUNTIME_DIR%/}/cm"
    else
      CM_RUNTIME="/tmp/cm-$(id -u)"
    fi
  fi
  CM_RUNTIME="${CM_RUNTIME%/}"
}

# Under a test, stop when <dir> is a live runtime directory (the operator's agents)
cm_runtime_guard() {
  local live
  [[ -n "${BATS_TEST_TMPDIR:-}" ]] || return 0
  while IFS= read -r live; do
    [[ "${1%/}" != "$live" ]] || anfs_die "refusing $live under a test: set CM_RUNTIME_DIR to a directory of the test's"
  done < <(cm_runtime_live)
}
