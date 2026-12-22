# GlitchTip

Self-hosted, Sentry-compatible error tracking. Point your app's Sentry SDK at a
GlitchTip DSN and exceptions land here instead of (or alongside) hosted Sentry.

In a dev environment this gives you a local error inbox. The stack is GlitchTip,
using the shared pcm postgres and valkey (declared in `x-pcm.depends_on`). Image,
port, data and env names: `pcm show glitchtip`.

## Shared services

Checked 2026-12-17 against GlitchTip's docs (pinned 6):

- **PostgreSQL**: 14 and above (<https://glitchtip.com/documentation/install>; its compose
  sample runs `postgres:18`); the shared 18: supported. GlitchTip connects as the `glitchtip`
  role, which owns its database (postgres's bind); its docs say the migrating role needs no
  superuser.
- **Valkey**: 7 and above (optional; its compose sample runs `valkey/valkey:9`); the shared 9:
  supported.

## Run

```sh
pcm up glitchtip                      # starts postgres + valkey if needed, creates the db
pcm down glitchtip                    # stop (postgres and valkey keep running)
podman compose --pcm logs -f glitchtip
```

`pcm up` starts postgres if it isn't running, waits for it to be healthy, creates
the `glitchtip` database and passes the connection string in as
`PCM_POSTGRES_URL`. Plain `podman compose up` in this directory has neither the
database URL nor the defaults from `.env.schema`, so use pcm (or `--pcm`).

Web UI: <http://localhost:8000> (`GLITCHTIP_PORT`), published on 127.0.0.1 only
(`GLITCHTIP_LISTEN`; `0.0.0.0` for apps on other machines). Log in as the admin
(`GLITCHTIP_ADMIN_EMAIL` / `GLITCHTIP_ADMIN_PASSWORD`, below), which the bind hook
creates; sign-up is off (`GLITCHTIP_ENABLE_USER_REGISTRATION=False`): the admin invites
anyone else.

## Getting a DSN

The `bind` hook sets GlitchTip up for a consumer and prints its DSN, through
the Django ORM in the web container. pcm runs it once `web` is healthy.

A pcm resource declares it:

```yaml
x-pcm:
  depends_on:
    glitchtip:
      project: shop          # required
      # org: dev             # default dev
      # platform: ruby-rails # default ruby-rails (GlitchTip's platform name)
```

and gets `PCM_GLITCHTIP_DSN` and the other keys below. A host-run app, such as a
Rails app using sentry-rails, asks pcm directly:

```sh
pcm bind --as partitia/shop glitchtip project=shop    # KEY=VALUE on stdout
pcm unbind --as partitia/shop glitchtip project=shop  # when it's gone
```

| Arg | Default | |
|-----|---------|-|
| `project` | (required) | project slug, `^[a-z0-9][a-z0-9-]*$` |
| `org` | `dev` | organization slug, same pattern |
| `platform` | `ruby-rails` | project platform, same pattern |
| `token` | | `read`: also a read-only API token of the admin's (project, team, event, org, member read scopes), labelled `pcm <dependent> read`, printed as `API_TOKEN`: for GlitchTip's API, its MCP server, a Sentry-API client |
| `webhook` | | an http(s) URL, or `anfsd`: also the project's alert "pcm <dependent>: new issue" posting GlitchTip's webhook (with the issue's `trace_id` tag) there, printed as `ALERT`. `anfsd` is this machine's receiver, looked up with `anfsd hooks url glitchtip` (its token never on a command line): each new issue becomes an `error.created` event on the bus |

It get-or-creates the admin superuser (an existing user's password is never
reset), the org with the admin as owner, a team named after the org (GlitchTip's UI
shows projects to their teams' members), the project on that team, and its client
key. Re-running changes nothing and prints the same values:

| Key | Value |
|-----|-------|
| `DSN` | `http://<key>@localhost:<GLITCHTIP_PORT>/<project id>`, for an app on the host. The UI shows the same one (`GLITCHTIP_DOMAIN` follows `GLITCHTIP_PORT`). |
| `INTERNAL_DSN` | the same key at `http://<web container>:8000/<project id>`, for a pcm container on the shared network |
| `CONTAINER_DSN` | the same key at `http://host.containers.internal:<GLITCHTIP_PORT>/<project id>`, for a container that does not depend on glitchtip (not on the shared network), through the published port: the anfs ui's `ANFS_UI_SENTRY_DSN` |
| `ORG`, `PROJECT` | the slugs |
| `URL` | the project's issues page, `http://localhost:<port>/<org>/issues?project=<id>` |

The DSN is a credential: the hooks never log it. `unbind` (run by
`pcm remove <dependent>`, or `pcm unbind`) deletes the project with its
events. It never deletes the org, team or admin: GlitchTip records nothing about who
created an org, so it can't tell an org the hook made from one in use.

GlitchTip reserves some slugs (`admin`, `api`, `issues`, ... for orgs, `new` for
projects); bind fails on those rather than renaming.

By hand instead: log in, create an organization and a project, and copy the DSN
from the project's settings. That DSN is the `DSN` above.

## MCP

GlitchTip's own MCP server is on (`GLITCHTIP_ENABLE_MCP`), at `http://localhost:<port>/mcp`
(streamable HTTP; issues, events, traces). Every call needs a token: `./mcp-headers --as <dependent>
project=<slug> [org=<slug>]` prints `{"Authorization": "Bearer <token>"}` with bind's `token=read`
token, for a harness's header helper (a space's `mcp:`, wsm). Read only: `update_issue` answers
"Token lacks required scope".

## Configuration

The defaults in [`.env.schema`](./.env.schema) need nothing beyond pcm's postgres
on first run.

To override, put the lines in `~/.config/pcm/containers/glitchtip/local.env`; no
`.env` is shipped. Real secrets belong in fnox: a `fnox.toml` in this directory, with
providers in `../fnox.toml`. pcm resolves the environment first, then `local.env`,
then the schema defaults, and validates the result before starting anything.

## Secrets

`GLITCHTIP_SECRET_KEY` and `GLITCHTIP_ADMIN_PASSWORD` are generated once per machine:
the schema runs `./secret <NAME>`, which makes a random value on first use and records it
in `~/.local/state/pcm/containers/glitchtip/state.env` (mode 0600, in a 0700 directory);
pcm exports that file on every later run. A value in `local.env` or the environment (fnox)
wins, and then nothing is generated. They are never in git and never logged.

The admin password applies when bind first creates the user. An admin that still has the
fixed dev password of the resource before 0.5.0 gets the generated one at the next bind; any
other password is left as it is. To log in, the password is in that `state.env`.

If you move the UI off `localhost`, set `GLITCHTIP_DOMAIN`: the UI then shows DSNs
on that host, while bind's `DSN` stays on `localhost:<GLITCHTIP_PORT>`.
