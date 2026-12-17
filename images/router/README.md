# router

`debian-13` as a router: nftables, keepalived (VRRP), FRR, dnsmasq, WireGuard, conntrack, with
forwarding on and unattended-upgrades for the security suite. The **static part only**: no site
config. RWS's router and firewall instead of VyOS (anfs-p6yf, decided 2026-12-17; built by
anfs-fv7k). Exported to a qcow2 and imported to Proxmox (`local:import/router.qcow2`), it is what
cim's `kinds/router` (anfs-ak26) runs as one VM or a VRRP pair.

| File | What it is |
| --- | --- |
| `image.yml` | `from: debian-13` (its user `pmm`, ssh key, guest agent, cloud-init); `machine: {size: small}` |
| `provision/10-packages.sh` | `nftables keepalived frr dnsmasq wireguard-tools conntrack unattended-upgrades`, nothing started during the build (`policy-rc.d`) |
| `provision/20-sysctl.sh` | `files/sysctl.d/90-router.conf`: IPv4 and IPv6 forwarding, `rp_filter` 2 (loose: VIPs and asymmetric paths), `ip_nonlocal_bind` (services on a VIP this member does not hold yet) |
| `provision/30-nftables.sh` | `files/nftables.conf`, checked with `nft -c` first: the default ruleset below |
| `provision/40-unattended-upgrades.sh` | `files/apt.conf.d/`: daily lists and upgrades, origins cleared to Debian-Security only (Debian's own default also takes point releases), no automatic reboot |
| `provision/50-services.sh` | enabled: nftables, keepalived, frr, unattended-upgrades and the apt timers. dnsmasq disabled |
| `test.sh` | debian-13's checks (ssh, sudo), then the packages and the wireguard module, the sysctls, the services enabled (dnsmasq not), the ruleset parsing, loaded at boot, input and forward `policy drop` with ssh accepted, unattended-upgrades on with every origin the security suite, a `-security` apt source |

## What a machine gets with no config

- **The default ruleset** (`/etc/nftables.conf`, `inet filter`): input policy drop with
  established, loopback, ICMP/ICMPv6, DHCP and DHCPv6 replies and **ssh (22)** accepted; forward
  policy drop (nothing is routed until a site says so); output accept. A machine booted from it is
  reachable and inert.
- keepalived and frr enabled and idle (frr with Debian's defaults: zebra and staticd).
- dnsmasq installed and **disabled**: enabled, it answers DNS on every interface. It is optional
  per site (anfs-p6yf §4), so cim's kind enables it when an entry asks. `wg-quick@wg0` the same.

## Where the site's config comes from

cim's `kinds/router` renders it into cloud-init `write_files` (anfs-p6yf recommendation 4), and a
change is a new VM, replaced one member at a time: `.link` files naming NICs by MAC,
`/etc/nftables.conf` (NAT and the filter), `keepalived.conf`, `frr.conf` and `daemons`, optional
dnsmasq and `wg0`, and the members' staggered `apt-daily-upgrade.timer`. Nothing here is per site.

## Later: a roles/router role

Once the `roles/` kind and pmm's `.yml` Ansible provisioner land (anfs-xau0), these steps become
`roles/router`: each `provision/NN-<x>.sh` is the role's `tasks/<x>.yml` and `files/` is its
`files/`, so the image keeps one `.yml` step. The steps are kept one concern each, idempotent and
driven by `files/`, for that move.

## Use

    pmm image validate router
    pmm image build --test router            # on node2 (amd64, KVM)
    pmm image export -c router               # the qcow2 for Proxmox

## Updates

unattended-upgrades applies Debian-Security in place (a router cannot wait for a rebuild). Point
releases come with a rebuilt image (`pmm image build -f router`) and cim's rolling replace.
