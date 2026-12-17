#!/bin/bash
# router: what runs at boot (roles/router's tasks/services.yml, later). keepalived and frr run
# idle until cim's kind writes their config (frr: Debian's defaults, zebra and staticd).
# dnsmasq is optional per site (anfs-p6yf §4): disabled here, cim's kind enables it when an
# entry asks; wg-quick@wg0 likewise.
set -euo pipefail
systemctl enable nftables.service keepalived.service frr.service \
  unattended-upgrades.service apt-daily.timer apt-daily-upgrade.timer
systemctl disable dnsmasq.service
