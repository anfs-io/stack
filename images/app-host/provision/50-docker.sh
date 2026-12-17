#!/bin/bash
# app-host: Docker Engine from Docker's official apt repo (current stable: the step file is the
# build key, so a newer Docker is `pmm image build -f app-host`), the image's user in docker
# (Kamal's ssh user runs docker without sudo). buildx: Kamal's remote builder runs it on the host.
# No compose plugin: Kamal does not use it.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# Docker's release signing key, checked against the fingerprint Docker publishes
# (https://docs.docker.com/engine/install/debian/) before apt trusts it. gpg only for the check.
fpr=9DC858229FC7DD38854AE2D88D81803C0EBFCD88
apt-get update -q
apt-get install -y -q ca-certificates curl gpg
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
got=$(gpg --show-keys --with-colons /etc/apt/keyrings/docker.asc | awk -F: '$1=="fpr"{print $10; exit}')
[[ "$got" == "$fpr" ]] || { echo "docker.asc: fingerprint $got, want $fpr" >&2; exit 1; }
chmod a+r /etc/apt/keyrings/docker.asc

. /etc/os-release
cat > /etc/apt/sources.list.d/docker.sources <<SRC
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: ${VERSION_CODENAME}
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
SRC

apt-get update -q
apt-get install -y -q docker-ce docker-ce-cli containerd.io docker-buildx-plugin
systemctl enable docker.service containerd.service

usermod -aG docker "${ANFS_IMAGE_USER:-pmm}"
