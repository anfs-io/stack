# cim validate site: each site's files against what cim makes of them, in the validate group's
# rows (core's lib/anfs/validate.sh, anfs-g2buy; the group from bin/cim's CLI_VALIDATE_KINDS).
# Static: the site's files alone (no ssh, no discovery, no records, no secrets). The rules are the
# ones plan and apply refuse by, the same functions (cim_entries_problem, cim_entry_problem,
# cim_cluster_problem): an entry a list says is invalid, or a file a plan or an apply stops at, is
# found here first, and they name this as their next (cim_validate_site_cmd). Sourced by bin/cim
# only (not cim.sh); functions only.
#
#   THING            RULE         what
#   <site>           site.yml     it reads as a YAML map
#   <site>           inventory    hosts.yml and group_vars/all.yml read; all.yml there once an
#                                 entry is declared (every entry's site facts come from it)
#   <site>           cluster.yml  cim_cluster_problem: it reads, its name, links, replication, ha
#   <site>           network.yml  it reads as a map of <name>: {kind: ...} (services.yml the same)
#   <site> <entry>   entry        cim_entry_problem: its name, a map, a kind cim makes

# cim validate site [site|dir...]: the sites named (a name in CIM_SITES_DIR, or a site's
# directory), else every site in CIM_SITES_DIR
cli_validate_site() {
  local a d
  local -a dirs=()
  cim_require_yq
  [[ -n "${CIM_PATHS_DONE:-}" ]] || { cim_paths; CIM_PATHS_DONE=1; }
  for a in "$@"; do
    d="${a/#\~/$HOME}"
    if [[ "$d" == */* || "$d" == . || "$d" == .. ]]; then
      if [[ -f "$d/$CIM_SITE_FILE" ]]; then dirs+=("$(cd "$d" && pwd -P)")
      else anfs_finding "$a" site fail "no $CIM_SITE_FILE there: not a site's directory" file="$d" fix="cim site list"
      fi
    elif cim_site_name_ok "$a" && [[ -n "$CIM_SITES_DIR" && -f "$CIM_SITES_DIR/$a/$CIM_SITE_FILE" ]]; then
      dirs+=("$(cd "$CIM_SITES_DIR/$a" && pwd -P)")
    else
      anfs_finding "$a" site fail "no site $a in $(anfs_display "$CIM_SITES_DIR")" fix="cim site list"
    fi
  done
  if (( $# == 0 )); then
    mapfile -t dirs < <(cim_site_dirs)
    (( ${#dirs[@]} )) || { anfs_finding cim site skip "no sites in $(anfs_display "$CIM_SITES_DIR")" fix="cim site new <name>"; return 0; }
  fi
  for d in ${dirs[@]+"${dirs[@]}"}; do cim_validate_site_dir "$d"; done
}

# One site's rows. Usage: cim_validate_site_dir <dir>
cim_validate_site_dir() {
  local layer file name n line all
  local -a fix=()
  cim_site_set "$1"
  if ! yq '.' "$SITE_CONF" >/dev/null 2>&1; then
    anfs_finding "$SITE_NAME" site.yml fail "it does not read as YAML" file="$SITE_CONF"
  elif ! yq -e '(. // {}) | tag == "!!map"' "$SITE_CONF" >/dev/null 2>&1; then
    anfs_finding "$SITE_NAME" site.yml fail "it is not a map (name:, environment:, discover:, ...)" file="$SITE_CONF"
  else
    anfs_finding "$SITE_NAME" site.yml ok "it reads" file="$SITE_CONF"
  fi
  # the inventory: what reads; all.yml, once an entry needs the site's facts
  all="$SITE_INV/group_vars/all.yml"
  n=0
  for layer in network services; do
    file="$(cim_layer_file "$layer")"
    [[ ! -f "$file" ]] || ! yq -e '(. // {}) | tag == "!!map" and length > 0' "$file" >/dev/null 2>&1 || n=1
  done
  if [[ -f "$SITE_INV/hosts.yml" ]] && ! yq '.' "$SITE_INV/hosts.yml" >/dev/null 2>&1; then
    anfs_finding "$SITE_NAME" inventory fail "hosts.yml does not read as YAML" file="$SITE_INV/hosts.yml"
  elif [[ -f "$all" ]] && ! yq '.' "$all" >/dev/null 2>&1; then
    anfs_finding "$SITE_NAME" inventory fail "group_vars/all.yml does not read as YAML" file="$all"
  elif [[ ! -f "$all" ]] && (( n )); then
    anfs_finding "$SITE_NAME" inventory fail "no group_vars/all.yml, and the entries' site facts come from it (lan_cidr, lan_gateway, ...)" file="$all"
  else
    anfs_finding "$SITE_NAME" inventory ok "it reads" file="$SITE_INV"
  fi
  # the cluster
  if [[ ! -f "$SITE_CLUSTER" ]]; then
    anfs_finding "$SITE_NAME" cluster.yml ok "none: no cluster declared" file="$SITE_CLUSTER"
  else
    cim_cluster_problem
    if [[ -n "$REPLY" ]]; then anfs_finding "$SITE_NAME" cluster.yml fail "$REPLY" file="$SITE_CLUSTER"
    else anfs_finding "$SITE_NAME" cluster.yml ok "it reads, as cim makes it" file="$SITE_CLUSTER"
    fi
  fi
  # the network and the services: the file, then each entry
  for layer in network services; do
    file="$(cim_layer_file "$layer")"
    if [[ ! -f "$file" ]]; then
      anfs_finding "$SITE_NAME" "${file##*/}" ok "none: nothing declared" file="$file"
      continue
    fi
    cim_entries_problem "$layer"
    if [[ -n "$REPLY" ]]; then
      anfs_finding "$SITE_NAME" "${file##*/}" fail "$REPLY" file="$file"
      continue
    fi
    n=0
    while IFS= read -r name; do
      [[ -n "$name" ]] || continue
      n=$((n + 1))
      line="$(awk -v n="$name:" 'index($0, n) == 1 { print NR; exit }' "$file")"
      cim_entry_problem "$layer" "$name"
      if [[ -n "$REPLY" ]]; then
        fix=()
        [[ "$REPLY" != *kind* ]] || fix=(fix="cim kinds")
        anfs_finding "$SITE_NAME $(cim_entry_label "$layer" "$name")" entry fail "$REPLY" \
          file="$file" ${line:+line=$line} field="$name" ${fix[@]+"${fix[@]}"}
      else
        anfs_finding "$SITE_NAME $(cim_entry_label "$layer" "$name")" entry ok "a $(cim_entry_kind "$layer" "$name")" \
          file="$file" ${line:+line=$line} field="$name"
      fi
    done < <(yq -r '(. // {}) | keys | .[]' "$file")
    anfs_finding "$SITE_NAME" "${file##*/}" ok "$n entr$( (( n == 1 )) && echo y || echo ies)" file="$file"
  done
}
