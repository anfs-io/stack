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

2. **Put the value** in your values file, one per source, in your source's layer of this package
   (`<source>/packages/fnox/home/.config/fnox/<source>.toml`, linked as
   `~/.config/fnox/<source>.toml`):

   ```toml
   [secrets]
   GH_TOKEN = { provider = "personal", value = "op://<vault>/github/token", env = "exec" }
   ```

   `provider` is the account's provider: the account's name in vsm (below). The file has no
   `[providers.*]` of its own. `env = "exec"` is what keeps it out of your shell. `anfs onboard`
   writes `GH_TOKEN` for you (the 1Password step).

3. **Open a new shell.** The first use asks 1Password (Touch ID); the fnox daemon remembers the
   value for four hours of idle time.

A package's declaration takes effect when ppm installs it: stack/fnox rebuilds
`~/.local/state/fnox/wraps` after every `ppm install` and `ppm remove`, and each new shell wraps the
commands listed there (`cat` it to see them). A tool lists every variable it can read; one you
have no value for costs nothing. Two packages that wrap the same command add up. To wrap a command
no package declares, in your own `~/.config/sh/90-local/` snippet:

```sh
_my_secrets() { fnox_wrap terraform TF_TOKEN; }
anfs_on fnox.loaded _my_secrets
```

Every secret names its `provider`, and has `env = "exec"`: a secret with no provider resolves
through neither when two providers are configured, and one without `env = "exec"` is fetched by
fnox's prompt hook whenever you `cd` into where it applies.

## One tool's own value

A secret is shared by every tool that reads its name. To give one tool its own, declare it again
with the command's name, upper-cased, and two underscores in front:

```toml
[secrets]
ANTHROPIC_API_KEY = { provider = "personal", value = "op://<vault>/anthropic/key", env = "exec" }
PI__ANTHROPIC_API_KEY = { provider = "personal", value = "op://<vault>/anthropic-pi/key", env = "exec" }
```

`pi` then gets the second as `ANTHROPIC_API_KEY`, and every other tool the first. Characters other
than letters and digits become `_`: `claude-code` reads `CLAUDE_CODE__ANTHROPIC_API_KEY`. Inside a
project whose `fnox.toml` declares `ANTHROPIC_API_KEY`, the project's wins, for pi too.

## Providers from vsm

With stack/vsm, each of your accounts is a fnox provider of its own name (`personal`, `roteoh`),
written by `vsm init` to `~/.local/state/fnox/imports.d/vsm.toml`, which the generated config
imports after your values files. These are the only providers: a secret names its account,
`provider = "personal"`.

## A project's own secrets

A `fnox.toml` in a directory applies there and below, and wins over the files above on the
same key, and over your per-tool names. A `[providers.<name>]` in it replaces your provider of
that name for every secret there, yours included. `fnox config-files` shows which files apply
where you are, and `fnox list --sources` which file each secret comes from.

## Remote hosts

Install the same packages there. With stack/op, ssh from a directory linked with `opm link`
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
| which files apply here? | `fnox config-files`; `fnox list --sources` for each secret's |
| a tool gets the shared value, not its own | the per-tool name: `PI__…` for `pi`, two underscores; a project's plain one wins inside it |
| every fnox command fails in one directory | a `fnox.toml` there that isn't fnox's (an old `~/.config/mise/conf.d/fnox.toml`: `ppm install -f fnox` replaces it with `fnox-tool.toml`) |

`fconf` opens `~/.config/fnox/config.toml` (settings only; secrets go in your values file).
