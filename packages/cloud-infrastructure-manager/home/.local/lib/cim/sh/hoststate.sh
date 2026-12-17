# cim: where each device is on its way into service, and each host's STATUS, with NEXT: the
# command that takes it on, in full (and NEXT_WHY, why, for a person: show prints it after it).
#
# A device (cim device ...), until it is enrolled; every STATUS is named for the command that
# reached it:
#   discovered  on the LAN, not in hosts.yml (device discover)      NEXT cim device define <ip> --role <kind>
#   defined     in hosts.yml, not seen on the LAN (device define)    NEXT cim device prepare <node>,
#                                                                         enroll, define (what is
#                                                                         missing), discover
#   present     in hosts.yml and seen on the LAN                     NEXT prepare, enroll
#   prepared    a node seen at its target (device prepare)           NEXT cim device enroll <node>;
#                                                                         adopt, with no install disk
#   enrolled    a host now: cim host list (device enroll)            NEXT -
# A node that is seen at its target is taken to be prepared already (its preseed gives it its
# address): prepared, its NEXT enroll; elsewhere, or not seen, prepare. One at its target with no
# install_disk is taken to be installed already (cim never installed it): its NEXT adopt.
#
# A host (cim host ...), once enroll passed, is an entry of the hosts layer (layers.sh): enrolled
# until an apply passes, then ok, changed, failed; and two more from looking at it now:
#   missing     not on the LAN (the discovery)                       NEXT cim device discover
#   failed      the site key no longer logs in to it (an ssh probe,  NEXT cim device enroll <host>,
#               now), or it is not at its target                          ssh-keygen -R (forget its key)
# Sourced by cim.sh; functions only.

# A host's fingerprint: everything its apply converges it from, so a change to any of it marks
# the host changed. Its entry in hosts.yml; the group_vars its groups read (all, its role's, its
# os's, storage_network for a node or a nas: zz-groups.yml's) and its host_vars; cim's plays
# and roles (lib/cim/ansible: which of them reach a host is the plays' to say, so all of them
# count); and, for a Debian host, where its telemetry agents send (services.yml's receiver:
# cim_telemetry_host_fp) and the shares it mounts (cim_nfs_mounts_host_fp). Not cim's version:
# an upgrade that leaves the plays as they were changes no host. One that changes them marks every host changed, and a host plan that finds
# nothing to change on a host records it again (cim_plan_hosts), so the layers above go on.
# shellcheck disable=SC2034 # its globals are the library's and the commands' (cim.sh)
cim_host_fp() {
  local host="$1" role os g f
  role="$(H="$host" cim_yq '.all.hosts[strenv(H)].role' "$SITE_INV/hosts.yml")"
  os="$(H="$host" cim_yq '.all.hosts[strenv(H)].os' "$SITE_INV/hosts.yml")"
  [[ -n "${CIM_PLAYS_FP:-}" ]] || CIM_PLAYS_FP="$(cim_plays_fp)"
  {
    printf 'entry '; H="$host" yq -o=json -I=0 '.all.hosts[strenv(H)]' "$SITE_INV/hosts.yml"
    for g in all ${role:+"$role"} ${os:+"$os"} $([[ "$role" != node && "$role" != nas ]] || echo storage_network); do
      cim_vars_files "$SITE_INV/group_vars/$g"
    done
    cim_vars_files "$SITE_INV/host_vars/$host"
    printf 'plays %s\n' "$CIM_PLAYS_FP"
    printf 'telemetry %s\n' "$(cim_telemetry_host_fp "$host")"
    printf 'nfs_mounts %s\n' "$(cim_nfs_mounts_host_fp "$host")"
  } | sha256sum | cut -c1-16
}

# A host's entry in hosts.yml alone, fingerprinted (the cluster's fingerprint is made of these)
cim_host_entry_fp() {
  H="$1" yq -o=json -I=0 '.all.hosts[strenv(H)]' "$SITE_INV/hosts.yml" | sha256sum | cut -c1-16
}

# The files of an Ansible vars name (<dir>/<name>: <name>.yml, <name>.yaml, or a directory of
# them), each as "file <name>" then its contents; nothing when there is none
cim_vars_files() {
  local f
  for f in "$1.yml" "$1.yaml"; do
    [[ -f "$f" ]] || continue
    printf 'file %s\n' "${f##*/}"
    cat "$f"
  done
  [[ -d "$1" ]] || return 0
  while IFS= read -r f; do
    printf 'file %s\n' "${f#"$1"/}"
    cat "$f"
  done < <(find "$1" -type f \( -name '*.yml' -o -name '*.yaml' \) | sort)
}

