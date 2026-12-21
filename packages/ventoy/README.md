# ventoy

A wrapper around the upstream [Ventoy](https://www.ventoy.net) release: it prepares a USB disk
(or a disk image) once, and after that an ISO is a file copied onto it.

```bash
ventoy disk list                      # USB disks: DEVICE SIZE PREPARED USB_ID BUS_ADDR MOUNTED NAME
ventoy disk prepare /dev/sdb          # install Ventoy (Linux; ERASES the disk, asks for its path)
ventoy disk prepare                   # later: update the Ventoy disk to the release pinned here
ventoy disk status                    # the disk, and its Ventoy against the pin
iso catalog update                            # ask the publishers for each ISO's newest release
iso pull alpine proxmox               # download into the store
ventoy cp store:alpine store:proxmox disk:   # onto the disk (nothing there is removed)
ventoy ls disk:                       # the disk's ISOs: current, replaced, outdated, unchecked, unlisted
ventoy disk prune                     # delete the disk's ISOs a newer release on it replaces
ventoy rm 'disk:arch*'                # off the disk
ventoy cp disk: store:                # the other way: the disk's ISOs into the store, checked
```

Two places hold ISOs, and the commands name them `disk:` and `store:`:

- **the store** (`~/.cache/anfs/isos`, `ANFS_ISO_HOME`): the files every tool downloads, once,
  each with its checked sha256 beside it. pmm boots machines from the same files.
- **the disk**: the Ventoy disk's data partition. What is on it is what `cp` put there and `rm`
  has not taken off; there is no list of what should be on it besides the disk itself.

`ventoy ls` is the store (`ventoy ls store:` the same: on the disk or not); `ventoy ls disk:` the
disk. Some of them: the list flags, `ventoy ls disk: --file='deb*'`, `--status=replaced`,
`--sort=`, `--columns=` (a place takes no glob in ls). Both have `iso ls`'s columns, ISO STATUS ARCH
VERSION FILE SIZE, and color the status on a terminal (green: current, on disk). `copy` (alias `cp`) and `remove` (alias `rm`) take the same places,
below.

The commands on the disk itself are a group, `ventoy disk`: `list`, `prepare`, `status`,
`prune` and `path`. Only `prepare` runs Ventoy2Disk.sh, which is Linux only; on macOS the wrapper copies ISOs
to a disk that is already prepared.

## The disk

No command needs to be told which disk: it is `VENTOY_DISK` when that is set, else the one USB
disk with Ventoy on it. Ventoy2Disk.sh always labels its second partition `VTOYEFI`, and that is
how a Ventoy disk is told from another (`ventoy disk list`, the VENTOY column). With more than one
plugged in, `VENTOY_DISK` chooses (`ventoy config set VENTOY_DISK=...`, or `VENTOY_DISK=/dev/sdc
ventoy ls disk:` for one command). `ventoy disk status` says which disk it is and where it is mounted;
`ventoy disk path` prints it.

A data partition that is mounted already (a desktop's automount, as on a Raspberry Pi, or
`/Volumes/Ventoy` on macOS) is used where it is, and left mounted. One that is not is mounted for
the command and unmounted again (Linux). A disk image can't be found: name it in `VENTOY_DISK`.

## Ventoy on the disk: disk prepare

`ventoy disk prepare` makes a disk carry the Ventoy release pinned here
(`~/.local/lib/ventoy/pins.yml`, linked from this package). The release is fetched the first time
it is needed, checked against the pin, and kept (`~/.local/share/ventoy/<version>/`); nothing is
downloaded when the package is installed.

- **A disk without Ventoy** is installed on, which erases it: name it (`ventoy disk prepare
  /dev/sdb`), and type its path to confirm. `-f` reinstalls over Ventoy the same way.
- **A Ventoy disk** is updated, its ISOs kept: `ventoy disk prepare` alone takes the Ventoy disk
  found. Nothing happens when it has the pinned release already, and a newer one is never
  downgraded. It asks first (`-y` does not). A mounted disk is unmounted for the update and
  mounted again where it was (through udisks for a desktop's automount), also when the update
  fails.

Either way it records what it installed on the disk's data partition, `ventoy/anfs.json`
(`{"ventoy": "1.1.18", "prepared": "2026-11-19"}`): `ventoy disk status` reads it with no root,
and `ventoy cp ... disk:` asks first when the disk's Ventoy is older than the pin (in a terminal;
otherwise it says so). A disk prepared elsewhere has no record until `disk prepare` reads its
version and writes one. A bump of the pin is the new version and its sum in `pins.yml`, then
`ventoy disk prepare` on each disk. `VENTOY_HOME` names a release of your own instead.

```
$ ventoy disk status
Disk:     /dev/sda (found), 119.2G, ESD310C TS128GESD310C, mounted at /media/rws/Ventoy
Ventoy:   1.1.17 (prepared 2026-11-19); 1.1.18 is pinned here: ventoy disk prepare updates it, ISOs kept
```

## The catalog and the store are anfs's

ISOs are named in one catalog and kept in one store, shared with pmm: `isos/isos.yml` in each
anfs source (stack ships one), `~/.config/anfs/isos.yml` for your own entries, and the files in
`~/.cache/anfs/isos` (`ANFS_ISO_HOME`). Their command is `iso`, core/anfs's (`lib/anfs/iso.sh`,
whose functions ventoy and pmm call):

