# vsm — your vaults and secrets, for fnox, on any backend

vsm knows your backend accounts, the vaults your working secrets live in and the rules that hold
over them, so nobody hand-writes a fnox provider block, a secret reference or a vault policy. It is
generic: a backend (1Password, and later Bitwarden or KeePass) is a plugin its own package ships.
anfs/1password ships the 1Password one.

The design is `units/vsm.md` in anfs-dev's docs; this README is what is built.

## Getting started

```sh
ppm install vsm 1password     # vsm, and the 1Password plugin
vsm init                      # your accounts, from the backends: asks which to add, and their names
ppm install <source>/vsm      # links the files init made in your source (init -y runs it)
vsm vault add rjayroach-dev --purpose dev
vsm vault add rjayroach-ops --purpose ops
vsm item ls                   # the items in those vaults, and the fnox secrets that use each
vsm secret add GH_TOKEN --item github --field token   # a secret from an item, in your secrets.toml
vsm secret add OPENAI_API_KEY --vault rjayroach-dev   # a new item first (its value: a hidden prompt)
vsm secret ls                 # your secrets, the item each points at, the commands that get it
vsm status                    # your accounts signed in, your vaults there and stamped
vsm validate                  # every reference to a declared vault; your files committed
vsm validate installed        # fnox's providers current; no secret in a private vault
```

## Your files

Two files, `~/.config/vsm/accounts.yml` and `vaults.yml`, linked from your source's layer of this
package (`<source>/packages/vsm/home/.config/vsm/`). vsm follows the link and writes the file in
your source's checkout, keeping its comments and order; it never writes `~/.config`. Every write
says which file changed; `--commit` (core's, on every command that writes: init, vault add,
create and record, item mv, secret add; `ANFS_COMMIT=auto` makes it the default) commits those
files there and nothing else, else it says where to commit them, and `vsm validate` lists what is
not committed. A missing file is empty.

A third file is fnox's, not vsm's: your values file, `~/.config/fnox/secrets.toml`, shipped by
your source's layer of anfs/fnox (`<source>/packages/fnox/home/.config/fnox/secrets.toml`;
anfs/fnox's README, "Your secrets"). `vsm secret add` writes it the same way: in your source's
checkout, one line added to its `[secrets]` table and nothing else changed (comments, order and
blank lines stay; the file is written in place), and says what to commit. The source is the one
`~/.config/vsm`'s links lead into, else `VSM_SOURCE`, else your one user source.

```yaml
# accounts.yml
accounts:
  - name: roteoh               # the short name: --account roteoh, and the fnox provider's name
    type: 1password            # the plugin
    id: <account uuid>         # what the plugin names the account by (op --account <id>)
    url: roteoh.1password.com  # for people
    remote: true               # it can have remote identities (service accounts): from the backend
    default: true              # the account a command means when none is named
    cache_ttl: 8h              # optional: how long fnox caches its values unread (beats VSM_CACHE_TTL)
ignore:                        # accounts vsm init no longer offers (declined): backend ids
  - <account uuid>
```

`accounts.yml`'s first form, a plain list of accounts (no `accounts:`, no `ignore:`), is still
read; the next write (`vsm init`) puts `accounts:` before its first entry, keeping its comments.

| Key | |
| --- | --- |
| `name` | required, unique; lower case letters, digits, `-`, `_` |
| `type` | required: a plugin's type |
| `id` | required: the backend's id for the account |
| `url` | optional, for people |
| `remote` | `true`/`false` (default `false`): `vsm init` records the backend's answer |
| `default` | `true` on at most one account |
| `cache_ttl` | optional: fnox's sliding cache lifetime for this account's values, beating `VSM_CACHE_TTL` (below); a duration (`30m`, `8h`, `2h30m`, `1d`: `s m h d`) or `none` |
| `max_cache_ttl` | optional: the absolute one, beating `VSM_MAX_CACHE_TTL`; a duration or `none` |
| `ignore:` (top level) | a list of backend ids: `vsm init` declined, not offered again (`--all` offers them) |

```yaml
# vaults.yml
- name: rjayroach-dev
  account: roteoh              # may be left out: the only account, else the default
  kind: user                   # user | space (spaces come later)
  purpose: dev                 # dev | ops
```

