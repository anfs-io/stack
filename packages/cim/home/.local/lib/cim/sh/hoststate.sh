# cim: where each device is on its way into service, its STATUS, and the command that takes it
# on, its NEXT. Every STATUS is named for the command that reached it.
#
# A device (cim device ...), until it is adopted:
#   discovered  on the LAN, not in hosts.yml (device discover)      NEXT define
#   defined     in hosts.yml, not seen on the LAN (device define)    NEXT adopt (a node: its
#                                                                         install), define (what
#                                                                         is missing), discover
#   present     in hosts.yml and seen on the LAN                     NEXT adopt
#   adopted     a host now: cim host ls                              NEXT -
#
# A host (cim host ...), once adopt passed:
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
# those. Sourced by bin/cim; functions only.

# A fingerprint of a host's entry in hosts.yml
cim_host_fp() {
  H="$1" yq -o=json -I=0 '.all.hosts[strenv(H)]' "$SITE_INV/hosts.yml" | sha256sum | cut -c1-16
}

# A recorded fact about a host: "<epoch> <detail>" into REPLY, "" when none.
# Usage: cim_state_get <host> adopted|updated|failed
cim_state_get() {
  local f="$SITE_STATE/hosts/$1.state"
  REPLY=""
  [[ -f "$f" ]] || return 0
  REPLY="$(awk -v k="$2" '$1 == k { $1 = ""; sub(/^ /, ""); print }' "$f" | tail -n1)"
}

# Set (with a detail) or clear (no detail) a fact about a host. Usage: cim_state_put <host> <fact> [detail]
cim_state_put() {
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
cim_is_host() {
  cim_state_get "$1" adopted
  [[ -n "$REPLY" ]]
}

# After a real run: what its PLAY RECAP says about each declared host in it, recorded for <run>
# (adopt, update, verify). A host passed when it had no failed or unreachable task.
#   adopt   passed: adopted
#   update  passed: updated (with the entry's fingerprint), failed cleared; else failed
#   verify  passed: failed cleared; else failed
# Usage: cim_state_record <run> <log>
cim_state_record() {
  local run="$1" log="$2" host result
  while read -r host result; do
    H="$host" yq -e '.all.hosts | has(strenv(H))' "$SITE_INV/hosts.yml" >/dev/null 2>&1 || continue
    case "$run:$result" in
      adopt:ok) cim_state_put "$host" adopted "$(cim_host_fp "$host")" ;;
      adopt:*) ;;
      update:ok) cim_state_put "$host" updated "$(cim_host_fp "$host")"; cim_state_put "$host" failed ;;
      verify:ok) cim_state_put "$host" failed ;;
      *:failed) cim_state_put "$host" failed "$run" ;;
    esac
  done < <(awk '/^PLAY RECAP/ { r = 1; next }
    r && $2 == ":" { ok = ($0 ~ /unreachable=0( |$)/ && $0 ~ /failed=0( |$)/) ? "ok" : "failed"; print $1, ok }' "$log")
}

# The ssh probe: every host cim has adopted, at the address it was seen at (its target before any
# discovery), the site key in BatchMode, all at once, 3 s each. REACH[host]: yes, no, hostkey (its
# host key changed: reinstalled). Needs the key: without it nothing is probed (CIM_PROBED false).
# The backplane is cim's own machine: always yes.
declare -A REACH=() PROBE_ADDR=()
CIM_PROBED=false
cim_probe_hosts() {
  local name role os mac target user addr dir rc f
  REACH=() PROBE_ADDR=() CIM_PROBED=false
  cim_key_resolve
  [[ "$KEY_SOURCE" != none ]] && $KEY_AUTHORIZED || return 0
  cim_agent_ensure
  dir="$(mktemp -d)"
  while IFS="$ANFS_US" read -r name role os mac target; do
    cim_is_host "$name" || continue
    [[ "$role" != backplane ]] || { REACH[$name]=yes; continue; }
    user="$(cim_ssh_user "$role" "$os")"
    [[ -n "$user" ]] || continue
    if [[ -f "$SITE_DISCOVERED" ]]; then addr="${CURRENT[$name]:-}"; else addr="$target"; fi
    [[ -n "$addr" ]] || continue
    printf '%s\n' "$addr" > "$dir/$name.addr"
    { rc=0
      ssh -n -o BatchMode=yes -o ConnectTimeout=3 -o "IdentityAgent=$CIM_AGENT_SOCK" \
        -o "IdentityFile=$CIM_SITE_PUB" -o IdentitiesOnly=yes \
        -o "UserKnownHostsFile=$CIM_AGENT_DIR/known_hosts" -o StrictHostKeyChecking=accept-new \
        "$user@$addr" true </dev/null >/dev/null 2>"$dir/$name.err" || rc=$?
      echo "$rc" > "$dir/$name.rc"; } &
  done < <(cim_declared_rows)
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
  CIM_PROBED=true
}

