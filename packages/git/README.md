# git

git, gh and git-filter-repo; aliases and helpers in `git.sh` (zsh and bash), nvim's git plugins, a global
ignore file.

## gh's token

With stack/fnox, `gh` gets `GH_TOKEN` from 1Password when it runs and your shell never holds it
(secrets: declared in `package.yml`, `meta.fnox.wrap`: `gh: [GH_TOKEN]`). The token is declared in
your values file, `~/.config/fnox/secrets.toml` (`vsm secret add GH_TOKEN --item github --field
token` writes the line; without `--item` it makes the item first). Without fnox, or without a value for it, `gh` uses its own login (`gh auth login`). See
stack/fnox's README.

## Commands

- `git account add [--host HOST] [--user USER]` — record your account at a git host (git's global
  `account.<host>.user`) and see that your ssh key is on it; gh adds it on github.com when signed
  in, else the key and the host's settings URL are printed. `-i` asks for both.
- `git account list` — `ACCOUNT STATUS KEYS`: each account, and whether a key here is on it.
- `git account remove <host>` — forget the account (asks; `-y`). Keys stay.

## In nvim

With the nvim package, nvim shows git right in the editor (gitsigns and vim-fugitive). The leader
key is `,`.

**While editing a file**, the left edge marks lines added, changed or deleted since the last
commit.

| Key | |
| --- | --- |
| `,gs` | show the change under the cursor (the old lines inline) |
| `,gb` | show who last changed each line, and when (press again to hide) |
| `:Gdiffsplit` | the whole file side by side with the last commit |

**The rest of the repo:**

| Key | |
| --- | --- |
| `,gdf` | the diff of every change not yet staged |
| `,gst` | status: one line per changed file (see below) |
| `,ga` / `,gc` / `,gp` | stage everything / commit / push |
| `,glg` | the log, with the files each commit changed |

In the status window, on a file: `=` shows its diff inline, `dv` side by side, `s` / `u` stages
/ unstages it, `cc` commits, `g?` lists the rest. Any git command also works as `:Git <args>`,
e.g. `:Git diff --staged`.
