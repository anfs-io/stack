# fnox

[fnox](https://fnox.jdx.dev) keeps your tools' secrets in 1Password (or another store) and hands
each one to the command that needs it, when it runs. Your shell's environment never holds them:
`printenv GH_TOKEN` is empty, yet `gh` is signed in.

## Giving a tool its secret

Two halves, in two places:

1. **The secret**, in your own repo's layer of the package that owns the tool:
   `packages/git/home/.config/fnox/git.toml`, linked as `~/.config/fnox/git.toml`:

   ```toml
   [providers.onepass]
   type = "1password"

   [secrets]
   GH_TOKEN = { provider = "onepass", value = "op://<vault>/github/token", env = "exec" }
   ```

   `env = "exec"` is what keeps it out of your shell. `anfs onboard` writes this one for you
   (the 1Password step).

2. **The wrapper**, in the package that owns the tool (stack/git, stack/nvim already do it):

   ```sh
   _git_secrets() { fnox_wrap gh GH_TOKEN; }
   anfs_on fnox.loaded _git_secrets
   ```

Then `ppm install -f <package>` and open a new shell. The first use asks 1Password (Touch ID);
the fnox daemon remembers the value for four hours of idle time.

Wrapped today: `gh` (`GH_TOKEN`, stack/git), `nvim` (`AVANTE_ANTHROPIC_API_KEY`, stack/nvim) and `pi`
(`ANTHROPIC_API_KEY`, stack/pi). Wrapping a command again adds variables to it, so another package
can give `pi` one more.

Every secret names its `provider`, and has `env = "exec"`: a secret with no provider resolves
through neither when two providers are configured, and one without `env = "exec"` is fetched by
fnox's prompt hook whenever you `cd` into where it applies.

## One tool's own value

A secret is shared by every tool that reads its name. To give one tool its own, declare it again
with the command's name, upper-cased, and two underscores in front:

```toml
[secrets]
ANTHROPIC_API_KEY = { provider = "onepass", value = "op://<vault>/anthropic/key", env = "exec" }
PI__ANTHROPIC_API_KEY = { provider = "onepass", value = "op://<vault>/anthropic-pi/key", env = "exec" }
```

`pi` then gets the second as `ANTHROPIC_API_KEY`, and every other tool the first. Characters other
than letters and digits become `_`: `claude-code` reads `CLAUDE_CODE__ANTHROPIC_API_KEY`. Inside a
project whose `fnox.toml` declares `ANTHROPIC_API_KEY`, the project's wins, for pi too.

## Providers from vsm

With stack/vsm, each of your accounts is a fnox provider of its own name (`roteoh`), written by
`vsm init` to `~/.local/state/fnox/imports.d/vsm.toml`, which the generated config imports after
your package files. A secret can then say `provider = "roteoh"`.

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
| a new package file is ignored | open a new shell (the list is rebuilt at shell start) |
| which files apply here? | `fnox config-files`; `fnox list --sources` for each secret's |
| a tool gets the shared value, not its own | the per-tool name: `PI__…` for `pi`, two underscores; a project's plain one wins inside it |
| every fnox command fails in one directory | a `fnox.toml` there that isn't fnox's (`~/.config/mise/conf.d/fnox.toml` is mise's) |

`fconf` opens `~/.config/fnox/config.toml` (settings only; secrets go in the package files).
