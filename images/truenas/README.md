# truenas

TrueNAS Community Edition 27 (`truenas@27.0.1`, this source's ISO catalog, its sum pinned),
installed with no answer file and no keys typed: the NAS of the Proxmox lab (anfs-ug4q), its
shared storage for migrations. amd64 only; built and run on an amd64 host with KVM.

## How it is built

`installer: truenas` is pmm's installer seam (core/pmm 0.17, `pmm help images`): pmm boots the ISO
as a CD on the empty disk (`-no-reboot`, qemu's user-mode network) and stack/pmm-installers'
`truenas` kind drives TrueNAS's installer through its own JSON-RPC API on the guest's port 8080
(forwarded to the host: no libvirt network for a build). It adopts the installer, installs on
the disk (`set_pmbr` under BIOS, as the text UI's "Legacy Boot" yes), with `truenas_admin` and a
generated password and DHCP on every interface, follows the progress into the build's
`installer.log`, and reboots, which ends the VM. The package's README has the steps.

- **The admin password** is `~/.local/state/pmm/installs/truenas/admin-password` (0600): made at
  the first build and kept for the next ones. The web UI's user is `truenas_admin`.
- **pmm has no login in it**, and none is faked: the build is the install, with no provision
  steps (`validate` refuses them), no finalize, and nothing `from:` it. A machine run from it is
  not waited for, `pmm shell` refuses it (`pmm logs` has its console), and its own interfaces are
  the way in: the web UI, the API, and ssh once enabled through the API (cim's, anfs-xd44).
- **DHCP on every interface the build saw** (`enp0s2`-like on the build's one nic): a machine with
  its nics in another order, or other ones, may need its network set through the console's menu
  or the API.
- **test.sh runs on the host**: it forwards a port to the guest's 80 (`$ANFS_TEST_FORWARD 80`),
  waits for `/api/versions` (up to `timeouts.ssh`, 900 s: the first boot sets the middleware up)
  and checks the web UI answers.

```sh
ppm install stack/pmm-installers         # the kind (python3's standard library)
pmm image validate truenas
pmm image build -v --test truenas        # one install, a few minutes with KVM
cat ~/.local/state/pmm/installs/truenas/admin-password
```

## In the lab

A machine of the lab's `pmm.yml`, beside the Proxmox nodes: 8G (TrueNAS's minimum), its pool on
`disks:` (each has its name as serial), a fixed address on `mgmt`:

```yaml
  nas:
    image: stack/truenas
    cpus: 2
    memory: 8G
    disks: [{name: tank1, size: 64G}, {name: tank2, size: 64G}]
    networks: {mgmt: {ipv4_address: 10.40.0.20}}
```

The pool, datasets and shares are cim's (`cluster.yml` `storage:`, anfs-xd44), through TrueNAS's
API with the admin password above.