```bash
iso src ls                   # the catalog files, in priority order, with their entry counts
iso catalog update [alpine]                   # ask the publishers for the newest releases (no other command reads their pages)
iso ls ['deb*']                       # the store: what you have, verified, outdated, unlisted
iso catalog ls ['deb*']               # the catalog: what you could have, release by release
iso catalog ls --missing              # what the store lacks (--status missing,unresolved: any statuses)
iso src cd stack                  # to a source's isos/ (an id: its catalog's; none: yours)
iso catalog show 'deb*'                       # each entry, which isos.yml defines it, its releases and sums
iso pull [-f] alpine                  # the newest, downloaded and verified (alias: get)
iso pull ubuntu@24.04                 # the newest 24.04.x; ubuntu@24.04.3 that one
iso pull alpine-standard-3.24.4-aarch64.iso   # a file name: that release, that architecture
iso catalog add ~/Downloads/some.iso --id some  # your own: copied into the store, pinned
iso catalog add https://example.org/x.iso --checksum-url https://example.org/SHA256SUMS
iso rm alpine                         # delete its files, every release (an id, alpine@3.24.1, a file name, a glob)
iso catalog rm some                   # drop an entry of your own; its file stays
iso path alpine
iso prune                             # delete the files no entry names now: strays, and outdated releases
```

ISO is `<source>/<id>` (`stack/alpine`, `local/` for yours), as `ppm ls` shows packages, and an
argument may say it so; a bare id is the entry that counts. The store's verbs are `iso`'s own; the catalog's are `iso catalog ls|rm|sources`, in the same
columns (ISO STATUS ARCH VERSION FILE SIZE). `remove` asks before it deletes a file whose entry has no url (one `iso catalog add <file>` copied in):
nothing can pull it again. `prune` refuses to run while an `isos.yml` cannot be read as a list of
entries, or when there are no entries at all, since every file would then look unnamed.

Most entries are products: they say where the publisher lists its releases (`find:`) and how a
release's file and URLs are made, so a new release needs no edit, only `iso catalog update`. A
release is `<id>@<version>`; the id alone is the newest found. The ISOs go on a PC's disk, so an
id means its amd64 release here whatever this machine is (`VENTOY_ARCH`, default amd64; an arm64
ISO is `VENTOY_ARCH=arm64`).

## Settings

`VENTOY_DISK`, `VENTOY_IMAGE_SIZE`, `VENTOY_ARCH`, `VENTOY_HOME` and `VENTOY_REMOUNT_WAIT` are
documented in `~/.config/ventoy/ventoy.env`; this machine's go in `ventoy.local.env` beside it
(`ventoy config set VENTOY_DISK=/dev/disk/by-id/...`; `ventoy config ls` shows them all and where
each is from).

## Copying and removing: places

`cp` and `rm` work like their namesakes, the destination last, but a source names its place:

- `disk:<glob>`: on the disk, matched against the paths `ventoy ls` shows; `disk:` alone is
  every ISO (for `cp`; `rm` wants `'disk:*'` said).
