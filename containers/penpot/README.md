# Penpot

The open-source design canvas (MPL-2.0), self-hosted for one person: the design system's home and
the canvas mockups are drawn on, read and written by agents through Penpot's MCP server
(anfs-1fws's decisions; anfs-kc4b). It runs on Sapphire and is reached over the tailnet; mockups
are reviewed on the phone through Penpot's share links. Images, port, data and env names:
`pcm show penpot`.

Built from Penpot's own `docker/images/docker-compose.yaml` at 2.20.0: the frontend (nginx, the one
port), the backend (JVM), the exporter (headless Chromium, for PNG/PDF exports) and the MCP server.
Not taken from it:

- **Their postgres and valkey**: the shared pcm `postgres` (17; theirs pins 15, and 2.20's
  migrations run clean on 17) and `valkey` (9; theirs 8.1; Penpot uses it for pub/sub and short-lived
  keys, nothing version-bound) through `x-pcm.depends_on`. bind makes the `penpot` database and a
  Valkey db of its own.
- **mailpit and SMTP**: no mail. Registration is off and email verification is not needed, so
  nothing waits on an email (below).
- **admin-console**: not needed for one person (`disable-admin-console`); the CLI does accounts.
- **Telemetry**: off (`PENPOT_TELEMETRY_ENABLED=false`, no `enable-telemetry` flag).

## Shared services

Checked 2026-12-17 against Penpot's docs (pinned 2.20.0):

- **PostgreSQL**: 15 and above recommended, no maximum stated
  (<https://help.penpot.app/technical-guide/configuration/>; its compose file pins
  `postgres:15`, which is not a requirement); the shared 18: unstated, not forbidden. Penpot
  connects as the `penpot` role, which owns its database (postgres's bind); its migrations
  create no extension (`gen_random_uuid()` is core).
- **Valkey**: no version stated (its compose file runs `valkey/valkey:8.1`); the shared 9.

## Run

```sh
pcm up penpot             # starts postgres and valkey if needed; the first pull is ~4 GB
pcm logs penpot -s penpot-backend -f
pcm down penpot           # data stays (pcm's volumes and the penpot database)
pcm remove penpot         # deletes the assets, the secret key and the penpot database
```

The frontend is <http://localhost:9001> (`PENPOT_PORT`, on 127.0.0.1 only). The backend takes about a
minute after `up` (migrations, then the JVM); until then the API answers 502.

## The first account

Registration is off (`disable-registration`). Make the account with Penpot's CLI, in the backend
container; it asks for the name, email and password:

```sh
podman exec -it penpot_penpot-backend_1 python3 manage.py create-profile --skip-tutorial --skip-walkthrough
```

More people later: invite them from a team (with `disable-email-verification` an invited account
joins at once, no email sent), or the same command. To open sign-up instead, put
`PENPOT_FLAGS=enable-registration enable-login-with-password disable-email-verification enable-prepl-server enable-mcp disable-admin-console`
in `local.env`: anyone who can reach the URL can then register.

## On the tailnet

Penpot builds its links (share links, the exporter's, the MCP's) from `PENPOT_PUBLIC_URI`, so it
must be the URL people open. On Sapphire it is behind `tailscale serve` on its own HTTPS port, 8444
(the ui has 443; 8443 is mbp2's VM ui, anfs-c0gi):

```sh
# this machine's tailnet name into penpot's settings (local.env: read, never sourced)
mkdir -p ~/.config/pcm/containers/penpot
printf 'PENPOT_PUBLIC_URI=https://%s:8444\n' "$(tailscale status --json | jq -r '.Self.DNSName | rtrimstr(".")')" \
  >> ~/.config/pcm/containers/penpot/local.env
pcm up penpot
# the person runs (tailnet only; never funnel):
tailscale serve --bg --https=8444 http://127.0.0.1:9001
```

Undo: `tailscale serve --https=8444 off`. `tsm serve list` shows it. Over https the session cookies
stay Secure (the default); plain http works only on localhost.

Share links: in a file, Share › Get link; open it on the phone (on the tailnet) to view the
prototype without signing in.

## MCP

Penpot's MCP server is at `<PENPOT_PUBLIC_URI>/mcp/stream` (`enable-mcp`; the help page:
<https://help.penpot.app/mcp/>). It needs a signed-in account; see that page for connecting Claude
Code to it.

## Secrets

`PENPOT_SECRET_KEY` (every session, invitation and exporter key derives from it) is made on first
use by `./secret-key`, which `.env.schema` runs (`exec('./secret-key')`): 512 random bits in
`$PCM_VOLUMES_HOME/penpot/secret-key`, mode 0600, never in git or a log. Any pcm command that
resolves the schema (`validate installed` too; `validate container` runs nothing) makes it if it is missing. It survives `pcm down`; `pcm remove`
deletes it with the data. Moving an install: copy the file, or set the key through fnox.

The database password is the shared postgres's (`PCM_POSTGRES_PASSWORD`, from its bind).

## Memory

`memory: 6g`. Penpot's docs ask for 4 GiB at least (1–2 CPUs); the smoke run on 2026-12-16 used
about 3 GB idle (backend 1.8 GB, exporter's Chromium 1.1 GB), so 6g leaves room for big files and
exports. The backend's heap is half its limit (`PENPOT_BACKEND_JVM_OPTS`).

## Backup

Two things: the database and the assets.

```sh
podman exec postgres_postgres_1 pg_dump -U postgres -Fc penpot > penpot-$(date +%F).dump
tar -C ~/.local/share/pcm/volumes/penpot -czf penpot-assets-$(date +%F).tgz assets secret-key
```

Restore: `pcm up penpot`, `pcm down penpot`, then `pg_restore -U postgres -d penpot --clean` from
the dump (piped into `podman exec -i postgres_postgres_1`), unpack the tarball back, `pcm up
penpot`. A file can also be exported from Penpot (`.penpot`, a ZIP of JSON).

## Things to know

- **Valkey's host**: the backend and exporter use `PCM_VALKEY_URL`, whose host is `valkey`, the
  service's name on the shared network (the container name has underscores, which the JVM's URI
  parser rejects; anfs-0hny). `pcm up penpot` binds again, so a Penpot started before that
  change takes the new host on its next `up`.
- **Upgrading**: set `PENPOT_TAG` (all four images move together; read the release notes for
  migrations first) and `pcm up penpot`. Never `latest`.
