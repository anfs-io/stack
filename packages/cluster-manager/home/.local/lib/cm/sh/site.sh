# cm: sites. A site is a directory with a cm.yml, in $CM_SITES_DIR (its name is the directory's):
# cm.yml, inventory/ (chm), services.yml (csm), ssh/authorized_keys. Sourced by cm.sh; functions
# only.

# The site directories in CM_SITES_DIR, one per line, sorted
cm_site_dirs() {
  local f
  [[ -n "${CM_PATHS_DONE:-}" ]] || cm_paths
  [[ -n "$CM_SITES_DIR" && -d "$CM_SITES_DIR" ]] || return 0
  for f in "$CM_SITES_DIR"/*/"$CM_SITE_FILE"; do
    [[ -f "$f" ]] || continue
    printf '%s\n' "$(cd "${f%/*}" && pwd -P)"
  done
}

# The nearest directory at or above <dir> holding a cm.yml, like git; returns 1 for none
cm_site_above() {
  local d="$1"
  while :; do
    [[ ! -f "$d/$CM_SITE_FILE" ]] || { printf '%s\n' "$d"; return 0; }
    [[ "$d" != / && -n "$d" ]] || return 1
    d="$(dirname "$d")"
  done
}

# Set the site's variables from its directory
cm_site_set() {
  SITE_DIR="$1"
  SITE_NAME="${1##*/}"
  SITE_CONF="$SITE_DIR/$CM_SITE_FILE"
  SITE_INV="$SITE_DIR/inventory"
  SITE_SERVICES="$SITE_DIR/$CM_SERVICES_FILE"
  SITE_STATE="$CM_STATE/$SITE_NAME"
  SITE_DATA="$CM_DATA/$SITE_NAME"
  SITE_DISCOVERED="$SITE_STATE/discovered.yml"
}

# The site a command works on: <name> (an argument), else --site (CLI_OPT[site]), else $CM_SITE,
# else the site the current directory is in, else the only one in CM_SITES_DIR. Sets SITE_NAME,
# SITE_DIR, SITE_CONF, SITE_INV, SITE_SERVICES, SITE_STATE, SITE_DATA, SITE_DISCOVERED (and
# cm_paths' variables). Not found: exit 1; several and none chosen: exit 2; a bad name: 64.
cm_site() {
  local name here d tool="${CLI_TOOL:-cm}"
  local -a dirs=()
  cm_paths
  CM_PATHS_DONE=1
  name="${1:-${CLI_OPT[site]:-$CM_SITE}}"
  here="$(cm_site_above "$(pwd -P)")" || here=""
  if [[ -n "$name" ]]; then
    if [[ ! "$name" =~ ^[a-z][a-z0-9-]*$ ]]; then
      if declare -F cli_usage_err >/dev/null; then cli_usage_err "'$name' is not a site name (lowercase letters, digits and -)"; fi
      anfs_fail 64 "'$name' is not a site name (lowercase letters, digits and -)"
    fi
    if [[ -n "$CM_SITES_DIR" && -f "$CM_SITES_DIR/$name/$CM_SITE_FILE" ]]; then
      cm_site_set "$(cd "$CM_SITES_DIR/$name" && pwd -P)"
      return 0
    fi
    if [[ -n "$here" && "${here##*/}" == "$name" ]]; then cm_site_set "$here"; return 0; fi
    [[ -n "$CM_SITES_DIR" ]] || anfs_die "no site $name: CM_SITES_DIR is not set (cm config set CM_SITES_DIR=<the sites directory>)"
    anfs_die "no site $name in $(anfs_display "$CM_SITES_DIR") (cm site ls)"
  fi
  if [[ -n "$here" ]]; then cm_site_set "$here"; return 0; fi
  mapfile -t dirs < <(cm_site_dirs)
  case ${#dirs[@]} in
    1) cm_site_set "${dirs[0]}" ;;
    0)
      [[ -n "$CM_SITES_DIR" ]] || anfs_die "no site: CM_SITES_DIR is not set (cm config set CM_SITES_DIR=<the sites directory>), and $(anfs_display "$PWD") is in none"
      anfs_die "no sites in $(anfs_display "$CM_SITES_DIR") (cm site new <name> makes one)"
      ;;
    *)
      for d in "${dirs[@]}"; do name+="${name:+, }${d##*/}"; done
      anfs_fail 2 "several sites ($name): choose one with --site, CM_SITE, or run $tool inside a site's directory"
      ;;
  esac
}

# The site's directory a tool uses when none is named, or "" (for site ls's mark): never fails
cm_site_default() {
  ( CLI_OPT=(); cm_site >/dev/null 2>&1 && printf '%s\n' "$SITE_DIR" ) || true
}

# A tool's own state for the site, made when it is not there: $SITE_STATE/<tool> (chm's logs/,
# media/; csm's <service>/). cm_site first.
cm_tool_state() {
  [[ -n "${SITE_STATE:-}" ]] || anfs_die "cm_tool_state: no site (cm_site first)"
  [[ "$1" =~ ^[a-z][a-z0-9-]*$ ]] || anfs_die "cm_tool_state: '$1' is not a tool's name"
  mkdir -p "$SITE_STATE/$1" || anfs_die "could not make $(anfs_display "$SITE_STATE/$1")"
  printf '%s\n' "$SITE_STATE/$1"
}

# A tool's toolchain, whatever the site: $CM_DATA/<tool> (chm's venv/, collections/). Not made.
cm_tool_data() {
  [[ -n "${CM_DATA:-}" ]] || cm_paths
  [[ "$1" =~ ^[a-z][a-z0-9-]*$ ]] || anfs_die "cm_tool_data: '$1' is not a tool's name"
  printf '%s\n' "$CM_DATA/$1"
}

# A value from a YAML file (yq -r), "" when it is not there or the file does not read
cm_yq() {
  [[ -f "$2" ]] || return 0
  yq -r "$1 // \"\"" "$2" 2>/dev/null || true
}

# yq, mikefarah's: else exit 69
cm_require_yq() {
  anfs_require yq "https://github.com/mikefarah/yq, which ppm installs"
  yq --version 2>&1 | grep -q mikefarah || anfs_fail 69 "yq is not mikefarah's (https://github.com/mikefarah/yq), which ppm installs"
}

# A value from the site's cm.yml (cm_site first): cm_conf .discover.max_age_minutes
cm_conf() {
  cm_yq "$1" "$SITE_CONF"
}
