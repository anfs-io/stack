# cluster-host-manager (chm)

Cluster Host Manager: a **site**'s hosts, the metal. chm discovers what is on the site's
network, helps declare it in the site's inventory (`inventory/hosts.yml`), adopts each device as
a host, and delegates the rest: Ansible brings the backplane, KVMs, NAS and nodes up to
production level and forms the cluster, and `iso`, `ventoy` and `pikvm` handle the boot media.
chm keeps no progress state (Ansible's idempotency and `--check` say what is left), and every
action prints the command it runs, so each step can also be driven by hand.

chm is one layer of the cm family: the site itself, its key and its agent are cm's
(`stack/cluster-manager`, the `cm` command), whose library (`~/.local/lib/cm/sh/`) chm sources.
The services on the cluster are csm's (`stack/cluster-service-manager`). The design is in the
infra repo's `backplane/docs/cm.md` and `chm.md`.

Status: **0.2, being built.** Here now: `setup`, `status`, `device discover/ls/show/define/adopt`,
`host ls/show/update/verify/upgrade/ssh`, `media apply/verify`, `cluster verify`, `config`. Roles
so far: `address` (raspios, pikvm, truenas), `bootstrap` (debian, proxmox, pikvm, truenas),
`backplane`, `media` (the NFS export, the PiKVM's mount, the image), `upgrade` (pikvm). Next: the
nodes' address (debian, proxmox), baseline and proxmox roles.

## Sites

A site is cm's: a directory with a `cm.yml`, in `CM_SITES_DIR` (`cm site new`, `cm site ls`,
`cm site show`). A command's site is `--site`, else `CM_SITE`, else the site the current
directory is in (like git), else the only one there (cm's `cm_site`).

```
sites/sg/
  cm.yml                name; each tool's version constraint (chm: ">=0.2.0"); discover.max_age_minutes
  inventory/            chm's: hosts.yml (each host's mac_address, target_ip, role, os),
                        zz-groups.yml (groups from role and os), group_vars/ (the IP plan)
  services.yml          csm's
  ssh/authorized_keys   the public keys allowed on the site's hosts
```

What chm records for a site is the site's state, shared with the other layers:
`~/.local/state/cm/<site>/discovered.yml`, `hosts/` (each host's record: adopted, updated,
failed) and `ssh/` (known_hosts, the host entries). chm's own state is in its directory there,
`~/.local/state/cm/<site>/chm/`: `logs/` and `media/` (the boot media's staging, the nodes'
root hashes). Its toolchain is `~/.local/share/cm/chm/` (`venv/`, `collections/`).

## A new site, end to end

```bash
cm site new lab --domain lab.example.internal
cm site key --generate --site lab         # the site's key (chm setup makes it too)
chm setup --site lab                      # the toolchain
chm device discover --site lab            # nmap under sudo, on its lan_cidr
chm device ls --site lab                  # every device, its STATUS and NEXT
chm device define 172.31.1.41 --role node --site lab     # node1 at the node block's .101
chm device adopt node1 --site lab         # its install first when it does not run it
chm host update node1 --site lab          # converged and checked: online
chm status --site lab                     # or cm status: every layer
```

A `device` is anything on the wire or in hosts.yml chm does not manage yet (DEVICE STATUS NEXT
ROLE OS MAC IP TARGET VENDOR: discovered, defined, present, adopted); `device define` puts it in
hosts.yml, `device adopt` takes it over once (first contact by the site's key, its address).
Then it is a `host` (HOST STATUS NEXT ROLE OS MAC CURRENT TARGET STORAGE: adopted, online,
changed, failed, missing), which `host update` converges and checks and `host upgrade` keeps up
to date. Every STATUS is named for the command that reached it, and NEXT is the command that
takes it on. A defined device's name defaults to the kind's next free one (node4), its address
to the kind's block in `ip_blocks` plus the name's index (.104); a target in the DHCP pool,
outside the LAN or another's is refused. hosts.yml is edited line by line: the rest stays as
you wrote it.

**Published hosts.** hosts.yml holds only metal. A VM another tool put on the LAN (csm's
router, say) is published by that tool in the site's state (`hosts.d/<tool>.yml`, read through
cm's `cm_hosts_published`). Its MAC is that tool's, not an unknown device: `device ls` shows it
`present`, its ROLE the tool, NEXT `-` (`--json`: `tool`), `--unknown` leaves it out, `device
define` refuses it, and `status` does not count it as a device on its way.

## status, and cm status

`chm status` is the hosts at a glance: the hosts and the devices on their way, the key, the
agent, and the one next thing (the site's key first, then a discovery older than its max age,
then the first host's NEXT, then the first device's). `chm status --json` is the layer's status
that `cm status` reads (chm registers with `~/.local/lib/cm.d/cluster-host-manager/layer`):

```json
{"tool":"chm","title":"hosts","site":"sg","summary":"4 online · 1 adopted",
 "counts":{"online":4,"adopted":1},"next":"chm host update kvm1","next_command":"chm host update kvm1"}
```

`counts` has each STATUS that has any (the hosts': online adopted changed failed missing; the
devices' on their way: present defined discovered); `next_command` is the command alone, "" when
there is nothing to do or the next step is not a command to type as it is. It exits 0 whatever
the site's state.

## Setup

`chm setup` checks the tools (uv through mise, nmap, mikefarah's yq, OpenSSH) and makes
chm's own Ansible in `~/.local/share/cm/chm/`: a venv with the pinned `ansible/requirements.txt`
(uv `CHM_UV_VERSION` run through mise, Python `CHM_PYTHON` fetched by uv, nothing global set) and
the pinned collections of `ansible/requirements.yml`. Each is redone only when its pins change.
When a site is found, its key: made when there is none (as `cm site key --generate` makes it),
and the host entries written. `-n` says what it would do. ITEM STATUS DETAIL.

## The site's key and agent

They are cm's (`cm site key`, `cm site agent`): one key pair per site, the private key
`CM_SSH_PRIVATE_KEY` (1Password through fnox), else `~/.local/share/cm/<site>/ssh/id_ed25519`;
its public half must be in the site's `ssh/authorized_keys`, the keys `chm device adopt`
installs, or chm refuses to run a play (it would lock itself out). Every chm command that
reaches the hosts uses the site's agent (`$XDG_RUNTIME_DIR/cm/<site>/`) and starts or loads it
when it has to.

No password ever goes through chm. First contact is by the site's key too: the installer puts
it on the host (a Debian preseed, Proxmox's root keys, TrueNAS's UI, `pikvm copy-id`), or you do
once, typing the password yourself. `chm device adopt` then logs in with that key as the host's
`bootstrap_user` and makes the automation account (passwordless sudo in
`/etc/sudoers.d/90-chm-<account>`).

## How chm runs Ansible

Every playbook runs the same way: chm's venv and collections; `-i` the site's inventory, then
its discovery (run again first when it is older than the site's max age); the site's agent
holding only the site's key, with ssh pointed at that key's public half (`IdentitiesOnly`:
`ANSIBLE_PRIVATE_KEY_FILE`, `ANSIBLE_SSH_COMMON_ARGS`, and `PIKVM_SSH_OPTS` for the pikvm tool a
play runs), so the operator's own keys are never offered; `CHM_STATE` (chm's state for the
site, where the media role stages); the command printed; the output in
`~/.local/state/cm/<site>/chm/logs/`. `-n` is `--check --diff`. ansible-playbook's exit status is
chm's. `chm host show <host>` prints the line to run it by hand.

## ssh by hand

`ssh node2.sg` (or the FQDN) works from any directory while the site's agent holds the key
(`cm site agent`). chm writes the host entries (each host's address and ssh user, from the
inventory and the discovery) into `~/.local/state/cm/<site>/ssh/config`, which cm's
`~/.ssh/config.d/05-cm.conf` includes. `chm host ssh node2` loads the agent first when it has to.

## The boot media

The backplane exports `/srv/chm/media/ventoy.img`'s directory over NFS
(`/etc/exports.d/chm-media.exports`); each PiKVM mounts it at `/var/lib/kvmd/msd/ventoy`; the
play mounts the image's data partition at `/run/chm-media` while it writes. The files under the
names the tool had before 0.2 (the export file, the backplane's sysctl file, a node's sudoers
file) are removed by the plays that write the new ones.

## Tests

```bash
bats packages/cluster-host-manager/tests </dev/null
```

Offline, under a temp HOME: sites in a temp `CM_SITES_DIR`, keys made with the real ssh-keygen,
cm's library and `cm` from the checkout beside this package (`CM_LIB_DIR`), agents in the test's
`CM_RUNTIME_DIR`, `ANFS_TEST_LIB` for a core checkout's libraries. The Ansible syntax checks use
`CHM_TEST_VENV` (and `CHM_TEST_COLLECTIONS`), else the venv `chm setup` made, read-only; skipped
without one.