| Key | |
| --- | --- |
| `name` | required; unique per account (two accounts may have vaults of one name) |
| `account` | an account's `name`; left out: the only account, else the default |
| `kind` | required: `user` or `space` |
| `purpose` | required: `dev` or `ops` |
| a type's own | what the type's plugin lists in `vault_keys` (bitwarden's `collection`, ...) |

Every key is checked on read: an unknown key, a missing or malformed value, a duplicate, each an
error naming the file and the line (`~/.config/vsm/vaults.yml:7: kind 'team': one of user space`).
A vault naming an account `accounts.yml` does not have is a warning, and its status is
`unknown account`.

`vaults.yml` is the authority for a vault's kind and purpose: a backend may not be able to tag a
vault. Where it can show something (1Password's description), the plugin stamps it,
`anfs: <kind>, <purpose>`, a mirror and never the source.

The account a command works on: `--account`, else `VSM_ACCOUNT`, else the only account, else the
default; with several and no default, the command asks for `--account` (64).

## Commands

Every command that changes something prints its plan first and asks (`-y` does not ask; without a
terminal it needs `-y`, else 77); `-n` prints the plan and changes nothing. Nothing secret is ever
an argument.

| Command | Does |
| --- | --- |
| `vsm init [--source S] [--add A,B] [--default A] [--all]` | Asks each plugin for the accounts its backend sees and, for each one not in `accounts.yml` nor in its `ignore:`: add it? its short name (suggested: the address's first label; none for `my.1password.com`)? Then the default, when there are several and none is set yet: `Default account: the one used when a command names none`, a pick of the accounts, each with its type and address (a numbered list without gum, which takes the number, the name or its start), the first an account that was there before, so Enter (or `-y`) never moves the default onto the one just added; an existing default is changed only by `--default`, and the plan shows `DEFAULT account <name>` (with `(was <name>)`) before it asks to write. One declined goes on `ignore:` and is not offered again, at a terminal or without one (no 64 for it); `--all` offers those again, and `--add` takes one off the list. The first time, with nothing added, nothing is recorded (there is no file yet). `remote` comes from the backend (`account_info`). The first time it creates `<source>/packages/vsm/` (`package.yml`, both files) and says to `ppm install <source>/vsm` (`-y` runs it). Every time, it writes fnox's providers. Without a terminal: `--add roteoh,personal=<id\|url\|email>` (a `NAME=` names an account with no suggestion) and `--default` (else 64). The source: the one the files link into; else `--source`, `VSM_SOURCE`, or the one source machine.yml declares (`anfs source list`'s `layer: machine`; several: 64, naming them; a bare `<org>` is `<org>/anfs`) |
| `vsm account ls` | `ACCOUNT STATUS TYPE URL REMOTE DEFAULT`, `--json` adds `id`. STATUS: `signed in` (the backend sees it), `not signed in`, `no plugin`, `unreachable` |
| `vsm vault ls` | `VAULT STATUS ACCOUNT TYPE KIND PURPOSE`, `--json` adds `description`. STATUS: `ok`, `missing` (not in the backend), `unstamped` (the stamp absent or another, where the type stamps), `unknown account`, `no plugin`, `unreachable` |
| `vsm vault create <name> [--account A]` | A declared vault that is `missing`, made with its stamp. There already: 73. Not declared: 1 |
| `vsm vault add <name> --purpose dev\|ops [--kind user] [--account A] [-f]` | The entry into `vaults.yml`, then the vault made (or only stamped, when it is there). The rule: a user vault's account must be `remote: true`, or vsm says why and stops (`-f` adds it anyway). Declared already: 73 |
| `vsm stamp <vault>\|--all` | Stamps vaults made by hand (`unstamped`) |
| `vsm vault record <vault> [--account A]` | A type with a provider per vault (`vault_provider`: Bitwarden): writes the vault's own keys, as its plugin finds them in the backend (`vault_record`: Bitwarden's `collection`), into the source's `vaults.yml`, then fnox's providers; says what to commit. `vault add` and `vault create` do it themselves; this is for a vault made by hand, or one whose keys were lost |
| `vsm item ls [VAULT] [--dir DIR]` | One row per item of every declared vault (or the one named), through its plugin: `ITEM STATUS VAULT ACCOUNT FIELDS UPDATED USED_BY`, `--json` adds `id` and `category`, with `fields` and `used_by` arrays. `FIELDS`: the names of the fields that hold something, never a value (a space in one is `_`). `USED_BY`: `<file>:<NAME>`, every fnox secret whose reference names the item, by title or id (below). STATUS: `ok` (used), `unused`, `missing` (a reference to an item the vault does not have: `ITEM` is the title or id it names). A vault that is missing or unreachable is said and skipped. `--account=roteoh` (the list's filter) shows one account's |
| `vsm item add NAME --vault V [--field F] [--account A]` | Makes an item (1Password: an API Credential, field `credential`) in a declared vault. The value: a hidden prompt at a terminal, asked twice; else all of stdin, one final newline dropped. Never an argument, never echoed, never logged; it goes to the plugin on its stdin. A title the vault has: 73; a `/` in it: 64. Prints the reference for a fnox values file (`vsm secret add <NAME> --item NAME --vault V` writes it) |
| `vsm item mv ITEM --to V [--from V] [--account A] [--dir DIR]` | Moves an item (by title or id) between two declared vaults of one account, then rewrites the references to it. The plan: the move, and each reference, `REWRITE` (a file whose `~/.config/fnox` link leads into your source: edited, the reference string only, so comments and layout stay) or `BY HAND` (a project's `fnox.toml`, another source's file). A reference by id gets the new id. `--from` is needed only when more than one declared vault has the title (2). The target has the title already, or the item is there: 73. A type whose plugin has no `item_move`: 69. Says what to commit, and that a running fnox daemon may hold the old value (`fnox daemon clear`, not run) |
| `vsm secret add NAME [--for CMD] [--item ITEM] [--vault V] [--field F] [--account A]` | Writes `NAME = { provider = "<account>", value = "<reference>", env = "exec" }` into your values file (above), and says what to commit; the first time it makes the file and the fnox layer's `package.yml` and says to `ppm install <source>/fnox`. `--for CMD`: the name is `<CMD>__NAME` (CMD upper-cased, other characters `_`: `--for claude-code` writes `CLAUDE_CODE__NAME`), which CMD alone gets, as `NAME` (anfs/fnox's prefix rule). NAME is a variable (`A-Z`, `0-9`, `_`; no `__`: 64). The reference: `--item`, a title or an id, in `--vault` or looked for in every declared vault (none: 1; in two: 2, naming them); by its title, or its id when the title is not unique in the vault; its field `--field` or the type's default, which the item must have (1, listing its fields). Without `--item`: a new item, titled as the secret (`NAME`, or `<CMD>__NAME`), in `--vault` (required: 64; the title there already: 73), its value taken as `item add` takes it. Warns when no installed package declares NAME for any command, or for CMD (anfs/fnox's `~/.local/state/fnox/wraps`): nothing would get it. A name any of your fnox files declares already: 73 (a project's `fnox.toml` is another scope). A vault the type keeps for the person (`private_vaults`: Private, Personal), even a declared one: 1 (decision 7; `vsm item mv` the item first). The new file is checked before anything changes, by fnox when it is on PATH (yq takes TOML fnox refuses) and by yq (the entry as meant, every other one unchanged); one that fails is left as it was (1, with the line to add by hand) |
| `vsm secret ls [--dir DIR]` | One row per secret your fnox files declare whose value is a reference (a plain value is no item's; profiles' are left out): `SECRET STATUS FILE ITEM FOR`, `--json` adds `reference`, `account` (its provider, as written) and `scope` (`person`, `project`), with `for` an array. `ITEM`: `vault/item` as the reference names it. `FOR`: the commands that get the name, from `~/.local/state/fnox/wraps` and anfs/fnox's rule (the nearer scope first, then `<CMD>__NAME` over `NAME` within a scope): `pi` is not FOR `ANTHROPIC_API_KEY` when `PI__ANTHROPIC_API_KEY` is declared as near. STATUS: `ok`; `missing` (a declared vault of its account lacks the item, or is missing from the backend); `unwrapped` (no command gets it); `unchecked` (its vault is not declared, or could not be listed); `shadowed` (another definition of the name wins: a nearer scope's, or the first of your files). `--dir`: the project files fnox applies there too (with the real fnox, as `item ls --dir`), whose names win there. `vsm item ls`'s `USED_BY` is the other end |
| `vsm status` | What is live now, one row per check, `CHECK STATUS DETAIL`, `ok`/`warn`/`fail`, exit 1 on a `fail`: `account <name>` signed in; `vault <name>` there (`fail`) and stamped (`warn`), and for a type with a provider per vault its keys recorded (`warn`: `vsm vault record`) |
| `vsm validate [secret] [NAME\|DIR...]` | What is written, in the validate group's rows (`THING RULE STATUS DETAIL`; `--json` adds `file` and `fix`; exit 1 on a `fail`, `--strict` on a `warn` too; `-a` the ok rows too). Static: the files and git, no backend. `vault.declared` (`warn`): each secret's reference is to a vault `vaults.yml` declares; `committed` (`warn`): the source's `packages/vsm` and `packages/fnox`. A NAME: that secret's rows (one no file declares: `fail`); a DIR: the project files fnox applies there too. Never a value |
| `vsm validate installed [NAME\|DIR...]` | What vsm put here and the backends say of it, in the same rows: `providers` (`fail`): fnox's providers file is what `accounts.yml` and the cache settings give (validate never writes it: the next other command, or `vsm init`, does); `vault.private` (`fail`): no secret's reference points into a vault its account's type keeps for the person (Private, Personal: the plugin's `private_vaults`, which may ask the backend, so not in the static `validate secret`). NAME and DIR as `validate secret` |
| `vsm config` | `VSM_ACCOUNT`, `VSM_SOURCE`, `VSM_CACHE_TTL`, `VSM_MAX_CACHE_TTL` (`~/.config/vsm/vsm.env`). `set` or `unset` of a cache setting writes fnox's providers again |

Exit codes are core's: 64 usage, 69 missing (a plugin for a type), 73 exists, 77 needs a terminal,
2 ambiguous (a vault of two accounts, without `--account`), 1 otherwise.

## fnox's providers

Each account becomes `[providers.<name>]` with its plugin's lines, in
`$XDG_STATE_HOME/fnox/imports.d/vsm.toml`; anfs/fnox's generated config imports every file of
that directory after your values files. A secret names its account: `provider = "roteoh"`.
`vsm init` writes the file (only when it differs), and so does `vsm config set|unset` of a cache
setting. **Every other command** (not `config`, `help`, `validate`: it only reads) writes it too
when it is missing or stale, not what `accounts.yml` and the cache settings give (`accounts.yml`
edited by hand or pulled, a setting changed), and says so once, on stderr: `Wrote
~/.local/state/fnox/imports.d/vsm.toml: fnox's providers were stale ...`. No secret is touched
(the file holds providers only); fnox's daemon fetches each value once more (its cache is keyed on
the config's content). Left alone, and `vsm validate installed`'s `providers` row stays `fail`:
before `~/.config/vsm/accounts.yml` is linked (writing then would drop every provider), with an account whose type has no plugin here (it would drop
that provider), when a plugin or a setting fails, and with `-n` (said: `-n: not written`). An
account whose type has no plugin gets a comment, no provider (`vsm init` writes that). These are the only providers: a values file (anfs/fnox's README) has none of its own.

**A provider per vault.** A type whose reference names no vault (Bitwarden: fnox's `<item>/<field>`,
the vault is the provider's `collection`) says `vault_provider`: its account gets no provider, and
each declared vault of it gets `[providers.<account>-<vault>]` (the vault's name lower-cased,
any character but `a-z 0-9 _ -` a `-`: `roteoh-rj-dev`), from its plugin's lines given the vault
and its keys in `vaults.yml` (`collection: <id>`, which `vault add` records). A secret into that
vault names that provider (`vsm secret add` writes it); `item mv` rewrites the provider, the value
staying. A vault whose keys are not recorded gets a comment naming `vsm vault record`, and an
account with no declared vault one saying so. (anfs-dev's units/vsm/05-bitwarden, decided 6.)

**fnox's cache.** fnox's daemon (anfs/fnox's `[daemon]`) keeps a resolved value until the daemon
exits, which it does after `idle_timeout` with no request (8h, anfs/fnox's `config.toml`: as long
as `VSM_CACHE_TTL`'s default, so the lifetime decides, not the daemon exiting first), unless the
provider sets a lifetime. vsm sets them on every provider:

```toml
[providers.personal]
type = "1password"
account = "<account uuid>"
cache_ttl = "8h"          # sliding: each read restarts it
max_cache_ttl = "1d"      # absolute, from the fetch (only when set)
```

- `VSM_CACHE_TTL` (default `8h`, a working day): a value nothing reads for that long is dropped
  from memory; one in use stays, so a wrapped command rarely waits on the backend. `none`: kept
  until the daemon exits.
- `VSM_MAX_CACHE_TTL` (default: none): the longest a value is kept, read or not, so a value
  changed in the vault is seen by then at the latest (else `fnox daemon clear`).
- An account's `cache_ttl:` / `max_cache_ttl:` beats the setting: an ops account can be shorter
  than a dev one. The settings are this machine's (`vsm config set VSM_CACHE_TTL=4h`); the
  account's travel with your source.
- A value fnox would refuse (`0s`, `1w`, `30min`) is an error where it is written, never a
  provider: an invalid lifetime fails every fnox command that loads the file.

## References: where vsm reads them

vsm reads a secret's reference as its file writes it (`value = "op://rjayroach-dev/Anthropic/credential"`),
through its plugin's `ref_parse`, and never resolves it: no value is read, and a value that is no
reference of any type is dropped as it is read. The files:

- **yours**: every `~/.config/fnox/*.toml`, `$XDG_STATE_HOME/fnox/imports.d/*.toml`, and what
  anfs/fnox's generated config (`$FNOX_CONFIG_DIR/config.toml`) imports. Every definition is
  read, also one another file's of the same name shadows (so `item mv` leaves none behind). Shown
  by name: `pi.toml`.
- **a directory's** (`--dir`): `fnox list --sources` run there with an empty global config, so it
  names only the directory's project files (`fnox.toml`, `.config/fnox.toml`, `fnox.local.toml`,
  their parents', what they import). Shown by path. Without fnox on PATH: 69.

Top-level secrets and profiles' (`profiles.<profile>.<NAME>`). A reference names an account by its
secret's provider when that is an account of the reference's type; else (a provider vsm did not
generate: a project's own, `opm link`'s `opm`) it may be in any account of the type.

## Plugins: the contract

A backend's package ships `home/.local/lib/vsm.d/<package>/<type>.sh`, linked as one directory
(`links: [.local/lib/vsm.d/<package>/]`), and declares itself in its package.yml as
`meta: {vsm: {backend: <type>}}` (anfs/1password: `1password`). That is how vsm's onboarding step
(`anfs setup`'s `backend`, `install.sh`) finds the backends before any is installed: its
question's choices are `ppm list --all --meta vsm.backend`, and the pick is installed. vsm sources every `~/.local/lib/vsm.d/*/*.sh`, by
package then file, when a command needs the backends (not for help or completion). A file
registers its type as it loads:

```bash
vsm_plugin 1password
```

and defines `vsm_<t>_<op>` for each operation, `<t>` being the type with every character that is
not a letter or a digit turned into `_` (`vsm_1password_accounts`). Errors stop vsm, every one
said and naming its file: a type registered twice (both files), two types that map to the same
functions, a required operation not defined.

The plugin runs in vsm's process (bash 5.2+, `set -euo pipefail`): it prints what is asked on
stdout, says why it failed on stderr, and returns non-zero. It may use vsm's `vsm_tsv <var>...`
to read a TSV line keeping empty fields. TSV fields are separated by one tab.

| Function | Prints / does | Required |
| --- | --- | --- |
| `vsm_<t>_capabilities` | what the backend does natively, one per line: `vault_stamp` (a vault can show its stamp), `item_move` (it moves an item between vaults), `vault_provider` (its references name no vault: a fnox provider per vault, above), `remote_identity` (later) | yes |
| `vsm_<t>_accounts` | the accounts the backend sees, TSV `id url email remote` (`true`, `false`, `unknown`) | yes |
| `vsm_<t>_account_info <id>` | TSV `remote plan`: `true`/`false`, and the plan as the backend names it | yes |
| `vsm_<t>_vault_list <id>` | the account's vaults, TSV `name description` | yes |
| `vsm_<t>_vault_create <id> <name> <stamp>` | makes the vault, stamped where it can; an existing name: 73 | yes |
| `vsm_<t>_vault_stamp <id> <name> <stamp>` | sets the stamp | with `vault_stamp` |
| `vsm_<t>_private_vaults <id>` | the vaults working secrets must not be in, one per line | yes |
| `vsm_<t>_ref_vault <reference>` | the vault a secret reference of this type points into; non-zero for a reference that is not this type's | yes |
| `vsm_<t>_ref_parse <reference> <provider> [vault]` | TSV `vault item rest`: the item as written (a title or an id), the rest as written after it (1Password: `[section/]field[?attribute=…]`); non-zero for a reference that is not this type's. `provider`: the secret's provider as written. `vault`: for a `vault_provider` type, the declared vault whose provider it is (vsm calls it only then) | yes |
| `vsm_<t>_ref <vault> <item> [rest]` | the reference to write; no rest: the type's default field (1Password: `credential`) | yes |
| `vsm_<t>_item_list <id> <vault>` | the vault's items, one JSON array of `{id, title, category, fields, updated}`, `fields` the labels of the fields that hold something. Never a value: the plugin drops them before printing | yes |
| `vsm_<t>_item_create <id> <vault> <title> [field]` | the value on stdin (never an argument); makes the item, the value in `field` (default: the type's), and prints its id | yes |
| `vsm_<t>_item_move <id> <item id> <from> <to>` | moves it, and prints its id after the move (it may change). A backend with no native move: create then delete, in the plugin, deleting only once the create is confirmed | with `item_move` |
| `vsm_<t>_provider <id> <cache_ttl> <max_cache_ttl> [vault key=value...]` | the fnox provider block's lines for the account (`type = "1password"`, `account = "<id>"`), and `cache_ttl = "<d>"`, `max_cache_ttl = "<d>"` for each lifetime given (vsm resolved and checked them; empty: leave the key out). For a `vault_provider` type: the vault's, given its name and its keys from `vaults.yml` (non-zero when one it needs is not there) | yes |
| `vsm_<t>_vault_keys` | the type's own keys in `vaults.yml`, one per line | no |
| `vsm_<t>_vault_record <id> <vault>` | TSV `key value` lines: what `vaults.yml` keeps of the vault, found in the backend (Bitwarden: `collection <id>`) | with `vault_provider` |

A capability the type does not declare is unsupported: vsm does not imitate it. A type without
`vault_stamp` has no stamp; `vaults.yml` alone says what a vault is.

## Testing

```sh
bats packages/vsm/tests </dev/null
```

A temp HOME with every `XDG_*` inside it, a fake source checkout (a git repo) as the person's
source, stubs for `anfs` (`source list --json`), `ppm` and `op` (which fails: the real one must
never run), and a PATH without `~/.local/bin`, mise's shims or Homebrew's `bin`. The plugin is
`tests/fake/fake.sh` (type `fake`), backed by files in the temp HOME (`tests/helper.bash`'s
`backend_*`: accounts, vaults, items with their values). The fake plugin records every item
operation's arguments, and the tests check no value is among them, nor in any output.
`secret.bats` writes the person's values file in the fake source and anfs/fnox's wraps file in
the temp HOME's state; the value of a new item goes through stdin or the terminal, as `item add`'s. A `jq` that
fails is first on PATH: vsm and its plugins read JSON with yq. A suite selects another plugin with
`VSM_TEST_PLUGIN=<its plugin.bash>`, which defines `PT`, `plugin_setup`, `test_ref`, `test_prov`,
`test_change`, `test_remote`, `test_vault_keys`, `TEST_FIELD`, `TEST_CATEGORY`,
`TEST_MOVE_NEW_ID`, `TEST_REF_UNDECLARED`, `provider_lines` and `plugin_argv` (and may define
`plugin_account_added`; `tests/fake/plugin.bash` documents each): anfs/1password runs this whole
suite against the 1password plugin, its `op` stub serving the same backend files; anfs/bitwarden
runs it against the bitwarden plugin, leaving out (`--filter-tags`, its `PLUGIN_SKIP_TAGS`) the
tests tagged for what a provider-per-vault type does otherwise (`vsm:account-provider`,
`vsm:stamp`, `vsm:private-by-kind`, `vsm:ref-by-any-provider`, `vsm:ref-undeclared`). `providers.bats`
runs the real fnox, when it is on PATH, to check that it loads the generated providers, and
`item.bats` and `status.bats` to check `--dir` (plain values in the temp HOME).
Answers "at a terminal" are piped in with `ANFS_TEST_TERMINAL=1`, core's convention.