# cim's plays and roles, hashed (lib/cim/ansible: every playbook, role, template and filter)
cim_plays_fp() {
  local d="$CIM_LIB_DIR/ansible"
  [[ -d "$d" ]] || { echo none; return 0; }
  ( cd "$d" && find . -type f ! -path '*/__pycache__/*' ! -name '*.pyc' ! -name '.gitignore' | LC_ALL=C sort |
      while IFS= read -r f; do printf 'file %s\n' "$f"; cat "$f"; done ) | sha256sum | cut -c1-16
}

# True when the host has been enrolled (a host, not a device)
cim_is_host() {
  cim_record_get hosts "$1" enrolled
  [[ -n "$REPLY" ]]
}

# The hosts: hosts.yml's enrolled devices, one name per line, in its order
cim_hosts_enrolled_names() {
  local name
  [[ -f "$SITE_INV/hosts.yml" ]] || return 0
  while IFS= read -r name; do
    [[ -z "$name" ]] || ! cim_is_host "$name" || printf '%s\n' "$name"
  done < <(yq -r '(.all.hosts // {}) | keys | .[]' "$SITE_INV/hosts.yml" 2>/dev/null)
}

# True when hosts.yml declares <name>
cim_hosts_declared() {
  H="$1" yq -e '.all.hosts | has(strenv(H))' "$SITE_INV/hosts.yml" >/dev/null 2>&1
}

# After a real run: what its PLAY RECAP says about each declared host in it, recorded for <run>.
# A host passed when it had no failed or unreachable task.
#   enroll  passed: a record afresh, enrolled (with the entry's fingerprint): a host enrolled
#           again is a new host, nothing of its past runs kept (its log keeps them)
#   apply   passed: applied (with the entry's fingerprint) and verified (site.yml ends with the
#           checks); else failed apply
#   verify  passed: verified; else failed verify
#   update  passed: updated; else failed update
# Usage: cim_hosts_record <run> <log>
cim_hosts_record() {
  local run="$1" log="$2" host result
  while read -r host result _; do
    cim_hosts_declared "$host" || continue
    case "$run:$result" in
      enroll:ok)
        cim_record_forget hosts "$host"
        cim_record_put hosts "$host" enrolled "$(cim_host_fp "$host")"
        cim_host_log_event "$host" "enrolled: its record starts afresh (a host now)"
        anfs_item "host $host" enrolled ;;
      enroll:*) anfs_item "host $host" failed "cim host log $host --failed" ;;
      apply:ok) cim_record_apply hosts "$host" passed "$(cim_host_fp "$host")"; cim_record_verify hosts "$host" passed
                anfs_item "host $host" applied ;;
      apply:*) cim_record_apply hosts "$host" failed; anfs_item "host $host" failed "cim host log $host --failed" ;;
      verify:ok) cim_record_verify hosts "$host" passed; anfs_item "host $host" verified ;;
      verify:*) cim_record_verify hosts "$host" failed; anfs_item "host $host" failed "cim host log $host --failed" ;;
      update:ok) cim_record_update "$host" passed; anfs_item "host $host" updated ;;
      update:*) cim_record_update "$host" failed; anfs_item "host $host" failed "cim host log $host --failed" ;;
    esac
  done < <(cim_recap "$log")
}

