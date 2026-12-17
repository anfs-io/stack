# authentik

Self-hosted identity provider — SSO via OAuth2 / OIDC / SAML, plus user and
application management. In a dev environment it stands in for whatever IdP your
app will authenticate against in production, so you can build and test real
OIDC/SAML flows locally.

The stack is the authentik `server` + `worker`, using the shared pcm postgres
(declared in `x-pcm.depends_on`). authentik 2025.10+ needs no Redis. Images, ports,
data and env names: `pcm show authentik`.

## Shared services

Checked 2026-12-17 against authentik's docs (pinned 2026.5.3):

- **PostgreSQL**: 14 to 18 (<https://docs.goauthentik.io/install-config/configuration/>); the
  shared 18: supported. authentik connects as the `authentik` role, which owns its database
  (postgres's bind); no extension asked for.
- **Valkey**: none: authentik needs no Redis since 2025.10.

## Run

```sh
pcm up authentik                      # starts postgres if needed, creates the db
pcm down authentik                    # stop (postgres keeps running)
podman compose --pcm logs -f authentik
```

`pcm up` starts postgres if it isn't running, waits for it to be healthy, creates
the `authentik` database and passes the connection details in as
`PCM_POSTGRES_*`. Plain `podman compose up` in this directory has neither those
nor the defaults from `.env.schema`, so use pcm (or `--pcm`).

Web UI: <http://localhost:9000> (HTTPS on <https://localhost:9443>). The first
start runs migrations and takes a minute or two; the `ak healthcheck` checks on
server and worker hold dependents back until it is done.

### Admin login (bootstrap)

On its first start against an empty database authentik creates `akadmin` from
`AUTHENTIK_BOOTSTRAP_PASSWORD` and `AUTHENTIK_BOOTSTRAP_EMAIL`, so there is no setup
wizard. The defaults (`dev-insecure-akadmin`, `akadmin@localhost`) are INSECURE
dev values; override them in `local.env` before the first start for anything shared.
Both are read only on that first start: afterwards change the password in authentik.

The database lives in the shared postgres, not under this definition's data dir, so
an `authentik` database that already existed keeps its admin (bootstrap is skipped).
If that admin has no password (the wizard was never finished), set one with
`pcm exec -s worker authentik -- ak changepassword akadmin`.

## Register an application (OIDC)

### From a dependent: the bind hook

A definition that depends on authentik gets an OAuth2/OpenID client registered on
`pcm up`, and it is removed again on `pcm remove`:

```yaml
x-pcm:
  depends_on:
    authentik:
      slug: shop                        # required: app slug and client_id
      redirect: http://localhost:3000/auth/callback   # strict; this or redirect_regex
      # redirect_regex: http://[a-z0-9-]+\.localhost:3000/auth/callback
      name: Shop                        # optional, default: slug
      # client_type: public             # default; confidential is not supported yet
      # host: 172.31.16.185             # default localhost: the host in ISSUER
```

| Setting | |
|---|---|
| `slug` | Required. Application slug and OIDC `client_id`; a DNS label (`[a-z0-9][a-z0-9-]*`) |
| `redirect` | Strict-match redirect URI(s): repeat `redirect=` as args, or give a comma-separated list (the only form a YAML map can hold) |
| `redirect_regex` | Regex redirect URI(s) (`matching_mode: regex`), e.g. one for every tenant subdomain: `http://[a-z0-9-]+\.localhost:3000/auth/callback` (escape the dots). Repeat `redirect_regex=` for several; it is never split on commas. Must start with `http://` or `https://` (after an optional `^`), no whitespace, quotes or control characters. **Anchored by the hook**: stored as `^(?:<pattern>)$` unless it already starts with `^` and ends with `$` (authentik `fullmatch`es anyway). At least one `redirect` or `redirect_regex` is required; both combine |
| `name` | Display name, default the slug |
| `client_type` | `public` (default: PKCE, no secret). `confidential` fails with "not yet supported" |
| `host` | The host name or IPv4 address in the printed `ISSUER` (default `localhost`). Set it to the server's address when the browser is on another machine; the redirect URIs must say the same host |
| `user` | Users to seed: an email, or a comma-separated list; repeat `user=` for more. Each is created (username and email the address, name its local part) or updated (email, active, password); never deleted, by `bind` or `unbind`. With `user=` the provider's subject is the email (`sub_mode: user_email`), so an iam link (issuer, email) matches; once a client's blueprint has it, later binds without `user=` keep it |
| `password` | The `user=` users' password. Default: the bootstrap one, `AUTHENTIK_BOOTSTRAP_PASSWORD` as the worker has it. Sent to authentik on stdin, never printed or put on a command line; set only where it differs. (It is still in `pcm bind`'s own arguments: prefer the default) |
| `group` | A group, e.g. a tenant; repeat `group=` for more (never split on commas). Created if missing; every `user=` user is added to it, nobody is removed. Groups reach the tokens as the `groups` claim of the `profile` scope (authentik's own mapping: `[g.name for g in request.user.groups.all()]`), in the ID token too (`include_claims_in_id_token`, on by default) |

**Seeding users only.** Without `redirect`/`redirect_regex`, `user=` or `group=` alone is a
directory-only bind, the call `cnfs seed` makes:

```sh
pcm bind authentik --as cnfs/shop slug=shop user=alice@example.test,bob@example.test
pcm bind authentik --as lab/acme slug=shop user=alice@example.test group=acme
```

It seeds the users and groups and leaves the client as it is (its redirects stay), but for
`sub_mode: user_email`, which it adds to the client's blueprint `pcm-<slug>.yaml` and applies,
when that client is bound; with none bound yet it says so and seeds the users only. It prints
no keys.

It prints, and pcm injects as `PCM_AUTHENTIK_<KEY>` (a client bind only):

| Key | Value |
|---|---|
| `ISSUER` | `http://<host>:${AUTHENTIK_HTTP_PORT}/application/o/<slug>/` (`host` default `localhost`) |
| `CLIENT_ID` | `<slug>` |
| `CLIENT_TYPE` | `public` |

The issuer is `localhost` unless `host=` says otherwise: the intended consumer is an
app run on the host (e.g. a Rails dev server). authentik derives the issuer (in
discovery and in the tokens' `iss`) from the request's `Host`, so the browser (authorize)
and the app's back channel (discovery, token, JWKS) must reach authentik on the same
host, the one in `ISSUER`. For a browser on another machine, give the server's address:
`host=172.31.16.185` and redirect URIs on `http://172.31.16.185:<port>/...`; discovery
at that host then says `"issuer": "http://172.31.16.185:9000/application/o/<slug>/"`.

An app that isn't a pcm definition calls the same hooks through pcm:

```sh
pcm bind --as partitia/shop authentik slug=shop \
  redirect=http://localhost:3000/auth/callback redirect=http://127.0.0.1:3000/auth/callback
pcm bind --as partitia/shop authentik slug=shop \
  redirect=http://localhost:3000/auth/callback \
  'redirect_regex=http://[a-z0-9-]+\.localhost:3000/auth/callback'   # every tenant subdomain
pcm bind --json authentik slug=shop redirect=...    # the keys: the {"result":{...}} line
pcm unbind --as partitia/shop authentik slug=shop
```

How it works: `bind` writes the blueprint `pcm-<slug>.yaml` into
`${PCM_VOLUMES_HOME}/authentik/blueprints/` (mounted on the worker at
`/blueprints/custom`) and applies it synchronously with
`podman exec <worker> ak apply_blueprint custom/pcm-<slug>.yaml`. The blueprint
defines a public OAuth2/OpenID provider (`client_id` = slug, strict and regex redirect URIs,
the built-in self-signed signing key, the implicit-consent authorization flow, the
default invalidation flow, the openid/email/profile scopes, grant types
`authorization_code` and `refresh_token`) and the application bound to it. It is
labelled `instantiate: "false"`, so the worker's file discovery leaves it alone and
only the hooks apply it. Applying is idempotent; every `pcm up` re-applies it, which
also puts back anything edited in the UI. `unbind` rewrites the file with
`state: absent`, applies it, checks the app and provider are gone, then deletes it.

Users, passwords and groups are not in the blueprint: a blueprint sets a user's groups (removing
the others) and re-hashes the password on every apply, so it is neither additive nor a no-op.
`bind` sets them through `ak shell` (authentik's Django models), in one transaction: a user found
by username, else by its one user with that email, else created; a password set only when
`check_password` says it differs; a group `get_or_create`d and the missing members added.
Re-running changes nothing. Tests (podman stubbed, nothing started):
`bats containers/authentik/tests/bind.bats </dev/null`.

### By hand

Log in as `akadmin`, open the admin interface and use **Applications →
Applications → Create with wizard**: an **OAuth2/OpenID Provider**, client type
**Public** (PKCE) or **Confidential**, your callback as a strict redirect URI, and
in 2026.x make sure the authorization-code grant type is enabled on the provider.

### Connect your app

authentik publishes standard OIDC discovery per application — point your client's
OIDC library at this one URL and it auto-configures the rest:

```
http://localhost:9000/application/o/<slug>/.well-known/openid-configuration
```

If your client needs endpoints spelled out explicitly:

| Purpose | URL |
|---|---|
| Issuer | `http://localhost:9000/application/o/<slug>/` |
| Authorization | `http://localhost:9000/application/o/authorize/` |
| Token | `http://localhost:9000/application/o/token/` |
| Userinfo | `http://localhost:9000/application/o/userinfo/` |
| JWKS | `http://localhost:9000/application/o/<slug>/jwks/` |
| End session | `http://localhost:9000/application/o/<slug>/end-session/` |

An app running in a container on the shared network (`dev-net`) can't use
`localhost`; the issuer in tokens is whatever host the browser used, so keep the
browser and the app agreeing on one URL.

## Configuration

The defaults in [`.env.schema`](./.env.schema) need nothing beyond pcm's postgres
on first run. To override, put the lines in `~/.config/pcm/containers/authentik/local.env`; no
`.env` is shipped. Real secrets belong in fnox: a `fnox.toml` in this directory, with
providers in `../fnox.toml`.

> **Secrets:** `AUTHENTIK_SECRET_KEY` and `AUTHENTIK_BOOTSTRAP_PASSWORD` ship with
> insecure dev defaults. Set real ones (`openssl rand -hex 32`) before exposing
> authentik beyond localhost.

### Embedded outposts (off)

authentik's worker can manage embedded outposts (proxy/LDAP providers) if it has
the container socket at `/var/run/docker.sock` and runs as root. It is off here;
the core IdP — flows, providers, applications — works fully without it. To enable
it, add `${PCM_PODMAN_SOCKET}` to `x-pcm.allow_mounts`, mount it at
`/var/run/docker.sock` on the worker, set `user: root` there, and declare
`PCM_PODMAN_SOCKET` (`@required`) in the schema — as `dockge` does.
