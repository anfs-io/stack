# The reference config

The packages `anfs/reference-<program>` are the anfs author's own working configuration of the
programs anfs sets up, published as a reference (anfs-k0ski): to start from, and to show what each
framework package lets you customise and how. Each one is layer `person`, depends on its framework
package and writes only into that package's drop-in folders, so removing it gives the program back
as its framework alone leaves it: stock.

```sh
stm install reference-config     # all of it (the stack), or one at a time:
ppm install anfs/reference-tmux  # anfs/tmux comes with it
ppm remove anfs/reference-tmux   # stock tmux again (at the next server start)
```

| Package | Over | What it sets |
| --- | --- | --- |
| reference-tmux | tmux | the `C-a` prefix, vi copy mode, the keys, catppuccin, resurrect and continuum |
| reference-nvim | nvim | options and keys (leader `,`), catppuccin, telescope, neo-tree, oil, cmp, avante |
| reference-git | git | the identity, rebase on pull, rerere; `gacp` and friends; gitsigns and fugitive |
| reference-ghostty | ghostty | Option as Alt, copy on select; per-host colours over ssh |
| reference-zsh | zsh | vi keys, `ag`, `zconf`, `lcd` |
| reference-cli | cli | readline's vi mode, bat as the pager, `bata`, `tsa`, `ip_addr` |
| reference-oh-my-zsh | oh-my-zsh | powerlevel10k and its configuration, the plugins |
| reference-oh-my-bash | oh-my-bash | powerbash10k, the plugins, the `ls` aliases |
| reference-ruby | ruby | `.gemrc`, `pryrc`, RuboCop's global config |
| reference-hammerspoon | hammerspoon | window-nudging hotkeys, the BingDaily wallpaper |
| reference-herdr-tui | herdr-tui | the `ctrl+a` prefix, notifications, aliases |

The stack `reference-config` installs the first nine but ghostty (macOS only: install it by name);
hammerspoon's and herdr-tui's are by name too.

## Your own over it

Each framework reads its folder in name order, so a file of yours that sorts after the
reference's (`20-reference`) changes what it set, and nothing of the reference's is edited:

| Program | Your file | |
| --- | --- | --- |
| tmux | `~/.config/tmux/conf.d/30-<you>.conf` | a later `set` wins; `unbind` takes a key back |
| nvim | `~/.config/nvim/lua/config/30-<you>.lua`, `lua/plugins/<name>.lua` | a plugin off: its spec with `enabled = false` |
| git | `~/.config/git/config.d/30-<you>.conf` | your own `~/.config/git/config` wins over every file |
| ghostty | `~/.config/ghostty/config.d/30-<you>.conf` | a later value wins |
| the shells | `~/.config/sh/<band>/<you>.sh` (or `zsh/`, `bash/`) | `bindkey -e`, `unalias` |
| ssh | `~/.ssh/config.d/10-<you>.conf` | ssh takes the first value it reads: an earlier file wins |

Keep those files in a package of your own organisation's source (`anfs organization create <you>`,
`<you>/<name>`), layer `person`, depending on the framework or on the reference package: a public
source for what anyone may see, a private one for what is yours alone. That is how the author's
own machines run: this reference, and over it a small private source of the author's with only
what is specific to their infrastructure (the hosts and addresses in ssh's config, the tailnet's
settings, the secrets' references, the vaults' names).

To start from a copy instead, put the reference's files in packages of your own organisation named
as the framework (`<you>/tmux`: `ppm install tmux` then brings anfs/tmux and yours, yours first),
with your own names (`conf.d/20-<you>.conf`), and leave the reference out.

## Secrets

The reference names no vault, item or account of anyone's. A tool that reads a secret says so in
its package (`meta.fnox.wrap`: reference-nvim's avante reads `AVANTE_ANTHROPIC_API_KEY`), and the
value's reference is in your own values file, `~/.config/fnox/secrets.toml`, shipped by your own
private source's layer of fnox (`<you>/fnox`; anfs/fnox's README). A placeholder to start from,
with your vault and items in place of these:

```toml
# <your source>/packages/fnox/home/.config/fnox/secrets.toml: references only, never values
[secrets]
GH_TOKEN                 = { provider = "personal", value = "op://<vault>/<item>/<field>", env = "exec" }
AVANTE_ANTHROPIC_API_KEY = { provider = "personal", value = "op://<vault>/<item>/<field>", env = "exec" }
```

`provider` is your account's name in vsm (`vsm init`); `vsm secret add <NAME> --item <item>`
writes the line for you.
