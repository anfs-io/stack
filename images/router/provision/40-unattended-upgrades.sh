#!/bin/bash
# router: unattended-upgrades for Debian-Security only, no automatic reboot
# (roles/router's tasks/unattended-upgrades.yml, later). cim's kind staggers the members' timers.
set -euo pipefail
install -m 644 "$ANFS_IMAGE_FILES/apt.conf.d/20auto-upgrades" /etc/apt/apt.conf.d/20auto-upgrades
install -m 644 "$ANFS_IMAGE_FILES/apt.conf.d/52unattended-upgrades-router" \
  /etc/apt/apt.conf.d/52unattended-upgrades-router
