# vsm — your vaults and secrets, for fnox, on any backend

vsm knows your backend accounts, the vaults your working secrets live in and the rules that hold
over them, so nobody hand-writes a fnox provider block, a secret reference or a vault policy. It is
generic: a backend (1Password, and later Bitwarden or KeePass) is a plugin its own package ships.
stack/op ships the 1Password one.

The design is `units/vsm.md` in anfs-dev's docs; this README is what is built.

## Getting started

```sh
ppm install vsm op            # vsm, and the 1Password plugin
vsm init                      # your accounts, from the backends: asks which to add, and their names
ppm install <source>/vsm      # links the files init made in your source (init -y runs it)
vsm vault add rjayroach-dev --purpose dev
vsm vault add rjayroach-ops --purpose ops
vsm status
```

## Your files

Two lists, `~/.config/vsm/accounts.yml` and `vaults.yml`, linked from your source's layer of this
package (`<source>/packages/vsm/home/.config/vsm/`). vsm follows the link and writes the file in
your source's checkout, keeping its comments and order; it never writes `~/.config` and never
commits. Every write says which file changed and what to commit, and `vsm status` lists what is
not committed. A missing file is an empty list.

```yaml
# accounts.yml
- name: roteoh                 # the short name: --account roteoh, and the fnox provider's name
  type: 1password              # the plugin
  id: <account uuid>           # what the plugin names the account by (op --account <id>)
  url: roteoh.1password.com    # for people
  remote: true                 # it can have remote identities (service accounts): from the backend
  default: true                # the account a command means when none is named
```

| Key | |
| --- | --- |
| `name` | required, unique; lower case letters, digits, `-`, `_` |
| `type` | required: a plugin's type |
| `id` | required: the backend's id for the account |
| `url` | optional, for people |
| `remote` | `true`/`false` (default `false`): `vsm init` records the backend's answer |
| `default` | `true` on at most one account |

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
| `vsm init [--source S] [--add A,B] [--default A]` | Asks each plugin for the accounts its backend sees and, for each one not in `accounts.yml`: add it? its short name (suggested: the address's first label; none for `my.1password.com`)? Then the default, when there are several. `remote` comes from the backend (`account_info`). The first time it creates `<source>/packages/vsm/` (`package.yml`, both files) and says to `ppm install <source>/vsm` (`-y` runs it). Every time, it writes fnox's providers. Without a terminal: `--add roteoh,personal=<id\|url\|email>` (a `NAME=` names an account with no suggestion) and `--default` (else 64). The source: the one the files link into; else `--source`, `VSM_SOURCE`, or the one source `anfs src list` marks `list: user` (several: 64, naming them) |
| `vsm account ls` | `ACCOUNT STATUS TYPE URL REMOTE DEFAULT`, `--json` adds `id`. STATUS: `signed in` (the backend sees it), `not signed in`, `no plugin`, `unreachable` |
| `vsm vault ls` | `VAULT STATUS ACCOUNT TYPE KIND PURPOSE`, `--json` adds `description`. STATUS: `ok`, `missing` (not in the backend), `unstamped` (the stamp absent or another, where the type stamps), `unknown account`, `no plugin`, `unreachable` |
| `vsm vault create <name> [--account A]` | A declared vault that is `missing`, made with its stamp. There already: 73. Not declared: 1 |
| `vsm vault add <name> --purpose dev\|ops [--kind user] [--account A] [-f]` | The entry into `vaults.yml`, then the vault made (or only stamped, when it is there). The rule: a user vault's account must be `remote: true`, or vsm says why and stops (`-f` adds it anyway). Declared already: 73 |
| `vsm stamp <vault>\|--all` | Stamps vaults made by hand (`unstamped`) |
| `vsm status` | One row per check, `CHECK STATUS DETAIL`, `ok`/`warn`/`fail`, exit 1 on a `fail`: `account <name>` signed in; `vault <name>` there (`fail`) and stamped (`warn`); `providers` current; `private vault`: a row per secret in `~/.config/fnox/*.toml` whose reference points into a vault its type says working secrets must not be in (Private, Personal); `uncommitted`: the source's `packages/vsm` and `packages/fnox` (`warn`) |
| `vsm config` | `VSM_ACCOUNT`, `VSM_SOURCE` (`~/.config/vsm/vsm.env`) |

Exit codes are core's: 64 usage, 69 missing (a plugin for a type), 73 exists, 77 needs a terminal,
2 ambiguous (a vault of two accounts, without `--account`), 1 otherwise.

## fnox's providers

Each account becomes `[providers.<name>]` with its plugin's lines, in
`$XDG_STATE_HOME/fnox/imports.d/vsm.toml`; stack/fnox's generated config imports every file of
that directory after your package files. A secret names its account: `provider = "roteoh"`.
`vsm init` writes the file (only when it differs); `vsm status` says when it is not what
`accounts.yml` gives (an edit by hand: run `vsm init`). An account whose type has no plugin gets a
comment, no provider. Today's values files keep their own `[providers.onepass]` beside these.

## Plugins: the contract

A backend's package ships `home/.local/lib/vsm.d/<package>/<type>.sh`, linked as one directory
(`links: [.local/lib/vsm.d/<package>/]`). vsm sources every `~/.local/lib/vsm.d/*/*.sh`, by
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
| `vsm_<t>_capabilities` | what the backend does natively, one per line: `vault_stamp` (a vault can show its stamp), `remote_identity` (later) | yes |
| `vsm_<t>_accounts` | the accounts the backend sees, TSV `id url email remote` (`true`, `false`, `unknown`) | yes |
| `vsm_<t>_account_info <id>` | TSV `remote plan`: `true`/`false`, and the plan as the backend names it | yes |
| `vsm_<t>_vault_list <id>` | the account's vaults, TSV `name description` | yes |
| `vsm_<t>_vault_create <id> <name> <stamp>` | makes the vault, stamped where it can; an existing name: 73 | yes |
| `vsm_<t>_vault_stamp <id> <name> <stamp>` | sets the stamp | with `vault_stamp` |
| `vsm_<t>_private_vaults <id>` | the vaults working secrets must not be in, one per line | yes |
| `vsm_<t>_ref_vault <reference>` | the vault a secret reference of this type points into; non-zero for a reference that is not this type's | yes |
| `vsm_<t>_provider <id>` | the fnox provider block's lines for the account (`type = "1password"`, `account = "<id>"`) | yes |
| `vsm_<t>_vault_keys` | the type's own keys in `vaults.yml`, one per line | no |

A capability the type does not declare is unsupported: vsm does not imitate it. A type without
`vault_stamp` has no stamp; `vaults.yml` alone says what a vault is.

## Testing

```sh
bats packages/vsm/tests </dev/null
```

A temp HOME with every `XDG_*` inside it, a fake source checkout (a git repo) as the person's
source, stubs for `anfs` (`src list --json`), `ppm` and `op` (which fails: the real one must
never run), and a PATH without `~/.local/bin`, mise's shims or Homebrew's `bin`. The plugin is
`tests/fake/fake.sh` (type `fake`), backed by files in the temp HOME (`tests/helper.bash`'s
`backend_*`). A suite selects another plugin with `VSM_TEST_PLUGIN=<its plugin.bash>`, which
defines `PT`, `plugin_setup`, `test_ref` and `provider_lines`: stack/op runs this whole suite
against the 1password plugin, its `op` stub serving the same backend files. `providers.bats`
runs the real fnox, when it is on PATH, to check that it loads the generated providers.
Answers "at a terminal" are piped in with `ANFS_TEST_TERMINAL=1`, core's convention.
