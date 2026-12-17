# GitLab

GitLab CE on GitLab's official omnibus image: a self-hosted git host with merge requests, issues
and CI, beside GitHub. One container holds GitLab itself (Rails/Puma, Sidekiq, Gitaly,
Workhorse, nginx and sshd); its database and Redis are pcm's shared `postgres` and `valkey`
(`x-pcm.depends_on`), with the omnibus' own PostgreSQL and Redis off (`postgresql['enable'] =
false`, `redis['enable'] = false`). Image, ports, data, env names: `pcm show gitlab`.

## Shared services

Checked against GitLab's docs for 19.x (2026-12-17; the pinned tag is 19.6.4):

- **PostgreSQL**: GitLab 19.x needs PostgreSQL 17 at least, 18 at most
  (<https://docs.gitlab.com/install/requirements/>). The shared postgres is
  `postgres:17-alpine` (17.11 when checked): supported. Its bind makes the `gitlab` database
  (`database: gitlab`) and GitLab's connection comes from `PCM_POSTGRES_HOST/PORT/USER/PASSWORD/
  DATABASE` (`gitlab_rails['db_*']`, read through `ENV` in the omnibus config).
- **Extensions**: GitLab requires `amcheck` (since 18.4), `btree_gist`, `pg_trgm` and `plpgsql`
  in its database, and creating one takes a superuser. The alpine image ships the contrib
  extensions (`amcheck`, `btree_gist`, `pg_trgm`, `pg_stat_statements` are in it; `pg_trgm` and
  `btree_gist` are trusted, `amcheck` is not); `plpgsql` is in every database. The shared
  postgres's bind creates the three at every `up` (`extensions: pg_trgm,btree_gist,amcheck`,
  its `extensions=` setting, `CREATE EXTENSION IF NOT EXISTS` as the superuser), so GitLab
  needs no privilege for them; GitLab's schema creates `btree_gist` and `pg_trgm` itself too,
  `amcheck` it does not. `pg_stat_statements` (recommended, not required) needs
  `shared_preload_libraries` on the shared server: not set.
- **Privileges**: the bind user is the shared postgres's superuser (`POSTGRES_USER`), as for
  every dependent today: GitLab connects as it. GitLab's docs want a `gitlab` user owning the
  database; per-dependent roles would be a change to postgres's bind, for all of them.
- **Valkey**: supported as GitLab's Redis, generally available since GitLab 19.0 (beta in 18.9;
  <https://docs.gitlab.com/administration/redis/standalone/>): minimum and recommended 7.2,
  standalone (no Cluster). The shared valkey is 9 (9.1 when checked): above the version GitLab
  names and tests, a Redis-compatible server; the risk is a 9.x behaviour change GitLab has not
  met, which the Sapphire run is the first test of. GitLab uses its own logical db
  (`gitlab_rails['redis_database']` from `PCM_VALKEY_DATABASE`; omnibus puts it in every
  component's Redis URL, Workhorse's too), which GitLab's docs do not discuss either way. The
  shared valkey's `noeviction` is what Sidekiq needs.
- **Monitoring**: GitLab's bundled Prometheus, Alertmanager and exporters are off (the memory
  profile); nothing is sent to `telemetry`.
- **Ingress**: the bundled nginx stays: it is GitLab's own front for Workhorse and Puma, plain
  HTTP on the host port, with its Let's Encrypt off. Routing through traefik
  (`x-pcm.ingress`) is not declared yet (below, "HTTPS").

The data in the shared postgres is GitLab's like the rest: `pcm remove gitlab` drops the
`gitlab` database (postgres's unbind) with the volumes.

## Where it fits

`memory: 3g` is its limit: GitLab's memory-constrained profile (its guide: 2.5 GB RAM + 1 GB
swap, 2 GB the floor, measured ~1.7 GiB in use) without the PostgreSQL and Redis that profile
counted, plus headroom since a container limit has no swap of its own (container.yml has the
arithmetic). The database's and Redis's memory is now the shared postgres's and valkey's, which
have no `memory:` limit. GitLab's requirements page asks 8 GB minimum and 16 GB for a single
node serving real users: raise `memory:` and the profile together for that.

It fits a 32 GB amd64 host, or Sapphire. On a Mac whose podman machine has 4 GiB: pcm resizes
the machine to the sum plus `PCM_MACHINE_HEADROOM` when nothing runs, and refuses when something
does; give the machine room first (`pcm machine resize 8g`). The image is published for amd64
and arm64; it is about 1.5 GB to pull, 3-4 GB unpacked.

## Run

```sh
pcm up gitlab                          # starts postgres and valkey if needed; first boot:
                                       # reconfigure + schema load, 5-10 minutes
