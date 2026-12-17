#!/bin/bash
# router: the packages (roles/router's tasks/packages.yml, later). Nothing starts during the
# build (policy-rc.d): dnsmasq would answer DNS on every interface, and keepalived and frr have
# no config yet.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d
chmod 755 /usr/sbin/policy-rc.d
trap 'rm -f /usr/sbin/policy-rc.d' EXIT
apt-get update -q
apt-get install -y -q --no-install-recommends \
  nftables keepalived frr dnsmasq wireguard-tools conntrack unattended-upgrades
