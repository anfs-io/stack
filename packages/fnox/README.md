# fnox

[fnox](https://fnox.jdx.dev) keeps your tools' secrets in 1Password (or another store) and hands
each one to the command that needs it, when it runs. Your shell's environment never holds them:
`printenv GH_TOKEN` is empty, yet `gh` is signed in.

## Giving a tool its secret

1. **Declare** what the tool reads, in its package's `package.yml` (stack's `git`, `nvim`, `pi` and
   `opencode` already do):

   ```yaml
   meta:
     fnox:
       wrap:
         pi: [ANTHROPIC_API_KEY, NVIDIA_API_KEY, OPENAI_API_KEY]
   ```

2. **Put the value** in your values file, `~/.config/fnox/secrets.toml`, shipped by your source's
   layer of this package (`<source>/packages/fnox/home/.config/fnox/secrets.toml`). `vsm secret
   add` writes the line for you:

   ```toml
   [secrets]
   GH_TOKEN = { provider = "personal", value = "op://<vault>/github/token", env = "exec" }
   ```

   `provider` is the account's provider: the account's name in vsm (below). The file has no
   `[providers.*]` of its own. `env = "exec"` is what keeps it out of your shell. `vsm secret add
   GH_TOKEN --item github --field token` writes this line from an item in one of your vaults (or
   makes the item first: without `--item`, the value from a hidden prompt), and `vsm secret ls`
   lists what you have and which commands get each.

3. **Open a new shell.** The first use asks 1Password (Touch ID); the fnox daemon then keeps the
   value in memory (below, "The cache"), so the next run doesn't ask.

A package's declaration takes effect when ppm installs it: anfs/fnox rebuilds
`~/.local/state/fnox/wraps` after every `ppm install` and `ppm remove`, and each new shell wraps the
commands listed there (`cat` it to see them). A tool lists every variable it can read; one you have
no value for costs nothing. Two packages that wrap the same command add up. Removing anfs/fnox
deletes what it wrote in `~/.local/state/fnox` (wraps, the generated `config.toml`, the daemon's
sockets) and keeps what tools wrote in `imports.d/`. To wrap a command no package declares, in your
own `~/.config/sh/90-local/` snippet:

```sh
_my_secrets() { fnox_wrap terraform TF_TOKEN; }
anfs_hook_add fnox.loaded _my_secrets
```

Every secret names its `provider`, and has `env = "exec"`: a secret with no provider resolves
through neither when two providers are configured, and one without `env = "exec"` is fetched by
fnox's prompt hook whenever you `cd` into where it applies.

## Your secrets: secrets.toml

Everything of yours is in one file, `~/.config/fnox/secrets.toml`, shipped by your source's layer
of this package: `<source>/packages/fnox/home/.config/fnox/secrets.toml` (a `package.yml` with
`version` and `author` beside `home/`), linked by `ppm install <source>/fnox`. One source per OS
user holds it (a second organisation is another OS user), so it has a standard name. Should two
sources ship it, ppm's layering decides: the higher source's file replaces the lower one's whole
(the names are not merged). A secret for a tool you have not installed costs nothing: nothing asks
for it.

```toml
# ~/.config/fnox/secrets.toml: references only, never values; providers come from vsm
[secrets]
GH_TOKEN                 = { provider = "personal", value = "op://rjayroach-dev/github/token", env = "exec" }
ANTHROPIC_API_KEY        = { provider = "personal", value = "op://rjayroach-dev/Anthropic/credential", env = "exec" }
AVANTE_ANTHROPIC_API_KEY = { provider = "personal", value = "op://rjayroach-dev/Anthropic/credential", env = "exec" }
NVIDIA_API_KEY           = { provider = "personal", value = "op://rjayroach-dev/NVIDIA/api-key", env = "exec" }
# pi alone gets another key, as ANTHROPIC_API_KEY (below)
PI__ANTHROPIC_API_KEY    = { provider = "personal", value = "op://rjayroach-dev/Anthropic-pi/credential", env = "exec" }
```

