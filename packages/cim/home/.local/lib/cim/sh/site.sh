# cim: sites. A site is a directory with a cim.yml, in $CIM_SITES_DIR (its name is the
# directory's). Sourced by bin/cim; functions only.

CIM_SITE_FILE=cim.yml

# The site directories in CIM_SITES_DIR, one per line, sorted
cim_site_dirs() {
  local f
  [[ -n "$CIM_SITES_DIR" && -d "$CIM_SITES_DIR" ]] || return 0
  shopt -s nullglob
  for f in "$CIM_SITES_DIR"/*/"$CIM_SITE_FILE"; do printf '%s\n' "$(cd "${f%/*}" && pwd -P)"; done
}

# The nearest directory at or above <dir> holding a cim.yml, like git; returns 1 for none
cim_site_above() {
  local d="$1"
  while :; do
    [[ ! -f "$d/$CIM_SITE_FILE" ]] || { printf '%s\n' "$d"; return 0; }
    [[ "$d" != / && -n "$d" ]] || return 1
    d="$(dirname "$d")"
  done
}

# Set the site's variables from its directory
cim_site_set() {
  SITE_DIR="$1"
  SITE_NAME="${1##*/}"
  SITE_INV="$SITE_DIR/inventory"
  SITE_STATE="$CIM_STATE_HOME/$SITE_NAME"
  SITE_DISCOVERED="$SITE_STATE/discovered.yml"
}

# The site a command works on: <name> (an argument), else --site, else $CIM_SITE, else the site
# the current directory is in, else the only one in CIM_SITES_DIR. Sets SITE_NAME, SITE_DIR,
# SITE_INV, SITE_STATE, SITE_DISCOVERED. Not found: exit 1; several and none chosen: exit 2.
cim_site() {
  local name="${1:-${CLI_OPT[site]:-$CIM_SITE}}" here d
  local -a dirs=()
  here="$(cim_site_above "$(pwd -P)")" || here=""
  if [[ -n "$name" ]]; then
    [[ "$name" =~ ^[a-z][a-z0-9-]*$ ]] || cli_usage_err "'$name' is not a site name (lowercase letters, digits and -)"
    if [[ -n "$CIM_SITES_DIR" && -f "$CIM_SITES_DIR/$name/$CIM_SITE_FILE" ]]; then
      cim_site_set "$(cd "$CIM_SITES_DIR/$name" && pwd -P)"
      return 0
    fi
    if [[ -n "$here" && "${here##*/}" == "$name" ]]; then cim_site_set "$here"; return 0; fi
    [[ -n "$CIM_SITES_DIR" ]] || anfs_die "no site $name: CIM_SITES_DIR is not set (cim config set CIM_SITES_DIR=<the sites directory>)"
    anfs_die "no site $name in $(anfs_display "$CIM_SITES_DIR") (cim site ls)"
  fi
  if [[ -n "$here" ]]; then cim_site_set "$here"; return 0; fi
  mapfile -t dirs < <(cim_site_dirs)
  case ${#dirs[@]} in
    1) cim_site_set "${dirs[0]}" ;;
    0)
      [[ -n "$CIM_SITES_DIR" ]] || anfs_die "no site: CIM_SITES_DIR is not set (cim config set CIM_SITES_DIR=<the sites directory>), and $(anfs_display "$PWD") is in none"
      anfs_die "no sites in $(anfs_display "$CIM_SITES_DIR") (cim site new <name> makes one)"
      ;;
    *)
      for d in "${dirs[@]}"; do name+="${name:+, }${d##*/}"; done
      anfs_fail 2 "several sites ($name): choose one with --site, CIM_SITE, or run cim inside a site's directory"
      ;;
  esac
}

# The site cim uses when none is named, or "" (for site ls's mark): never fails
cim_site_default() {
  ( CLI_OPT=(); cim_site >/dev/null 2>&1 && printf '%s\n' "$SITE_DIR" ) || true
}

# A value from a YAML file (yq -r), "" when it is not there or the file does not read
cim_yq() {
  [[ -f "$2" ]] || return 0
  yq -r "$1 // \"\"" "$2" 2>/dev/null || true
}