- `store:<id|glob>`: in the store. An id is the catalog's: its newest release in the store for
  `VENTOY_ARCH` (an older one when that is all there is; `store:alpine@3.24.1` a given one), which
  has to be there already: nothing downloads but `iso pull <id>`. A glob matches the
  store's file names and ids, `'store:deb*'`. Quote a glob, or the shell expands it.

A destination is `disk:`, `store:` or a directory. One copy is from one place.

```bash
ventoy cp store:arch disk:            # copied to the disk
ventoy cp store:alpine@3.24.1 disk:   # a given release
ventoy cp 'store:*' disk:             # everything in the store
ventoy cp store:arch ~/isos           # a plain copy into a directory
ventoy cp disk: store:                # every ISO the catalog names, into the store, checked
ventoy cp 'disk:debian*' store:       # some
ventoy cp -a disk: store:             # and the ones it does not name, as entries of your own
ventoy cp disk: ~/isos                # the disk's, into a directory
ventoy rm 'disk:arch*'                # off the disk
ventoy rm store:arch                  # out of the store with its sum (the disk keeps its copy)
```

Copying never removes anything. An older release left on the disk beside a newer one of the same
id and architecture is `replaced` in `ventoy ls`, and `ventoy disk prune` deletes it (it lists
them and asks), as `iso prune` does in the store. It never deletes the only release of an
id, or a file no entry names. So an outdated ISO on the disk is brought up to date with:

```bash
iso pull alpine                # the newest into the store
ventoy cp store:alpine disk:          # onto the disk, beside the older one
ventoy disk prune                     # the older one off the disk
iso prune                      # and out of the store
```

Into the store from the disk, an ISO goes in as the release the catalog says it is: an entry's
file, or a product's older release by its file name (`alpine-standard-3.24.1-x86_64.iso` is
`alpine@3.24.1`). It is checked against that release's sha256 (a pinned one, the one `iso catalog update`
found, else the line for it in its publisher's checksum file). One that differs, a damaged copy,
is not put in the store. When the checksum file can't be fetched (offline) the ISO goes in
unverified, with a warning, and is checked the next time the store fetches that id. An ISO no
entry names is skipped, or with `-a` added as `iso catalog add <file>` would (an entry of your own,
with no url to pull it again).

Copies go by way of `<name>.part`, so an interrupted one is never taken for a whole file; one of
the same size there already is skipped, and there has to be room for them all before any starts.

## Plugin files: ventoy/

Ventoy reads its plugins from the disk's `ventoy/` directory: `ventoy.json`, and the files it
names (`auto_install` scripts such as Debian preseeds, themes). `ventoy plugin sync <dir>` makes
that directory hold exactly what `<dir>` holds: a file missing or different on the disk is
copied (by way of `.part`), one the disk has and `<dir>` does not is removed, asked first (`-y`
does not ask). `-n` says what would change and changes nothing. FILE STATUS: `added`,
`updated`, `removed`, `same` (`would …` with `-n`); `--json` is those rows.

- A `ventoy.json` that is not valid JSON is refused before anything changes: Ventoy would
  ignore every plugin silently.
- `ventoy/anfs.json`, the record `disk prepare` writes, is never listed, copied or removed; a
  `<dir>` holding one is refused.
- Nothing here writes the plugin files: a tool that generates them (cim's preseeds) renders
  them into a directory and syncs it. `ventoy plugin ls` lists what is on the disk.

## A disk image for a PiKVM

A path that does not exist is created as a sparse image: `ventoy disk prepare ~/ventoy.img
--size 32G`. Served over NFS, a PiKVM presents it to its host as a USB flash drive. Never change it
while the PiKVM has it connected: `pikvm msd with -- ventoy cp store:x disk:`. The same image
boots a pmm machine: `pmm up <machine> --media "$(ventoy disk path)"`.

## Tests

```bash
ANFS_TEST_LIB=<core checkout>/packages/anfs/home/.local/lib/anfs bats packages/ventoy/tests </dev/null
```

Offline, under a temp HOME: the disk is a directory (`VENTOY_DISK`) or a stubbed `lsblk`, the
store is the temp HOME's, `curl` and Ventoy2Disk.sh are stubs. Without `ANFS_TEST_LIB` the
installed `~/.local/lib/anfs` is used.
