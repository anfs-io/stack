# 1password — 1Password plumbing

A plumbing package, not person-facing. It installs and configures the 1Password CLI and desktop
app, and provides what other tools use: vsm's `1password` plugin, the 1Password ssh agent's config,
and the ssh hook that forwards a service account token to remote hosts. opm stays only as
deprecated, for the scopes it already manages, until vsm's spaces. Anything person-facing about
secrets is vsm's (stack/vsm): point there, never add it here.


## Division of responsibility

- **fnox owns secrets.** A `fnox.toml` declares what a directory needs and
  resolves it through the `op` CLI. This package ships no per-tool wrappers.
- **This package owns the one thing fnox cannot bootstrap remotely**: getting a
  service account token onto a host so the `op` there can authenticate at all.

## Layout

```
home/.config/sh/20-tools/op.sh             anfs_complete op, opm; SSH_AUTH_SOCK on macOS
home/.config/sh/20-tools/op-ssh.sh ssh.connecting handler: forwards the token (bash and zsh)
home/.local/bin/opm                vault / service account lifecycle (bash); deprecated for the
                                   user scope (vsm), kept for existing scopes until vsm's spaces
home/.local/lib/vsm.d/1password/   vsm's 1password plugin, 1password.sh (one link)
home/.ssh/config.d/99-op.conf      IdentityAgent -> 1Password agent socket (macOS only: links: in package.yml)
home/.config/mise/conf.d/op.toml   installs op on Linux (Linux only: links: in package.yml)
install.sh                         sshd AcceptEnv drop-in (no onboarding steps: invariant 8)
```

`op-ssh.sh` registers `_op_ssh_hook` with `anfs_on ssh.connecting` (core/anfs's in-shell
events, ADR anfs-001). stack/ssh's `ssh` wrapper fires the event with ssh's arguments; the
handler appends to the wrapper's locals `ssh_env` (the token, for the ssh process only) and
`ssh_opts` (`-o SendEnv=OP_SERVICE_ACCOUNT_TOKEN`). Load order does not matter and the
registration needs no guard: without stack/ssh the event never fires.

## Invariants — do not break these

1. **Exactly one secret crosses ssh:** `OP_SERVICE_ACCOUNT_TOKEN`. Everything
   else is declared at both ends and re-resolved remotely. Do not add a
   mechanism to forward more; that is ADR-001's rejected Option 4 (ADR-001 is `adr/op-001-remote-credential-forwarding.md` in
   anfs-io/docs).
2. **`env = false` on the token.** `op` reads `OP_SERVICE_ACCOUNT_TOKEN` from the
   environment, so an exported token would override desktop auth for every local
   `op` call and would be readable by anything started in that directory. The
   handler materialises it with `fnox get` for the ssh process alone.
3. **The token is declared per directory, never globally.** The handler forwards
   whatever the current directory resolves; a global declaration forwards it
   everywhere, including to third-party hosts.
