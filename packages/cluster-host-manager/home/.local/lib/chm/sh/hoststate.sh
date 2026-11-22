# chm: where each device is on its way into service, its STATUS, and the command that takes it
# on, its NEXT. Every STATUS is named for the command that reached it.
#
# A device (chm device ...), until it is adopted:
#   discovered  on the LAN, not in hosts.yml (device discover)      NEXT define
#   defined     in hosts.yml, not seen on the LAN (device define)    NEXT adopt (a node: its
#                                                                         install), define (what
#                                                                         is missing), discover
#   present     in hosts.yml and seen on the LAN                     NEXT adopt
#   adopted     a host now: chm host ls                              NEXT -
#
# A host (chm host ...), once adopt passed:
#   adopted     its first contact and its address done (device adopt) NEXT update
#   online      its last update passed, its configuration and its    NEXT -
#               checks, and its entry in hosts.yml is unchanged since
#   changed     online, then its entry in hosts.yml was edited        NEXT update
#   failed      its last update or verify failed; or the site key     NEXT update, adopt,
#               no longer logs in to it (an ssh probe, now)                forget-key
#   missing     not on the LAN                                        NEXT discover
#
# What adopt, update and verify found is recorded per host (STATE, $SITE_STATE/hosts/<host>.state,
# from each real run's PLAY RECAP), with a fingerprint of the host's entry in hosts.yml for update.
# That catches a change to the declaration, not one made on the host itself: update -n shows
# those. Sourced by bin/chm; functions only.

# A fingerprint of a host's entry in hosts.yml
chm_host_fp() {
  H="$1" yq -o=json -I=0 '.all.hosts[strenv(H)]' "$SITE_INV/hosts.yml" | sha256sum | cut -c1-16
}

# A recorded fact about a host: "<epoch> <detail>" into REPLY, "" when none.
# Usage: chm_state_get <host> adopted|updated|failed
chm_state_get() {
  local f="$SITE_STATE/hosts/$1.state"
  REPLY=""
  [[ -f "$f" ]] || return 0
  REPLY="$(awk -v k="$2" '$1 == k { $1 = ""; sub(/^ /, ""); print }' "$f" | tail -n1)"
}

# Set (with a detail) or clear (no detail) a fact about a host. Usage: chm_state_put <host> <fact> [detail]
chm_state_put() {
  local host="$1" fact="$2" detail="${3:-}" f tmp
  mkdir -p "$SITE_STATE/hosts"
  f="$SITE_STATE/hosts/$host.state"
  tmp="$(mktemp "$f.XXXXXX")"
  { [[ ! -f "$f" ]] || awk -v k="$fact" '$1 != k' "$f"
    [[ -z "$detail" ]] || printf '%s %s %s\n' "$fact" "$(date +%s)" "$detail"
  } > "$tmp"
  mv "$tmp" "$f"
}

# True when the host has been adopted (a host, not a device)
chm_is_host() {
  chm_state_get "$1" adopted
  [[ -n "$REPLY" ]]
}

# After a real run: what its PLAY RECAP says about each declared host in it, recorded for <run>
# (adopt, update, verify). A host passed when it had no failed or unreachable task.
#   adopt   passed: adopted
#   update  passed: updated (with the entry's fingerprint), failed cleared; else failed
#   verify  passed: failed cleared; else failed
# Usage: chm_state_record <run> <log>
chm_state_record() {
  local run="$1" log="$2" host result
  while read -r host result; do
    H="$host" yq -e '.all.hosts | has(strenv(H))' "$SITE_INV/hosts.yml" >/dev/null 2>&1 || continue
    case "$run:$result" in
      adopt:ok) chm_state_put "$host" adopted "$(chm_host_fp "$host")" ;;
      adopt:*) ;;
      update:ok) chm_state_put "$host" updated "$(chm_host_fp "$host")"; chm_state_put "$host" failed ;;
      verify:ok) chm_state_put "$host" failed ;;
      *:failed) chm_state_put "$host" failed "$run" ;;
    esac
  done < <(awk '/^PLAY RECAP/ { r = 1; next }
    r && $2 == ":" { ok = ($0 ~ /unreachable=0( |$)/ && $0 ~ /failed=0( |$)/) ? "ok" : "failed"; print $1, ok }' "$log")
}

