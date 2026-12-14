# 1password — 1Password plumbing for the tools that use it

**A plumbing package, not one you work with.** It installs and configures the 1Password CLI and
desktop app, and provides what other tools use:

- **vsm's `1password` plugin** (`~/.local/lib/vsm.d/1password/`): how stack/vsm talks to 1Password;
- **the 1Password ssh agent's config** (`~/.ssh/config.d/99-op.conf`, macOS);
- **the ssh hook that forwards a service account token** to a remote host, the one thing fnox
  cannot do on its own, so the `op` CLI there can authenticate;
- **opm**, deprecated: kept only for the scopes it already manages, until vsm's spaces replace it.

For your secrets, use vsm (stack/vsm's README): your accounts, vaults and items, and the fnox
providers they become.

**Renamed from `op`** (0.6.0, 2026-12-14): a package is named after its product. The `op` CLI,
`opm` and its `opm.env` keep their names. On a machine that had `stack/op`, install this first,
then let the old one go: `ppm install -y stack/1password && ppm remove -y stack/op`. In that order
the casks (`1password`, `1password-cli`) stay: a cask is uninstalled on remove only when no other
installed package records or declares it.

**Secrets themselves are fnox's job.** A `fnox.toml` in a project or space
directory declares what that directory needs; fnox resolves it through this same
`op` CLI. There are no per-tool wrapper functions here.

**Setting up your secrets is vsm's** (stack/vsm): `vsm init` finds your 1Password accounts and
makes each a fnox provider, `vsm vault add` declares and makes the vaults your working secrets
live in, and `vsm secret add` writes a secret into your values file (`~/.config/fnox/secrets.toml`,
stack/fnox's README) from an item there, or makes the item first (its value never in argv). This package no longer has
`anfs onboard` steps; onboarding is being redesigned (anfs-dev's `units/onboarding.md`).

## How it works

```
Mac, inside a provisioned directory
  │
  │  ssh vm1
  │    └── ssh.connecting: fnox get OP_SERVICE_ACCOUNT_TOKEN   (env = false:
  │          materialised for the ssh process only, never in your shell)
  │        ssh -o SendEnv=OP_SERVICE_ACCOUNT_TOKEN vm1
  │
  ▼
vm1  (sshd: AcceptEnv OP_SERVICE_ACCOUNT_TOKEN)
  │
  └── fnox reads the same fnox.toml keys and resolves each one with `op`,
      authenticating with the forwarded token
```

Exactly one secret crosses the connection: the service account token. Everything
else is declared identically at both ends and re-resolved on the far side, so
adding a credential never means touching the ssh path.

## Prerequisites

- 1Password desktop app, with **Settings → Developer → Integrate with 1Password
  CLI** enabled. `op whoami` must print an account.
- A 1Password account (any plan, Families included, can have service accounts).
- `jq`, for `opm` (the vsm plugin reads op's JSON with `yq`, which core installs).

## Vault layout

```
Private          service account token items          (you read these; an SA never does)
shared           cross-cutting secrets, e.g. github   (every SA gets read on this)
lgat             one scope's secrets                  (only lgat's SA reads this)
```

1Password **refuses to grant a service account access to Personal or Private**,
so any vault an SA must read has to be a regular shared vault. The token *items*
may live in Private, because you read those with desktop authentication.

Each service account is granted read on its own vault plus the shared vault, so
a single forwarded token covers both a scope's secrets and the cross-cutting
ones without a second token.

## vsm's 1Password plugin

This package ships vsm's `1password` type (stack/vsm: your accounts, vaults and the rules over
them, on any backend), `~/.local/lib/vsm.d/1password/1password.sh`. vsm loads it; you never run it.

| vsm asks | the plugin runs |
| --- | --- |
| the accounts this device knows | `op account list` (`account_uuid`, `url`, `email`) |
| whether an account can have service accounts | `op account get`: every known plan type (`BUSINESS`, `TEAM`, `INDIVIDUAL`, `FAMILY`) can; an unknown one is warned about and taken as cannot (one unlock) |
| an account's vaults | `op vault list \| op vault get -` (names and descriptions) |
| make, stamp a vault | `op vault create <name> --description "anfs: user, dev"`, `op vault edit --description` |
| where working secrets must not be | `Private`, `Personal`, and every vault op types `PERSONAL` or `EVERYONE` (Shared) |
| a reference's vault, item, the rest | `op://<vault>/<item>[/<section>]/<field>[?attribute=…]` |
| a vault's items | `op item list --vault <v> \| op item get -`, straight into `yq`, which keeps each item's id, title, category, `updated_at` and the labels of the fields that hold something: no value is kept or printed |
| make an item | `op item create --vault <v> --format json -`, an `API_CREDENTIAL` whose JSON template (title, the field, its value) is on op's stdin; op's answer is read for the id only |
| move an item | `op item get <id> --vault <from>` (its title), then `op item move <id> --current-vault <from> --destination-vault <to>`: a copy in `<to>` with a new id, the original to Recently Deleted. The new id from op's answer, else `op item get <title> --vault <to>` |
| fnox's provider | `type = "1password"`, `account = "<account uuid>"` |

Every call names the account (`op --account <account uuid>`; `account list` aside) and runs as
you, `env -u OP_SERVICE_ACCOUNT_TOKEN`; nothing secret is an argument. op's JSON is read with `yq`
(no `jq`). The stamp is the vault's
description, since 1Password cannot tag a vault; vsm's `vaults.yml` stays the authority.

## Setting up a scope

**opm is deprecated for your own (user-scope) vaults**: `vsm vault add` makes those. opm stays,
unchanged, for the scopes it already manages (their service accounts and tokens), until vsm's
spaces replace its scope lifecycle; then it goes.

The defaults are opm's settings, documented in `~/.config/opm/opm.env` (shipped); set this
machine's in `~/.config/opm/opm.local.env` (`opm config set NAME=value`), or in the environment,
which wins:

```bash
# ~/.config/opm/opm.local.env
# where token items are saved
OPM_SA_CREDENTIALS_VAULT=Private
# the cross-cutting vault
OPM_SHARED_VAULT=shared
```

```bash

opm create lgat          # vault + service account + token item
cd ~/spaces/lgat
opm link lgat            # writes ./fnox.toml
ssh vm1                           # token forwarded from here
```

`opm` has three input modes, because this is infrequent and
security-sensitive work:

| Mode | Behaviour |
|---|---|
| `--wizard` | walks through each decision and explains the tradeoff |
| `--prompt` | asks only for values not given as flags |
| *(neither)* | strict: a missing value is an error naming the flag |

All three print a plan and confirm before touching 1Password. `--yes` skips the
confirmation, `--dry-run` prints the plan and exits.

| Command | |
|---|---|
| `opm list` | every scope this tool has provisioned |
| `opm create <name>` | vault, service account, token item |
| `opm status <name>` | what exists today: CHECK STATUS DETAIL (present, missing), a row per piece; `--json` |
| `opm rotate <name>` | new account and token, then revoke the old |
| `opm remove <name>` | remove token item, account and vault (`rm`, `destroy`) |
| `opm link <name>` | write `./fnox.toml` for this directory |

`opm` is an anfs tool like `ppm` or `pcm`: options go after the command, `--json` gives
`list` as objects (`scope`, `shared`, `service_account`, `token_item`, `token_vault`,
`provisioned`), `-d` and `anfs log opm` show what it did, and a line used wrongly exits 64.

### Finding what you have provisioned

```
$ opm list
SCOPE   SHARED  SERVICE-ACCOUNT         TOKEN-ITEM       TOKEN-VAULT  PROVISIONED
lgat    shared  lgat-sa-20260922120000  lgat-sa-token    Private      2026-09-22
rws     shared  rws-sa                  rws-sa-token     Private      2026-09-20
```

**1Password cannot tag a vault** — `op vault create` takes only `--description`
and `--icon` — and service accounts are account members, which cannot be tagged
either. Only *items* support tags and server-side tag filtering.

So the token item is the index. Every one this tool writes is tagged
`op-provision` (override with `$OPM_TAG`) plus the scope name, and
carries the scope, shared vault, service account name and provisioning date as
fields. `list` is therefore two calls no matter how many scopes exist:
`op item list --tags` then `op item get -`, which takes the whole list on stdin.

Vaults are stamped with a description instead, so they are recognisable in the
1Password UI, but they are not searchable by it. A scope's own vault is named
after the scope; `TOKEN VAULT` is where that scope's *token item* lives.

You can use the tags directly too:

```bash
op item list --tags op-provision            # every provisioned scope
op item list --tags lgat                    # one scope
op vault list                               # all vaults (no filtering available)
```

An item created by hand, before this convention, still appears in `list` if you
tag it; without the metadata fields the unknown columns show `-` and the scope
is recovered from the item title.

### On rotation and revocation

1Password cannot issue a second token for an existing service account, so a
rotation is necessarily a *new* account. `rotate` creates it and stores its token
over the old item **before** revoking the old account, so a failure midway leaves
you with working credentials rather than none. Any `fnox.toml` pointing at that
item picks up the new token with no config change.

There is no `op service-account delete`; service accounts are account members, so
revocation goes through `op user delete`. If your account does not permit that
from the CLI, `opm` says so and points you at
**my.1password.com → Developer → Service Accounts**. Until you complete it, the
old token still grants read access.

## fnox configuration

Yours, in your values file, `~/.config/fnox/secrets.toml` (stack/fnox's README), on
your account's provider, which vsm generates (`[providers.<account>]`, `type = "1password"`,
`account = "<account uuid>"`); the file has no provider of its own:

```toml
[secrets]
GH_TOKEN = { provider = "personal", value = "op://<vault>/github/token", env = "exec" }
```

Per directory, in `fnox.toml` — written by `opm link`:

```toml
default_provider = "opm"

[providers.opm]
type    = "1password"
account = "<account uuid>"     # vsm's default account; left out when vsm has none
vault   = "lgat"

[secrets]
OP_SERVICE_ACCOUNT_TOKEN = { provider = "opm", value = "op://Private/lgat-sa-token/credential", env = false }
DATABASE_URL             = { provider = "opm", value = "postgres/url", env = "exec" }
```

Both load (the values files through the config stack/fnox generates); the directory file wins
on a key collision. Its provider is `opm`, not an account's name on purpose: a directory's
`[providers.<name>]` replaces the global provider of that name for every secret in its tree,
yours included, so one named `personal` would send your `GH_TOKEN` through a provider pinned to
`vault = "lgat"`. `fnox config-files` shows what applies where, `fnox list --sources` which file
each secret comes from.

Three details matter:

- **Every secret names its provider.** A bare `{ value = "op://..." }`
  resolves through 1Password only while it is the one provider configured. With
  a second one anywhere that applies (a directory's `fnox.toml`, vsm's
  providers), it resolves through neither: fnox warns "not found" and the
  command runs without it. (`fnox list` labels a bare value `stored value` and a
  named one `provider (<name>)`.)
- **`OP_SERVICE_ACCOUNT_TOKEN` belongs in a directory config, never the global
  one.** The ssh handler forwards whatever the current directory resolves; declared
  globally, it would be forwarded from everywhere, including to github.com.
- **`env = false` on the token, `env = "exec"` on the rest.** `env = false`
  keeps the token out of your environment entirely, so nothing started in that
  directory — editor, language server, coding agent — can read it; the handler
  fetches it with `fnox get` for the ssh process alone. `env = "exec"` keeps
  other secrets out of the ambient environment too, and out of fnox's prompt
  hook, which would otherwise fetch them each time you `cd` into the directory.

## Remote hosts

```bash
ppm install 1password fnox ssh
```

`op` comes from mise on Linux, `fnox` from mise everywhere. The package's
`install.sh` writes `/etc/ssh/sshd_config.d/50-ppm-op.conf` with
`AcceptEnv OP_SERVICE_ACCOUNT_TOKEN`, validates with `sshd -t`, reverts if
validation fails, and reloads rather than restarts so the session running it
survives. It only does this on a host where sshd is actually running, so a
workstation that is only ever an ssh client is left alone.

Give the remote the same `fnox.toml` keys — the same file works on both ends,
because fnox authenticates through `op`, which uses the desktop app locally and
the forwarded token remotely.

## Security model

- The token is **never in your environment** (`env = false`) and **never in
  argv**, so it is not visible in `ps` and no sibling process can read it.
- It is carried by the SSH protocol, not interpolated into a remote command.
- **No `SendEnv` in ssh_config** — the handler passes `-o` per invocation, so the
  token is only ever offered to a host you ssh to *from a provisioned directory*.
- Service accounts are read-only and vault-scoped; revoking one stops that
  scope's access everywhere at once.
- Unchanged from before: while a session is live, the token is in the remote
  process environment and readable by that user.

## Files

| | |
|---|---|
| `home/.config/sh/20-tools/op.sh` | `op` and `opm` completions, 1Password's ssh agent on macOS |
| `home/.config/sh/20-tools/op-ssh.sh` | forwards the token: a handler for stack/ssh's `ssh.connecting` event, in bash and zsh |
| `home/.local/bin/opm` | vault and service account lifecycle (deprecated for the user scope: vsm) |
| `home/.local/lib/vsm.d/1password/1password.sh` | vsm's `1password` plugin (one link: `links:` in `package.yml`) |
| `home/.config/opm/opm.env` | opm's settings, each with its default (`OPM_*`) |
| `home/.ssh/config.d/99-op.conf` | `IdentityAgent` → 1Password SSH agent (macOS only: `links:` in `package.yml`) |
| `home/.config/mise/conf.d/op.toml` | installs `op` on Linux (Linux only: `links:` in `package.yml`) |
| `install.sh` | the sshd `AcceptEnv` drop-in |

## Testing

```bash
bats packages/1password/tests/ssh-hook.bats      # the token handler, under bash and zsh
bats packages/1password/tests/opm.bats  # provisioning, stubbed op
bats packages/1password/tests/vsm-plugin.bats    # vsm's plugin, and vsm's own suites with it
```

All run offline; nothing touches 1Password or the network. `vsm-plugin.bats` stubs `op` with
canned op 2.39 JSON (`tests/vsm-plugin.bash`, items with their values, as op prints them) and runs
stack/vsm's suites against the plugin (`VSM_TEST_PLUGIN`), which takes about 50 seconds. Its
tests check that no value reaches op's argv or the plugin's output.

## Troubleshooting

| Symptom | Cause |
|---|---|
| `op whoami` says not signed in | enable Settings → Developer → Integrate with 1Password CLI |
| remote `printenv OP_SERVICE_ACCOUNT_TOKEN` is empty | `AcceptEnv` missing; check `sudo sshd -T \| grep -i acceptenv` on the remote. sshd drops unaccepted variables silently |
| a secret does not resolve, and fnox says "not found" | more than one provider applies and the secret does not name its provider (`provider = "<account>"`; `"opm"` in a linked directory) |
| Touch ID prompts on `cd` into a directory | a secret there is missing `env = "exec"` |
| the token is forwarded from directories it should not be | it is declared in the global config; move it to a `fnox.toml` |
| `ssh` should not forward this time | `ssh --no-op <host>` |
| which config applies here? | `fnox config-files` |

## History

The shell functions this package used to ship — `_op_env`, lazy `gh`/`aws`
wrappers, `zssh`, macOS Keychain token caching — are gone. They derived the vault
name from `$OP_SPACE`/`$CHORUS_SPACE`, which nothing in the shipped system ever
set, so they could not succeed. See ADR-001 in [anfs-io/docs](https://github.com/anfs-io/docs)
(`adr/op-001-remote-credential-forwarding.md`)
for the original decision and the revision that replaced its implementation.
