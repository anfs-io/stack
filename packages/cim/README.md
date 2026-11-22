# cim

Cloud Infrastructure Manager: one tool for a **site**'s cluster. It discovers what is on the
site's network, helps declare it in the site's inventory, and delegates the rest: Ansible brings
the backplane, KVMs, NAS and nodes up to production level, OpenTofu provisions tenants, and
`iso`, `ventoy` and `pikvm` handle the boot media. cim keeps no progress state (Ansible's
idempotency and `--check` say what is left), and every action prints the command it runs, so
each layer can also be driven by hand.

Status: **0.1, being built.** Here now: `setup`, `site ls/show/status/key/agent/new`,
`device discover/ls/show/define/adopt`, `host ls/show/update/verify/upgrade/ssh`, `media apply/verify`,
`cluster verify`, `config`. Roles so far: `address` (raspios, pikvm, truenas), `bootstrap` (debian,
proxmox, pikvm, truenas), `backplane`, `media` (the NFS export, the PiKVM's mount, the image), `upgrade` (pikvm). Next: the
nodes' address (debian, proxmox), baseline and proxmox roles. The design is in the infra
repo's `backplane/docs/cim.md` (and `packaging.md`) until it settles here.

## Sites

A site is a directory with a `cim.yml`, in a repo of its own; `CIM_SITES_DIR` points at the
directory holding them (`cim config set CIM_SITES_DIR=~/spaces/rws/infra/sites`). A command's
site is `--site`, else `CIM_SITE`, else the site the current directory is in (like git), else the
only one there.

```
sites/sg/
  cim.yml               name, the cim version it needs, per-site settings
  inventory/            hosts.yml (each host's mac_address, target_ip, role, os),
                        zz-groups.yml (groups from role and os), group_vars/
  ssh/authorized_keys   the public keys allowed on the site's hosts
```

What cim makes for a site goes in `~/.local/state/cim/<site>/` (discovered.yml, logs).

## A new site, end to end

```bash
cim site new lab -n                       # the settings it would take from this network
cim site new lab --domain lab.example.internal
cim setup --site lab                      # its key
cim device discover --site lab            # nmap under sudo, on its lan_cidr
cim device ls --site lab                  # every device, its STATUS and NEXT
cim device define 172.31.1.41 --role node --site lab     # node1 at the node block's .101
cim device adopt node1 --site lab         # its install first when it does not run it
cim host update node1 --site lab          # converged and checked: online
cim site status --site lab
```

A `device` is anything on the wire or in hosts.yml cim does not manage yet (DEVICE STATUS NEXT
ROLE OS MAC IP TARGET VENDOR: discovered, defined, present, adopted); `device define` puts it in
hosts.yml, `device adopt` takes it over once (first contact by the site's key, its address).
Then it is a `host` (HOST STATUS NEXT ROLE OS MAC CURRENT TARGET STORAGE: adopted, online,
changed, failed, missing), which `host update` converges and checks and `host upgrade` keeps up
to date. Every STATUS is named for the command that reached it, and NEXT is the command that
takes it on. A defined device's name defaults to the kind's next free one (node4), its address
to the kind's block in `ip_blocks` plus the name's index (.104); a target in the DHCP pool,
outside the LAN or another's is refused. hosts.yml is edited line by line: the rest stays as
you wrote it.

## Setup

`cim setup` checks the tools (uv through mise, nmap, mikefarah's yq, OpenSSH) and makes
cim's own Ansible in `~/.local/share/cim/`: a venv with the pinned `ansible/requirements.txt`
(uv `CIM_UV_VERSION` run through mise, Python `CIM_PYTHON` fetched by uv, nothing global set) and
the pinned collections of `ansible/requirements.yml`. Each is redone only when its pins change.
`-n` says what it would do. ITEM STATUS DETAIL.

## The site's key

One SSH key pair per site, so a key opens only that site's hosts. The private key is
`CIM_SSH_PRIVATE_KEY` (the normal case: 1Password through fnox), else
`~/.local/share/cim/<site>/ssh/id_ed25519` (cim's data). Its public half must be in the site's `ssh/authorized_keys`, the keys
`cim device adopt` installs; `cim site key` says where the key comes from and exits 1 when the
site does not allow it, because cim would lock itself out. With no key at all, `cim setup` (or
`cim site key --generate`) makes the file and adds its public key to `ssh/authorized_keys`, for
you to commit. A key is never replaced.

No password ever goes through cim. First contact is by the site's key too: the installer puts
it on the host (a Debian preseed, Proxmox's root keys, TrueNAS's UI, `pikvm copy-id`), or you do
once, typing the password yourself: `ssh-copy-id -i ~/.local/share/cim/<site>/ssh/id_ed25519.pub root@<host>`.
`cim device adopt` then logs in with that key as the host's `bootstrap_user` and makes the
automation account.

## How cim runs Ansible

Every playbook runs the same way: cim's venv and collections; `-i` the site's inventory, then
its discovery (run again first when it is older than the site's max age); an ssh-agent of the
run's own holding only the site's key, with ssh pointed at that key's public half
(`IdentitiesOnly`), so the operator's own keys are never offered and the site key never enters
the operator's agent; the command printed; the output in `~/.local/state/cim/<site>/logs/`. `-n`
is `--check --diff`. ansible-playbook's exit status is cim's.

## ssh by hand

`ssh node2.sg` (or the FQDN) works from any directory while the site's agent holds the key:
`cim site agent` loads it for `CIM_AGENT_LIFETIME` (8h), from `CIM_SSH_PRIVATE_KEY` (run it where
fnox sets that) or the key file; `--status`, `--stop`. The host entries are generated into
`~/.local/state/cim/<site>/ssh/config` and included by `~/.ssh/config.d/05-cim.conf`. `cim host
ssh node2` loads the agent first when it has to.

## Running Ansible by hand

`cim site show` prints the line: cim's `ansible.cfg` and collections, its venv's
`ansible-playbook`, the site's inventory and the generated `discovered.yml`.

## Tests

```bash
ANFS_TEST_LIB=<core checkout>/packages/anfs/home/.local/lib/anfs bats packages/cim/tests </dev/null
```

Offline, under a temp HOME: sites in a temp `CIM_SITES_DIR`, keys made with the real ssh-keygen.
