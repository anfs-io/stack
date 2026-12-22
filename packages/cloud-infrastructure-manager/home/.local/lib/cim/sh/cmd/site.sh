# cim's site commands: site new, list, show, use, key, agent. A site is a directory with a
# site.yml, in CIM_SITES_DIR (site.sh); `site new` makes the whole site from skel/site/
# (site.yml, inventory/, cluster.yml, network.yml, services.yml, ssh/), with its settings from the
# options, else defaults from the network this machine is on and the sites there already; then
# its key (one of the two places a key is ever made: cim site key --generate is the other). With
# -i, cli.sh asks for each option not given, offering the default (complete_<kind> below, the
# kind lowercased: one candidate is the default). Sourced by bin/cim only (not cim.sh: the
# complete_<kind> functions are cim's); functions only.

# Completion: the sites' names (the directories in CIM_SITES_DIR: no file is read)
complete_site() {
  local d
  while IFS= read -r d; do printf '%s\n' "${d##*/}"; done < <(cim_site_dirs 2>/dev/null)
}

# This machine's LAN and gateway (the default route's), into NET_LAN and NET_GW; "" when unknown
cim_current_network() {
  local -a route=()
  local i dev="" cidr
  NET_LAN="" NET_GW=""
  read -ra route < <(ip -4 -o route get 1.1.1.1 2>/dev/null) || true
  for i in "${!route[@]}"; do
    case "${route[$i]}" in
      via) NET_GW="${route[$((i + 1))]:-}" ;;
      dev) dev="${route[$((i + 1))]:-}" ;;
    esac
  done
  [[ -n "$dev" ]] || return 0
  cidr="$(ip -4 -o addr show dev "$dev" 2>/dev/null | awk '{ print $4; exit }')"
  [[ -z "$cidr" ]] || NET_LAN="$(cim_cidr_network "$cidr")"
}

# The values of the other sites' all.yml: one line each of <site_index> <site_domain>
cim_other_sites() {
  local d
  while IFS= read -r d; do
    printf '%s %s\n' "$(cim_yq .site_index "$d/inventory/group_vars/all.yml")" "$(cim_yq .site_domain "$d/inventory/group_vars/all.yml")"
  done < <(cim_site_dirs)
}

