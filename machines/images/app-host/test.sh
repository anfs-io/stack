#!/bin/bash
# app-host: runs as root in a throwaway boot of the build. debian-13's checks that still matter,
# then what Kamal needs of a host: dockerd enabled and up, the user runs docker without sudo, a
# container runs (offline: an image imported from the guest's own files, no registry), and
# nothing filters 80/443 (kamal-proxy's ports)
set -uo pipefail
u="${ANFS_IMAGE_USER:-pmm}" rc=0
ok()  { echo "ok  $*"; }
bad() { echo "not ok  $*"; rc=1; }

test -f /etc/pmm-image && ok "built by pmm: $(tr '\n' ' ' < /etc/pmm-image)" || bad "no /etc/pmm-image"
systemctl is-active --quiet ssh && ok "ssh is running" || bad "ssh is not running"
sudo -n -u "$u" sudo -n true && ok "$u has passwordless sudo" || bad "$u has no passwordless sudo"

for s in docker containerd; do
  systemctl is-enabled --quiet $s && ok "$s is enabled" || bad "$s is not enabled"
done
timeout 60 bash -c 'until docker info >/dev/null 2>&1; do sleep 1; done'
v=$(docker version --format '{{.Server.Version}}' 2>&1) && ok "docker engine $v is up" || bad "dockerd: $v"
grep -qx docker <<<"$(id -nG "$u" | tr ' ' '\n')" && ok "$u is in docker" || bad "$u is not in docker"
v=$(su -l "$u" -c 'docker info --format "{{.ServerVersion}}"' </dev/null 2>&1) &&
  ok "$u runs docker without sudo" || bad "$u: docker info: $v"
v=$(docker buildx version 2>&1) && ok "$v" || bad "buildx: $v"

# a container, offline: /usr/bin/true and its libraries as an image
mapfile -t libs < <(ldd /usr/bin/true | grep -o '/[^ ]*')
if tar -chf - /usr/bin/true "${libs[@]}" 2>/dev/null | docker import - app-host-test:offline >/dev/null &&
   docker run --rm --network none app-host-test:offline /usr/bin/true; then
  ok "docker runs a container"
else
  bad "docker could not run a container"
fi

p=$(iptables -S INPUT 2>/dev/null | head -1)
[[ "$p" == "-P INPUT ACCEPT" ]] && ! grep -q 'hook input.*policy drop' <<<"$(nft list ruleset 2>/dev/null)" &&
  ok "no input filter: 22, 80 and 443 are open" || bad "an input filter is set: $p"
exit $rc
