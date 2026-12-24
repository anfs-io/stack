# cim: the site's telemetry, where every layer reads it from. One entry of services.yml is the
# site's receiver:
#
#   pcm-telemetry   pcm's telemetry (stack/containers/telemetry) on a host of the site, which
#                   the entry's playbook brings up (kinds/pcm-telemetry); the lab's, node2
#   telemetry       a collector elsewhere, at an address (receiver:): Proxmox's metric server
#                   through the API (kinds/telemetry, OpenTofu), nothing else
#
# A pcm-telemetry entry comes first when there are both. What the layers below the services take
# from it (cim_telemetry_json, passed to every play as cim_telemetry):
#   hosts     each Debian host's (debian, proxmox) node_exporter and systemd-journal-upload, to
#             its VictoriaLogs (roles/telemetry_agents)
#   cluster   Proxmox's metric server (OpenTelemetry, to the collector) and notification webhook
#             (to VictoriaLogs): pcm-telemetry only; the telemetry kind makes its own metric server
#   services  the NAS's Graphite exporter (kinds/truenas), through site.json's telemetry
# Sourced by cim.sh; functions only.

# The receiver's entry: "<kind> <name>" of the first pcm-telemetry entry, else of the first
# telemetry one; "" when services.yml declares none
cim_telemetry_entry() {
  local file kind name
  file="$(cim_layer_file services)"
  [[ -f "$file" ]] && yq '.' "$file" >/dev/null 2>&1 || return 0
  for kind in pcm-telemetry telemetry; do
    name="$(K="$kind" yq -r '(. // {}) | to_entries | map(select(.value | tag == "!!map") | select(.value.kind == strenv(K))) | .[0].key // ""' "$file")"
    [[ -z "$name" ]] || { printf '%s %s\n' "$kind" "$name"; return 0; }
  done
}

# The site's telemetry, as JSON ({} when none): where the hosts' agents, Proxmox and the NAS send
# what they publish. The address is the entry's listen:, else its host's target_ip (pcm-telemetry),
# or its receiver: (telemetry: a host's name or an address); the ports are the telemetry
# container's (its .env.schema). environment is site.yml's (deployment.environment), "" when it
# says none.
cim_telemetry_json() {
  local kind="" name="" host="" address="" pcm=false
  read -r kind name <<< "$(cim_telemetry_entry)"
  [[ -n "$kind" ]] || { echo '{}'; return 0; }
  if [[ "$kind" == pcm-telemetry ]]; then
    pcm=true
    host="$(cim_entry_get services "$name" .host)"
    address="$(cim_entry_get services "$name" .listen)"
    [[ -n "$address" || -z "$host" ]] || address="$(H="$host" cim_yq '.all.hosts[strenv(H)].target_ip' "$SITE_INV/hosts.yml")"
  else
    address="$(cim_entry_get services "$name" .receiver)"
    [[ -z "$address" ]] || address="$(H="$address" cim_yq '.all.hosts[strenv(H)].target_ip // strenv(H)' "$SITE_INV/hosts.yml")"
  fi
  N="$name" K="$kind" SITE="$SITE_NAME" ENV="$(cim_yq .environment "$SITE_CONF")" HOST="$host" ADDR="$address" PCM="$pcm" \
    yq -o=json -I=0 '.[strenv(N)] as $e | {
      "kind": strenv(K), "entry": strenv(N), "site": strenv(SITE), "environment": strenv(ENV),
      "host": strenv(HOST), "address": strenv(ADDR),
      "otlp_http_port": ($e.otlp_http_port // 4318),
      "vm_http_port": ($e.vm_http_port // 8428),
      "vl_http_port": ($e.vl_http_port // 9428),
      "graphite_port": ($e.graphite_port // 2003),
      "syslog_port": ($e.syslog_port // 1514),
      "grafana_port": ($e.grafana_port // 8080),
      "metric_server": (strenv(PCM) == "true"),
      "webhook": (strenv(PCM) == "true")
    }' "$(cim_layer_file services)"
}

# What of the telemetry the hosts layer's apply converges a host to (its fingerprint's part): the
# receiver's address and VictoriaLogs' port for a Debian host (debian, proxmox), "-" otherwise
cim_telemetry_host_fp() {
  local os
  os="$(H="$1" cim_yq '.all.hosts[strenv(H)].os' "$SITE_INV/hosts.yml")"
  if [[ "$os" == debian || "$os" == proxmox ]]; then
    cim_telemetry_json | yq -p=json -oy -r '[.kind // "-", .address // "-", .vl_http_port // "-"] | join(" ")'
  else
    echo -
  fi
}

# What of the telemetry the cluster's apply converges it to: the metric server's and the
# webhook's target, the site and its environment
cim_telemetry_cluster_fp() {
  cim_telemetry_json | yq -p=json -oy -r '[.kind // "-", .address // "-", .otlp_http_port // "-", .vl_http_port // "-", .site // "-", .environment // "-"] | join(" ")'
}

# Write the telemetry for a play ({"cim_telemetry": ...}, ansible-playbook -e @<file>) and print
# its path: $SITE_STATE/telemetry.json (a plan's in the cache: cim_scratch), made again for every run
cim_telemetry_vars() {
  local d f
  d="$(cim_scratch)" f="$d/telemetry.json"
  mkdir -p "$d"
  cim_telemetry_json | yq -p=json -o=json -I=2 '{"cim_telemetry": .}' > "$f.new"
  mv "$f.new" "$f"
  printf '%s\n' "$f"
}

# After an apply that changed the VMs on the LAN that run node_exporter (a router's members,
# lan_hosts), the site's pcm-telemetry scrapes them only once it is applied again: its Next.
# Usage: cim_next_telemetry_scrape <the agents before, cim_lan_agents_json>
cim_next_telemetry_scrape() {
  local was="$1" now kind tname
  now="$(cim_lan_agents_json)"
  [[ "$now" != "$was" ]] || return 0
  read -r kind tname <<< "$(cim_telemetry_entry)"
  [[ "$kind" == pcm-telemetry && -n "$tname" ]] || return 0
  anfs_next "$(cim_layer_cmd services apply "$tname")  # its scrape of the agents on the LAN changed: $(
    yq -p=json -oy -r '[.[] | .name + " " + .address + ":" + (.port | tostring)] | join(", ") | select(. != "") // "none"' <<< "$now")"
}
