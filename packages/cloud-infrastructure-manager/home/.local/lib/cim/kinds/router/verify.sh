#!/usr/bin/env bash
# router: cim network verify's checks of a router entry. Usage: verify.sh <run directory>
#
# Reads what the entry published (outputs.json, which cim writes before it runs this) and the
# site's facts (site.auto.tfvars.json). Each member's node is reached by ssh as the automation
# account (CIM_SSH_OPTS: the site's agent, its key alone), and the member through its node's
# qm and the guest agent, so no route to the member is needed for the checks inside it:
#
#   the VM is running, its guest agent answers, cloud-init finished
#   the site's ruleset is loaded (forward policy drop, the nat table), forwarding is on
#   from its node, the member's address and the shared one answer (ping)
#   a pair: keepalived active on both, the shared address on exactly one
#
# Prints "ok  <what>" or "FAIL  <what>" per check; exits 1 when one failed.
set -uo pipefail

wd="${1:?usage: verify.sh <run directory>}"
out="$wd/outputs.json" site="$wd/site.auto.tfvars.json"
[[ -s "$out" ]] || { echo "FAIL  no outputs ($out): cim network apply first"; exit 1; }
user="$(yq -p=json -oy -r '.site.automation_user // "ansible"' "$site")"
gateway="$(yq -p=json -oy -r '.gateway' "$out")"
pair="$(yq -p=json -oy -r '.pair' "$out")"
fails=0 holders=()

ok() { printf 'ok    %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }

# A command on a node, as the automation account; its words quoted for the far shell
on_node() {
  local ip="$1"
  shift
  # shellcheck disable=SC2086 # CIM_SSH_OPTS is words
  ssh ${CIM_SSH_OPTS:-} -o BatchMode=yes -o ConnectTimeout=10 "$user@$ip" "$(printf '%q ' "$@")" </dev/null
}

# A command in a member, through its node's guest agent: its output in GUEST_OUT, true when it
# exited 0
in_vm() {
  local ip="$1" id="$2" j
  shift 2
  GUEST_OUT=""
  j="$(on_node "$ip" sudo -n qm guest exec "$id" --timeout 30 -- "$@" 2>/dev/null)" || return 1
  GUEST_OUT="$(yq -p=json -oy -r '."out-data" // ""' <<< "$j" 2>/dev/null)"
  [[ "$(yq -p=json -oy -r '.exitcode // 1' <<< "$j" 2>/dev/null)" == 0 ]]
}

while IFS=$'\t' read -r m node id addr; do
  [[ -n "$m" ]] || continue
  nip="$(N="$node" yq -p=json -oy -r '.site.hosts[strenv(N)] // strenv(N)' "$site")"
  if ! on_node "$nip" sudo -n qm status "$id" 2>/dev/null | grep -q 'status: running'; then
    bad "$m: VM $id on $node is not running (qm status $id)"
    continue
  fi
  ok "$m: VM $id running on $node"
  if ! on_node "$nip" sudo -n qm agent "$id" ping >/dev/null 2>&1; then
    bad "$m: its guest agent does not answer (qm agent $id ping)"
    continue
  fi
  ok "$m: guest agent answers"
  # done, with or without warnings (cloud-init status exits 2 for a degraded done); a VM just
  # made is still running it, so wait for it (CIM_ROUTER_CLOUDINIT_WAIT seconds, 300)
  waited=0
  while :; do
    in_vm "$nip" "$id" cloud-init status || true
    [[ "$GUEST_OUT" == *"status: running"* || "$GUEST_OUT" == *"status: not started"* ]] || break
    (( waited < ${CIM_ROUTER_CLOUDINIT_WAIT:-300} )) || break
    sleep 10
    waited=$((waited + 10))
  done
  if [[ "$GUEST_OUT" == *"status: done"* ]]; then
    ok "$m: cloud-init done"
  else
    bad "$m: cloud-init not done: ${GUEST_OUT//$'\n'/ } (cloud-init status --long in it)"
  fi
  if in_vm "$nip" "$id" nft list chain inet filter forward && [[ "$GUEST_OUT" == *"policy drop"* ]]; then
    ok "$m: the ruleset is loaded (forward policy drop)"
  else
    bad "$m: the site's ruleset is not loaded (nft list ruleset in it)"
  fi
  if in_vm "$nip" "$id" nft list table ip nat; then
    ok "$m: the nat table is loaded"
  else
    bad "$m: no nat table (nft list table ip nat)"
  fi
  if in_vm "$nip" "$id" sysctl -n net.ipv4.ip_forward && [[ "${GUEST_OUT//[[:space:]]/}" == 1 ]]; then
    ok "$m: forwarding on"
  else
    bad "$m: forwarding off (sysctl net.ipv4.ip_forward)"
  fi
  if on_node "$nip" ping -c 1 -W 2 "$addr" >/dev/null 2>&1; then
    ok "$m: $addr answers from $node"
  else
    bad "$m: $addr does not answer from $node"
  fi
  if [[ "$pair" == true ]]; then
    if in_vm "$nip" "$id" systemctl is-active keepalived; then ok "$m: keepalived active"
    else bad "$m: keepalived is not active (journalctl -u keepalived in it)"
    fi
    if in_vm "$nip" "$id" ip -4 -o addr show dev lan && [[ "$GUEST_OUT" == *" $gateway/"* ]]; then
      holders+=("$m")
    fi
  fi
done < <(yq -p=json -oy -r '.members | to_entries | .[] | [.key, .value.node, .value.vm_id, .value.address] | @tsv' "$out")

if [[ "$pair" == true ]]; then
  case ${#holders[@]} in
    1) ok "VRRP: ${holders[0]} is the master, holding $gateway" ;;
    0) bad "VRRP: no member holds $gateway" ;;
    *) bad "VRRP: $gateway on ${holders[*]} at once (split brain: the peers cannot hear each other)" ;;
  esac
fi

# The shared address, from the first member's node
first_node="$(yq -p=json -oy -r '[.members[]][0].node' "$out")"
fnip="$(N="$first_node" yq -p=json -oy -r '.site.hosts[strenv(N)] // strenv(N)' "$site")"
if on_node "$fnip" ping -c 1 -W 2 "$gateway" >/dev/null 2>&1; then
  ok "the shared address $gateway answers from $first_node"
else
  bad "the shared address $gateway does not answer from $first_node"
fi

(( fails == 0 ))
