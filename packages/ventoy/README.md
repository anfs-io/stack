# ventoy

A wrapper around the upstream [Ventoy](https://www.ventoy.net) release: it prepares a USB disk
(or a disk image) once, and after that an ISO is a file copied onto it.

```bash
ventoy disk list                      # USB disks: DEVICE SIZE VENTOY USB-ID BUS:ADDR MOUNTED NAME
ventoy disk prepare /dev/sdb          # install Ventoy (Linux; ERASES the disk, asks for its path)
ventoy iso update                     # ask the publishers for each ISO's newest release
ventoy iso ls -c                      # the catalogue: ISO STATUS ARCH VERSION FILE SIZE
ventoy iso pull alpine proxmox        # download into the store
ventoy cp store:alpine store:proxmox disk:   # select both, copy them to the disk
ventoy ls                             # the disk against the selection: what sync would change
ventoy sync -y                        # make the disk match the selection exactly
ventoy cp disk: store:                # the other way: the disk's ISOs into the store, selected
ventoy info                           # where everything is
```

Three places hold ISOs, and the commands name two of them as `disk:` and `store:`:

- **the store** (`~/.cache/anfs/isos`, `ANFS_ISO_HOME`): the files every tool downloads, once,
  each with its checked sha256 beside it. pmm boots machines from the same files.
- **the selection** (`~/.cache/ventoy/isos`, `VENTOY_ISO_DIR`): which of them go on the disk,
  as links into the store (and any file put there by hand). `sync` makes the disk match it.
- **the disk**: the Ventoy disk's data partition.

`ventoy ls` alone compares the disk with the selection; `ventoy ls disk:` and `ventoy ls store:`
list one place (`ventoy ls 'store:deb*'`: a glob, quoted). `copy` (alias `cp`) and `remove`
(alias `rm`) take the same places, below.

The commands on the disk itself are a group, `ventoy disk`: `list`, `prepare`, `update`,
`status` and `path`. `prepare`, `update` and `status` run Ventoy2Disk.sh from the Ventoy release
ppm installs (`~/.local/share/ventoy/current`, `VENTOY_HOME`), which is Linux only. On macOS the
wrapper copies ISOs to a disk that is already prepared. `ventoy disks`, `prepare`, `update`,
`status` and `path` are gone: `ventoy disk <command>` replaces each.

## The disk

No command but `disk prepare` needs to be told which disk: it is `VENTOY_DISK` when that is set, else
the one USB disk with Ventoy on it. Ventoy2Disk.sh always labels its second partition `VTOYEFI`,
and that is how a Ventoy disk is told from another (`ventoy disk list`, the VENTOY column). With
more than one plugged in, `VENTOY_DISK` chooses (`ventoy config set VENTOY_DISK=...`, or
`VENTOY_DISK=/dev/sdc ventoy list` for one command). `ventoy info` says which disk it is and where
it is mounted; `ventoy disk path` prints it.

A data partition that is mounted already (a desktop's automount, as on a Raspberry Pi, or
`/Volumes/Ventoy` on macOS) is used where it is, and left mounted. One that is not is mounted for
the command and unmounted again (Linux). A disk image can't be found: name it in `VENTOY_DISK`.
`disk prepare` erases a disk, so it never finds one: name it, or set `VENTOY_DISK`.

## The catalogue and the store are anfs's

ISOs are named in one catalogue and kept in one store, shared with pmm: `isos/isos.yml` in each
anfs source (stack ships one), `~/.config/anfs/isos.yml` for your own entries, and the files in
`~/.cache/anfs/isos` (`ANFS_ISO_HOME`). `ventoy iso` is the group every tool that uses ISOs has;
`anfs iso` and `pmm iso` are the same commands, from the same code (core's `lib/anfs/iso.sh`):

```bash
ventoy iso update [alpine]            # ask the publishers for the newest releases (no other command reads their pages)
ventoy iso ls ['deb*']                # the store: what you have, verified, outdated, unlisted
ventoy iso ls -c ['deb*']             # the catalogue: what you could have, release by release
ventoy iso show 'deb*'                # each entry, which isos.yml defines it, its releases and sums
ventoy iso pull [-f] alpine           # the newest, downloaded and verified (alias: get)
ventoy iso pull ubuntu@24.04          # the newest 24.04.x; ubuntu@24.04.3 that one
ventoy iso add ~/Downloads/some.iso --id some     # your own: copied into the store, pinned
ventoy iso add https://example.org/x.iso --checksum-url https://example.org/SHA256SUMS
ventoy iso rm alpine                  # delete its files, every release (an id, alpine@3.24.1, a file name, a glob)
ventoy iso rm -c some                 # drop an entry of your own; its file stays
ventoy iso path alpine
ventoy iso prune                      # delete the files no entry names now: strays, and outdated releases
```

As with `git branch -r` or `pacman -S`, `-c` turns `ls` and `rm` from the store to the
catalogue. `remove` asks before it deletes a file whose entry has no url (one `iso add <file>` copied in):
nothing can pull it again. `prune` refuses to run while an `isos.yml` cannot be read as a list of
entries, or when there are no entries at all, since every file would then look unnamed.

Most entries are products: they say where the publisher lists its releases (`find:`) and how a
release's file and URLs are made, so a new release needs no edit, only `ventoy iso update`. A
release is `<id>@<version>`; the id alone is the newest found. The ISOs go on a PC's disk, so an
id means its amd64 release here whatever this machine is (`VENTOY_ARCH`, default amd64; an arm64
ISO is `VENTOY_ARCH=arm64`).

`ventoy isos` and `ventoy get` are gone: `ventoy iso ls -c` and `ventoy iso pull` replace them,
and selecting for the disk is `ventoy cp store:<id> disk:`.

## What goes on the disk

ventoy's settings (`VENTOY_DISK`, `VENTOY_ISO_DIR`, `VENTOY_IMAGE_SIZE`, `VENTOY_ARCH`) are documented in
`~/.config/ventoy/ventoy.env`; this machine's go in `ventoy.local.env` beside it (`ventoy config
set VENTOY_DISK=/dev/disk/by-id/...`; `ventoy config list` shows them all).

`VENTOY_ISO_DIR` (default `~/.cache/ventoy/isos`) holds the selection: a link into the store for
each ISO `cp` put on the disk, and any file put there by hand. `cp` to the disk selects, `rm`
from the disk deselects, and `ventoy sync` makes the disk match the selection exactly: it
copies what is missing and removes the rest (`-n` shows what would change). With nothing
selected `sync` refuses, since it would remove every ISO; `--empty` clears the disk on purpose.

## Copying and removing: places

`cp` and `rm` work like their namesakes, the destination last, but a source names its place:

- `disk:<glob>`: on the disk, matched against the paths `ventoy ls disk:` shows; `disk:` alone is
  every ISO (for `cp`; `rm` wants `'disk:*'` said).
- `store:<id|glob>`: in the store. An id is the catalogue's: its newest release in the store (an
  older one when that is all there is; `store:alpine@3.24.1` a given one), which has to be there
  already: nothing downloads but `ventoy iso pull <id>`. A glob matches the store's file names and
  ids, `'store:deb*'`. Quote a glob, or the shell expands it.

A destination is `disk:`, `store:` or a directory. One copy is from one place.

```bash
ventoy cp store:arch disk:            # selected, copied to the disk
ventoy cp 'store:*' disk:             # everything in the store
ventoy cp store:arch ~/isos           # a plain copy into a directory: nothing selected
ventoy cp disk: store:                # every ISO the catalogue names, into the store, selected
ventoy cp 'disk:debian*' store:       # some
ventoy cp -a disk: store:             # and the ones it does not name, as entries of your own
ventoy cp disk: ~/isos                # the disk's, into a directory
ventoy rm 'disk:arch*'                # off the disk, and deselected (sync won't put it back)
ventoy rm store:arch                  # out of the store with its sum, and deselected
```

To the disk, an ISO from the store is selected; a newer release of an id replaces the one selected
before (`-k` keeps both). The older file stays in the store until `ventoy iso prune`, or
`ventoy rm store:<file>`.

Into the store from the disk, an ISO goes in as the release the catalogue says it is: an entry's
file, or a product's older release by its file name (`alpine-standard-3.24.1-x86_64.iso` is
`alpine@3.24.1`). It is checked against that release's sha256 (a pinned one, the one `iso update`
found, else the line for it in its publisher's checksum file). One that differs, a damaged copy,
is not put in the store. When
the checksum file can't be fetched (offline) the ISO goes in unverified, with a warning, and is
checked the next time the store fetches that id. Each is selected, so `ventoy sync` after
`ventoy cp disk: store:` changes nothing. An ISO no entry names is skipped, or with `-a` added as
`ventoy iso add <file>` would (an entry of your own, with no url to pull it again).

`rm` deletes only links from the selection: a file of its own there is yours, and stays selected
with a warning.

Copies go by way of `<name>.part`, so an interrupted one is never taken for a whole file; one of
the same size there already is skipped, and there has to be room for them all before any starts.

## A disk image for a PiKVM

A path that does not exist is created as a sparse image: `ventoy disk prepare ~/ventoy.img
--size 32G`. Served over NFS, a PiKVM presents it to its host as a USB flash drive. Never change it
while the PiKVM has it connected: `pikvm msd with -- ventoy sync -y`. The same image boots a
pmm machine: `pmm up <machine> --media "$(ventoy disk path)"`.

## Tests

```bash
ANFS_TEST_LIB=<core checkout>/packages/anfs/home/.local/lib/anfs bats packages/ventoy/tests </dev/null
```

Offline, under a temp HOME: the disk is a directory (`VENTOY_DISK`) or a stubbed `lsblk`, the store is the temp HOME's, `curl` is a
stub. Without `ANFS_TEST_LIB` the installed `~/.local/lib/anfs` is used.
