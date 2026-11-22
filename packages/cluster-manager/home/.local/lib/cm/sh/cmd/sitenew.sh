# cm's command: site new. The whole site from skel/site/ (cm.yml, inventory/, services.yml,
# ssh/), with its settings from the options, else
# defaults from the network this machine is on and the sites there already. With -i, cli.sh asks
# for each option not given, offering the default (complete_<kind> below, the kind lowercased: one candidate is the
# default). Sourced by bin/cm only (not cm.sh: the complete_<kind> functions are cm's); functions
# only.

# This machine's LAN and gateway (the default route's), into NET_LAN and NET_GW; "" when unknown
cm_current_network() {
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
  [[ -z "$cidr" ]] || NET_LAN="$(cm_cidr_network "$cidr")"
}

# The values of the other sites' all.yml: one line each of <site_index> <site_domain>
cm_other_sites() {
  local d
  while IFS= read -r d; do
    printf '%s %s\n' "$(cm_yq .site_index "$d/inventory/group_vars/all.yml")" "$(cm_yq .site_domain "$d/inventory/group_vars/all.yml")"
  done < <(cm_site_dirs)
}

# Defaults, one per option (complete_<kind>: -i offers it; site new takes it when not given)
complete_lan() { cm_current_network; [[ -z "$NET_LAN" ]] || echo "$NET_LAN"; }
complete_gateway() { cm_current_network; [[ -z "$NET_GW" ]] || echo "$NET_GW"; }
complete_dns() { local g="${CLI_OPT[gateway]:-}"; [[ -n "$g" ]] || g="$(complete_gateway)"; [[ -z "$g" ]] || echo "$g"; }
complete_pool() {
  local lan="${CLI_OPT[lan]:-}"
  [[ -n "$lan" ]] || lan="$(complete_lan)"
  cm_cidr "$lan" 2>/dev/null && (( CIDR_PREFIX == 24 )) || return 0
  echo "$(cm_cidr_host "$lan" 200)-$(cm_cidr_host "$lan" 254)"
}
complete_index() {
  local -A used=()
  local i domain
  while read -r i domain; do [[ -z "$i" ]] || used[$i]=1; done < <(cm_other_sites)
  for (( i = 0; i < 256; i++ )); do [[ -n "${used[$i]:-}" ]] || { echo "$i"; return 0; }; done
}
# <slug>.<the domain every other site shares>, when they share one
complete_domain() {
  local i domain slug="${CLI_POS[0]:-${CM_NEW_SLUG:-}}"
  local -A suffixes=()
  while read -r i domain; do [[ "$domain" != *.* ]] || suffixes[${domain#*.}]=1; done < <(cm_other_sites)
  [[ ${#suffixes[@]} -eq 1 && -n "$slug" ]] || return 0
  echo "$slug.${!suffixes[*]}"
}

# all.yml: the site-wide settings
cm_render_all_yml() {
  cat <<EOF
# Site-wide settings for $S_NAME. Made by \`cm site new\`; edit freely.
site_name: "$S_NAME"
site_slug: $S_SLUG
site_index: $S_INDEX                       # selects the tenant supernet 10.<site_index>.0.0/16
$([[ -n "$S_BLOCK" ]] && echo "site_block: $S_BLOCK" || echo "# site_block:                       # the site's address block, if it has one")
site_domain: $S_DOMAIN        # FQDN = <inventory_hostname>.<site_domain>

# Automation account: made by \`chm device adopt\` on every managed host and used by everything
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

# The IP plan: the LAN's blocks, keyed by host role, [first, last] last octet. A block's start
# is its shared address (.x0); members are start + index, so node3 = .103. \`chm device define\` takes
# a host's target_ip from its role's block; a role with none (unmanaged) keeps its address.
# routing, interconnect, services and exposed have no hosts yet: they reserve the ranges.
ip_blocks:
  backplane: [10, 19]
  kvm: [20, 29]
  nas: [30, 39]
  routing: [40, 49]
  interconnect: [50, 59]
  node: [100, 119]
  services: [120, 149]
  exposed: [150, 199]

$([[ -n "$S_STORAGE" ]] && printf 'storage_cidr: %s         # no gateway, no DHCP\nstorage_mtu: 1500' "$S_STORAGE" || echo "# storage_cidr:                     # the storage network, if the site has one")

tenant_supernet: 10.$S_INDEX.0.0/16
tenant_mtu: 1450                    # VXLAN overhead on a 1500 underlay
EOF
}

# cm.yml: the skeleton's, with the site's name and cm's version
cm_render_cm_yml() {
  local t
  t="$(<"$CM_LIB_DIR/skel/site/$CM_SITE_FILE")"
  t="${t//@NAME@/$S_NAME}"
  t="${t//@CM_VERSION@/$CM_VERSION}"
  printf '%s\n' "$t"
}

cmd_site_new() {
  local slug="$1" dir key opt
  cm_paths
  [[ "$slug" =~ ^[a-z][a-z0-9-]*$ ]] || cli_usage_err "'$slug' is not a site name (lowercase letters, digits and -)"
  [[ -n "$CM_SITES_DIR" ]] || anfs_die "CM_SITES_DIR is not set: where the new site goes (cm config set CM_SITES_DIR=<the sites directory>)"
  [[ -d "$CM_SITES_DIR" ]] || anfs_die "CM_SITES_DIR is $(anfs_display "$CM_SITES_DIR"), which is not a directory"
  dir="$CM_SITES_DIR/$slug"
  [[ ! -e "$dir" ]] || anfs_fail "$EX_EXISTS" "$(anfs_display "$dir") exists already"
  cm_require_yq
  CM_NEW_SLUG="$slug"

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
  S_LAN="$(cm_cidr_network "$S_LAN")" || cli_usage_err "--lan $S_LAN is not a CIDR"
  for opt in storage block; do
    key="S_${opt^^}"
    [[ -z "${!key}" ]] || cm_cidr "${!key}" || cli_usage_err "--$opt ${!key} is not a CIDR"
  done
  [[ -n "$S_GATEWAY" ]] && cm_cidr_contains "$S_GATEWAY" "$S_LAN" || cli_usage_err "--gateway is needed, an address in $S_LAN"
  [[ -n "$S_DOMAIN" ]] || cli_usage_err "--domain is needed: the DNS domain of the site's names (e.g. $slug.example.internal)"
  [[ "$S_INDEX" =~ ^[0-9]+$ ]] && (( S_INDEX < 256 )) || cli_usage_err "--index $S_INDEX is not 0-255"

  if ! anfs_json_on; then
    printf 'New site %s in %s:\n' "$slug" "$(anfs_display "$dir")"
    printf '  %-8s %s\n' name "$S_NAME" index "$S_INDEX" lan "$S_LAN" gateway "$S_GATEWAY" dns "$S_DNS" \
      pool "${S_POOL:--}" storage "${S_STORAGE:--}" domain "$S_DOMAIN" block "${S_BLOCK:--}"
  fi
  if ${CLI_OPT[dry-run]:-false}; then
    anfs_result site "$slug" dir "$dir" name "$S_NAME" index "$S_INDEX" lan "$S_LAN" gateway "$S_GATEWAY" dns "$S_DNS" \
      pool "$S_POOL" storage "$S_STORAGE" domain "$S_DOMAIN" block "$S_BLOCK" action "would make"
    return 0
  fi

  mkdir -p "$dir"
  cp -R "$CM_LIB_DIR/skel/site/." "$dir/"
  cm_render_all_yml > "$dir/inventory/group_vars/all.yml"
  cm_render_cm_yml > "$dir/$CM_SITE_FILE"
  anfs_result site "$slug" dir "$dir" name "$S_NAME" index "$S_INDEX" lan "$S_LAN" gateway "$S_GATEWAY" dns "$S_DNS" \
    pool "$S_POOL" storage "$S_STORAGE" domain "$S_DOMAIN" block "$S_BLOCK" action made
  anfs_json_on || echo "Made $(anfs_display "$dir"). Next: cm site key --generate --site $slug, cm site agent --site $slug, then the hosts: chm device discover --site $slug." >&2
}
