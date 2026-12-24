# cim: sites. A site is a directory with a site.yml, in $CIM_SITES_DIR (its name is the
# directory's): site.yml, inventory/ (the hosts), cluster.yml, network.yml, services.yml,
# ssh/authorized_keys. Sourced by cim.sh; functions only.

# The site directories in CIM_SITES_DIR, one per line, sorted
# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
cim_site_dirs() {
  local f
  [[ -n "${CIM_PATHS_DONE:-}" ]] || cim_paths
  [[ -n "$CIM_SITES_DIR" && -d "$CIM_SITES_DIR" ]] || return 0
  for f in "$CIM_SITES_DIR"/*/"$CIM_SITE_FILE"; do
    [[ -f "$f" ]] || continue
    printf '%s\n' "$(cd "${f%/*}" && pwd -P)"
  done
}

# The nearest directory at or above <dir> holding a site.yml, like git; returns 1 for none
cim_site_above() {
  local d="$1"
  while :; do
    [[ ! -f "$d/$CIM_SITE_FILE" ]] || { printf '%s\n' "$d"; return 0; }
    [[ "$d" != / && -n "$d" ]] || return 1
    d="$(dirname "$d")"
  done
}

# True when <name> can be a site's: a DNS label
# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
cim_site_name_ok() {
  [[ "$1" =~ ^[a-z][a-z0-9-]*$ ]]
}

# Set the site's variables from its directory
cim_site_set() {
  SITE_DIR="$1"
  SITE_NAME="${1##*/}"
  SITE_CONF="$SITE_DIR/$CIM_SITE_FILE"
  SITE_INV="$SITE_DIR/inventory"
  SITE_CLUSTER="$SITE_DIR/cluster.yml"
  SITE_NETWORK="$SITE_DIR/network.yml"
  SITE_SERVICES="$SITE_DIR/services.yml"
  SITE_STATE="$CIM_STATE_DIR/sites/$SITE_NAME"
  SITE_DATA="$CIM_DATA_DIR/sites/$SITE_NAME"
  SITE_CACHE="$CIM_CACHE_DIR/sites/$SITE_NAME"
  SITE_DISCOVERED="$SITE_STATE/discovered.yml"
  SITE_LOGS="$SITE_STATE/logs"
}

# Where a run keeps what it makes for itself (its run logs, the vars files its plays get, what
# the cluster's check run found, an entry's run directory): a plan's (CIM_PLANNING, set by the
# plan commands) in the site's cache, so a plan changes nothing in its state; any other run's in
# the site's state
cim_scratch() {
  if ${CIM_PLANNING:-false}; then printf '%s\n' "$SITE_CACHE"; else printf '%s\n' "$SITE_STATE"; fi
}

# The site a command works on, the first of: the name a caller gives (cim_site sg), --site
# (CLI_OPT[site]), the site directory the current directory is in, CIM_SITE (the environment, or
# cim's settings: cim site use), the only site in CIM_SITES_DIR. SITE_FROM says which, for a
# person. Sets SITE_NAME, SITE_DIR, SITE_CONF, SITE_INV, SITE_CLUSTER, SITE_NETWORK,
# SITE_SERVICES, SITE_STATE, SITE_DATA, SITE_DISCOVERED, SITE_LOGS (and cim_paths' variables).
# Not found: exit 1; several and none chosen: exit 2; a bad name: 64.
# shellcheck disable=SC2120 # a caller may name the site; the commands use --site
cim_site() {
  local name="" here d from=""
  local -a dirs=()
  cim_paths
  CIM_PATHS_DONE=1
  here="$(cim_site_above "$(pwd -P)")" || here=""
  if [[ -n "${1:-}" ]]; then name="$1" from="named"
  elif [[ -n "${CLI_OPT[site]:-}" ]]; then name="${CLI_OPT[site]}" from="--site"
  elif [[ -n "$here" ]]; then
    cim_site_set "$here"
    SITE_FROM="the directory: $(anfs_display "$here")"
    return 0
  elif [[ -n "$CIM_SITE" ]]; then name="$CIM_SITE" from="$(cim_site_setting_from)"
  fi
  if [[ -n "$name" ]]; then
    if ! cim_site_name_ok "$name"; then
      if declare -F cli_usage_err >/dev/null; then cli_usage_err "'$name' is not a site name (lowercase letters, digits and -)"; fi
      anfs_fail 64 "'$name' is not a site name (lowercase letters, digits and -)"
    fi
    SITE_FROM="$from"
    if [[ -n "$CIM_SITES_DIR" && -f "$CIM_SITES_DIR/$name/$CIM_SITE_FILE" ]]; then
      cim_site_set "$(cd "$CIM_SITES_DIR/$name" && pwd -P)"
      return 0
    fi
    if [[ -n "$here" && "${here##*/}" == "$name" ]]; then cim_site_set "$here"; return 0; fi
    anfs_die_next "cim site list" "no site $name in $(anfs_display "$CIM_SITES_DIR") ($from)"
  fi
  mapfile -t dirs < <(cim_site_dirs)
  case ${#dirs[@]} in
    1) cim_site_set "${dirs[0]}"; SITE_FROM="the only site in $(anfs_display "$CIM_SITES_DIR")" ;;
    0)
      anfs_die_next "cim site new <name>" "no sites in $(anfs_display "$CIM_SITES_DIR")"
      ;;
    *)
      for d in "${dirs[@]}"; do name+="${name:+, }${d##*/}"; done
      anfs_fail_next 2 "cim site use <site>" "several sites ($name): --site, a site's directory or cim site use says which"
      ;;
  esac
}

