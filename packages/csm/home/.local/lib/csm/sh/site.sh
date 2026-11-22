# csm: the site, its paths and its agent. Interim: all of this is the cm library's (cm.md §2),
# kept here until stack/cm exists; it reads only the site's own files (cm.yml or cim.yml, the
# inventory, ssh/authorized_keys), never cim's. Sourced by bin/csm; functions only.

# The site's marker: cm.yml once renamed, cim.yml until then
csm_marker() {
  if [[ -f "$1/cm.yml" ]]; then printf '%s\n' "$1/cm.yml"
  elif [[ -f "$1/cim.yml" ]]; then printf '%s\n' "$1/cim.yml"
  else return 1
  fi
}

csm_site_above() {
  local d="$1"
  while :; do
    ! csm_marker "$d" >/dev/null || { printf '%s\n' "$d"; return 0; }
    [[ "$d" != / && -n "$d" ]] || return 1
    d="$(dirname "$d")"
  done
}

csm_site_set() {
  SITE_DIR="$1"
  SITE_NAME="${1##*/}"
  SITE_INV="$SITE_DIR/inventory"
  SITE_CONF="$(csm_marker "$SITE_DIR")"
  SITE_SERVICES="$SITE_DIR/services"
  # cm's layout (cm.md §4): the site's state, then csm's own beneath it
  CSM_SITE_STATE="$XDG_STATE_HOME/cm/$SITE_NAME/csm"
  CSM_TOOLS="$XDG_DATA_HOME/cm/csm"
}

# The site: --site, else $CM_SITE, else the one the current directory is in, else the only one
csm_site() {
  local name="${CLI_OPT[site]:-$CM_SITE}" here d f
  local -a dirs=()
  here="$(csm_site_above "$(pwd -P)")" || here=""
  if [[ -n "$name" ]]; then
    [[ "$name" =~ ^[a-z][a-z0-9-]*$ ]] || cli_usage_err "'$name' is not a site name"
    if [[ -n "$CM_SITES_DIR" ]] && csm_marker "$CM_SITES_DIR/$name" >/dev/null; then
      csm_site_set "$(cd "$CM_SITES_DIR/$name" && pwd -P)"; return 0
    fi
    if [[ -n "$here" && "${here##*/}" == "$name" ]]; then csm_site_set "$here"; return 0; fi
    anfs_die "no site $name${CM_SITES_DIR:+ in $(anfs_display "$CM_SITES_DIR")}"
  fi
  if [[ -n "$here" ]]; then csm_site_set "$here"; return 0; fi
  if [[ -n "$CM_SITES_DIR" && -d "$CM_SITES_DIR" ]]; then
    for d in "$CM_SITES_DIR"/*/; do
      d="${d%/}"
      ! csm_marker "$d" >/dev/null || dirs+=("$(cd "$d" && pwd -P)")
    done
  fi
  case ${#dirs[@]} in
    1) csm_site_set "${dirs[0]}" ;;
    0) anfs_die "no site: CM_SITES_DIR${CIM_SITES_DIR:+ / CIM_SITES_DIR} names no directory with sites, and $(anfs_display "$PWD") is in none" ;;
    *)
      for f in "${dirs[@]}"; do name+="${name:+, }${f##*/}"; done
      anfs_fail 2 "several sites ($name): choose one with --site or CM_SITE, or run csm inside a site's directory"
      ;;
  esac
}

csm_yq() {
  [[ -f "$2" ]] || return 0
  yq -r "$1 // \"\"" "$2" 2>/dev/null || true
}

csm_require_yq() {
  anfs_require yq "https://github.com/mikefarah/yq, which ppm installs"
  yq --version 2>&1 | grep -q mikefarah || anfs_fail "$EX_UNAVAIL" "yq is not mikefarah's (https://github.com/mikefarah/yq)"
}

# The site's facts every service gets, as JSON (the services' var.site): from its group_vars,
# hosts.yml (each host's target address, so a service can name a host) and authorized_keys
csm_site_json() {
  local keys=""
  [[ -f "$SITE_INV/group_vars/all.yml" ]] || anfs_die "$SITE_NAME has no inventory/group_vars/all.yml"
  [[ ! -f "$SITE_DIR/ssh/authorized_keys" ]] || keys="$(grep -v -E '^[[:space:]]*(#|$)' "$SITE_DIR/ssh/authorized_keys" || true)"
  SITE="$SITE_NAME" KEYS="$keys" HOSTS="$SITE_INV/hosts.yml" yq -o=json -I=2 '{
    "name": strenv(SITE),
    "domain": (.site_domain // ""),
    "lan": {"cidr": .lan_cidr, "gateway": .lan_gateway, "dns": (.lan_dns // []), "mtu": (.lan_mtu // 1500)},
    "ip_blocks": (.ip_blocks // {}),
    "tenant_supernet": (.tenant_supernet // ""),
    "tenant_mtu": (.tenant_mtu // 1450),
    "automation_user": (.automation_user // "ansible"),
    "authorized_keys": (strenv(KEYS) | split("\n") | map(select(. != ""))),
    "hosts": ((load(strenv(HOSTS)).all.hosts // {}) | with_entries(select(.value.target_ip != null)) | map_values(.target_ip))
  }' "$SITE_INV/group_vars/all.yml"
}

# The site's agent: cim's socket today (sshconfig.sh), cm's once it exists. The key is loaded by
# cim site agent; csm only uses it, for the provider's uploads to the nodes.
csm_agent_sock() {
  local rt="${CM_RUNTIME_DIR:-${CIM_RUNTIME_DIR:-}}"
  if [[ -z "$rt" ]]; then
    if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "$XDG_RUNTIME_DIR" ]]; then rt="${XDG_RUNTIME_DIR%/}/cim"
    else rt="/tmp/cim-$(id -u)"
    fi
  fi
  printf '%s\n' "$rt/$SITE_NAME/agent.sock"
}

csm_require_agent() {
  local sock
  sock="$(csm_agent_sock)"
  [[ -S "$sock" ]] && SSH_AUTH_SOCK="$sock" ssh-add -l >/dev/null 2>&1 \
    || anfs_fail "$EX_UNAVAIL" "$SITE_NAME's key is not in its agent: cim site agent --site $SITE_NAME (where fnox sets the key), then again"
  export SSH_AUTH_SOCK="$sock"
}
