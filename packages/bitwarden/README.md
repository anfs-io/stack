# bitwarden — Bitwarden for vsm and fnox

Installs the Bitwarden CLI (`bw`, Homebrew's `bitwarden-cli`, on macOS and Linux), vsm's
`bitwarden` plugin, and the `bitwarden` tool, which logs in, unlocks and locks and keeps the
session where fnox and vsm read it. It declares itself a vsm backend
(`meta: {vsm: {backend: bitwarden}}`), so vsm's onboarding offers it beside stack/1password's
1Password (`ppm list --all --meta vsm.backend`). Having both installed is normal; neither
bootstraps the other, and nothing of Bitwarden's is kept in 1Password. The decisions are
anfs-dev's units/vsm/05-bitwarden ("Decided" 1 to 7).

## Getting started

```sh
ppm install bitwarden
bitwarden login you@example.com     # bw asks your master password and 2FA; unlocked after
bitwarden status                    # unlocked, until when
vsm init                            # the login is an account (its profile, default)
vsm vault add you-dev --purpose dev # a shared folder, its collection id recorded in vaults.yml
vsm secret add OPENAI_API_KEY --vault you-dev   # the value from stdin or asked hidden
bitwarden lock                      # when done; else it ends at its timeout, logout or restart
```

Later sessions: `bitwarden unlock` (bw asks the master password, once a session).

## The session

`bitwarden unlock` runs `bw unlock --raw`: bw itself asks the master password, which is never
kept. The session key it prints is kept in this machine's keychain (macOS's login keychain;
Linux's Secret Service, libsecret), service `anfs-bitwarden`, entry `BW_SESSION`, written through
fnox's own keychain provider so fnox reads it without asking. It is never in a file, an argument
or a command's environment but bw's:

- **fnox** reads it as a config secret: `$XDG_STATE_HOME/fnox/imports.d/bitwarden.toml` (written
  on install and unlock) declares the keychain provider `anfs-bitwarden-session` and
  `BW_SESSION = { ..., env = false, if_missing = "ignore" }`, which fnox's bitwarden providers use.
  While locked, fnox's other secrets still resolve.
- **vsm's plugin** reads it from the keychain too, and runs every bw call with it in bw's
  environment and `--nointeraction`. A shell's own `BW_SESSION` wins over the kept one.

It ends:

- at `bitwarden lock`: `bw lock` (the key opens nothing after), the keychain's entry overwritten
  with `locked` (fnox has no delete), the record removed, `fnox daemon clear`;
- at its timeout, `BITWARDEN_SESSION_TTL` (default `12h`, 1Password's CLI limit; `none`: until
  lock): the agent locks it, and whatever reads it treats one past its end as locked, and locks it;
- at logout and restart: the agent (`bitwarden agent`, the service `io.anfs.bitwarden` on macOS,
  `anfs-bitwarden.service` on Linux, written and loaded on install) locks when it is stopped
  (logout, shutdown) and, starting (login), locks a session left from before. The record keeps
  the boot it was made in (macOS `kern.boottime`, Linux's `boot_id`): one from another boot reads
  as ended (`restart`), agent or not.

`$XDG_STATE_HOME/bitwarden/session` is the record (no secret): the profile, when it was made,
when it ends, the boot. `bitwarden status` shows locked or unlocked, until when and the time left,
the server, the agent and whether the API key is kept.

One session at a time: fnox reads one `BW_SESSION`, so unlocking another profile locks the first.

## The API key

`bitwarden apikey set --client-id user.<uuid>` keeps the personal API key (Settings, Security,
Keys) in the keychain, the secret asked hidden or read from stdin. `bitwarden login --apikey` logs
in with it, giving it to bw's environment only: no 2FA, and the vault stays locked
(`bitwarden unlock` next). It never unlocks: the master password is still typed once a session.
`bitwarden apikey rm` forgets it.

## Accounts and vaults

An account is a bw login on this machine, by its **profile**: `default` is bw's own data
directory (a plain `bw login`'s); another is a directory of its own beside it
(`<bw's directory> <profile>`, fnox's `profile` key): `bitwarden login --profile work`.
`BITWARDEN_SERVER` sets a self-hosted server before logging in.

A vault is a **shared folder**: an organization's collection, in bw's words. fnox's bitwarden
reference names no vault (`<item>[/<field>]`, the field `password` by default), its provider does
(`collection = "<id>"`), so the plugin says `vault_provider`: vsm writes one provider per declared
vault, `[providers.<account>-<vault>]`, and `vaults.yml` keeps the vault's `collection`
(`vsm vault add` records it; `vsm vault record <vault>` for one made in the web vault). "My vault"
(the items in no organization) is the person's own: working secrets are never put there.

`vsm vault create` makes the collection in the account's one organization, its maker a member who
manages it; with no organization or several it says to make it in the web vault. `vsm item mv`
moves an item between two shared folders of one organization (`bw edit item-collections`; its id
stays) and rewrites the secrets' provider. bw has no description for a collection: no stamp.

## fnox's version

A provider with a collection (vsm's provider per vault) needs fnox 1.53.0 or newer (older ones
pass `--collectionid` to `bw get`, which refuses it: jdx/fnox#1376). The package declares it,
`meta.fnox.min` in its package.yml (`ppm list --meta fnox.min --json` for a reader), and `bitwarden
status` shows the fnox it runs on, with a warning naming `ppm upgrade fnox` when it is older. When
mise's cached list of versions does not have the new one yet: `MISE_FETCH_REMOTE_VERSIONS_CACHE=0
ppm upgrade fnox`.

## Settings

`~/.config/bitwarden/bitwarden.env`: `BITWARDEN_SESSION_TTL`, `BITWARDEN_PROFILE`,
`BITWARDEN_SERVER` (`bitwarden config list`).

## Onboarding

`anfs onboard --collect` asks the step's questions (email; unattended, then the API key's id and
secret, hidden and never written to the answers file; the shared folder). Applying the step is
still a stub (not in vsm/05): `bitwarden login`, `bitwarden apikey set` and `bitwarden unlock`
do it by hand.

## Tests

```sh
bats packages/bitwarden/tests </dev/null
```

`tests/bitwarden.bats`: the declarations, the hooks and the tool, with stubs for bw, fnox and
systemctl, the keychain kept in files (`BITWARDEN_TEST_KEYCHAIN`) and the boot an id
(`BITWARDEN_TEST_BOOT_ID`). `tests/vsm-plugin.bats`: the plugin against a stubbed bw serving
vsm's backend files, and vsm's own suites run with it (`tests/vsm-plugin.bash`). No test reaches
the real bw, keychain or service manager.
