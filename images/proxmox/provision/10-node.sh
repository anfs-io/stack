#!/bin/bash
# proxmox: what a lab node needs beyond pmm's first boot (which made the user, sudo,
# qemu-guest-agent, vmbr0 on dhcp and the no-subscription repositories): the tools the lab's
# steps use, and the first-boot log checked. Root in the guest.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
grep -q 'pmm first boot done' /var/log/pmm-first-boot.log
apt-get update -q
apt-get install -y -q curl jq
# the subscription dialog is left alone: it does not touch the API or qm, and patching it out
# breaks at each upgrade
