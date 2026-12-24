# authentik

Self-hosted identity provider — SSO via OAuth2 / OIDC / SAML, plus user and
application management. In a dev environment it stands in for whatever IdP your
app will authenticate against in production, so you can build and test real
OIDC/SAML flows locally. On a site it is the tenant IdP (anfs-g0fl): the same resource, with
the host's secrets, a Base URL and the site's sign-in policy (MFA required).

The stack is the authentik `server` + `worker`, using the shared pcm postgres
(declared in `x-pcm.depends_on`). authentik 2025.10+ needs no Redis. Images, ports,
data and env names: `pcm show authentik`.

## Shared services

Checked 2026-12-18 against authentik's docs (pinned 2026.11.1):

- **PostgreSQL**: 14 to 18 (<https://docs.goauthentik.io/install-config/configuration/>); the
  shared 18: supported. The database must be `UTF8` (2026.11 deprecates other encodings; the
  shared postgres's is). authentik connects as the `authentik` role, which owns its database
  (postgres's bind); no extension asked for.
- **Valkey**: none: authentik needs no Redis since 2025.10.

## Run

```sh
pcm up authentik                      # starts postgres if needed, creates the db
pcm down authentik                    # stop (postgres keeps running)
pcm logs authentik -f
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
wizard. The password is the host's (below, "Secrets"); on a dev host it is generated:
`pcm exec -s server authentik -- printenv AUTHENTIK_BOOTSTRAP_PASSWORD` prints it. Both are
read only on that first start: afterwards change the password in authentik.

The database lives in the shared postgres, not under this resource's data dir, so
an `authentik` database that already existed keeps its admin (bootstrap is skipped).
If that admin has no password (the wizard was never finished), set one with
`pcm exec -s worker authentik -- ak changepassword akadmin`.

## Register an application (OIDC)

### From a dependent: the bind hook

A resource that depends on authentik gets an OAuth2/OpenID client registered on
`pcm up`, and it is removed again on `pcm remove`:

```yaml
x-pcm:
  depends_on:
    authentik:
      slug: shop                        # required: app slug and client_id
      redirect: http://localhost:3000/auth/callback   # strict; this or redirect_regex
      # redirect_regex: http://[a-z0-9-]+\.localhost:3000/auth/callback
      name: Shop                        # optional, default: slug
      # client_type: confidential       # default public; confidential: a client secret
      # host: 172.31.16.185             # default localhost: the host in ISSUER
```

| Setting | |
|---|---|
| `slug` | Required. Application slug and OIDC `client_id`; a DNS label (`[a-z0-9][a-z0-9-]*`) |
| `redirect` | Strict-match redirect URI(s): repeat `redirect=` as args, or give a comma-separated list (the only form a YAML map can hold) |
| `redirect_regex` | Regex redirect URI(s) (`matching_mode: regex`), e.g. one for every tenant subdomain: `http://[a-z0-9-]+\.localhost:3000/auth/callback` (escape the dots). Repeat `redirect_regex=` for several; it is never split on commas. Must start with `http://` or `https://` (after an optional `^`), no whitespace, quotes or control characters. **Anchored by the hook**: stored as `^(?:<pattern>)$` unless it already starts with `^` and ends with `$` (authentik `fullmatch`es anyway). At least one `redirect` or `redirect_regex` is required; both combine |
| `name` | Display name, default the slug |
| `client_type` | `public` (default: PKCE, no secret) or `confidential` (a server-side app such as the tenant console: a client secret, and PKCE when the app sends it). The secret is generated on the first confidential bind (512 random bits, hex) and kept in the client's blueprint, so every later bind, cnfs's directory-only one included, prints the same; a bind back to `public` drops it, and a later confidential bind makes a new one. Needs a redirect (a client bind) |
| `host` | The host name or IPv4 address in the printed `ISSUER` (default: the issuer is `AUTHENTIK_WEB__BASE_URL`'s, `http://localhost:9000` on a dev host). Set it to the server's address when the browser is on another machine; the redirect URIs must say the same host |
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
| `ISSUER` | `<AUTHENTIK_WEB__BASE_URL>/application/o/<slug>/`; with `host=`, `http://<host>:${AUTHENTIK_HTTP_PORT}/application/o/<slug>/` |
| `CLIENT_ID` | `<slug>` |
| `CLIENT_TYPE` | `public` or `confidential` |
| `CLIENT_SECRET` | The client secret (confidential only). A secret: `pcm bind` logs only key names; keep it out of logs and git |

The issuer is the Base URL's (`AUTHENTIK_WEB__BASE_URL`: `http://localhost:9000` on a dev host,
the site's on a site) unless `host=` says otherwise. authentik derives the issuer (in
discovery and in the tokens' `iss`) from the request's `Host`, on 2026.11 too (the Base URL
does not fix it: checked 2026-12-18, discovery on `127.0.0.1` says `http://127.0.0.1:9000/...`), so the browser (authorize)
and the app's back channel (discovery, token, JWKS) must reach authentik on the same
host, the one in `ISSUER`. For a browser on another machine, give the server's address:
`host=172.31.16.185` and redirect URIs on `http://172.31.16.185:<port>/...` (and
`AUTHENTIK_LISTEN` set to an address that machine reaches: the ports bind 127.0.0.1 by default); discovery
at that host then says `"issuer": "http://172.31.16.185:9000/application/o/<slug>/"`.

An app that isn't a pcm resource calls the same hooks through pcm:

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
defines a public or confidential OAuth2/OpenID provider (`client_id` = slug, the
confidential one's `client_secret`, strict and regex redirect URIs,
the built-in self-signed signing key, the implicit-consent authorization flow, the
default invalidation flow, the openid/email/profile scopes, grant types
`authorization_code` and `refresh_token`) and the application bound to it. It is
labelled `instantiate: "false"`, so the worker's file discovery leaves it alone and
only the hooks apply it. Applying is idempotent; every `pcm up` re-applies it, which
also puts back anything edited in the UI. `unbind` rewrites the file with
`state: absent`, applies it, checks the app and provider are gone, then deletes it. **Users stay:** `unbind` removes the
application and its provider only; the users and groups `bind` seeded are site data and are
kept (it says so: `unbind: user ada@example.test kept`, for each `user=` it is given). Remove a
user in authentik (Directory > Users, or the API).

Users, passwords and groups are not in the blueprint: a blueprint sets a user's groups (removing
the others) and re-hashes the password on every apply, so it is neither additive nor a no-op.
`bind` sets them through `ak shell` (authentik's Django models), in one transaction: a user found
by username, else by its one user with that email, else created; a password set only when
`check_password` says it differs (on 2026.11 a password is a `PasswordDevice`; before, a field
of the user: the hook does either); a group `get_or_create`d and the missing members added.
Re-running changes nothing. The blueprint holds a confidential client's secret: it is in
`${PCM_VOLUMES_HOME}/authentik/blueprints/`, this machine's pcm data. The hooks reach that directory
through [`volume.sh`](./volume.sh): with rootless podman on Linux, `:U` gives it to the container's
user, a subuid on the host (uid 1000 inside is 100999 outside), so the host user cannot create a
file there; they read and write it through `podman unshare` (as postgres's `upgrade` and pcm's
`remove` do), and give the file the directory's owner and mode 0600. On macOS (podman machine)
the volume is the user's: plain commands, 0644. Tests (podman stubbed,
nothing started): `bats containers/authentik/tests/bind.bats </dev/null`.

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
`.env` is shipped.

| Setting | Dev default | On a site |
|---|---|---|
| `AUTHENTIK_WEB__BASE_URL` | `http://localhost:${AUTHENTIK_HTTP_PORT}` | `https://id.<provider domain>` |
| `AUTHENTIK_LISTEN` | `127.0.0.1` (this machine only) | the address its proxy reaches; never `0.0.0.0` on a public interface |
| `AUTHENTIK_MFA` | `off` | `required` |
| `AUTHENTIK_SECRET_KEY`, `AUTHENTIK_BOOTSTRAP_PASSWORD` | generated (below) | set by cim |

**Base URL.** 2026.11 refuses to start without one. authentik copies it into the Base URL system
setting on a start when that setting is empty, and never over it: once set, change it in
System > Settings or the API, not here. Scheme and host only, no path.

### Secrets

`AUTHENTIK_SECRET_KEY` and `AUTHENTIK_BOOTSTRAP_PASSWORD` are `@sensitive` in the schema, and the
resource names no vault (anfs-g0fl: CNFS and LGAT run it with no OpenBao). Where they come from
is the host's:

- **A site:** cim sets them (`local.env`, or the environment pcm runs in, from fnox with OpenBao
  behind it). A value set there wins, and nothing is generated.
- **A dev host:** with none set, the schema runs `./secret <NAME>` (`exec(...)`), which makes
  each on first use (hex from `/dev/urandom`) and records it in
  `$PCM_STATE_HOME/containers/authentik/state.env` (`~/.local/state/pcm/...`, mode 0600 in a 0700
  directory), the file pcm records a service's state in (postgres's role passwords are in its
  own). pcm exports it on every later run; `pcm remove authentik` deletes it with the database.
  Any pcm command that resolves the schema (`validate installed` too; `validate container` is static and runs nothing) makes them if they are missing.

Changing the secret key signs everyone out; changing the bootstrap password later changes only
the default password `bind` gives the users it seeds (`user=`), not akadmin's.

**An install from before 0.8.0** ran with fixed dev values (`dev-insecure-change-me`,
`dev-insecure-akadmin`). It gets generated ones on its next start (sessions end; seeded users get
the new password on their next seed; akadmin keeps its own) unless its `local.env` keeps the old:
`AUTHENTIK_SECRET_KEY=dev-insecure-change-me` and `AUTHENTIK_BOOTSTRAP_PASSWORD=dev-insecure-akadmin`.

### Policy: MFA and enrollment

The worker applies [`blueprints/`](./blueprints) (mounted at `/blueprints/pcm/`) on every start,
and again when a file changes; `pcm up authentik` after a change to `AUTHENTIK_MFA` recreates it.

- **MFA** (`AUTHENTIK_MFA`, `mfa-off.yaml` or `mfa-required.yaml`): the authenticator-validation
  stage of the default authentication flow (`default-authentication-mfa-validation`) and of the
  enrollment flow (`pcm-enrollment-mfa`). `off` is authentik's own default: a user with a device
  is asked for it, one without is let in. `required`: TOTP or WebAuthn (or a static recovery code)
  at every sign-in, and a user with neither sets one up before the flow finishes, at sign-in and
  at enrollment. A tenant's own rule (stricter, passkeys only) is a later group policy (ctm).
- **Enrollment is by invitation only** (`enrollment.yaml`), on every host: the one enrollment
  flow, `pcm-enrollment`, starts with an invitation stage that denies the flow without a valid
  invitation, and no identification stage links to it, so there is no open sign-up. An
  invitation for it (ctm's, or Directory > Invitations) is the link
  `<base URL>/if/flow/pcm-enrollment/?itoken=<invitation>`; its `fixed_data` prefills the form
  (username, name, email, password).

Checked through the API (2026-12-18, 2026.11.1): with `off` the stage says
`not_configured_action: skip`, and a password sign-in goes straight to the redirect; with
`required` it says `configure` with the TOTP and WebAuthn setup stages, and the same sign-in stops
at `ak-stage-authenticator-validate`. `pcm-enrollment` without an invitation:
`ak-stage-access-denied`; with one: the prompt stage, its email prefilled.

### Upgrades

authentik supports its latest two lines (2026.8.x and 2026.11.x, its SECURITY.md) and ships a
line about every quarter, with patches every few weeks: stay on a supported line, at its latest
patch, with `pcm upgrade -n authentik` and `pcm upgrade authentik`. authentik migrates its own
database on start, so there is no `upgrade` hook. It does not support skipping a line
(<https://docs.goauthentik.io/install-config/upgrade/>): `upgrade_check` refuses a step of more
than one line (more than three months between `year.month` versions), so `pcm upgrade -n` says
so before anything stops.

**An install on 2026.5.x (0.7.x of this resource)** must step through the lines, each at its
latest patch, before it runs this resource's 2026.11.1. Before the first `pcm up` with 0.8.0,
pin its tag and step:

```sh
echo AUTHENTIK_TAG=2026.5.3 >> ~/.config/pcm/containers/authentik/local.env
pcm upgrade --to 2026.5.10 authentik
pcm upgrade --to 2026.8.7 authentik
pcm upgrade --to 2026.11.1 authentik     # then drop the AUTHENTIK_TAG line
```

Read each line's release notes first (`https://docs.goauthentik.io/releases/<line>/`).

### Outposts

The **embedded outpost** (proxy and LDAP providers, e.g. traefik forward-auth) runs inside the
`server` container on ports 9000/9443: it needs no container socket and no root, and works as
this resource is. What is off here is authentik deploying **managed outposts** as separate
containers, which needs the container socket in the worker (and root). To enable that, add
`${PCM_PODMAN_SOCKET}` to `x-pcm.allow_mounts`, mount it at `/var/run/docker.sock` on the worker,
set `user: root` there, and declare `PCM_PODMAN_SOCKET` (`@required`) in the schema, as `dockge`
does. Outposts must run the same version as authentik.

## Tests

`bats containers/authentik/tests/*.bats </dev/null`: `bind.bats` (podman stubbed) and
`secret.bats` (`./secret` in a temp state dir, `./upgrade_check`).
