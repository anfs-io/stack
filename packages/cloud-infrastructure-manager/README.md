# cloud-infrastructure-manager (cim)

What a site's cloud *is*: its metal, its hosts, its cluster, its network and its services,
converged in layers from one site directory. The design is backplane's `docs/cim.md`; the build
plan `docs/cim-plan.md`; the Ansible and boot-media detail `docs/cim-hosts.md`, the router and
telemetry `docs/cim-network.md` and `docs/cim-services.md`.

## A site

A directory with a `site.yml`, in `$CIM_SITES_DIR` (`cim site new <site>` makes one, from
`~/.local/lib/cim/skel/site/`, with its key). `CIM_SITES_DIR` defaults to `~/.config/cim/sites`
(`$XDG_CONFIG_HOME/cim/sites`), made by the first `cim site new`; set it to keep the sites
elsewhere (`cim config set CIM_SITES_DIR=~/lab/cim`).

Why CONFIG, not a data directory: a site is what the person declares (the hosts, the cluster, the
network; each site a git repo of its own), and core's "Where files go" puts what the person
declares under `$XDG_CONFIG_HOME/<tool>`, like pmm's `machines/` and pcm's `containers/`. What
cim learns or makes for a site is not in it: its records, discovery and logs are STATE
(`~/.local/state/cim/sites/<site>/`), and its key is DATA (`~/.local/share/cim/sites/<site>/ssh/`,
unless `CIM_SSH_PRIVATE_KEY`), so the site's repo never holds a private key.

| File | Declares | Layer (noun) |
|---|---|---|
| `site.yml` | the site: its name, cim's version, its environment (lab, staging, production), discovery's max age, the tofu backend, the API endpoint | |
| `inventory/hosts.yml`, `group_vars/` | the metal, and the site's facts (the IP plan) | `hosts` (`cim host`) |
| `cluster.yml` | its name, members, corosync links (the site's networks), qdevice, the guests' replication and HA | `cluster` (`cim cluster`) |
| `network.yml` | one entry per top-level key, naming its kind (`router: {kind: router, ...}`) | `network` (`cim network`) |
| `services.yml` | the same, for the services (`telemetry: {kind: pcm-telemetry, host: node2}`, `openbao: {kind: pcm-openbao, ...}`, `dns: {kind: pcm-dnsmasq, ...}`, `nas: {kind: truenas, ...}`) | `services` (`cim service`) |
| `ssh/authorized_keys` | the public keys the site's hosts allow | |

**The IP plan** is `ip_blocks` in `inventory/group_vars/all.yml`: per role, the LAN's last
octets `[first, last]`; `cim device define` gives a new host its role's first + its name's index
(node3 in `[100, 119]` is `.103`). `cim site new` writes the defaults (backplane .10-.19, kvm
.20-.29, nas .30-.39, routing .40-.49, interconnect .50-.59, node .100-.119, services .120-.149,
exposed .150-.199); `--ip-blocks node=10-19,backplane=1-9` changes or adds the roles it names
(`routing=` takes one out), so an existing scheme fits: blocks may not overlap each other or the
DHCP pool. After `site new`, edit `ip_blocks` by hand before defining the devices it is for; a
host defined already keeps its `target_ip` (edit that in `hosts.yml`, then `cim host apply`).

**A kind that is a playbook**: `lib/cim/kinds/<kind>/playbook.yml` instead of an OpenTofu module,
for what has no provider (the NAS's API). Its run directory is `runs/<layer>/<entry>/` (`entry.json`,
`site.json`, `plan.json`, `outputs.json`) and its secrets `secrets/<layer>/<entry>/` (0700), both in
the site's state; it needs no `CIM_PROXMOX_API_TOKEN` (it reaches the cluster through the site's
key), and `destroy` refuses it. `truenas`: `lib/cim/kinds/truenas/README.md`.

