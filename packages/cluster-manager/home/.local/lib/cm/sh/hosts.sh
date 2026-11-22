# cm: the published hosts. What a tool puts on the LAN (csm's VMs, later ctm's) it publishes for
# the others: $SITE_STATE/hosts.d/<tool>.yml, `hosts: {<name>: {address, mac}}`, written after
# each apply. chm's discovery reads them to name those MACs; cm status shows them. No tool reads
# another's file: they go through these. Sourced by cm.sh; functions only.

# Install <file> as <tool>'s published hosts (cm_site first): checked (YAML with a hosts: map,
# each entry a map), then moved into place atomically. An empty map is a tool with none.
cm_hosts_publish() {
  local tool="$1" file="$2" dir tmp bad
  [[ "$tool" =~ ^[a-z][a-z0-9-]*$ ]] || anfs_die "cm_hosts_publish: '$tool' is not a tool's name"
  [[ -n "${SITE_STATE:-}" ]] || anfs_die "cm_hosts_publish: no site (cm_site first)"
  [[ -f "$file" ]] || anfs_die "cm_hosts_publish: no file $(anfs_display "$file")"
  yq -e '.hosts | tag == "!!map"' "$file" >/dev/null 2>&1 \
    || anfs_die "$(anfs_display "$file") is not a hosts file: hosts: {<name>: {address, mac}}"
  bad="$(yq -r '.hosts | to_entries | .[] | select((.value | tag) != "!!map") | .key' "$file" 2>/dev/null)" || bad=""
  [[ -z "$bad" ]] || anfs_die "$(anfs_display "$file"): ${bad//$'\n'/, } not a map of address and mac"
  dir="$SITE_STATE/hosts.d"
  mkdir -p "$dir" || anfs_die "could not make $(anfs_display "$dir")"
  tmp="$(mktemp "$dir/.$tool.XXXXXX")"
  cp "$file" "$tmp" && mv -f "$tmp" "$dir/$tool.yml" || { rm -f "$tmp"; anfs_die "could not write $(anfs_display "$dir/$tool.yml")"; }
}

# Every tool's published hosts for the site (cm_site first): one line each, `name address mac
# tool`, space-separated, an empty field as -; by tool, then as the file has them
cm_hosts_published() {
  local f tool out line
  [[ -n "${SITE_STATE:-}" ]] || anfs_die "cm_hosts_published: no site (cm_site first)"
  for f in "$SITE_STATE"/hosts.d/*.yml; do
    [[ -f "$f" ]] || continue
    tool="${f##*/}" tool="${tool%.yml}"
    if ! out="$(TOOL="$tool" yq -r '(.hosts // {}) | to_entries | .[] |
      [.key, ((.value.address // "") | select(. != "") // "-"), ((.value.mac // "") | select(. != "") // "-"), strenv(TOOL)] | join(" ")' \
      "$f" 2>/dev/null)"; then
      anfs_warn "$(anfs_display "$f") does not read: left out"
      continue
    fi
    # an empty map is no line (yq prints a blank one)
    while IFS= read -r line; do [[ -z "$line" ]] || printf '%s\n' "$line"; done <<< "$out"
  done
}
