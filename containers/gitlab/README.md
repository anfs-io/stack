# GitLab

GitLab CE on GitLab's official omnibus image: a self-hosted git host with merge requests, issues
and CI, beside GitHub. One container holds all of it (Rails/Puma, Sidekiq, Gitaly, its own
PostgreSQL and Redis, nginx and sshd), so it depends on no other pcm service and its backup is
its own. Image, ports, data, env names: `pcm show gitlab`.

## Where it fits

`memory: 4g` is its limit. That is GitLab's memory-constrained profile (its guide: 2.5 GB RAM +
1 GB swap, 2 GB the floor), which compose.yml sets as the defaults, plus headroom since a
container limit has no swap of its own. GitLab's requirements page asks 8 GB minimum and 16 GB
for a single node serving real users: raise `memory:` and the profile together for that.

It fits a 32 GB amd64 host, or Sapphire. It does not fit a Mac whose podman machine has 4 GiB:
pcm would resize the machine to 5 GiB (4g + `PCM_MACHINE_HEADROOM`) when nothing else runs, and
refuse when something does; on a Mac, give the machine room first (`pcm machine resize 8g`). The
image is published for amd64 and arm64; it is about 1.5 GB to pull, 3-4 GB unpacked.

## Run

```sh
pcm up gitlab                          # first boot: reconfigure + migrations, 5-10 minutes
pcm ps                                 # STATUS reaches (healthy)
pcm logs gitlab                        # or: podman compose --pcm logs -f gitlab
pcm down gitlab
```

`pcm up` waits for the healthcheck (the image's `gitlab-healthcheck`, `/-/health`), whose
`start_period` is 10 minutes for the first boot.

## First login

Web UI: <http://localhost:8929> (`GITLAB_HTTP_PORT`). Sign in as `root` with
`GITLAB_ROOT_PASSWORD`, which GitLab reads on the first start only (an empty data volume). Set
your own in a `.env` beside the schema (or fnox) before the first `pcm up`; the default is
insecure. If GitLab rejected it (too weak or a common one), root has none: the image writes a
random one to `/etc/gitlab/initial_root_password` (`$PCM_VOLUMES_HOME/gitlab/config/`) and
deletes it after 24 hours. Or reset it:

```sh
pcm exec gitlab -- gitlab-rake "gitlab:password:reset[root]"
```

Then: turn off sign-ups (Admin > Settings > General > Sign-up restrictions), and Admin > Settings
> Metrics and profiling > Prometheus metrics off (GitLab's constrained guide; Prometheus itself
is already off).

Git over SSH: port 2222 (`GITLAB_SSH_PORT`), and GitLab's clone URLs say so
(`ssh://git@localhost:2222/<group>/<project>.git`).

## On a server

Set `GITLAB_EXTERNAL_URL` to the URL users reach it by (`http://sapphire:8929`, or the proxy's
`https://...`): GitLab writes it into every link, clone URL and email. Changing it later takes
`pcm up gitlab` (omnibus reconfigures on start).

## HTTPS

Omnibus' own Let's Encrypt is off and nginx serves plain HTTP on 80 in the container. For HTTPS,
put a proxy in front (stack's traefik) and set `GITLAB_EXTERNAL_URL=https://...`; nginx keeps
listening on 80 (`nginx['listen_https'] = false`). `x-pcm.ingress` is not declared yet: it
would make traefik a dependency of every `pcm up gitlab`.

## Settings

Omnibus settings live in compose.yml's `GITLAB_OMNIBUS_CONFIG`, evaluated on every start after
`/etc/gitlab/gitlab.rb` (which the image writes once; edits there work too but are not in git).
Tunables in `.env.schema`: `GITLAB_PUMA_WORKERS` (0 is single mode), `GITLAB_SIDEKIQ_CONCURRENCY`,
and `GITLAB_EXTRA_CONFIG` for more gitlab.rb lines, e.g. the container registry:

```sh
GITLAB_EXTRA_CONFIG="registry_external_url 'http://localhost:5050'"
```

(plus a `5050:5050` port, which compose.yml doesn't publish yet).

## Upgrades

`GITLAB_TAG` is pinned. GitLab upgrades must follow its upgrade path, through the required stops
(<https://docs.gitlab.com/update/upgrade_paths/>): one stop per `pcm up`, waiting for background
migrations to finish (Admin > Monitoring > Background migrations) before the next. Back up first.

## Backups

The data is three directories under `$PCM_VOLUMES_HOME/gitlab/`: `config` (gitlab.rb and
`gitlab-secrets.json`), `logs`, `data` (repositories, database, uploads). GitLab's backup is
`gitlab-backup`, which leaves out the config:

```sh
pcm exec gitlab -- gitlab-backup create             # -> data/backups/<ts>_gitlab_backup.tar
cp -a "$PCM_VOLUMES_HOME/gitlab/config" <safe place>  # gitlab-secrets.json: without it a restore
                                                      # loses CI variables and 2FA
```

Restore takes the same GitLab version (`gitlab-backup restore BACKUP=<ts>`, then the config
back). `pcm snapshot create gitlab` (stopped) is a whole-volume copy, fine for a small instance.

## Gotchas

- No `:U` on the volumes: omnibus runs as root in the container and chowns its trees to its own
  users (git, gitlab-psql, gitlab-redis...) on each reconfigure; `:U` would chown them back.
- Its own PostgreSQL and Redis, not pcm's shared ones: GitLab pins the PostgreSQL major it
  supports, and the bundled one upgrades with it.