# Defaults, one per option (complete_<kind>: -i offers it; site new takes it when not given)
complete_lan() { cim_current_network; [[ -z "$NET_LAN" ]] || echo "$NET_LAN"; }
complete_gateway() { cim_current_network; [[ -z "$NET_GW" ]] || echo "$NET_GW"; }
complete_dns() { local g="${CLI_OPT[gateway]:-}"; [[ -n "$g" ]] || g="$(complete_gateway)"; [[ -z "$g" ]] || echo "$g"; }
complete_pool() {
  local lan="${CLI_OPT[lan]:-}"
  [[ -n "$lan" ]] || lan="$(complete_lan)"
  cim_cidr "$lan" 2>/dev/null && (( CIDR_PREFIX == 24 )) || return 0
  echo "$(cim_cidr_host "$lan" 200)-$(cim_cidr_host "$lan" 254)"
}
complete_index() {
  local -A used=()
  local i domain
  while read -r i domain; do [[ -z "$i" ]] || used[$i]=1; done < <(cim_other_sites)
  for (( i = 0; i < 256; i++ )); do [[ -n "${used[$i]:-}" ]] || { echo "$i"; return 0; }; done
}
# <slug>.<the domain every other site shares>, when they share one
complete_domain() {
  local i domain slug="${CLI_POS[0]:-${CIM_NEW_SLUG:-}}"
  local -A suffixes=()
  while read -r i domain; do [[ "$domain" != *.* ]] || suffixes[${domain#*.}]=1; done < <(cim_other_sites)
  [[ ${#suffixes[@]} -eq 1 && -n "$slug" ]] || return 0
  echo "$slug.${!suffixes[*]}"
}

# The IP plan's blocks a new site gets, in order: <role>=<first>-<last>, the LAN's last octets
CIM_IP_BLOCKS_DEFAULT="backplane=10-19 kvm=20-29 nas=30-39 routing=40-49 interconnect=50-59 node=100-119 services=120-149 exposed=150-199"

# -i's default for --ip-blocks: the defaults, as the option takes them
complete_ip_blocks() { echo "${CIM_IP_BLOCKS_DEFAULT// /,}"; }

# The blocks of a new site: the defaults, with --ip-blocks' over them (<role>=<first>-<last>,
# comma-separated; <role>= takes a default out), checked: 1-254, first <= last, no two
# overlapping, none in the DHCP pool. Into S_BLOCK_ROLES (in order) and S_BLOCKS[role]="first last".
# Usage: cim_ip_blocks_plan <--ip-blocks' value> <lan> <pool>
declare -A S_BLOCKS=()
S_BLOCK_ROLES=()
cim_ip_blocks_plan() {
  local given="$1" lan="$2" pool="$3" item role range lo hi r o plo="" phi="" base
  local -a items=()
  S_BLOCKS=() S_BLOCK_ROLES=()
  for item in $CIM_IP_BLOCKS_DEFAULT; do
    role="${item%%=*}" range="${item#*=}"
    S_BLOCK_ROLES+=("$role") S_BLOCKS[$role]="${range%-*} ${range#*-}"
  done
  IFS=, read -ra items <<< "$given"
  for item in ${items[@]+"${items[@]}"}; do
    item="${item// /}"
    [[ -n "$item" ]] || continue
    [[ "$item" =~ ^([a-z][a-z0-9_]*)=(([0-9]+)-([0-9]+))?$ ]] \
      || cli_usage_err "--ip-blocks $item: <role>=<first>-<last> (the LAN's last octets, e.g. node=10-19), or <role>= for none"
    role="${BASH_REMATCH[1]}"
    if [[ -z "${BASH_REMATCH[2]}" ]]; then
      unset "S_BLOCKS[$role]"
      continue
    fi
    lo=$((10#${BASH_REMATCH[3]})) hi=$((10#${BASH_REMATCH[4]}))
    (( lo >= 1 && hi <= 254 && lo <= hi )) || cli_usage_err "--ip-blocks $item: first and last are 1-254, first <= last"
    [[ -n "${S_BLOCKS[$role]+set}" || " ${S_BLOCK_ROLES[*]} " == *" $role "* ]] || S_BLOCK_ROLES+=("$role")
    S_BLOCKS[$role]="$lo $hi"
  done
  local -a kept=()
  for role in "${S_BLOCK_ROLES[@]}"; do [[ -z "${S_BLOCKS[$role]+set}" ]] || kept+=("$role"); done
  S_BLOCK_ROLES=(${kept[@]+"${kept[@]}"})
  # the DHCP pool's last octets, when it is in the LAN
  if [[ "$pool" == *-* ]] && cim_cidr "$lan" && base=$CIDR_NET && cim_ip2int "${pool%%-*}"; then
    plo=$((REPLY - base))
    cim_ip2int "${pool#*-}" && phi=$((REPLY - base)) || plo=""
  fi
  for role in ${S_BLOCK_ROLES[@]+"${S_BLOCK_ROLES[@]}"}; do
    read -r lo hi <<< "${S_BLOCKS[$role]}"
    for r in "${S_BLOCK_ROLES[@]}"; do
      [[ "$r" != "$role" ]] || break
      read -r o _ <<< "${S_BLOCKS[$r]}"
      local ohi="${S_BLOCKS[$r]#* }"
      (( hi < o || lo > ohi )) \
        || cli_usage_err "the IP plan's $role block .$lo-.$hi overlaps $r's .$o-.$ohi: move one (--ip-blocks $r=<first>-<last>), or take it out ($r=)"
    done
    [[ -z "$plo" ]] || (( hi < plo || lo > phi )) \
      || cli_usage_err "the IP plan's $role block .$lo-.$hi is in the DHCP pool $pool: move it, or the pool (--pool)"
  done
}

# The blocks, one line each as all.yml has them ("  node: [100, 119]")
cim_ip_blocks_yaml() {
  local role lo hi
  for role in ${S_BLOCK_ROLES[@]+"${S_BLOCK_ROLES[@]}"}; do
    read -r lo hi <<< "${S_BLOCKS[$role]}"
    printf '  %s: [%s, %s]\n' "$role" "$lo" "$hi"
  done
}

# The blocks as --ip-blocks takes them, for a person and --json: node=100-119,...
cim_ip_blocks_line() {
  local role out=""
  for role in ${S_BLOCK_ROLES[@]+"${S_BLOCK_ROLES[@]}"}; do out+="${out:+,}$role=${S_BLOCKS[$role]/ /-}"; done
  printf '%s\n' "$out"
}

# all.yml: the site-wide settings
cim_render_all_yml() {
  cat <<EOF
# Site-wide settings for $S_NAME. Made by \`cim site new\`; edit freely.
site_name: "$S_NAME"
site_slug: $S_SLUG
site_index: $S_INDEX                       # selects the tenant supernet 10.<site_index>.0.0/16
$([[ -n "$S_BLOCK" ]] && echo "site_block: $S_BLOCK" || echo "# site_block:                       # the site's address block, if it has one")
site_domain: $S_DOMAIN        # FQDN = <inventory_hostname>.<site_domain>

# Automation account: made by \`cim device enroll\` on every managed host and used by everything
# after it. bootstrap_user is the account for first contact (per group: group_vars/truenas.yml).
automation_user: ansible
ansible_user: "{{ automation_user }}"
bootstrap_user: root

# A Debian install's locale, keyboard and time zone (the boot media's preseeds): the locale and
# keyboard are the site's for every node; a host's install_timezone in hosts.yml wins. Unset:
# en_US.UTF-8 (English, United States), us, Etc/UTC.
# install_locale: en_US.UTF-8
# install_keymap: us
# install_timezone: Etc/UTC

lan_cidr: $S_LAN
lan_gateway: $S_GATEWAY
lan_dns: [$S_DNS]
lan_mtu: 1500
$([[ -n "$S_POOL" ]] && echo "lan_dhcp_pool: $S_POOL   # never assign statics here" || echo "# lan_dhcp_pool:                    # first-last, if the LAN has DHCP")

# The IP plan: the LAN's blocks, keyed by host role, [first, last] last octet (cim site new
# --ip-blocks sets them; edit them here before devices are defined). A block's start is its
# shared address; members are start + index, so node3 in [100, 119] = .103. \`cim device
# define\` takes a host's target_ip from its role's block when it is defined (a host defined
# already keeps its target_ip); a role with none (unmanaged) keeps its address. routing,
# interconnect, services and exposed have no hosts yet: they reserve the ranges.
ip_blocks:
$(cim_ip_blocks_yaml)

$([[ -n "$S_STORAGE" ]] && printf 'storage_cidr: %s         # no gateway, no DHCP\nstorage_mtu: 1500' "$S_STORAGE" || echo "# storage_cidr:                     # the storage network, if the site has one")

tenant_supernet: 10.$S_INDEX.0.0/16
tenant_mtu: 1450                    # VXLAN overhead on a 1500 underlay

# Where cim's VMs (a router's members) put their disks: a ZFS storage, which replication and HA
# need. Unset: local-zfs (a Proxmox node installed on ZFS)
# guest_datastore: local-zfs
EOF
}

# site.yml: the skeleton's, with the site's name and cim's version
cim_render_site_yml() {
  local t
  t="$(<"$CIM_LIB_DIR/skel/site/$CIM_SITE_FILE")"
  t="${t//@NAME@/$S_NAME}"
  t="${t//@VERSION@/$CIM_VERSION}"
  printf '%s\n' "$t"
}

cmd_site_new() {
  local slug="$1" dir key opt
  cim_paths
  cim_site_name_ok "$slug" || cli_usage_err "'$slug' is not a site name (lowercase letters, digits and -)"
  # the default is made by the first site new (an explicit command: core's XDG rule); a
  # directory set by hand that is not there is a mistake, said
  $CIM_SITES_DEFAULT || [[ -d "$CIM_SITES_DIR" ]] \
    || anfs_die "CIM_SITES_DIR is $(anfs_display "$CIM_SITES_DIR"), which is not a directory"
  dir="$CIM_SITES_DIR/$slug"
  [[ ! -e "$dir" ]] || anfs_fail 73 "$(anfs_display "$dir") exists already"
  cim_require_yq
  CIM_NEW_SLUG="$slug"

  S_SLUG="$slug" S_NAME="${CLI_OPT[name]:-$slug}" S_BLOCK="${CLI_OPT[block]:-}" S_STORAGE="${CLI_OPT[storage]:-}"
  S_LAN="${CLI_OPT[lan]:-$(complete_lan)}"
  CLI_OPT[lan]="$S_LAN"
  S_GATEWAY="${CLI_OPT[gateway]:-$(complete_gateway)}"
  CLI_OPT[gateway]="$S_GATEWAY"
  S_DNS="${CLI_OPT[dns]:-$(complete_dns)}"
  S_POOL="${CLI_OPT[pool]-$(complete_pool)}"
  S_INDEX="${CLI_OPT[index]:-$(complete_index)}"
  S_DOMAIN="${CLI_OPT[domain]:-$(complete_domain)}"

  [[ -n "$S_LAN" ]] || cli_usage_err "--lan is needed: the site's compute LAN (no default: this machine has no default route)"
  S_LAN="$(cim_cidr_network "$S_LAN")" || cli_usage_err "--lan $S_LAN is not a CIDR"
  for opt in storage block; do
    key="S_${opt^^}"
    [[ -z "${!key}" ]] || cim_cidr "${!key}" || cli_usage_err "--$opt ${!key} is not a CIDR"
  done
  { [[ -n "$S_GATEWAY" ]] && cim_cidr_contains "$S_GATEWAY" "$S_LAN"; } || cli_usage_err "--gateway is needed, an address in $S_LAN"
  [[ -n "$S_DOMAIN" ]] || cli_usage_err "--domain is needed: the DNS domain of the site's names (e.g. $slug.example.internal)"
  { [[ "$S_INDEX" =~ ^[0-9]+$ ]] && (( S_INDEX < 256 )); } || cli_usage_err "--index $S_INDEX is not 0-255"
  cim_ip_blocks_plan "${CLI_OPT[ip-blocks]:-}" "$S_LAN" "$S_POOL"
  S_IP_BLOCKS="$(cim_ip_blocks_line)"

  anfs_info "New site $slug in $(anfs_display "$dir"):"
  local k v
  while read -r k v; do anfs_info "$(printf '  %-8s %s' "$k" "$v")"; done < <(printf '%s %s\n' name "$S_NAME" index "$S_INDEX" \
    lan "$S_LAN" gateway "$S_GATEWAY" dns "$S_DNS" pool "${S_POOL:--}" storage "${S_STORAGE:--}" domain "$S_DOMAIN" block "${S_BLOCK:--}" \
    ip-plan "$S_IP_BLOCKS")
  cim_site_set "$dir"
  if ${CLI_OPT[dry-run]:-false}; then
    anfs_info "$(printf '  %-8s %s' key "$(anfs_display "$(cim_key_file)"), made with it")"
    anfs_result site "$slug" dir "$dir" name "$S_NAME" index# "$S_INDEX" lan "$S_LAN" gateway "$S_GATEWAY" dns "$S_DNS" \
      pool "$S_POOL" storage "$S_STORAGE" domain "$S_DOMAIN" block "$S_BLOCK" ip_blocks "$S_IP_BLOCKS" action "would make"
    return 0
  fi

  mkdir -p "$CIM_SITES_DIR" "$dir"
  cp -R "$CIM_LIB_DIR/skel/site/." "$dir/"
  cim_render_all_yml > "$dir/inventory/group_vars/all.yml"
  cim_render_site_yml > "$dir/$CIM_SITE_FILE"
  # its key: the file, unless the environment has one for it already (fnox, in its directory)
  cim_key_resolve
  [[ "$KEY_SOURCE" != none ]] || cim_key_generate
  cim_key_resolve
  anfs_result site "$slug" dir "$dir" name "$S_NAME" index# "$S_INDEX" lan "$S_LAN" gateway "$S_GATEWAY" dns "$S_DNS" \
    pool "$S_POOL" storage "$S_STORAGE" domain "$S_DOMAIN" block "$S_BLOCK" ip_blocks "$S_IP_BLOCKS" key "$KEY_FP" action made
  anfs_item "$slug" made "$(anfs_display "$dir"), and its key"
  anfs_next "cim site use $slug, cim site agent, then the devices: cim device discover"
}

# --- list, show, use ----------------------------------------------------------------------

cmd_site_list() {
  local dir current status name lan rows=""
  cim_require_yq
  cim_paths
  current="$(cim_site_default)"
  while IFS= read -r dir; do
    status=ok
    name="$(cim_yq .name "$dir/$CIM_SITE_FILE")"
    lan="$(cim_yq .lan_cidr "$dir/inventory/group_vars/all.yml")"
    if [[ ! -f "$dir/inventory/hosts.yml" ]]; then status="no inventory"
    elif [[ -z "$name" ]]; then status="no name in site.yml"
    fi
    rows+="$(anfs_row "${dir##*/}" "$status" "$([[ "$dir" == "$current" ]] && echo true)" "$name" "$lan" "$dir")"$'\n'
  done < <(cim_site_dirs)
  printf '%s' "$rows" | anfs_table
  if [[ -z "$rows" ]] && ! anfs_json_on; then
    anfs_warn "no sites in $(anfs_display "$CIM_SITES_DIR") (cim site new <name> makes one)"
  fi
}

# The site, and what its applied entries publish (the offer's makings): a detail view
# (lib/anfs/detail.sh), site list's keys first
cmd_site_show() {
  local name hosts discovered="" age="" agent layer e out status=ok current=false n
  cim_require_yq
  cim_site
  name="$(cim_conf .name)"
  hosts="$(cim_yq '.all.hosts | length' "$SITE_INV/hosts.yml")"
  if [[ -f "$SITE_DISCOVERED" ]]; then discovered="$SITE_DISCOVERED" age="$(cim_age "$SITE_DISCOVERED")"; fi
  if [[ ! -f "$SITE_INV/hosts.yml" ]]; then status="no inventory"
  elif [[ -z "$name" ]]; then status="no name in site.yml"
  fi
  [[ "$SITE_DIR" != "$(cim_site_default 2>/dev/null || true)" ]] || current=true
  cim_key_resolve
  cim_agent_state
  agent="$REPLY"
  anfs_field site "$SITE_NAME"
  anfs_field status "$status"
  anfs_field current "$current"
  anfs_field name "$name"
  anfs_field lan "$(cim_yq .lan_cidr "$SITE_INV/group_vars/all.yml")"
  anfs_field dir "$SITE_DIR"
  anfs_field from "$SITE_FROM"
  anfs_field conf "$SITE_CONF"
  anfs_field inventory "$SITE_INV"
  anfs_field hosts "${hosts:-0}"
  anfs_field --text "$(anfs_display "$SITE_CLUSTER")$([[ -f "$SITE_CLUSTER" ]] || echo " (none yet)")" cluster "$SITE_CLUSTER"
  n="$(cim_entry_names network 2>/dev/null | grep -c . || true)"
  anfs_field --text "$(anfs_display "$SITE_NETWORK") ($n entries)" network "$SITE_NETWORK"
  n="$(cim_entry_names services 2>/dev/null | grep -c . || true)"
  anfs_field --text "$(anfs_display "$SITE_SERVICES") ($n entries)" services "$SITE_SERVICES"
  anfs_field state "$SITE_STATE"
  anfs_field data "$SITE_DATA"
  anfs_field --text "$([[ -n "$discovered" ]] && echo "$age old, $(anfs_display "$discovered")" || echo "none yet (cim device discover)")" \
    discovered "$discovered"
  anfs_field discovered_age "$age"
  anfs_field key_source "$KEY_SOURCE"
  anfs_field --text "$(cim_key_summary)" key "$KEY_FP"
  anfs_field key_authorized "$KEY_AUTHORIZED"
  anfs_field --text "$(cim_agent_summary)" agent "$agent"
  anfs_field playbook "$(cim_playbook_line)"
  # what the applied network and service entries publish: their outputs, one block per layer
  # (a section only when there are any)
  local outs
  local -A pub=()
  for layer in network services; do
    outs=""
    while IFS= read -r e; do
      [[ -n "$e" ]] || continue
      cim_record_get "$layer" "$e" applied
      [[ -n "$REPLY" ]] || continue
      # shellcheck disable=SC2034 # cim_entry_outputs's
      WD="$(cim_entry_dir "$layer" "$e")" ENGINE="$(cim_kind_engine "$(cim_entry_kind "$layer" "$e")")"
      out="$(cim_entry_outputs)"
      [[ -n "$out" ]] || out="{}"
      outs="$(E="$e" O="${outs:-"{}"}" V="$out" yq -n -o=yaml '(strenv(O) | from_yaml) * {strenv(E): (strenv(V) | from_yaml)} | ... style=""')"
    done < <(cim_entry_names "$layer" 2>/dev/null)
    pub[$layer]="$outs"
  done
  if [[ -n "${pub[network]}${pub[services]}" ]]; then
    anfs_group outputs
    for layer in network services; do
      [[ -z "${pub[$layer]}" ]] || anfs_block "$layer" "${pub[$layer]}" --yaml
    done
    anfs_group_end
  fi
  anfs_detail
}

# The site cim uses when none is named: CIM_SITE in cim's settings (cim config set). No name:
# the site it uses now, and why
cmd_site_use() {
  local name="${1:-}" file
  cim_paths
  if [[ -z "$name" ]]; then
    cim_site
    if anfs_json_on; then anfs_result site "$SITE_NAME" dir "$SITE_DIR" from "$SITE_FROM"
    else anfs_info "$SITE_NAME (from $SITE_FROM)"
    fi
    return 0
  fi
  cim_site_name_ok "$name" || cli_usage_err "'$name' is not a site name (lowercase letters, digits and -)"
  [[ -f "$CIM_SITES_DIR/$name/$CIM_SITE_FILE" ]] \
    || cli_usage_err "no site $name in $(anfs_display "$CIM_SITES_DIR"); the sites: $(complete_site | paste -sd' ' | sed 's/^$/none/')"
  declare -F cmd_config_set >/dev/null || anfs_fail 69 "core has no config.sh (cim config): install anfs/anfs again"
  cli_call "config set" "CIM_SITE=$name" >/dev/null
  file="$(anfs_conf_files cim | sed -n 1p)"
  if anfs_json_on; then anfs_result site "$name" file "$file" action used; return 0; fi
  anfs_info "cim uses $name when no site is named ($(anfs_display "$file"): CIM_SITE=$name)"
  local here
  here="$(cim_site_above "$(pwd -P)")" || here=""
  [[ -z "$here" || "${here##*/}" == "$name" ]] \
    || anfs_warn "here, the directory wins: $(anfs_display "$here") is ${here##*/}'s"
}

# --- key, agent -------------------------------------------------------------------------------

cmd_site_key() {
  local generate="${CLI_OPT[generate]:-false}" dry="${CLI_OPT[dry-run]:-false}"
  cim_site
  cim_key_resolve
  if [[ "$KEY_SOURCE" == none ]] && $generate; then
    if $dry; then
      anfs_json_on || anfs_info "Would make $(anfs_display "$(cim_key_file)") and add its public key to $(anfs_display "$(cim_key_authorized_file)")"
      anfs_result site "$SITE_NAME" source none file "$(cim_key_file)" key "" authorized? false keys# "$(cim_key_count)" action "would generate"
      return 0
    fi
    cim_key_generate
    cim_key_resolve
  fi
  if anfs_json_on; then
    anfs_result site "$SITE_NAME" source "$KEY_SOURCE" file "$KEY_FILE" key "$KEY_FP" authorized? "$KEY_AUTHORIZED" keys# "$(cim_key_count)"
  else
    anfs_info "$SITE_NAME: $(cim_key_summary)"
  fi
  [[ "$KEY_SOURCE" != none ]] || exit 1
  $KEY_AUTHORIZED || exit 1
}

cmd_site_agent() {
  local state left=0
  cim_site
  if ${CLI_OPT[stop]:-false}; then
    cim_agent_stop
    anfs_json_on || anfs_info "$SITE_NAME: agent stopped, the key is out of memory"
    anfs_result site "$SITE_NAME" agent none
    return 0
  fi
  if ! ${CLI_OPT[status]:-false}; then
    cim_key_resolve
    cim_agent_ensure
  fi
  cim_agent_state
  state="$REPLY"
  [[ "$state" != running ]] || left="$(cim_agent_left)"
  if anfs_json_on; then
    anfs_result site "$SITE_NAME" agent "$state" socket "$CIM_AGENT_SOCK" left# "$left"
  else
    anfs_info "$SITE_NAME: $(cim_agent_summary)"
    [[ "$state" != running ]] || anfs_info "  ssh <host>.$SITE_NAME works from anywhere until then (cim site agent --stop ends it)"
  fi
  [[ "$state" == running ]]
}