pcm ps                                 # STATUS reaches (healthy)
pcm logs gitlab                        # or: podman compose --pcm logs -f gitlab
pcm down gitlab
```

`pcm up` waits for the healthcheck, whose `start_period` is 10 minutes for the first boot. It
passes only when GitLab answers (`gitlab-healthcheck`, `/-/health`) and this release's database
migrations have finished: omnibus records a finished `db:migrate` in
`/var/opt/gitlab/gitlab-rails/upgrade-status/db-migrate-<connection digest>-<revision>`
(content `0`), and the check looks for the file of the image's `REVISION`. That file is an
omnibus internal (its `RailsMigrationHelper`); if a release moves it, the check never passes and
says so (`pcm ps`: unhealthy), not silently.

## First login

Web UI: <http://localhost:8929> (`GITLAB_HTTP_PORT`). Sign in as `root` with
`GITLAB_ROOT_PASSWORD`, which GitLab reads on the first start only (an empty database). Set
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

Before each, check the release's PostgreSQL and Redis/Valkey requirements against the shared
ones (above): the shared postgres's major moves for every dependent at once, not with GitLab.
When a GitLab release needs a newer PostgreSQL major than the shared one, upgrade the shared
one (pg_upgrade, for all its databases) before GitLab, not a PostgreSQL of GitLab's own.

## Backups

Two places: the `gitlab` database in the shared postgres, and three directories under
`$PCM_VOLUMES_HOME/gitlab/`: `config` (gitlab.rb and `gitlab-secrets.json`), `logs`, `data`
(repositories, uploads, CI artifacts). GitLab's backup, `gitlab-backup`, dumps the database
over the same connection (with the image's own `pg_dump`, which must be the server's major or
newer: check on the first run) and leaves out the config:

```sh
pcm exec gitlab -- gitlab-backup create             # -> data/backups/<ts>_gitlab_backup.tar
cp -a "$PCM_VOLUMES_HOME/gitlab/config" <safe place>  # gitlab-secrets.json: without it a restore
                                                      # loses CI variables and 2FA
```

Restore takes the same GitLab version (`gitlab-backup restore BACKUP=<ts>`, then the config
back). `pcm snapshot create gitlab` copies the volumes only, not the database: it is no backup
on its own now; pair it with `podman exec postgres_postgres_1 pg_dump -U postgres -Fc gitlab`.

## Gotchas

- No `:U` on the volumes: omnibus runs as root in the container and chowns its trees to its own
  users (git, gitlab-www...) on each reconfigure; `:U` would chown everything back to the
  container's root on each start, and reconfigure would chown it again.
- Valkey's and postgres's hosts are their container names (`valkey_valkey_1`,
  `postgres_postgres_1`). An underscore is legal for Ruby's URI (RFC 3986), libpq and Go's
  net/url, so GitLab takes them as they are (penpot's JVM did not; anfs-0hny). If a component
  rejects one, use the `valkey`/`postgres` compose alias as penpot does.
- Reconfigure reads the `PCM_*` values from the container's environment, so a `pcm exec gitlab --
  gitlab-ctl reconfigure` has them; after the shared postgres's password changes, `pcm up gitlab`
  (a new container), not a reconfigure.
