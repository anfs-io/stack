# OpenBao

The machine-secrets store (anfs-avta): KV v2 for cim's and ctm's secrets, transit for their tofu
state keys, AppRole for the tools, every request audited. [OpenBao](https://openbao.org) (MPL-2.0,
the open fork of Vault), single node:

    clients --TLS :8200--> server   Raft (raft/), audit log (audit/), state (state/)
                             ^ unix socket (run/)
    snapshots (sidecar) -----+--> OPENBAO_SNAPSHOT_DIR (a site: an NFS dataset on the NAS)

- **Storage**: integrated Raft on local disk (`$PCM_VOLUMES_HOME/openbao/raft`), never on NFS.
- **Seal**: the static seal, a key made on the first start: nobody unseals after a restart or a
  reboot. With lingering and `podman-restart.service` (cim's pcm-openbao kind sets both), the
  `restart: always` containers come back at boot, unsealed.
- **Self-init** (`bao.hcl`'s `initialize` blocks, once, on empty storage): the `machine` KV v2
  mount, `transit`, `pki` (the listener's CA), AppRole with the roles `cim` and `ctm`, the
  policies `cim`, `ctm` and `snapshot`, the tokens pcm-root and pcm-snapshots, and a canary
  (`machine/pcm/canary`) the restore drill reads back. The audit device is declared (`audit`
  block): OpenBao refuses one made through the API.
- **TLS**: from OpenBao's own PKI. The first start runs it on loopback alone
  (`bootstrap.hcl`), issues the listener's certificate as pcm-root, and restarts it with the TLS
  listener (`tls.hcl`). It is reissued (a year, renewed 30 days before) when due or when
  `OPENBAO_TLS_SANS` changes, and reloaded by SIGHUP. Clients trust `state/tls/ca.pem`.
- **Snapshots**: the `snapshots` sidecar saves `openbao-<UTC time>.snap` when the newest is
  `OPENBAO_SNAPSHOT_HOURS` (24) old, keeps `OPENBAO_SNAPSHOT_KEEP` (14). They are encrypted by
  OpenBao's keys: useless without the seal key, which is never beside them.

Images, ports, data and env names: `pcm show openbao`. No shared service: Raft is its own store
(`## Not shared` does not apply: OpenBao keeps no database or cache elsewhere).

## Run

```sh
pcm up openbao
pcm ps openbao                            # server healthy = unsealed
pcm logs openbao -s server --tail 50
```

From the host (`OPENBAO_LISTEN`, 127.0.0.1 by default), with the `bao` CLI or curl:

```sh
v=~/.local/share/pcm/volumes/openbao
export BAO_ADDR=https://127.0.0.1:8200 BAO_CACERT=$v/state/tls/ca.pem
curl -sS --cacert "$BAO_CACERT" "$BAO_ADDR/v1/sys/health"
```

Inside, on the socket, as pcm-root (the token read from the file, never echoed):

```sh
pcm exec openbao -s server -- sh -c 'BAO_TOKEN=$(cat /openbao/state/root-token) bao secrets list'
```

## State

Made once, by the first start, into `$PCM_VOLUMES_HOME/openbao/state/` (0700, each file 0600,
the account's own: the containers run as their root, which rootless podman maps to the account):

| File | What |
|---|---|
| `seal.key` | the static seal's key (32 bytes, hex). **Losing it loses every secret and makes every snapshot useless** |
| `root-token` | pcm-root's ID: policy root, no expiry, an orphan (self-init's own root token is revoked) |
| `snapshot-token` | pcm-snapshots' ID: policy `snapshot` alone, a 168 h period the sidecar renews |
| `tls/` | `ca.pem` (0644), `server.pem`, `server-key.pem`, `sans`, `expires` |

None is ever printed: openbao-pcm hands tokens to `bao` through `BAO_TOKEN`. There are no
recovery keys (self-init makes none); make them when they are wanted:
`bao operator rotate-keys -target=recovery` as pcm-root (anfs-avta slice 6).

Not in `$PCM_STATE_HOME/containers/openbao`: pcm has no hook before `up`, and a mount from there
does not exist on a first `up` (validate refuses it on Linux). So the key lives beside the data in
pcm's volume, where `pcm remove` and `pcm reset` take both together; never in the snapshots.

### The seal key

Keep a copy off the host, the day it is made: the lab, the person's Private vault; production
fetches it from the ops vault instead (anfs-avta, slice 6). Copy it without showing it, e.g.
`pbcopy < ~/.local/share/pcm/volumes/openbao/state/seal.key` on a Mac. A start that finds Raft
data and no `seal.key` refuses (a new key cannot unseal it): put the copy back, 0600.

### A lost token

pcm-root's file lost: generate a root token with the recovery keys
(`bao operator generate-root`), once there are some. pcm-snapshots expired (the sidecar down for a
week) or lost: as pcm-root, `bao token create -orphan -policy=snapshot -period=168h -id=<a new
hex ID>` and write that ID to `state/snapshot-token` (0600); then `pcm up openbao`.

## Checks

```sh
pcm down openbao && pcm up openbao && pcm ps openbao      # comes back healthy: unsealed
pcm exec openbao -s snapshots -- /openbao/pcm/openbao-pcm snapshot   # one now
pcm run openbao -s snapshots -- drill [<file>]             # the restore drill
```

The drill restores a snapshot (default the newest) into a fresh OpenBao in a new container (its
storage in `/tmp`, never the server's), unseals it with the seal key, and checks pcm-root is
valid and the canary reads (`drill: ... restored into a fresh OpenBao ...`). A real restore over
the live store: stop nothing, `bao operator raft snapshot restore <file>` as pcm-root on the
socket.

`tests/openbao-pcm.bats` checks openbao-pcm with `bao` stubbed: `bats containers/openbao/tests
</dev/null`. The real run (up, a restart, a snapshot, the drill, against podman): the anfs-dnae
log.

## A site

On a site host (node2 in the lab) cim's `pcm-openbao` kind writes
`~/.config/pcm/containers/openbao/local.env`:

```sh
OPENBAO_LISTEN=10.40.0.1                  # the management address; never 0.0.0.0
OPENBAO_PORT=8200
OPENBAO_TLS_SANS=10.40.0.1,node2
OPENBAO_SNAPSHOT_DIR=/mnt/nas/snapshots/openbao   # the host's NFS mount of the NAS's dataset
```

`OPENBAO_SNAPSHOT_DIR` must exist (an allowed mount: pcm creates directories under its own
volumes alone). On NFS it needs no chown: the sidecar writes as the account's uid, so the share
maps it (`mapall`, the pcm-openbao kind's README, "The snapshots share").

## First start gone wrong

A first start that failed after initializing (its log says why) leaves Raft data without
self-init's tokens. Start over: `pcm down openbao`, then remove
`$PCM_VOLUMES_HOME/openbao/{raft,state}`, then `pcm up openbao`.

## Files

| File | Role |
|------|------|
| `compose.yml` | `server` and `snapshots`, both running `openbao-pcm` |
| `bao.hcl` | storage, seal, the socket listener, the audit device, self-init |
| `bootstrap.hcl` | the loopback listener of the first start (before the certificate) |
| `tls.hcl` | the published TLS listener |
| `openbao-pcm` | `server`, `snapshots`, `snapshot`, `drill` |
| `tests/openbao-pcm.bats` | openbao-pcm, `bao` stubbed |
