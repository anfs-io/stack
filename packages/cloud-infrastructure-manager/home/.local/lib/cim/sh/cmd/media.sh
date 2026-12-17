# cim's media commands: the boot media, one Ventoy image of the site's ISOs, exported by the
# backplane over NFS and presented by the PiKVM to a node as a USB drive (the media role). The
# site's media list is media_isos in inventory/group_vars/backplane.yml. Sourced by bin/cim only
# (not cim.sh); functions only.

# The site's media list's file
cim_media_file() {
  printf '%s\n' "$SITE_INV/group_vars/backplane.yml"
}

# The ISOs on the site's media list, one per line
cim_media_isos() {
  [[ -f "$(cim_media_file)" ]] || return 0
  yq -r '(.media_isos // [])[]' "$(cim_media_file)" 2>/dev/null || true
}

# The last media run of <kind> (media, media-verify): its log and whether it passed ("" none)
cim_media_last() {
  local log
  MEDIA_LOG="" MEDIA_OK=""
  # shellcheck disable=SC2012 # the newest by time; cim's own log names
  log="$(ls -1t "$SITE_LOGS"/runs/*-"$1".log 2>/dev/null | head -1 || true)"
  [[ -n "$log" ]] || return 0
  MEDIA_LOG="$log"
  if grep -qx '# exit 0' "$log"; then MEDIA_OK=true; else MEDIA_OK=false; fi
}

cmd_media_list() {
  local iso status rows="" file
  cim_require_yq
  cim_site
  file="$(cim_media_file)"
  cim_media_last media
  while IFS= read -r iso; do
    [[ -n "$iso" ]] || continue
    if [[ -z "$MEDIA_LOG" ]]; then status="not applied"
    elif [[ "$MEDIA_OK" == true && "$MEDIA_LOG" -nt "$file" ]]; then status="on image"
    elif [[ "$MEDIA_OK" == true ]]; then status="listed since"
    else status="apply failed"
    fi
    rows+="$(anfs_row "$iso" "$status")"$'\n'
  done < <(cim_media_isos)
  printf '%s' "$rows" | anfs_table
  if ! anfs_json_on && [[ -t 2 ]]; then
    if [[ -z "$MEDIA_LOG" ]]; then echo "The boot media: never applied (cim media apply)" >&2
    else echo "The boot media: last applied $(cim_age "$MEDIA_LOG") ago, $([[ "$MEDIA_OK" == true ]] && echo passed || echo failed) ($(anfs_display "$MEDIA_LOG"))" >&2
    fi
  fi
}

# Add or take out ISOs on the site's media list (the file's other lines as they are)
cim_media_edit() {
  local op="$1" iso file
  shift
  file="$(cim_media_file)"
  [[ -f "$file" ]] || printf '# The backplane: its services, and the site'"'"'s boot media (media_isos).\n' > "$file"
  for iso in "$@"; do
    [[ "$iso" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || cli_usage_err "'$iso' is not an ISO's id (iso catalog list)"
    if [[ "$op" == add ]]; then
      if grep -qxF -- "$iso" <<< "$(cim_media_isos)"; then anfs_item "$iso" "on the list already"; continue; fi
      I="$iso" yq -i '.media_isos = ((.media_isos // []) + [strenv(I)])' "$file"
      anfs_item "$iso" added
    else
      grep -qxF -- "$iso" <<< "$(cim_media_isos)" || anfs_die "$iso is not on $SITE_NAME's media list (cim media list)"
      I="$iso" yq -i '.media_isos = ((.media_isos // []) - [strenv(I)])' "$file"
      anfs_item "$iso" removed
    fi
  done
  anfs_info "$(anfs_display "$file") changed: commit the file"
  anfs_next "cim media apply"
}

cmd_media_add() { cim_require_yq; cim_site; cim_site_lock; cim_media_edit add "$@"; }
cmd_media_rm() { cim_require_yq; cim_site; cim_site_lock; cim_media_edit rm "$@"; }

cmd_media_apply() {
  local what="this exports the boot media, mounts it on the PiKVMs and writes the image"
  local -a extra=()
  if ${CLI_OPT[boot-config]:-false}; then
    extra=(--tags boot-config)
    what="this writes the image's boot configuration (the preseeds, Debian's boot menu, ventoy.json)"
  fi
  cim_require_yq
  cim_site
  cim_site_lock
  cim_site_has_backplane || anfs_die "$SITE_NAME defines no backplane (cim device define <ip> --role backplane)"
  cim_ansible_ready
  cim_discover_ensure
  anfs_confirm "$what" "Apply the boot media?"
  CIM_BECOME=true cim_playbook media "media${extra:+-boot-config}" ${extra[@]+"${extra[@]}"}
}

cmd_media_verify() {
  cim_require_yq
  cim_site
  cim_site_has_backplane || anfs_die "$SITE_NAME defines no backplane (cim device define <ip> --role backplane)"
  cim_ansible_ready
  cim_discover_ensure
  CIM_RECORD=verify CIM_BECOME=true cim_playbook host-verify media-verify --tags media
}

# Present the image to a node through the site's PiKVM, or take it away
cmd_media_attach() {
  local dev="$1"
  cim_require_yq
  cim_site
  cim_hosts_check "" "$dev"
  cim_current_load
  cim_site_kvm
  cim_key_resolve
  cim_agent_start
  anfs_note "the boot media, to $dev, through $KVM (read/write, or Ventoy's Linux side finds no CD)"
  cim_run pikvm msd connect --rw -H "root@$KVM_IP"
}

cmd_media_detach() {
  cim_require_yq
  cim_site
  cim_current_load
  cim_site_kvm
  cim_key_resolve
  cim_agent_start
  cim_run pikvm msd disconnect -H "root@$KVM_IP"
}