**The router** is network.yml's `kind: router` (`lib/cim/kinds/router/`, anfs-p6yf): stack's
`router` image (Debian 13: nftables, keepalived, FRR, dnsmasq, WireGuard; `pmm image export -c
router`) as one VM or a VRRP pair on the LAN's routing block (`.41`, `.42`, the shared `.40`), the
guests' gateway. vyos's entry shape: `members`, `nat`, `legs`, plus `firewall`, `dnsmasq`,
`wireguard`. Each member's config is rendered into cloud-init: a network-config naming the NICs by
their fixed MACs (`lan`, the uplink on the compute network; `leg1`… the guests' side), and a
user-data writing nftables.conf (input and forward policy drop, ssh from the LAN, SNAT of the
tenant supernet to `.40`, DNAT of the exposed block), the pair's keepalived.conf (unicast VRRP),
the members' upgrade timers two hours apart, and, with the site's telemetry, node_exporter (on the
LAN address) and journal-upload, which pcm-telemetry then scrapes. A change rebuilds the VM. The
image is `image.path` (a qcow2 on the site host, uploaded to each member's node through the API,
content type import), `url` or `file_id`; the disks go on the site's `guest_datastore`, else
`local-zfs`; every VM is tagged `cim` (replication, HA). `cim network test` runs its
`verify.sh`: through each node's `qm` and the guest agent, the VM running, cloud-init done, the
ruleset and forwarding, the addresses answering, a pair's keepalived and one master. FRR stays off
(EVPN later); legs are the entry's list (`cim network leg`, anfs-vkl9, later); WireGuard peers
and keys are anfs-llj7.

**The site's telemetry** is one entry of services.yml, the receiver every layer sends to
(`sh/telemetry.sh`; every play gets it as `cim_telemetry`, `-e @<state>/telemetry.json`):
`pcm-telemetry`, pcm's telemetry on the site host, which cim brings up (`kinds/pcm-telemetry/README.md`),
or `telemetry`, a collector elsewhere (Proxmox's metric server through the API alone). With a
pcm-telemetry entry, the hosts layer installs Debian's `prometheus-node-exporter` and
`systemd-journal-upload` on every Debian host (`debian`, `proxmox`) and points the journal at its
VictoriaLogs; the cluster layer sets Proxmox's metric server (`cim-otlp`, OpenTelemetry to its
4318) and notification webhook (`cim-events`, to VictoriaLogs; its matcher `cim-events-all`), through
the first member, in `cim cluster plan`, checked by `cim cluster test`. Proxmox tests an OpenTelemetry
metric server's connection on create and set, even a disabled one's, and the collector listens only
once the services layer applies telemetry: until it answers from the cluster, the metric server is a
note (not a problem), and the next `cim cluster apply` makes it; the truenas kind its Graphite exporter (2003).
Its address is in the fingerprints of the Debian hosts and the cluster: moving it marks them
changed. `deployment.environment` is site.yml's `environment:` (none when it says none).

**Each Debian host resolves through the site's DNS** (`lan_dns`, `site_domain`; roles/resolvers),
set by the hosts layer before anything needs a name, the way its network expects: on a Proxmox node
Proxmox's own setting (`pvesh set /nodes/<node>/dns`), its DHCP clients told to leave resolv.conf
(a dhclient enter hook, dhcpcd's `nohook resolv.conf`); on a Debian host dhcpcd's `static
domain_name_servers` (debian-13-netinst: DHCP on every NIC), systemd-resolved's drop-in (debian-13's
cloud image), or the file when nothing manages it. The backplane (its network is its own) and a
host that is a site resolver are left, and said. `cim host plan` names the tasks that would change;
`cim host test` checks the resolvers named and a lookup of deb.debian.org. apt's refresh
(roles/apt_refresh) fails when it fails: `apt update failed: <its first error>`, or no lists
(Proxmox's enterprise repository aside).

**The site's DNS server** (0.13.0) can be cim's too: a `pcm-dnsmasq` entry in services.yml
(`dns: {kind: pcm-dnsmasq, host: node2, listen: <address>, upstream: [..]}`), pcm's dnsmasq on the
site host, bound to `listen` alone, a name in `site_domain` per host in hosts.yml, per VM a network
entry put on the LAN, per router (its shared address) and per service with an address of its own
(its entry name and `names:`), the rest forwarded to `upstream` (default: `lan_dns` as it is). Its
apply declares `net.ipv4.ip_unprivileged_port_start` through the hosts layer's
roles/unprivileged_ports (a sysctl drop-in) so rootless podman binds 53, and refuses an address
whose port another resolver holds (libvirt's dnsmasq on a pmm network's gateway), naming it.
`lan_dns` is not changed for it: once `cim service test dns` passes, with `upstream:` set
explicitly (else it would forward to itself), point the site at it, `lan_dns: [<listen>]` in
group_vars/all.yml, then `cim host plan` and `cim host apply` (and `cim network apply <router>` for
a router with `dnsmasq: true`, which forwards its legs to `lan.dns`). `kinds/pcm-dnsmasq/README.md`.

**A Debian host's NFS mounts** are declared in hosts.yml, each mount point naming a share of a
truenas entry (`nfs_mounts: {/mnt/nas/snapshots: nas/snapshots}`; or `<server>:/<export>`). cim
resolves the share (`sh/mounts.sh`: the entry's `storage_address`, `/mnt/<pool>/<share>`; every
play gets them as `cim_nfs_shares`, `-e @<state>/nfs-shares.json`, and a host's fingerprint has
its own). The hosts layer (roles/nfs_mounts) masks `rpcbind.service` and `rpcbind.socket` first
(NFSv4 needs no portmapper; nfs-common pulls rpcbind in, which listens on 0.0.0.0:111), installs
nfs-common, writes an fstab line each (`nfs4`, `_netdev,nofail,x-systemd.automount`), mounts it
and writes a file there as the host's account. `cim host test`: each mounted (nfs4, its
source) and writable, rpcbind masked, nothing listening on 111. The share is the services layer's
(the truenas kind's `storage: false`, `mapall:`): apply the NAS before the host.

**cim's API token** is the cluster layer's, made through the first member (pveum): the user
`cim@pve` (the pve realm: no Linux account), the role `cim` on `/` for the user and the token
`cim@pve!cim` (privilege-separated, so it has only its own ACL). The role is what the router,
vyos and telemetry kinds' resources need: `VM.Allocate VM.Audit VM.Config.{CDROM,CPU,Cloudinit,Disk,HWType,Memory,Network,Options}
VM.PowerMgmt`, `VM.GuestAgent.Audit` (PVE 9; `VM.Monitor` on PVE 8), `Datastore.{AllocateSpace,AllocateTemplate,Audit}`,
`SDN.{Use,Audit}`, `Sys.{Audit,Modify}` (download-url, the metric server); derived from their
calls, not yet exercised on a real cluster (`roles/cluster/filter_plugins/apitoken.py`). A role
that differs is set back. Proxmox shows a token's secret once, when it is made: cim keeps it in
`~/.local/state/cim/sites/<site>/secrets/cluster/proxmox-api-token` (0600, user@realm!name=secret),
never printed. A credential cim makes is its own and is made again on a restore: a token that
exists while cim keeps no secret for it is deleted and made again, a `-` line in `cim cluster
plan` (apply asks; a copy elsewhere stops working). The OpenTofu layers take
`CIM_PROXMOX_API_TOKEN` from the environment first (fnox, in production), else this file, else
exit 69 naming `cim cluster apply`. `cim cluster test` checks it authenticates: a GET of
`/api2/json/version` with it, from the site host, TLS as the layers take it (site.yml's
`proxmox.insecure`).

**The services stand on the network, or on the cluster when `network.yml` declares nothing** (a
site with no router of cim's yet, the lab whose NAS is its first service): the gate passes over an
empty network, never an empty cluster.

The site a command works on: `--site`, else the site directory you are in, else `CIM_SITE`
(the environment, or `cim site use <site>`, which writes it to `~/.config/cim/cim.local.env`),
else the only site in `CIM_SITES_DIR`. Every list and `cim status` name it first, on stderr
(`site sg · RJ - SG`; not in `--json`).

## Commands

| Command | What |
|---|---|
| `cim status [--json]` | every layer's STATUS, a summary, its NEXT; the one next thing to do |
| `cim plan`, `cim apply [-y]`, `cim test` | the whole site: every layer in order (apply: behind the gate, stopping at the first blocked or failed) |
| `cim site new\|list\|show\|use\|key\|agent` | the sites, the one cim uses, its key and agent |
| `cim device list\|show\|discover\|define\|prepare\|adopt\|enroll\|remove` | the metal, on its way to hosts |
| `cim host list\|show\|log\|ssh\|update` | the enrolled |
| `cim host plan\|apply\|test [HOST…]` | the hosts layer: the hosts named, else every host |
| `cim cluster show\|plan\|apply\|test` | the cluster |
| `cim network list\|show\|plan\|apply\|test\|destroy [ENTRY…]` | network.yml's entries |
| `cim service list\|show\|plan\|apply\|test\|destroy [ENTRY…]` | services.yml's entries |
| `cim media list\|add\|rm\|apply\|test\|attach\|detach` | the boot media |
| `cim kinds`, `cim setup` | the kinds network and service entries can be; this machine's toolchain |
| `cim validate site [SITE…]` | the site's files, by the rules plan and apply refuse by (static: no ssh, no records): THING RULE STATUS DETAIL |

A noun's `plan`, `apply` and `test` take its entries by name (`cim host apply node2 node3`,
`cim network apply router`); none is every entry. An unknown name is 64, listing what exists.
`show` and `destroy` take one entry (destroy: a network or service entry, confirmed by typing
its name).

The lists (`site list`, `device list`, `host list`, `network list`, `service list`, `media
list`, `kinds`, `setup`) take anfs's list flags and nothing of their own: patterns over the
first column (`cim device ls 'node*'`), a filter per column (`--status=discovered,defined,present,prepared`,
what is on its way; `--status=discovered`, what nobody declares), `--sort=`, `--columns=`. `host list` is
`HOST STATUS NEXT ROLE OS TARGET UPDATED`, with the MAC, the current and the storage address in
`--json` (and `--columns=host,mac`); it probes only the hosts the patterns and filters leave.

**NEXT** is the command to type, in full: `cim host apply bp1`, `cim device enroll kvm1`, `cim
device define <MAC> node1`, `cim cluster apply`, `cim network apply router`, `ssh-keygen -f …
-R …` (a host key that changed); `-` when nothing. A list's cell is the bare command; `show`
adds why after it, in brackets (`--json`: `next`, and `reason`).

**STATUS** of a host: `enrolled` (no apply has passed since its enroll), `ok`, `changed`,
`failed` (its last apply, verify or update failed, it is not at its target, or the key no longer
logs in), `missing`. A cluster, network or service entry: `pending` (never applied), `ok`,
`changed`, `failed`, `invalid` (an entry cim cannot make: its NEXT is `cim validate site <site>`,
which says why, with the file and line, before any plan). A passing enroll starts the host's
record afresh.

What each layer runs:

| Layer | plan | apply | test |
|---|---|---|---|
| hosts | `site.yml --check --diff -l H` (approximate) | `site.yml -l H` | `host-verify.yml -l H` |
| cluster | `cluster.yml --check --diff`: the cluster that runs on the members against `cluster.yml` (else the members against the last apply's), the guests', the telemetry's and cim's API token's lines | `cluster.yml` | `verify.yml` (with members: on each, through the key), and cim's API token authenticates |
| network, services | the entry's run directory in cim's cache, `tofu plan -out` (kept there) | that plan while fresh, applied there, else a new one in its run directory; an entry of several members, one member at a time (below) | the kind's `verify.sh`, if any |
| a kind that is a playbook (truenas, pcm-telemetry, pcm-openbao, pcm-dnsmasq) | its `playbook.yml --check --diff`: the lines it leaves (`plan.json`) | its run | its run with `cim_verify=true` |

**Several members** (a router pair): apply confirms the entry's whole plan, then applies it a
member at a time, in `members:` order (the backup before the master), then the rest. Each step is
its own saved plan (`-target` of that member), applied as saved, never `-auto-approve`; a step's
plan that holds anything the confirmed plan did not (the state moved since) stops the apply
there, nothing of it applied, the entry `failed`, and says what (`cim network plan <entry>` shows
the plan now). After each member, its address is waited for on ssh before the next is touched.

**Adopting a node installed already** (by hand, by pmm, a cluster that runs already): `cim
device adopt <node>…` takes it as it is. Nothing is erased or reinstalled and it needs no
`install_disk` (`device list` offers `adopt` for a node at its target with none). It checks that
each node is at its `target_ip` and takes the site's key as `bootstrap_user` (root) there, then
runs enroll. Why a verb, not `prepare --adopt`: prepare is the command that erases a disk and
installs Debian, confirmed by the node's name; adopt promises the opposite, and a flag that turns
a destructive command into a harmless one is the wrong way round to read in a NEXT column or a
history. First contact is by the site's key, never a password, so the key has to be on the node
first, once:

- by hand: append the site's public key (`cim site key` names it; `ssh/authorized_keys` in the
  site holds it) to `/root/.ssh/authorized_keys`, from the node's console or an ssh you have. On
  Proxmox VE that file is `/etc/pve/priv/authorized_keys`, which the cluster shares: one append on
  a clustered node is every member's;
- in a pmm lab, from the machine pmm runs on: `pmm exec <node> -- sudo sh -c "echo '<key>' >>
  /root/.ssh/authorized_keys"`.

`cim device adopt` prints both, with the key, and exits 75 for a node that does not take it yet.

**The cluster** is `cluster.yml`: `name` (pvecm's), `members` (nodes in `hosts.yml`) and
`links`, corosync's links in order (link0 first), each one of the site's networks: `compute` (a
member's `target_ip`) or `storage` (its `.N` on `storage_cidr`); default `[compute]`. cim checks
both before any play. The plan's check run reads each member's corosync configuration
(`/etc/pve/corosync.conf`: the cluster's name, its members, each link's addresses) and compares
it with `cluster.yml` (left in `cluster/observed.json`: a plan's in `~/.cache/cim/sites/<site>/`,
an apply's in `~/.local/state/cim/sites/<site>/`):

| What runs | `cim cluster plan` | `cim cluster apply` |
|---|---|---|
| no member in a cluster | `+ create <name> on <first>, then join <rest>` | `pvecm create` on the first, then `pvecm add --use_ssh` on each other, one at a time |
| the declared cluster, members not in it | `~ join <member> to <name>` each | those joins |
| the declared cluster, as declared | no change (never applied: a note that apply adopts it) | records it, changes nothing |
| anything else: another name, a member it lists that `cluster.yml` does not, a link's address | `~ differs: …` per difference | refused |

cim never re-creates, renames or takes a member out of a running cluster by itself; create and
join never run on a member that has a corosync configuration. `cim cluster test` (and the end of
apply) checks on each member: quorate, the name, every declared member in it and no other, each
declared link up to every other member at its declared address (`pvecm status`,
`corosync-cfgtool -s`). Adopting the lab's `rws-lab` (pve1-3 on `mgmt` 10.40.0.0/24 and `ring`
10.41.0.0/24, link0 on ring): `name: rws-lab`, `members: [pve1, pve2, pve3]`, `links: [storage,
compute]`.

**The guests' storage** (anfs-k1ur, round 2: local ZFS on each node, Proxmox's replication and HA;
no Ceph, no guest disk on the NAS). Each node's root is ZFS already (`local-zfs`), so there is no
pool to make. `cluster.yml`:

```yaml
replication:
  schedule: "*/5"            # pvesr's calendar event, quoted; default "*/15"
  rate: 50                   # MB/s; none: no limit
  guests: [tag:cim, tag:ctm] # the default: every guest cim's kinds (each VM tagged cim) or ctm make
ha: true                     # HA for every replicated guest
```

A guest is replicated to **every other member** (one pvesr job per target, over the storage
network corosync's link0 is on), so HA can restart it on any of them from its last replica (the
writes since are lost: minutes at most, the schedule's). Which guests: `replication.guests`, a
list of `tag:<tag>`, VM IDs and names, or `all`; a guest **tagged `cim-local`** never is (the
per-guest mark: a scratch VM, one that must not move); templates are left out. `ha: true` puts
each replicated guest under ha-manager (`state started`); it needs replication (a guest on local
ZFS restarts only where its replica is). Proxmox VE 9 has no HA groups (its rules replace them):
none is made.

Through the first member of the running cluster (the cluster role's `guests.yml`): what cim makes
carries the comment `cim`, and only that is changed or taken away; a job or HA resource made by
hand is kept, and counts (a guest replicated by hand to a member needs no job of cim's there).
`cim cluster plan` shows each `+ replicate vm 100 (vyos1) from pve1 to pve2, every */5 (job
100-0)`, `+ ha vm:100`, `~` a schedule, and `-` a job or resource of cim's no longer declared (apply
asks, as for any `-`: the plan's check run runs with no terminal too). `cim cluster test` adds:
no member's replication job failing (`pvesh get /nodes/<m>/replication`), every declared guest
replicated, HA quorate with an active manager and no dead local manager. A guest made after the
cluster's apply (a network or service entry's VM) is replicated by the next `cim cluster apply`;
the test fails until then.

**The backplane** is the machine cim runs on, a host like the others (`role: backplane`):
configured here (`ansible_connection: local`, sudo when it needs it), never by ssh. A Raspberry
Pi is `os: raspios` (cim sets its address); a machine set up by hand, such as the lab's node2 (the
gateway, `.1`, of the `mgmt` bridge pmm made), is `os: debian`, and cim leaves its network as it
is: its target is where it is. Discovery adds it (ARP never reports this machine's own MAC: its
interface's, marked `discovered_local`), and `cim device list` offers it: `cim device define
10.40.0.1 node2 --role backplane --os debian --target-ip 10.40.0.1`, then `cim device enroll
node2`. A backplane with no boot media (`media_isos` in `group_vars/backplane.yml`) has none
checked.

`cim host update H…` runs `update.yml` (PiKVMs: `pikvm-update`), recorded: a pass is the host's
UPDATED, a failure its STATUS (NEXT `cim host update H`) until one passes.

**The gate:** a layer is applied only while every entry of the layer below is `ok` by its
record (applied, fingerprint unchanged, no failed run since); else 75, with the entries that
block it and their NEXT. A host's fingerprint is its entry in hosts.yml, the group_vars of `all`,
its role, its os (and `storage_network` for a node or nas), its host_vars, cim's version and its
plays and roles: any of them changed, the host is `changed`.
**One run at a time** changes a site (`~/.local/state/cim/sites/<site>/run.lock`, lib/anfs's
record.sh): a second is 75, naming the first's pid; a plan takes it too. Reads (status, list,
show) take no lock and write nothing: an entry's fingerprint is made in memory, its run
directory left to the runs that hold the lock.
**A plan changes nothing** in the site's state: no record (a host with nothing to change whose
last apply was made from another fingerprint is a note: its apply records it), no discovery (an
old one is said), no host log. What it makes goes to cim's cache, `~/.cache/cim/sites/<site>/`
(`CIM_CACHE_HOME`): its run logs (`logs/runs/`), the vars files its plays get, what the
cluster's check run found (`cluster/`), and each entry's run directory it plans in
(`tofu/<layer>/<entry>/`, `runs/<layer>/<entry>/`), with the plan apply uses (`tfplan`,
`tfplan.fp`: the same `backend.hcl`, so the same state, under tofu's own state lock; a local
state's lock file and the directory it is in are tofu's). The cache is safe to remove: apply
plans again.
**Events** (lib/anfs's events.sh; `ANFS_EVENT_LOG=off` for none): `io.anfs.site.applied` (an
entry's apply passed: `fingerprint`), `io.anfs.site.failed` (`step: apply`) and
`io.anfs.site.blocked` (the gate refused a layer: `below`, `blocked_by`), subject
`<site>/<layer>[/<entry>]`, data `site`, `layer`, `entry`, `version`; into the space the site's
directory is in, else the host's log.
**--json:** a show is the object `--detail` declares (`cim site show --json`), `cim status --json`
one object; an action is JSON Lines (an item per entry or host, its notes, `next`); a plan an
item per entry (`create`, `change`, `destroy`) and the counts. **Confirmation:** without a fresh plan, apply shows the plan and asks;
`-y` does not ask; with no terminal a plan with no `-` line goes ahead, one with any is 64.
**The key** is made only by `cim site new` and `cim site key --generate`; anything else finding
none is 77.

## Logs

Every run's whole output is a run log, `~/.local/state/cim/sites/<site>/logs/runs/<stamp>-<action>.log`.
Each host has its own, `logs/hosts/<host>.log`: every Ansible run that touched it (a line with
when, the command as typed and the run log; its tasks with its results only, a failure's
`[ERROR]` and `{...}` blocks with it; then `passed` or `failed` and its PLAY RECAP counts; a
check run of an apply's plan marked as one; `cim plan`'s are in its own log alone, in the cache), and a line for each step of its life that is not a play
(defined, prepared, enrolled afresh, removed; kept after its removal). `cim host log H` prints
it (`-f` follows, `--failed` the last failed run, `-n N` the last N runs); `cim host show H` of
a failed host names the failed task and its run.

## Where things are

| What | Where |
|---|---|
| The library, the commands, the Ansible, the kinds, the skeleton | `~/.local/lib/cim/` (`sh/`, `sh/cmd/`, `ansible/`, `kinds/`, `skel/`) |
| Per site | `~/.local/state/cim/sites/<site>/`: `discovered.yml`, `entries/<layer>/<name>.state`, `ssh/`, `logs/runs/`, `logs/hosts/`, `media/`, `tofu/<layer>/<entry>/`, `runs/<layer>/<entry>/` (a playbook kind's), `secrets/<layer>/<entry>/` (0700: the NAS's API key, Grafana's admin password and token; masked in every run of the kind), `secrets/cluster/proxmox-api-token` (0600: cim's API token), `cluster/{observed,guests,telemetry,storage,token}.json` (the check run of an apply's cluster plan), `telemetry.json`, `nfs-shares.json` (for the plays) |
| What a plan makes | `~/.cache/cim/sites/<site>/` (`CIM_CACHE_HOME`): `logs/runs/`, `tofu/<layer>/<entry>/` (with the kept `tfplan`), `runs/<layer>/<entry>/`, `cluster/*.json`, `telemetry.json`, `nfs-shares.json`; safe to remove |
| The site key | `~/.local/share/cim/sites/<site>/ssh/id_ed25519`, unless `CIM_SSH_PRIVATE_KEY` |
| The toolchain | `~/.local/share/cim/{venv,collections,plugins}` |
| The agent | `$XDG_RUNTIME_DIR/cim/sites/<site>/agent.sock` (a reboot clears it: `ssh <host>.<site>` then stops at once and says `cim site agent`; cim's own commands start it from the key) |
| The sites | `$CIM_SITES_DIR`, default `~/.config/cim/sites/<site>/` (each a repo of its own) |
| Settings | `~/.config/cim/cim.env`: `CIM_SITES_DIR`, `CIM_SITE` (`cim site use`), `CIM_AGENT_LIFETIME`, `CIM_PYTHON`, `CIM_UV_VERSION`; secrets from the environment, which anfs/fnox puts there (`meta.fnox.wrap`): `CIM_SSH_PRIVATE_KEY`, `CIM_PROXMOX_API_TOKEN` (else cim's own token, the cluster layer's) |

A record is one line per fact, `<fact> <epoch> <detail>`: `enrolled <fp>` (a host), `applied
<fp>`, `failed <run>…` (apply, verify, update: the runs whose last one failed), `verified -`,
`updated -` (a host), `members <host>...` (the cluster).

## The library, for another tool (ctm)

```bash
CIM_LIB_DIR="${CIM_LIB_DIR:-$HOME/.local/lib/cim}"
[[ -f "$CIM_LIB_DIR/sh/cim.sh" ]] || { echo "ctm: anfs/cloud-infrastructure-manager is not installed" >&2; exit 69; }
source "$CIM_LIB_DIR/sh/cim.sh"
```

After anfs's `paths.sh log.sh cli.sh table.sh` (and `events.sh`, `files.sh`, `record.sh` for
the events and the lock: without them, no events and no lock). Functions only, prefixed `cim_`; `sh/cim.sh`'s
header lists the files. cim's own commands are in `sh/cmd/`, which the library does not source.

## Tests

On Linux, in a container: `tests/linux/` is a pcm project (`compose.yml`, its `Containerfile`:
Debian with bats, yq, OpenTofu, pinned), the stack checkout and core's sources mounted read-only.

```
cd packages/cloud-infrastructure-manager/tests/linux
pcm run cim                                   # the bats suite, then each kind's tofu test
pcm run cim -- packages/cloud-infrastructure-manager/tests/linux/run bats -f 'site show'
pcm run cim -- packages/cloud-infrastructure-manager/tests/linux/run validate   # anfs tool validate
pcm rm cim-tests/cim                          # its containers; the image stays
```

`podman compose run --rm cim` runs the same. On Linux without a container: `bats
packages/cloud-infrastructure-manager/tests </dev/null`, and in a kind `tofu init -backend=false
&& tofu test`.

A temp HOME with anfs's libraries as ANFS_LIB (`ANFS_TEST_LIB`, else the installed anfs's), the
agents in the test's `CIM_RUNTIME_DIR` (the live one is refused under bats), stand-ins for ssh,
ansible-playbook, OpenTofu (through a mise stand-in), pikvm and sudo. The Ansible syntax checks
and the plays run for real (the pcm-telemetry kind against a fake pcm and `tests/fake-telemetry.py`,
the pcm-dnsmasq kind against a fake pcm and `tests/fake-dnsmasq.py`,
the cluster's telemetry against `tests/fake-pvesh.py`, cim's API token against `tests/fake-pveum.py`) use `CIM_TEST_VENV` (and
`CIM_TEST_COLLECTIONS`), else `~/.local/share/cim/venv`, when there is one; they run on a Mac too.
