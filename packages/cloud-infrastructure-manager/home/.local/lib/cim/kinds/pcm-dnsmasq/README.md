# pcm-dnsmasq (a service kind)

pcm's dnsmasq (`stack/containers/dnsmasq`, 0.3.0 or later) on a host of the site, the site host
(node2 in the lab), as the site's DNS server: a name per host and service the inventory states,
in `site_domain`, everything else forwarded. Brought up by cim through Ansible. A kind that is a
playbook (`playbook.yml`; cim's `sh/play.sh`). No proxy DHCP or PXE (the container can; a later
item).

```yaml
# services.yml
dns:
  kind: pcm-dnsmasq
  host: node2                  # a host in hosts.yml, os debian, that runs pcm
  listen: 10.40.0.2            # required: the one address it answers on, an address of the host's
  upstream: [10.40.0.1]        # its forwarders; default: the site's lan_dns, as it is now
  port: 53                     # the default
  lookup: deb.debian.org       # verify's outside name (the default)
```

**The names** (`dnsmasq.d/cim.conf`, a `host-record=` each; the first of a name wins, a second
with another address is a note in the plan):

1. each host in `hosts.yml` with a `target_ip`: `<name>.<site_domain>`;
2. each VM a network entry put on the LAN (its `lan_hosts`: `router1`);
3. each router (`kind: router` or `vyos`) in `network.yml`: `<entry>.<site_domain>` at its shared
   address (the routing block's first, `ip_blocks.routing`);
4. each service with an address of its own: its `listen:` (a `pcm-*` kind's default: its host's
   `target_ip`), else its `address:` (the NAS): `<entry>.<site_domain>`, and each of its `names:`.

It answers for the domain alone (`local=/<site_domain>/`: a name not there is NXDOMAIN, never
forwarded) and forwards the rest to `upstream` (`no-resolv`: never the host's resolv.conf). It
binds `listen` alone (`listen-address`, `bind-interfaces`), so it shares the host with another
resolver on another address (systemd-resolved's 127.0.0.53, libvirt's on a pmm network).

**On the host**, as the account cim reaches it as, with that account's pcm and stack source:

1. `listen` is an address of the host's, and no other process holds its port there (nor on every
   address): plan, apply and verify stop, naming the holder (its user and processes, from
   `/proc/net`; see "When the address is taken");
2. lingering for the account, and its `podman-restart.service` enabled: the container is
   `restart: always`, which that unit starts at boot;
3. `net.ipv4.ip_unprivileged_port_start` at or below `port`, so rootless podman binds 53: the
   hosts layer's `roles/unprivileged_ports`, a drop-in `/etc/sysctl.d/60-cim-unprivileged-ports.conf`
   loaded with `sysctl -p` (sudo); a lower value already running is kept, never raised;
4. `$PCM_VOLUMES_HOME/dnsmasq/dnsmasq.d/cim.conf`, the names and forwarders;
5. `~/.config/pcm/containers/dnsmasq/local.env` (0600): `DNSMASQ_DNS_PORT`; a line of the
   person's is kept;
6. `pcm up dnsmasq` when it is not running; when it runs and `cim.conf`, `local.env` or the
   definition changed, `pcm down dnsmasq` then `pcm up` (dnsmasq reads its config at start alone);
7. every name answered at `listen:port` with its address (`dnsq.py query`: the host's python3,
   no package).

`cim service plan dns` is the check run (a line per step; a second plan after an apply has none);
`apply` takes them; `verify` fails on any step not so, a name not answered as declared, or
`lookup` not resolving through it. `cim service show dns --json` publishes the address, port,
domain and forwarders. Destroy is refused, as every playbook kind's: `pcm rm dnsmasq` on the
host, then take the entry out.

## When the address is taken

On a host that runs libvirt (node2 in the lab), each pmm network's dnsmasq binds its gateway's
:53 (`10.40.0.1` on `pmm-pve_mgmt`, `10.41.0.1` on the ring), so `listen: 10.40.0.1` is refused:
`10.40.0.1:53/udp is held by another process: libvirt-dnsmasq (...), running dnsmasq`. Two ways
out:

- **listen on another address of the host's** on the LAN: add one (the hosts layer, or the pmm
  network's host side) and name it as `listen:`; libvirt's dnsmasq stays the network's DHCP and
  its forwarder, and can be this one's `upstream:` (it forwards outside names);
- **turn off libvirt's DNS on that network** (`<dns enable='no'/>` in the network's XML: a pmm
  change, not cim's), then `listen:` its gateway. libvirt's dnsmasq stays its DHCP, and leases
  then name the site's resolver only once lan_dns does.

## Pointing the site at it

Its forwarders must not be itself: set `upstream:` to what `lan_dns` names now (the default reads
it at each plan, so it would become a loop once `lan_dns` names this server), apply, verify, then:

```yaml
# inventory/group_vars/all.yml
lan_dns: [10.40.0.2]           # the entry's listen (a second instance for HA: both)
```

`cim host plan` then `cim host apply`: each Debian and Proxmox host's resolver is it (the hosts
layer's `roles/resolvers`; the backplane, and a host whose `target_ip` is one of the resolvers,
are left as they are). A router with `dnsmasq: true` forwards its legs to `lan.dns`, so `cim network apply
<router>` moves them too (a new user-data: its VMs rebuilt).