Only `[secrets]`: no `[providers.*]` (vsm's are the only ones), every secret on an account
(`provider = "<account>"`) with `env = "exec"`. `vsm secret add` writes an entry (and only that:
your comments and layout stay); or edit the file in your source. Either way, commit it; the next
wrapped run sees the change (a new file: a new shell). `vsm secret ls` lists the secrets, the item
each points at and the commands that get it; `vsm validate` checks that every vault is declared,
and `vsm validate installed` that no reference points into a private vault.

## One tool's own value

A secret is shared by every tool that reads its name. To give one tool its own, declare it again
with the command's name, upper-cased, and two underscores in front:

```toml
[secrets]
ANTHROPIC_API_KEY = { provider = "personal", value = "op://<vault>/anthropic/key", env = "exec" }
PI__ANTHROPIC_API_KEY = { provider = "personal", value = "op://<vault>/anthropic-pi/key", env = "exec" }
```

`pi` then gets the second as `ANTHROPIC_API_KEY`, and every other tool the first. `vsm secret add
ANTHROPIC_API_KEY --for pi --item anthropic-pi` writes that line; `vsm secret ls` shows which
commands get each name. Characters other
than letters and digits become `_`: `claude-code` reads `CLAUDE_CODE__ANTHROPIC_API_KEY`. Inside a
project whose `fnox.toml` declares `ANTHROPIC_API_KEY`, the project's wins, for pi too.

## Providers from vsm

With anfs/vsm, each of your accounts is a fnox provider of its own name (`personal`, `roteoh`),
written by `vsm init` to `~/.local/state/fnox/imports.d/vsm.toml`, which the generated config
imports after your values files. These are the only providers: a secret names its account,
`provider = "personal"`.

## The cache

fnox's daemon keeps each value it fetched in memory, never on disk. A value stays until the
daemon exits, which it does after eight hours with no request (`idle_timeout` in
`~/.config/fnox/config.toml`), or until a lifetime on its provider runs out. vsm sets those
(anfs/vsm's README, "fnox's cache"): `VSM_CACHE_TTL`, default `8h`, drops a value nothing has
read for that long. The two are a pair: with both at 8h, the value's lifetime decides when it is
fetched again, not the daemon exiting first (a shorter `idle_timeout` would end every value at
the first idle stretch, overnight or a long break, whatever vsm set); `VSM_MAX_CACHE_TTL` (default none) bounds how long any value is kept, so a
changed vault item is seen by then; an account's `cache_ttl:` in `accounts.yml` beats both.
`vsm config set VSM_CACHE_TTL=4h` writes the providers again.

A wrapped command fetches again, and may ask 1Password, when:
- its value is not cached for this directory: a directory with a project `fnox.toml` has its own
  entries, so the first run of `gh` in each project fetches once, your keys too (fnox keys its
  cache on the config's content). That is accepted: once per project, then cached there;
- a config file it loads changed (a values file edited, vsm's providers rewritten): every entry
  of that config is fetched again once;
- vsm wrote its providers again (`vsm init`, `vsm config set`, or any vsm command finding them
  stale: it says so);
- the daemon exited (eight idle hours), or `fnox daemon stop`/`clear` ran.

`fnox daemon status` alone shows the daemon of plain fnox commands and the prompt hook, which holds
nothing of ours: the wrapper asks another one (`--if-missing error`). See the wrapper's with
`fnox --if-missing error daemon status --verbose` (names and timers, never values).

## A project's own secrets

A `fnox.toml` in a directory applies there and below, and wins over the files above on the
same key, and over your per-tool names. A `[providers.<name>]` in it replaces your provider of
that name for every secret there, yours included. `fnox config-files` shows which files apply
where you are, and `fnox list --sources` which file each secret comes from.

## Remote hosts

Install the same packages there. With anfs/1password, ssh from a directory linked with `opm link`
forwards a 1Password service account token, and fnox on the far side resolves the same files
with it. A service account cannot read your Private vault, so keep what remote hosts need in a
shared vault.

## When it goes wrong

| Symptom | Check |
|---|---|
| `fnox: GH_TOKEN did not resolve; gh runs without it` | `fnox check`: 1Password locked, or the item moved |
| the tool runs without the secret, and no warning | no file declares it: `fnox list` |
| a new values file is ignored | open a new shell (the list is rebuilt at shell start) |
| a tool isn't wrapped (`type pi` is not a function) | `cat ~/.local/state/fnox/wraps`: not listed, `ppm install -f <package>` (or `ppm install -f fnox`); listed, the tool wasn't on PATH when the shell started: a new shell |
| a wrapped command waits on 1Password again | the cache: `fnox --if-missing error daemon status --verbose` (not plain `daemon status`, which shows another daemon); "The cache" above says what fetches again |
| `opencode` lists no Anthropic or NVIDIA model | its background service was started without your keys: the wrapper restarts one it did not start, saying so; after a key changed, `opencode service restart` |
| which files apply here? | `fnox config-files`; `fnox list --sources` for each secret's |
| a tool gets the shared value, not its own | the per-tool name: `PI__…` for `pi`, two underscores; a project's plain one wins inside it |
| every fnox command fails in one directory | a `fnox.toml` there that isn't fnox's (an old `~/.config/mise/conf.d/fnox.toml`: `ppm install -f fnox` replaces it with `fnox-tool.toml`) |

`fconf` opens `~/.config/fnox/config.toml` (settings only; secrets go in your values file).