# The ssh probe: every host cim has enrolled, at the address it was seen at (its target before any
# discovery), the site key in BatchMode, all at once, 3 s each. REACH[host]: yes, no, hostkey (its
# host key changed: reinstalled). Needs the key: without it nothing is probed (CIM_PROBED false).
# The backplane is cim's own machine: always yes. With names, only those hosts are asked (a list
# whose patterns and filters leave the others out: cim host list).
declare -A REACH=() PROBE_ADDR=()
CIM_PROBED=false
cim_probe_hosts() {
  local name role os mac target user addr dir rc f
  local -A only=()
  for name in "$@"; do only[$name]=1; done
  REACH=() PROBE_ADDR=() CIM_PROBED=false
  cim_key_resolve
  [[ "$KEY_SOURCE" != none ]] && $KEY_AUTHORIZED || return 0
  cim_agent_start
  dir="$(mktemp -d)"
  while IFS="$ANFS_US" read -r name role os mac target; do
    cim_is_host "$name" || continue
    [[ $# -eq 0 || -n "${only[$name]:-}" ]] || continue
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

# A device's STATUS, NEXT and NEXT_WHY. Needs CURRENT.
# Usage: cim_device_stage <name> <role> <os> <mac> <target>
cim_device_stage() {
  local name="$1" role="$2" os="$3" mac="$4" target="$5" seen=false disk
  STATUS=defined NEXT="" NEXT_WHY=""
  [[ -z "${CURRENT[$name]:-}" ]] || seen=true
  if cim_is_host "$name"; then
    STATUS=enrolled NEXT_WHY="a host now: cim host show $name"
    return
  fi
  ! $seen || STATUS=present
  if [[ -z "$mac" ]]; then
    NEXT="cim device define <MAC> $name" NEXT_WHY="its MAC is not in hosts.yml yet"
    return
  fi
  case "$role:$os" in
    node:*)
      disk="$(H="$name" cim_yq '.all.hosts[strenv(H)].install_disk' "$SITE_INV/hosts.yml")"
      if [[ -z "$disk" ]] && $seen && [[ "${CURRENT[$name]}" == "$target" ]]; then
        STATUS=prepared NEXT="cim device adopt $name"
        NEXT_WHY="at its target with no install disk: installed already, adopt takes it as it is (to install it instead: cim device define $name -i)"
      elif [[ -z "$disk" ]]; then
        NEXT="cim device define $name -i" NEXT_WHY="its install disk (installed already? its target_ip is where it is, then cim device adopt $name)"
      elif $seen && [[ "${CURRENT[$name]}" == "$target" ]]; then
        STATUS=prepared NEXT="cim device enroll $name" NEXT_WHY="it is at its target: prepared"
      else
        NEXT="cim device prepare $name" NEXT_WHY="Debian, unattended, from the boot media"
      fi ;;
    kvm:pikvm|nas:truenas|backplane:*)
      if $seen || [[ "$role" == backplane ]]; then
        NEXT="cim device enroll $name"
      else
        NEXT="cim device discover" NEXT_WHY="off? power it on first"
      fi ;;
    *) NEXT_WHY="cim does not manage a $role${os:+ ($os)}" ;;
  esac
}

# A host's STATUS, NEXT, NEXT_WHY and DETAIL, its record and what is seen now. Needs CURRENT
# and REACH (cim_current_load, cim_probe_hosts). Usage: cim_host_stage <name> <role> <os> <mac> <target>
cim_host_stage() {
  local name="$1" role="$2" os="$3" mac="$4" target="$5"
  NEXT="" NEXT_WHY="" FAILED_RUNS=""
  if [[ -f "$SITE_DISCOVERED" && -z "${CURRENT[$name]:-}" && "$role" != backplane ]]; then
    STATUS=missing NEXT="cim device discover" NEXT_WHY="off? power it on first" DETAIL="not on the LAN"
    return
  fi
  case "${REACH[$name]:-}" in
    hostkey)
      STATUS=failed DETAIL="its host key changed"
      NEXT="ssh-keygen -f $(anfs_display "$CIM_AGENT_DIR/known_hosts") -R ${PROBE_ADDR[$name]}"
      NEXT_WHY="its host key changed: reinstalled? then cim device enroll $name"
      return ;;
    no)
      STATUS=failed NEXT="cim device enroll $name" DETAIL="the site key no longer logs in to it" NEXT_WHY="the site key no longer logs in to it"
      return ;;
  esac
  cim_entry_stage hosts "$name"
  if [[ "$STATUS" == ok && -f "$SITE_DISCOVERED" && "$role" != backplane && "${CURRENT[$name]:-}" != "$target" ]]; then
    STATUS=failed DETAIL="it is at ${CURRENT[$name]}, not $target"
    NEXT="cim host apply $name" NEXT_WHY="$DETAIL"
  fi
  [[ "$STATUS" != changed ]] || NEXT_WHY="its entry in hosts.yml changed since"
}

# A host's last passing update, into REPLY: local time (YYYY-MM-DD HH:MM) for a table, ISO 8601
# (UTC) in --json; "" when never
cim_host_updated() {
  local at
  cim_record_get hosts "$1" updated
  at="${REPLY%% *}"
  REPLY=""
  [[ -n "$at" ]] || return 0
  if anfs_json_on; then REPLY="$(date -u -d "@$at" +%Y-%m-%dT%H:%M:%SZ)"
  else REPLY="$(date -d "@$at" '+%F %H:%M')"
  fi
}