# The ssh probe: every host chm has adopted, at the address it was seen at (its target before any
# discovery), the site key in BatchMode, all at once, 3 s each. REACH[host]: yes, no, hostkey (its
# host key changed: reinstalled). Needs the key: without it nothing is probed (CHM_PROBED false).
# The backplane is chm's own machine: always yes.
declare -A REACH=() PROBE_ADDR=()
CHM_PROBED=false
chm_probe_hosts() {
  local name role os mac target user addr dir rc f
  REACH=() PROBE_ADDR=() CHM_PROBED=false
  cm_key_resolve
  [[ "$KEY_SOURCE" != none ]] && $KEY_AUTHORIZED || return 0
  chm_agent_start
  dir="$(mktemp -d)"
  while IFS="$ANFS_US" read -r name role os mac target; do
    chm_is_host "$name" || continue
    [[ "$role" != backplane ]] || { REACH[$name]=yes; continue; }
    user="$(chm_ssh_user "$role" "$os")"
    [[ -n "$user" ]] || continue
    if [[ -f "$SITE_DISCOVERED" ]]; then addr="${CURRENT[$name]:-}"; else addr="$target"; fi
    [[ -n "$addr" ]] || continue
    printf '%s\n' "$addr" > "$dir/$name.addr"
    { rc=0
      ssh -n -o BatchMode=yes -o ConnectTimeout=3 -o "IdentityAgent=$CM_AGENT_SOCK" \
        -o "IdentityFile=$CM_SITE_PUB" -o IdentitiesOnly=yes \
        -o "UserKnownHostsFile=$CM_AGENT_DIR/known_hosts" -o StrictHostKeyChecking=accept-new \
        "$user@$addr" true </dev/null >/dev/null 2>"$dir/$name.err" || rc=$?
      echo "$rc" > "$dir/$name.rc"; } &
  done < <(chm_declared_rows)
  wait
  for f in "$dir"/*.rc; do
    [[ -f "$f" ]] || continue
    name="$(basename "$f" .rc)"
    if [[ "$(cat "$f")" == 0 ]]; then REACH[$name]=yes
    elif grep -q 'IDENTIFICATION HAS CHANGED' "$dir/$name.err" 2>/dev/null; then REACH[$name]=hostkey
    else REACH[$name]=no
    fi
    PROBE_ADDR[$name]="$(cat "$dir/$name.addr")"
  done
  rm -rf "$dir"
  CHM_PROBED=true
}

# A device's STATUS, NEXT (a verb) and NEXT_CMD (the command in full). Needs CURRENT.
# Usage: chm_device_stage <name> <role> <os> <mac> <target>
chm_device_stage() {
  local name="$1" role="$2" os="$3" mac="$4" target="$5" seen=false disk
  STATUS=defined NEXT=- NEXT_CMD=""
  [[ -z "${CURRENT[$name]:-}" ]] || seen=true
  if chm_is_host "$name"; then
    STATUS=adopted NEXT_CMD="a host: chm host show $name"
    return
  fi
  ! $seen || STATUS=present
  if [[ -z "$mac" ]]; then
    NEXT=define NEXT_CMD="chm device define <its MAC> $name"
    return
  fi
  case "$role:$os" in
    node:*)
      disk="$(H="$name" cm_yq '.all.hosts[strenv(H)].install_disk' "$SITE_INV/hosts.yml")"
      if [[ -z "$disk" ]]; then
        NEXT=define NEXT_CMD="chm device define $name -i (its install disk)"
      else
        NEXT=adopt NEXT_CMD="chm device adopt $name (its install first, unless it runs it already)"
      fi ;;
    kvm:pikvm|nas:truenas|backplane:*)
      if $seen || [[ "$role" == backplane ]]; then
        NEXT=adopt NEXT_CMD="chm device adopt $name"
      else
        NEXT=discover NEXT_CMD="chm device discover (off? power it on first)"
      fi ;;
    *) NEXT_CMD="chm does not manage a $role${os:+ ($os)}" ;;
  esac
}

# A host's STATUS, NEXT and NEXT_CMD. Needs CURRENT and REACH (chm_current_load, chm_probe_hosts).
# Usage: chm_host_stage <name> <role> <os> <mac> <target>
chm_host_stage() {
  local name="$1" role="$2" os="$3" mac="$4" target="$5" updated failed
  STATUS=adopted NEXT=update NEXT_CMD="chm host update $name"
  if [[ -f "$SITE_DISCOVERED" && -z "${CURRENT[$name]:-}" && "$role" != backplane ]]; then
    STATUS=missing NEXT=discover NEXT_CMD="chm device discover (off? power it on first)"
    return
  fi
  case "${REACH[$name]:-}" in
    hostkey)
      STATUS=failed NEXT=forget-key
      NEXT_CMD="ssh-keygen -f $(anfs_display "$CM_AGENT_DIR/known_hosts") -R ${PROBE_ADDR[$name]} (its host key changed: reinstalled? then chm device adopt $name)"
      return ;;
    no)
      STATUS=failed NEXT=adopt NEXT_CMD="chm device adopt $name (the site key no longer logs in to it)"
      return ;;
  esac
  chm_state_get "$name" failed
  failed="$REPLY"
  if [[ -n "$failed" ]]; then
    STATUS=failed NEXT_CMD="chm host update $name (its last ${failed#* } failed: the log is in $(anfs_display "$CHM_STATE/logs"))"
    return
  fi
  chm_state_get "$name" updated
  updated="$REPLY"
  [[ -n "$updated" ]] || return 0
  if [[ "${updated#* }" != "$(chm_host_fp "$name")" ]]; then
    STATUS=changed NEXT_CMD="chm host update $name (its entry in hosts.yml changed since)"
    return
  fi
  if [[ -f "$SITE_DISCOVERED" && "$role" != backplane && "${CURRENT[$name]:-}" != "$target" ]]; then
    STATUS=failed NEXT_CMD="chm host update $name (it is at ${CURRENT[$name]}, not $target)"
    return
  fi
  STATUS=online NEXT=- NEXT_CMD=""
}

# The devices as rows: those hosts.yml defines and those the discovery found that it does not.
# Fields: sort key, device status next role os mac ip target vendor next_cmd tool. Needs CURRENT.
# A device another tool published (cm's hosts.d) is that tool's: present, NEXT -, its ROLE the
# tool (tool set), its TARGET the address the tool gave it; never unknown.
chm_device_rows() {
  local name role os mac target ip st dmac vendor tool paddr
  local -A vendors=()
  while IFS="$ANFS_US" read -r name st dmac ip _ vendor tool paddr; do
    [[ -n "$name$ip" ]] || continue
    case "$st" in
      known) vendors[$name]="$vendor" ;;
      published)
        anfs_row "$ip" "$name" present - "$tool" "" "$dmac" "$ip" "$paddr" "$vendor" "" "$tool" ;;
      *)
        anfs_row "$ip" "$ip" discovered define "" "" "$dmac" "$ip" "" "$vendor" "chm device define $ip --role <kind>" "" ;;
    esac
  done < <(chm_network_rows)
  while IFS="$ANFS_US" read -r name role os mac target; do
    [[ -n "$name" ]] || continue
    chm_device_stage "$name" "$role" "$os" "$mac" "$target"
    anfs_row "${CURRENT[$name]:-$target}" "$name" "$STATUS" "$NEXT" "$role" "$os" "$mac" "${CURRENT[$name]:-}" \
      "$target" "${vendors[$name]:-}" "$NEXT_CMD" ""
  done < <(chm_declared_rows)
}

# The table of rows from chm_device_rows, sorted (the sort key and the full command left out; the
# publishing tool in --json only)
chm_device_table() {
  chm_sort_by_ip 1 | cut -d "$ANFS_US" -f2-10,12 |
    ANFS_TABLE_TONES="discovered=35 defined=2 present=33 adopted=32" \
    anfs_table "DEVICE STATUS NEXT ROLE OS MAC IP TARGET VENDOR" "device status next role os mac ip target vendor tool"
}

# The hosts as rows: the adopted ones. Fields: sort key, host status next role os mac current
# target storage next_cmd. Needs CURRENT and REACH (chm_probe_hosts, in the caller's shell).
chm_host_rows() {
  local name role os mac target
  while IFS="$ANFS_US" read -r name role os mac target; do
    [[ -n "$name" ]] || continue
    chm_is_host "$name" || continue
    chm_host_stage "$name" "$role" "$os" "$mac" "$target"
    anfs_row "$target" "$name" "$STATUS" "$NEXT" "$role" "$os" "$mac" "${CURRENT[$name]:-}" "$target" \
      "$(chm_storage_ip "$role" "$target")" "$NEXT_CMD"
  done < <(chm_declared_rows)
}

# The table of rows from chm_host_rows, sorted (the sort key and the full command left out)
chm_host_table() {
  chm_sort_by_ip 1 | cut -d "$ANFS_US" -f2-10 |
    ANFS_TABLE_TONES="online=32 adopted=36 changed=33 failed=31 missing=31" \
    anfs_table "HOST STATUS NEXT ROLE OS MAC CURRENT TARGET STORAGE" "host status next role os mac current target storage"
}
