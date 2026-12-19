# tsm — Linux platform lib.
#
# Sourced by ~/.local/bin/tsm on Linux. Every platform lib implements the same
# functions; see darwin.sh for the contract.

# The tailscale CLI. On Linux the vendor installer puts it on PATH.
find_tailscale_bin() {
  local c
  for c in "${TAILSCALE_BIN:-}" /usr/bin/tailscale /usr/local/bin/tailscale; do
    [[ -n "$c" && -x "$c" ]] && { printf '%s\n' "$c"; return 0; }
  done
  command -v tailscale 2>/dev/null && return 0
  return 1
}

# Is the daemon running and able to answer? Distinguished from "installed" because a
# stopped tailscaled looks exactly like a broken install from the CLI's error message.
# `status` exits non-zero when logged out, which is still a live daemon we can talk to.
# The output is captured rather than piped: under `set -o pipefail` a pipeline takes the
# failing exit of tailscale even when grep matches, which would report a perfectly healthy
# logged-out daemon as dead — the exact state every first join starts from.
daemon_ready() {
  local out
  "$TAILSCALE_BIN" status >/dev/null 2>&1 && return 0
  out="$("$TAILSCALE_BIN" status 2>&1 || true)"
  case "$out" in *[Ll]ogged\ out*) return 0 ;; esac
  return 1
}

daemon_hint() {
  if command -v systemctl >/dev/null 2>&1; then
    printf 'start it with:  sudo systemctl enable --now tailscaled\n'
  else
    printf 'no systemd here; start it with:  sudo tailscaled --tun=userspace-networking &\n'
  fi
}

# Who this user is to tailscaled: root, operator (the daemon's OperatorUser, set once with
# `sudo tailscale set --operator=<user>`), or none. A read of the prefs succeeds for any local
# user, so it is OperatorUser that says whether a change will be accepted, not the read itself:
# taking the read for permission is what let a non-operator's `tailscale up` meet "Access
# denied: checkprefs access denied". When the prefs cannot be read, the config's operator: is
# the best guess.
ts_operator() {
  local me prefs op
  [[ "$(id -u)" != "0" ]] || { printf 'root\n'; return 0; }
  me="$(id -un)"
  if prefs="$("$TAILSCALE_BIN" debug prefs 2>/dev/null)" && [[ -n "$prefs" ]]; then
    op="$(yq -p json -r '.OperatorUser // ""' <<< "$prefs" 2>/dev/null || true)"
  else
    op="${CFG_OPERATOR:-}"
  fi
  if [[ -n "$op" && "$op" == "$me" ]]; then printf 'operator\n'; else printf 'none\n'; fi
}

# True when a state-changing call has to go through sudo: neither root nor the daemon's
# operator, and sudo is here.
#
# Callers care because sudo closes every fd >= 3 before exec, so it rules out handing the
# join key over a pipe — see run_up().
ts_needs_sudo() {
  [[ "$(ts_operator)" == none ]] || return 1
  command -v sudo >/dev/null 2>&1
}

# `tailscale up` needs root on Linux unless an operator was set.
ts_privileged() {
  if ts_needs_sudo; then
    sudo -- "$TAILSCALE_BIN" "$@"
  else
    "$TAILSCALE_BIN" "$@"
  fi
}

# A unix: serve target can be served from here; see darwin.sh
ts_unix_serve_refusal() { return 1; }

# tailscaled takes a serve config that holds a unix: target (or a path) only from root, or from
# its operator when that user may also run `sudo tailscale` (ipn/localapi/serve.go,
# authorizeServeConfigForGOOSAndUserContext; connIsLocalAdmin runs `sudo --list tailscale` for
# them). The operator alone is never enough, and one who passes can run sudo anyway, so
# everything but root goes through sudo. The check covers the whole config sent, so once a
# unix: target is served every serve change needs it.
ts_serve_admin_how() {
  if [[ "$(id -u)" == "0" ]]; then printf 'root\n'; else printf 'sudo\n'; fi
}

ts_serve_admin() {
  if [[ "$(id -u)" == "0" ]]; then
    "$TAILSCALE_BIN" "$@"
  else
    command -v sudo >/dev/null 2>&1 || { echo "tsm: sudo is not installed: a unix: serve target needs root" >&2; return 1; }
    sudo -- "$TAILSCALE_BIN" "$@"
  fi
}

# The file type of $1, as stat names it (socket, symbolic link, ...), without following a
# link. A socket dir is often 0700 and owned by a container's uid, so what this user cannot
# stat is asked of root (sudo stat). Nothing printed, non-zero: it does not exist.
ts_stat_type() {
  local t
  t="$(stat -c %F -- "$1" 2>/dev/null)" && { printf '%s\n' "$t"; return 0; }
  [[ "$(id -u)" != "0" ]] && command -v sudo >/dev/null 2>&1 || return 1
  sudo -- stat -c %F -- "$1" 2>/dev/null
}
