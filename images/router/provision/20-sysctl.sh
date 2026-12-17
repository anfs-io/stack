#!/bin/bash
# router: forwarding on, rp_filter loose (roles/router's tasks/sysctl.yml, later)
set -euo pipefail
install -m 644 "$ANFS_IMAGE_FILES/sysctl.d/90-router.conf" /etc/sysctl.d/90-router.conf
sysctl -q -p /etc/sysctl.d/90-router.conf