# The devices as rows: those hosts.yml defines and those the discovery found that it does not.
# Fields: sort key, device status next role os mac ip target vendor entry why. Needs CURRENT. A
# device a network or service entry put on the LAN (its lan_hosts) is that entry's: present,
# NEXT -, its ROLE the entry ("network router"), its TARGET the address the entry gave it. The
# machine cim runs on (discovered_local), not declared yet, is offered as the backplane, at the
# address it has.
cim_device_rows() {
  local name role os mac target ip st dmac vendor entry paddr DISCOVERED_LOCAL="" DISCOVERED_LOCAL_NAME=""
  local -A vendors=()
  # the machine cim runs on, when the discovery saw it and nobody declares it yet
  if [[ -f "$SITE_DISCOVERED" ]]; then
    read -r DISCOVERED_LOCAL DISCOVERED_LOCAL_NAME < <(yq -r '[(.all.children.unknown.hosts // {})[] | select(.discovered_local == true)]
      | .[0] | (.ansible_host // "") + " " + (.discovered_name // "")' "$SITE_DISCOVERED" 2>/dev/null) || true
    [[ "$DISCOVERED_LOCAL_NAME" =~ ^[a-z][a-z0-9-]*$ ]] || DISCOVERED_LOCAL_NAME=""
  fi
  while IFS="$ANFS_US" read -r name st dmac ip _ vendor entry paddr; do
    [[ -n "$name$ip" ]] || continue
    case "$st" in
      known) vendors[$name]="$vendor" ;;
      published)
        entry="$(cim_entry_label "${entry%%/*}" "${entry#*/}")"
        anfs_row "$ip" "$name" present "" "$entry" "" "$dmac" "$ip" "$paddr" "$vendor" "$entry" "" ;;
      *)
        if [[ -n "$ip" && "$ip" == "${DISCOVERED_LOCAL:-}" ]]; then
          # the machine cim runs on: the site's backplane, at the address it has
          anfs_row "$ip" "$ip" discovered \
            "cim device define $ip ${DISCOVERED_LOCAL_NAME:-bp1} --role backplane --os $(cim_local_os) --target-ip $ip" \
            "" "" "$dmac" "$ip" "" "$vendor" "" "this machine, the one cim runs on: the site's backplane"
        else
          anfs_row "$ip" "$ip" discovered "cim device define $ip --role <kind>" "" "" "$dmac" "$ip" "" "$vendor" "" "on the LAN, not in hosts.yml"
        fi ;;
    esac
  done < <(cim_network_rows)
  while IFS="$ANFS_US" read -r name role os mac target; do
    [[ -n "$name" ]] || continue
    cim_device_stage "$name" "$role" "$os" "$mac" "$target"
    anfs_row "${CURRENT[$name]:-$target}" "$name" "$STATUS" "$NEXT" "$role" "$os" "$mac" "${CURRENT[$name]:-}" \
      "$target" "${vendors[$name]:-}" "" "$NEXT_WHY"
  done < <(cim_declared_rows)
}

# The table of rows from cim_device_rows, by address (the sort key and the why left out; the
# vendor and the entry that put it there in --json only), in device list's columns
cim_device_table() {
  cim_sort_by_ip 1 | cut -d "$ANFS_US" -f2-11 |
    ANFS_TABLE_TONES="discovered=35 defined=2 present=33 prepared=36 enrolled=32" \
    anfs_table
}

# The hosts as rows: the enrolled ones. Fields: sort key, host status next role os target
# updated mac current storage why. Needs CURRENT and REACH (cim_probe_hosts, in the caller's
# shell).
cim_host_rows() {
  local name role os mac target updated
  while IFS="$ANFS_US" read -r name role os mac target; do
    [[ -n "$name" ]] || continue
    cim_is_host "$name" || continue
    cim_host_stage "$name" "$role" "$os" "$mac" "$target"
    cim_host_updated "$name"; updated="$REPLY"
    anfs_row "$target" "$name" "$STATUS" "$NEXT" "$role" "$os" "$target" "$updated" "$mac" "${CURRENT[$name]:-}" \
      "$(cim_storage_ip "$role" "$target")" "$NEXT_WHY"
  done < <(cim_declared_rows)
}

# The table of rows from cim_host_rows, by address (the sort key and the why left out; the MAC,
# the current and the storage address in --json only), in host list's columns
cim_host_table() {
  cim_sort_by_ip 1 | cut -d "$ANFS_US" -f2-11 |
    ANFS_TABLE_TONES="ok=32 enrolled=36 changed=33 failed=31 missing=31" \
    anfs_table
}
