# proxmox

Proxmox VE 9 installed unattended from Proxmox's own ISO (`proxmox@9.3-1`, this source's ISO
catalog, its sum pinned): a hypervisor node for the three-node lab below (anfs-whxu, anfs-6do3).
amd64 only; built and run on an amd64 Linux host with KVM (nested virtualization on).

## How it is built

`distro: proxmox` is pmm's Proxmox route (core/pmm 0.16, `pmm help images`): pmm renders
`answer.toml` (Proxmox's [automated installation](https://pve.proxmox.com/wiki/Automated_Installation),
its `${VAR}`s from `vars:`) and pmm's own first-boot script, and
`proxmox-auto-install-assistant prepare-iso --fetch-from iso` embeds both in a derived ISO
(natively when the assistant is installed, else in a throwaway podman or docker container),
cached in `~/.cache/pmm/proxmox/` by their hash. The ISO boots as a CD; the installer powers off.

- **ZFS on the one disk** (`FILESYSTEM: zfs`, raid0 on `vda`): Proxmox's storage replication
  (`pvesr`) works between nodes, the lab's stage 1 of shared storage.
- **The first boot is pmm's** (answer.toml's `[first-boot]`, required): the user `pmm` with the
  image's key and passwordless sudo, qemu-guest-agent, the no-subscription repositories (pve's
  and Ceph squid's) instead of the enterprise ones, and `pmm-proxmox-net.service`: at every boot
  vmbr0 on DHCP over the first ethernet NIC and every other NIC on DHCP (pmm's rule; a pmm
  network's reservation keeps each address fixed).
- **root's password is locked** (`user.password_hash` unset: `!`); root's ssh key is the image's.
  For the web UI (`https://<node>:8006`) set one: `pmm exec pve1 -- sudo passwd root`, or give
  the image a `user.password_hash` (`mkpasswd -m sha-512`).
- `provision/10-node.sh` checks the first boot ran and adds `curl` and `jq`. `test.sh`: PVE's
  services, `pvesh get /version`, the repositories, vmbr0 on DHCP, sudo, the guest agent, and
  `/dev/kvm` (nested).
- The subscription dialog at login is left alone (the API and `qm` are unaffected).

```sh
pmm image validate proxmox
pmm image build --test proxmox      # one install, 10-20 minutes on an SSD
```

## The three-node lab

A pmm project (`pmm.yml` in a directory of its own, e.g. `~/lab/pve/`): three nodes on two
project networks, `mgmt` (API, ssh, vmbr0 and the guests' bridge, NAT out) and `ring` (corosync
link0, Ceph's cluster network), each with nested virtualization and an empty disk for a Ceph OSD.
About 21 GB of RAM with Ceph; one 32 GB SSD host.

The host needs `core/pmm-network` (the lab's networks) and its user in the `libvirt` and `kvm`
groups **in the session that runs pmm**: log in again after the package adds them (`id -nG`).
`sg`/`newgrp` are no substitute: with libvirt as the primary group rootless podman's uid
mapping refuses it.

```yaml
# pmm.yml
name: pve
machines:
  pve1:
    image: stack/proxmox
    cpus: 4
    memory: 7G
    nested: true
    disks: [{name: osd, size: 64G}]
    networks: {mgmt: {ipv4_address: 10.40.0.11}, ring: {ipv4_address: 10.41.0.11}}
    provision: [{sh: node.sh}]
  pve2:
    image: stack/proxmox
    cpus: 4
    memory: 7G
    nested: true
    disks: [{name: osd, size: 64G}]
    networks: {mgmt: {ipv4_address: 10.40.0.12}, ring: {ipv4_address: 10.41.0.12}}
    provision: [{sh: node.sh}]
    depends_on: [pve1]
  pve3:
    image: stack/proxmox
    cpus: 4
    memory: 7G
    nested: true
    disks: [{name: osd, size: 64G}]
    networks: {mgmt: {ipv4_address: 10.40.0.13}, ring: {ipv4_address: 10.41.0.13}}
    provision: [{sh: node.sh}]
    depends_on: [pve2]
networks:
  mgmt: {kind: nat, subnet: 10.40.0.0/24}
  ring: {kind: isolated, subnet: 10.41.0.0/24}
```

`node.sh`, beside it: each node's name and address (a node is renamed only before it joins a
cluster or has guests, which is when this runs, after the machine's first `up`):

```sh
#!/bin/bash
# node.sh: this node's name (the machine's) and its mgmt address in /etc/hosts, as pve-cluster needs
set -euo pipefail
name="${ANFS_MACHINE_NAME%%.*}"; old=$(hostname)
ip=$(ip -4 -o addr show vmbr0 | awk '{print $4}' | cut -d/ -f1)
[[ "$name" != "$old" ]] || exit 0
hostnamectl set-hostname "$name"
sed -i "/[[:space:]]$old\([.[:space:]]\|$\)/d" /etc/hosts
echo "$ip $name.lab.internal $name" >> /etc/hosts
systemctl restart pve-cluster
[[ ! -d "/etc/pve/nodes/$old" ]] || mv "/etc/pve/nodes/$old" "/etc/pve/nodes/$name" 2>/dev/null || true
pvecm updatecerts --force
systemctl restart pvedaemon pveproxy pvestatd
```

Then the cluster, quorum, and Ceph. `pvecm add --use_ssh` needs root on the joining node to
ssh to pve1 as root: give root a key pair on each node and pve1's `authorized_keys` its public
key, or drop `--use_ssh` (the API route asks for pve1's root password and fingerprint):

```sh
pmm up                                       # the three, in depends_on order
pmm exec pve1 -- sudo pvecm create rws-lab --link0 10.41.0.11 --link1 10.40.0.11
sleep 10                                     # pmxcfs restarts after create: /root/.ssh is read-only until then
for n in pve2 pve3; do                       # root's key on each joining node, in pve1's authorized_keys
  pmm exec $n -- sudo sh -c 'test -f /root/.ssh/id_ed25519 || ssh-keygen -q -t ed25519 -N "" -f /root/.ssh/id_ed25519'
  pmm exec $n -- sudo cat /root/.ssh/id_ed25519.pub | pmm exec pve1 -- sudo tee -a /root/.ssh/authorized_keys >/dev/null
  # and pve1's host key known: pvecm's ssh-copy-id fails on "Host key verification failed" otherwise
  pmm exec $n -- sudo ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new root@10.40.0.11 true
done
pmm exec pve2 -- sudo pvecm add 10.40.0.11 --link0 10.41.0.12 --link1 10.40.0.12 --use_ssh
pmm exec pve3 -- sudo pvecm add 10.40.0.11 --link0 10.41.0.13 --link1 10.40.0.13 --use_ssh
# pvecm add can exit 0 having failed: pvecm status is the check
pmm exec pve1 -- sudo pvecm status           # Quorate: Yes, 3 nodes
# Ceph (stage 2): on each node, then one pool
pmm exec pve1 -- sudo pveceph install --repository no-subscription
pmm exec pve1 -- sudo pveceph init --network 10.40.0.0/24 --cluster-network 10.41.0.0/24
pmm exec pve1 -- sudo pveceph mon create     # and on pve2, pve3 (install first there)
pmm exec pve1 -- sudo pveceph osd create /dev/disk/by-id/virtio-osd   # on each node
pmm down; pmm snapshot create pve1 clean     # (and pve2, pve3): a clean cluster to reset to
```

HA: `ha-manager add vm:<id>`, then `pmm down -f pve2` and watch the guest come back elsewhere.