# A device's STATUS, NEXT (a verb) and NEXT_CMD (the command in full). Needs CURRENT.
# Usage: cim_device_stage <name> <role> <os> <mac> <target>
cim_device_stage() {
  local name="$1" role="$2" os="$3" mac="$4" target="$5" seen=false disk
  STATUS=defined NEXT=- NEXT_CMD=""
  [[ -z "${CURRENT[$name]:-}" ]] || seen=true
  if cim_is_host "$name"; then
    STATUS=adopted NEXT_CMD="a host: cim host show $name"
    return
  fi
  ! $seen || STATUS=present
  if [[ -z "$mac" ]]; then
    NEXT=define NEXT_CMD="cim device define <its MAC> $name"
    return
  fi
  case "$role:$os" in
    node:*)
      disk="$(H="$name" cim_yq '.all.hosts[strenv(H)].install_disk' "$SITE_INV/hosts.yml")"
      if [[ -z "$disk" ]]; then
        NEXT=define NEXT_CMD="cim device define $name -i (its install disk)"
      else
        NEXT=adopt NEXT_CMD="cim device adopt $name (its install first, unless it runs it already)"
      fi ;;
    kvm:pikvm|nas:truenas|backplane:*)
      if $seen || [[ "$role" == backplane ]]; then
        NEXT=adopt NEXT_CMD="cim device adopt $name"
      else
        NEXT=discover NEXT_CMD="cim device discover (off? power it on first)"
      fi ;;
    *) NEXT_CMD="cim does not manage a $role${os:+ ($os)}" ;;
  esac
}

# A host's STATUS, NEXT and NEXT_CMD. Needs CURRENT and REACH (cim_current_load, cim_probe_hosts).
# Usage: cim_host_stage <name> <role> <os> <mac> <target>
cim_host_stage() {
  local name="$1" role="$2" os="$3" mac="$4" target="$5" updated failed
  STATUS=adopted NEXT=update NEXT_CMD="cim host update $name"
  if [[ -f "$SITE_DISCOVERED" && -z "${CURRENT[$name]:-}" && "$role" != backplane ]]; then
    STATUS=missing NEXT=discover NEXT_CMD="cim device discover (off? power it on first)"
    return
  fi
  case "${REACH[$name]:-}" in
    hostkey)
      STATUS=failed NEXT=forget-key
      NEXT_CMD="ssh-keygen -f $(anfs_display "$CIM_AGENT_DIR/known_hosts") -R ${PROBE_ADDR[$name]} (its host key changed: reinstalled? then cim device adopt $name)"
      return ;;
    no)
      STATUS=failed NEXT=adopt NEXT_CMD="cim device adopt $name (the site key no longer logs in to it)"
      return ;;
  esac
  cim_state_get "$name" failed
  failed="$REPLY"
  if [[ -n "$failed" ]]; then
    STATUS=failed NEXT_CMD="cim host update $name (its last ${failed#* } failed: the log is in $(anfs_display "$SITE_STATE/logs"))"
    return
  fi
  cim_state_get "$name" updated
  updated="$REPLY"
  [[ -n "$updated" ]] || return 0
  if [[ "${updated#* }" != "$(cim_host_fp "$name")" ]]; then
    STATUS=changed NEXT_CMD="cim host update $name (its entry in hosts.yml changed since)"
    return
  fi
  if [[ -f "$SITE_DISCOVERED" && "$role" != backplane && "${CURRENT[$name]:-}" != "$target" ]]; then
    STATUS=failed NEXT_CMD="cim host update $name (it is at ${CURRENT[$name]}, not $target)"
    return
  fi
  STATUS=online NEXT=- NEXT_CMD=""
}

# The devices as rows: those hosts.yml defines and those the discovery found that it does not.
# Fields: sort key, device status next role os mac ip target vendor next_cmd. Needs CURRENT.
cim_device_rows() {
  local name role os mac target ip st dmac vendor
  local -A vendors=()
  while IFS="$ANFS_US" read -r name st dmac ip _ vendor; do
    [[ -n "$name$ip" ]] || continue
    if [[ "$st" == known ]]; then vendors[$name]="$vendor"; continue; fi
    anfs_row "$ip" "$ip" discovered define "" "" "$dmac" "$ip" "" "$vendor" "cim device define $ip --role <kind>"
  done < <(cim_network_rows)
  while IFS="$ANFS_US" read -r name role os mac target; do
    [[ -n "$name" ]] || continue
    cim_device_stage "$name" "$role" "$os" "$mac" "$target"
    anfs_row "${CURRENT[$name]:-$target}" "$name" "$STATUS" "$NEXT" "$role" "$os" "$mac" "${CURRENT[$name]:-}" \
      "$target" "${vendors[$name]:-}" "$NEXT_CMD"
  done < <(cim_declared_rows)
}

# The table of rows from cim_device_rows, sorted (the sort key and the full command left out)
cim_device_table() {
  cim_sort_by_ip 1 | cut -d "$ANFS_US" -f2-10 |
    ANFS_TABLE_TONES="discovered=35 defined=2 present=33 adopted=32" \
    anfs_table "DEVICE STATUS NEXT ROLE OS MAC IP TARGET VENDOR" "device status next role os mac ip target vendor"
}

# The hosts as rows: the adopted ones. Fields: sort key, host status next role os mac current
# target storage next_cmd. Needs CURRENT and REACH (cim_probe_hosts, in the caller's shell).
cim_host_rows() {
  local name role os mac target
  while IFS="$ANFS_US" read -r name role os mac target; do
    [[ -n "$name" ]] || continue
    cim_is_host "$name" || continue
    cim_host_stage "$name" "$role" "$os" "$mac" "$target"
    anfs_row "$target" "$name" "$STATUS" "$NEXT" "$role" "$os" "$mac" "${CURRENT[$name]:-}" "$target" \
      "$(cim_storage_ip "$role" "$target")" "$NEXT_CMD"
  done < <(cim_declared_rows)
}

# The table of rows from cim_host_rows, sorted (the sort key and the full command left out)
cim_host_table() {
  cim_sort_by_ip 1 | cut -d "$ANFS_US" -f2-10 |
    ANFS_TABLE_TONES="online=32 adopted=36 changed=33 failed=31 missing=31" \
    anfs_table "HOST STATUS NEXT ROLE OS MAC CURRENT TARGET STORAGE" "host status next role os mac current target storage"
}