# The command that validates the site's files (cim validate site): the next a plan, an apply or a
# list names for a file or an entry cim cannot make. By its name when CIM_SITES_DIR holds it, else
# by its directory.
cim_validate_site_cmd() {
  if [[ -n "${CIM_SITES_DIR:-}" && -f "$CIM_SITES_DIR/$SITE_NAME/$CIM_SITE_FILE" &&
        "$(cd "$CIM_SITES_DIR/$SITE_NAME" && pwd -P)" == "$SITE_DIR" ]]; then
    printf 'cim validate site %s\n' "$SITE_NAME"
  else
    printf 'cim validate site %s\n' "$(anfs_display "$SITE_DIR")"
  fi
}

# Where CIM_SITE comes from, for a person: cim's settings (cim site use writes it) or the
# environment
cim_site_setting_from() {
  if [[ " ${ANFS_CONF_LOADED:-} ${CIM_CONF_FILLED:-} " == *" CIM_SITE "* ]]; then
    local f=""
    if declare -F anfs_conf_files >/dev/null; then f="$(anfs_conf_files cim | sed -n 1p)"; fi
    printf 'CIM_SITE in %s (cim site use)\n' "$(anfs_display "${f:-cim.local.env}")"
  else
    printf 'CIM_SITE in the environment\n'
  fi
}

# The first line of a list or of status, for a person: the site, and its name from site.yml
# ("site sg · RJ - SG"), on stderr; not in --json, nor when completion runs the list. <more>:
# what follows on the line (status's)
cim_site_say() {
  local name
  ! anfs_json_on || return 0
  ! declare -F anfs_list_completing >/dev/null || ! anfs_list_completing || return 0
  name="$(cim_conf .name)"
  printf 'site %s%s%s\n' "$SITE_NAME" "${name:+ · $name}" "${1:+ · $1}" >&2
}

# The site's directory used when none is named, or "" (for list's mark): never fails
cim_site_default() {
  # shellcheck disable=SC2119 # none named: the default
  ( CLI_OPT=(); cim_site >/dev/null 2>&1 && printf '%s\n' "$SITE_DIR" ) || true
}

# A value from a YAML file (yq -r), "" when it is not there or the file does not read
cim_yq() {
  [[ -f "$2" ]] || return 0
  yq -r "$1 // \"\"" "$2" 2>/dev/null || true
}

# yq with ANFS's field separator in the environment, for rows that keep empty fields. No row is
# an empty line (yq prints one for an empty result, e.g. a site with no hosts yet).
cim_yq_rows() {
  US="$ANFS_US" yq -r "$@" | sed '/^$/d'
}

# yq, mikefarah's: else exit 69
cim_require_yq() {
  anfs_require yq "https://github.com/mikefarah/yq, which ppm installs"
  yq --version 2>&1 | grep -q mikefarah || anfs_fail 69 "yq is not mikefarah's (https://github.com/mikefarah/yq), which ppm installs"
}

# A value from the site's site.yml (cim_site first): cim_conf .discover.max_age_minutes
cim_conf() {
  cim_yq "$1" "$SITE_CONF"
}