4. **Every secret names its provider** (`provider = "<account>"`, vsm's; `"opm"` in a directory
   `opm link` wrote). A bare
   `{ value = "op://..." }` resolves through 1Password only while it is the one
   provider configured; a second one anywhere that applies (a directory's
   `fnox.toml`, vsm's providers) and it resolves through neither: fnox warns
   "not found" and exits 0 (stack/fnox's AGENTS.md, "Precedence", tested).
   `opm link` names it on every secret it writes. Its provider is `opm`, never an account's name:
   a directory's `[providers.<name>]` replaces the global provider of that name for every secret
   in the tree (stack/fnox's AGENTS.md, Precedence 3). It names vsm's default account
   (`account = "<id>"`, from `vsm account ls --json`).
8. **No onboarding steps.** This package declares no `onboard:` (removed in secrets/03, the
   person's decision): your accounts, vaults and items are vsm's (`vsm init`, `vsm vault add`,
   `vsm item add`), and onboarding is being redesigned (anfs-dev `units/onboarding.md`).
5. **The token never enters argv.** Not in the ssh command line (SendEnv carries
   it), not in `op item create` (piped as JSON on stdin). argv is world-readable
   via `ps`. The vsm plugin passes only names and stamps.
6. **`opm` and the vsm plugin run `op` via `env -u OP_SERVICE_ACCOUNT_TOKEN`**,
   so they authenticate as the human even inside a provisioned directory.
7. **Every token item is tagged `$OPM_TAG` and carries scope metadata
   fields.** It is the only queryable index of what has been provisioned, because
   vaults and service accounts cannot be tagged. Do not stop writing the tag or
   the fields; `list` depends on them.
8. **The vsm plugin names the account on every call** (`op --account <account
   uuid>`; `op account list` aside). Two accounts can hold vaults of one name, and
   without it op uses whichever account signed in last.

## vsm's plugin

`home/.local/lib/vsm.d/1password/1password.sh` is the `1password` type of stack/vsm (whose README has
the contract): what opm knows about 1Password, for vsm's user scope. vsm sources it; its
functions are `vsm_1password_*`, its helpers `_vsm_1password_*`. It declares `vault_stamp` (the
vault's description holds `anfs: <kind>, <purpose>`) and `item_move`, not `remote_identity`
(service accounts are vsm's spaces, later). opm is deprecated for the user scope and stays, unchanged, for the scopes it
already manages, until vsm's spaces replace its lifecycle.

Facts it relies on, from op 2.39's help and opm: `op account list --format json` gives
`account_uuid`, `url`, `email` with no unlock; `op account get` gives the plan's `type` (one
unlock); `op vault list` has no description, so `op vault list --format json | op vault get -`
(an array, or a stream of objects, by version: read with `yq ea '[.] | flatten(1)'`); `op vault
create` takes `--description`, `op vault edit --description` changes it. Items: `op item list
--vault` has no fields, so its list goes to `op item get -`, whose items carry their values, piped
straight into `yq`, which keeps the labels only; `op item create -` takes the item's JSON template
on stdin (the value never in argv; op's answer, which has it, is read for `.id` only); `op item
move <item> --current-vault --destination-vault` (alias `mv`) makes a copy with a **new id** and
deletes the original (to Recently Deleted); whether it prints the item is not checked, so the
plugin falls back to `op item get <title> --vault <to>`.

The plugin reads JSON with `yq` (mikefarah 4.52, which core installs), never `jq`: a literal after
an empty `select` still comes out in yq, so select into an array first and `map` after it (`[.[]
| select(...)] | map(...)`), and yq has no `if/then`. `vsm-plugin.bats` checks there is no jq
call, and vsm's test helper puts a `jq` that fails first on PATH.

## Useful facts about the tools

- `op service-account` has only `create` and `ratelimit`. No delete, no token
  reissue. Rotation means a new account; revocation goes through
  `op user delete` or the web UI.
- 1Password refuses to grant a service account access to Personal or Private.
- `op service-account create` repeats `--vault`, and supports `--expires-in`
  (available, deliberately not adopted — see ADR-001's revision).
- sshd silently discards environment variables not named in `AcceptEnv`. A
  missing `AcceptEnv` looks exactly like "no secrets configured".
- Only *items* support tags and `--tags` filtering. `op vault create` offers just
  `--description`/`--icon`, and `op vault list` filters only by
  `--group`/`--user`/`--permission`.
- `op item list --format json | op item get -` is 1Password's documented way to
  fetch many items in one call; use it rather than a loop. Its output has every
  field's value, concealed ones included: never print it or keep it in a variable.

## Testing

```bash
bats packages/1password/tests/ssh-hook.bats   # under bash 5.2+ and zsh
bats packages/1password/tests/opm.bats
bats packages/1password/tests/vsm-plugin.bats # the plugin; stack/vsm's suites with it (~50 s)
```

Offline, stubbed; the first two under a second. Keep them that way — no test should require a
1Password account or the network.
