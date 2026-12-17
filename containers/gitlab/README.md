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
  `postgres:18-alpine`: supported. Its bind makes the `gitlab` database and the `gitlab` role
  owning it (`database: gitlab`) and GitLab's connection comes from `PCM_POSTGRES_HOST/PORT/USER/PASSWORD/
  DATABASE` (`gitlab_rails['db_*']`, read through `ENV` in the omnibus config).
- **Extensions**: GitLab requires `amcheck` (since 18.4), `btree_gist`, `pg_trgm` and `plpgsql`
  in its database, and creating one takes a superuser. The alpine image ships the contrib
  extensions (`amcheck`, `btree_gist`, `pg_trgm`, `pg_stat_statements` are in it; `pg_trgm` and
  `btree_gist` are trusted, `amcheck` is not); `plpgsql` is in every database. The shared
  postgres's bind creates the three at every `up` (`extensions: pg_trgm,btree_gist,amcheck`,
  its `extensions=` setting, `CREATE EXTENSION IF NOT EXISTS` as the superuser, `amcheck`'s
  functions granted to the role), so GitLab needs no privilege for them; GitLab's schema creates `btree_gist` and `pg_trgm` itself too,
  `amcheck` it does not. `pg_stat_statements` (recommended, not required) needs
  `shared_preload_libraries` on the shared server: not set.
- **Privileges**: GitLab connects as the `gitlab` role, which owns its database and is no
  superuser, as GitLab's docs want (the person, 2026-12-17: a role per database, for every
  dependent).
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
- **Ingress**: the web goes through the pcm proxy (`x-pcm.ingress`, stack's traefik), which
  `pcm up gitlab` starts first; no host port for HTTP. The bundled nginx stays as GitLab's own
  front for Workhorse and Puma, plain HTTP on 80 in the container, its Let's Encrypt off. Git
  over SSH is not HTTP: it stays a host port, 2222 (the person, 2026-12-17: option B of
  anfs-tt0e; a traefik TCP entrypoint for SSH was not chosen).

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

Web UI: <http://gitlab.localhost:8088>, through the proxy (traefik's `PROXY_HTTP_PORT`, 8088;
the host from `GITLAB_HOSTS`, `gitlab.localhost` when empty). Sign in as `root` with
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

Git over SSH: port 2222 (`GITLAB_SSH_PORT`), published on the host, and GitLab's clone URLs
say so, on `GITLAB_EXTERNAL_URL`'s host:

```sh
git clone ssh://git@gitlab.localhost:2222/<group>/<project>.git
git clone http://gitlab.localhost:8088/<group>/<project>.git
```

Git and ssh must resolve `gitlab.localhost`. On macOS the system resolver answers any
`*.localhost` with the loopback (`getaddrinfo`, so ssh and git do too: checked on macOS 27,
`::1` then `127.0.0.1`; ssh falls back to the second when the first refuses); browsers and curl
resolve it themselves. On Linux, systemd-resolved and nss-myhostname answer it too; with
neither (a plain glibc `/etc/hosts`), add `127.0.0.1 gitlab.localhost` to `/etc/hosts`.

## On a server

`*.localhost` is this machine's alone. For other machines: `GITLAB_HOSTS` a name they resolve
(`gitlab.sapphire.lan`: a DNS record, at a cim site its dnsmasq's host records, or their
`/etc/hosts`), and traefik's `PROXY_BIND=0.0.0.0` (its `local.env`; it binds 127.0.0.1 by
default). `GITLAB_EXTERNAL_URL` follows the proxy's URL for the first host; GitLab writes it
into every link, clone URL and email, and SSH clone URLs take its host with port 2222.
Changing it later takes `pcm up gitlab` (omnibus reconfigures on start). Remote access
(a Cloudflare tunnel, tailscale serve) is later.

## HTTPS

Omnibus' own Let's Encrypt is off and nginx serves plain HTTP on 80 in the container, behind
the proxy. GitLab trusts the proxy's `X-Forwarded-For` from the private ranges the shared
network is in (`gitlab_rails['trusted_proxies']`, nginx's `real_ip_*`), so its logs and rate
limits see the client, and `X-Forwarded-Proto` follows `GITLAB_EXTERNAL_URL`'s scheme. TLS ends
at traefik when it serves the host on its `websecure` entrypoint: set
`GITLAB_EXTERNAL_URL=https://...` then; nginx keeps listening on 80. Traefik's labels hook
routes the `web` entrypoint only today.

## Settings

Omnibus settings live in compose.yml's `GITLAB_OMNIBUS_CONFIG`, evaluated on every start after
`/etc/gitlab/gitlab.rb` (which the image writes once; edits there work too but are not in git).
Tunables in `.env.schema`: `GITLAB_PUMA_WORKERS` (0 is single mode), `GITLAB_SIDEKIQ_CONCURRENCY`,
and `GITLAB_EXTRA_CONFIG` for more gitlab.rb lines, e.g. the container registry:

```sh
GITLAB_EXTRA_CONFIG="registry_external_url 'http://gitlab.localhost:5050'"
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
