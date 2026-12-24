# pcm-openbao (a service kind)

pcm's OpenBao (`stack/containers/openbao`: single-node Raft, the static seal, self-init, TLS from
its own PKI, a daily Raft snapshot) on a host of the site, the site host (node2 in the lab),
brought up by cim through Ansible, its snapshots on the NAS. The site's machine-secrets store
(anfs-avta); cim and ctm come to read their secrets from it later (anfs-avta slice 2). A kind that
is a playbook (`playbook.yml`; cim's `sh/play.sh`).

```yaml
# services.yml
openbao:
  kind: pcm-openbao
  host: node2                      # a host in hosts.yml, os debian, that runs pcm
  listen: 10.40.0.1                # what its TLS port binds; default: the host's target_ip
  port: 8200                       # the default
  names: [node2]                   # more names its certificate carries (listen always does)
  snapshots: /mnt/nas/snapshots/openbao   # required: on the host's NFS mount of the NAS
```

**On the host**, as the account cim reaches it as (the site's `automation_user`; on the backplane,
the account cim runs as), with that account's pcm and stack source:

1. lingering for the account (`loginctl enable-linger`, with sudo), and its
   `podman-restart.service` enabled (`systemctl --user`): the containers are `restart: always`,
   which that unit starts at boot, so a reboot comes back unsealed;
2. `snapshots:` is a directory the account can write, on NFS (`findmnt`'s mount on top: an
   automount's autofs lies under it; the path is looked into first, so it mounts), made (0700) when it is
   missing and its parent is the NFS mount: else plan and apply stop (not a directory) or note it
   (not NFS); verify fails;
3. `~/.config/pcm/containers/openbao/local.env` (0600): `OPENBAO_LISTEN`, `OPENBAO_PORT`,
   `OPENBAO_TLS_SANS` (listen and `names`), `OPENBAO_SNAPSHOT_DIR`; a line of the person's is kept;
4. `pcm up openbao` when local.env changed or a compose service is not running;
5. `https://<listen>:<port>/v1/sys/health`, trusting the container's CA
   (`$PCM_VOLUMES_HOME/openbao/state/tls/ca.pem`): 200, unsealed and active.

`cim service plan openbao` is the check run (a line per step); `apply` takes them; `test` fails
on any step not so, on a snapshot older than `OPENBAO_SNAPSHOT_HOURS` + 2 (24 + 2 by default), and
on the restore drill (`pcm run openbao -s snapshots -- drill`: the newest snapshot restored into a
fresh container, unsealed by the seal key, pcm-root valid, the canary read). `cim service show
openbao --json` publishes the address, the CA's path, the root token's path (never the token) and
the snapshots path. Destroy is refused (it holds the secrets).

**Secrets**: none of cim's. The seal key and the tokens are made by the container's first start,
in its pcm volume (0600); cim reads none of them. Keep a copy of the seal key off the host
(`stack/containers/openbao/README.md`, "The seal key").

## The snapshots share

The snapshots go to an NFS share on the NAS, mounted on the site host; the container binds the
mount (`OPENBAO_SNAPSHOT_DIR`, an allowed mount). Not a pcm volume: pcm allows bind mounts alone,
and rootless podman cannot mount NFS. The share is the truenas kind's, the mount the hosts
layer's; apply the NAS, then the host, then this entry:

```yaml
# services.yml: the NAS's share, open to the site host alone (its storage leg), every user
# mapped to the account's uid (the container's root, under rootless podman)
nas:
  kind: truenas
  # ...
  shares:
    backups: {content: [backup]}
    iso: {content: [iso]}
    snapshots: {storage: false, networks: [10.41.0.1/32], mapall: {uid: 1000, gid: 1000, name: node2-snap}}

# inventory/hosts.yml: the site host mounts it (nfs4; rpcbind masked)
node2:
  # ...
  nfs_mounts:
    /mnt/nas/snapshots: nas/snapshots
```

`snapshots: /mnt/nas/snapshots/openbao` then: apply makes the directory (0700, the account's)
when its parent is the NFS mount.