cim_require_yq() {
  anfs_require yq "https://github.com/mikefarah/yq, which ppm installs"
  yq --version 2>&1 | grep -q mikefarah || anfs_fail "$EX_UNAVAIL" "yq is not mikefarah's (https://github.com/mikefarah/yq), which ppm installs"
}

cmd_site_list() {
  local dir current status name lan rows=""
  cim_require_yq
  current="$(cim_site_default)"
  while IFS= read -r dir; do
    status=ok
    name="$(cim_yq .name "$dir/$CIM_SITE_FILE")"
    lan="$(cim_yq .lan_cidr "$dir/inventory/group_vars/all.yml")"
    if [[ ! -f "$dir/inventory/hosts.yml" ]]; then status="no inventory"
    elif [[ -z "$name" ]]; then status="no name in cim.yml"
    fi
    rows+="$(anfs_row "${dir##*/}" "$status" "$name" "$lan" "$dir" "$([[ "$dir" == "$current" ]] && echo true || echo false)")"$'\n'
  done < <(cim_site_dirs)
  printf '%s' "$rows" | anfs_table "SITE STATUS NAME LAN DIR" "site status name lan dir current"
  if [[ -z "$rows" ]] && ! anfs_json_on; then
    if [[ -z "$CIM_SITES_DIR" ]]; then anfs_warn "CIM_SITES_DIR is not set (cim config set CIM_SITES_DIR=<the sites directory>)"
    else anfs_warn "no sites in $(anfs_display "$CIM_SITES_DIR")"
    fi
  fi
}

# Age of a file, for a person: "3 min", "2 h", "4 days"
cim_age() {
  local s=$(( $(date +%s) - $(stat -c %Y "$1") ))
  if (( s < 3600 )); then echo "$(( s / 60 )) min"
  elif (( s < 172800 )); then echo "$(( s / 3600 )) h"
  else echo "$(( s / 86400 )) days"
  fi
}

# The command that runs a playbook by hand for the site, as cim runs it
cim_playbook_line() {
  local inv="-i $(anfs_display "$SITE_INV")"
  [[ ! -f "$SITE_DISCOVERED" ]] || inv+=" -i $(anfs_display "$SITE_DISCOVERED")"
  printf 'ANSIBLE_CONFIG=%s ANSIBLE_COLLECTIONS_PATH=%s %s %s %s\n' \
    "$(anfs_display "$CIM_LIB/ansible/ansible.cfg")" "$(anfs_display "$CIM_DATA_HOME/collections")" \
    "$(anfs_display "$CIM_DATA_HOME/venv/bin/ansible-playbook")" "$inv" \
    "$(anfs_display "$CIM_LIB/ansible/playbooks")/${1:-site}.yml"
}

cmd_site_show() {
  local name hosts discovered="" age=""
  cim_require_yq
  cim_site "${1:-}"
  name="$(cim_yq .name "$SITE_DIR/$CIM_SITE_FILE")"
  hosts="$(cim_yq '.all.hosts | length' "$SITE_INV/hosts.yml")"
  if [[ -f "$SITE_DISCOVERED" ]]; then discovered="$SITE_DISCOVERED" age="$(cim_age "$SITE_DISCOVERED")"; fi
  cim_key_resolve
  if anfs_json_on; then
    anfs_result site "$SITE_NAME" name "$name" dir "$SITE_DIR" inventory "$SITE_INV" hosts "$hosts" \
      state "$SITE_STATE" discovered "$discovered" discovered_age "$age" \
      key_source "$KEY_SOURCE" key "$KEY_FP" key_authorized "$KEY_AUTHORIZED" playbook "$(cim_playbook_line)"
    return 0
  fi
  printf '%-11s %s\n' \
    Site: "$SITE_NAME${name:+ ($name)}" \
    Directory: "$(anfs_display "$SITE_DIR")" \
    Inventory: "$(anfs_display "$SITE_INV") (${hosts:-0} hosts)" \
    State: "$(anfs_display "$SITE_STATE")" \
    Discovery: "$([[ -n "$discovered" ]] && echo "$age old" || echo "none yet (cim device discover)")" \
    Key: "$(cim_key_summary)"
  printf '\nBy hand (any playbook: backplane, bootstrap, site, verify):\n  %s\n' "$(cim_playbook_line)"
}
