#!/bin/bash
# proxmox: runs as root in a throwaway boot of the build. PVE is up and its API answers, the
# repositories are the no-subscription ones, pmm's user has passwordless sudo, and /dev/kvm is
# there (nested virtualization: the test machine runs with -cpu host; on a host whose kvm_amd or
# kvm_intel nested parameter is off it is missing)
set -uo pipefail
u="${ANFS_IMAGE_USER:-pmm}" rc=0
ok()  { echo "ok  $*"; }
bad() { echo "not ok  $*"; rc=1; }

test -f /etc/pmm-image && ok "built by pmm: $(tr '\n' ' ' < /etc/pmm-image)" || bad "no /etc/pmm-image"
v=$(pveversion 2>&1) && ok "$v" || bad "pveversion: $v"
for s in pve-cluster pvedaemon pveproxy pvestatd; do
  timeout 120 bash -c "until systemctl is-active --quiet $s; do sleep 2; done" && ok "$s is active" || bad "$s is not active"
done
v=$(pvesh get /version --output-format json 2>&1) && ok "the API answers: $v" || bad "pvesh get /version: $v"
sudo -n -u "$u" sudo -n true && ok "$u has passwordless sudo" || bad "$u has no passwordless sudo"
# enabled, not running: a build's and a test's boots have no guest-agent channel (a machine's
# `pmm up` gives one, org.qemu.guest_agent.0), and the unit starts only with its device
systemctl is-enabled --quiet qemu-guest-agent && ok "qemu-guest-agent is enabled" || bad "qemu-guest-agent is not enabled"
grep -rqs 'pve-no-subscription' /etc/apt/sources.list.d/ && ok "pve-no-subscription is enabled" || bad "no pve-no-subscription repository"
! grep -rqs 'enterprise.proxmox.com' /etc/apt/sources.list.d/*.sources /etc/apt/sources.list.d/*.list 2>/dev/null &&
  ok "the enterprise repositories are off" || bad "an enterprise repository is still enabled"
grep -q 'iface vmbr0 inet dhcp' /etc/network/interfaces && ok "vmbr0 is on dhcp" || bad "vmbr0 is not on dhcp"
test -c /dev/kvm && ok "/dev/kvm is there (nested virtualization)" || bad "no /dev/kvm: the host's kvm nested parameter is off"
v=$(pvesm status 2>&1) && ok "pvesm status: $(echo "$v" | awk 'NR>1 {printf "%s(%s) ", $1, $3}')" || bad "pvesm status: $v"
exit $rc
