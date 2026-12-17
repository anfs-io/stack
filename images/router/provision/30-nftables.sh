#!/bin/bash
# router: the default ruleset, checked before it is installed (roles/router's
# tasks/nftables.yml, later). Not loaded during the build: it takes effect at the next boot.
set -euo pipefail
nft -c -f "$ANFS_IMAGE_FILES/nftables.conf"
install -m 755 "$ANFS_IMAGE_FILES/nftables.conf" /etc/nftables.conf
