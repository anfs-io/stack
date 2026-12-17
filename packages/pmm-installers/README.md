# pmm-installers

pmm's installer kinds (core/pmm 0.17, `pmm help images`, core's AGENTS.md "Installer kinds"): an
image whose installer reads no answer file says `installer: <kind>` in its `image.yml`, and pmm
calls `~/.config/pmm/installers/<kind>` (`check`, `fingerprint`, `run`) to install it from its ISO.
pmm ships no kind; this package ships them.

| Kind | Installs | Needs |
| --- | --- | --- |
| `truenas` | TrueNAS (25.10, 27.0) through its installer's own API: stack's `images/truenas` | python3 3.8+ (the standard library only) |

## truenas

TrueNAS's installer runs a JSON-RPC 2.0 server over a WebSocket on port 8080 (`/ws`) beside its
text UI (anfs-wvhe's research). pmm boots the ISO as a CD on the build's empty disk with
`-no-reboot`, on qemu's user-mode network (the guest takes 10.0.2.15 by DHCP: no libvirt network
in a build), and `run` (`truenas.py`):

1. forwards a free host port to the guest's 8080 (`$ANFS_INSTALL_FORWARD 8080`: qemu's
   `hostfwd_add`, through QMP) and waits for the API to answer (the ISO boots, GRUB waits 15 s);
2. `adopt`, then `authenticate` with its key: no other client can drive the installer after that;
3. `system_info`, `list_disks`, `list_network_interfaces`, then `install`: the system disk (the
   build's one disk; `vda` when there are more), `set_pmbr` when the firmware is BIOS (the text
   UI's "Legacy Boot" yes: what pmm's amd64 SeaBIOS is), `truenas_admin` with a generated
   password, DHCP on every interface;
4. follows `installation_progress` into the build's `installer.log` (`pmm image build -v` shows
   it), then `reboot`: `-no-reboot` ends the VM there, and pmm registers the disk.

**The admin password** is `~/.local/state/pmm/installs/<image>/admin-password` (0600): made at the
first build, reused by every later one, never printed or logged (an error the installer sends back
is scrubbed of it). Read it with `cat` when you need it; the web UI's user is `truenas_admin`.

**pmm has no login in the image** (TrueNAS's accounts are its own): no provision steps, no
finalize, no `from:` on it, `pmm shell` refuses its machines; its `test.sh` runs on the host
against the web API (`images/truenas/README.md`).

Tests: `bats packages/pmm-installers/tests/truenas.bats </dev/null`, against a fake of the API
(`tests/fake-installer.py`); the real proof is `pmm image build --test truenas` on an amd64 host
with KVM.
