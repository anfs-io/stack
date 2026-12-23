# git

git, gh and git-filter-repo, `git account`, the setup steps (your identity, GitHub, your git
config in your repo), a global ignore file and `~/.config/git/config.d/` for your settings. A
framework package (anfs-k0ski): your settings, aliases and editor plugins come from a package of
your own (or the example one, `rjayroach/git`).

## Where your settings go

`~/.config/git/config` is yours: `git config --global` writes there (your identity, `git account`'s
accounts, gh's credential helper). git includes no folder, so the install puts one include first in
that file, of `~/.config/git/config.d.index`, which this package writes: an include of each
`~/.config/git/config.d/*.conf`, in name order, written again after every ppm run, so a package's
file (`config.d/20-<organisation>.conf`) comes and goes with the package. Being first, a line of
your own in `config` wins over a package's.

```ini
# ~/.config/git/config.d/20-me.conf
[pull]
	rebase = true
```

A file you add by hand is included after the next ppm run. Removing the package takes back only
what the install added: the include (when it was not there already), the file when the install
made it and nothing else is in it now (what it found is recorded in `~/.local/state/git/include`),
the index, and `config.d/` when it is empty.

## gh's token

With anfs/fnox, `gh` gets `GH_TOKEN` from 1Password when it runs and your shell never holds it
(secrets: declared in `package.yml`, `meta.fnox.wrap`: `gh: [GH_TOKEN]`). The token is declared in
your values file, `~/.config/fnox/secrets.toml` (`vsm secret add GH_TOKEN --item github --field
token` writes the line; without `--item` it makes the item first). Without fnox, or without a value for it, `gh` uses its own login (`gh auth login`). See
anfs/fnox's README.

## Commands

- `git account add [--host HOST] [--user USER]` — record your account at a git host (git's global
  `account.<host>.user`) and see that your ssh key is on it; gh adds it on github.com when signed
  in, else the key and the host's settings URL are printed. `-i` asks for both.
- `git account list` — `ACCOUNT STATUS KEYS`: each account, and whether a key here is on it.
- `git account remove <host>` — forget the account (asks; `-y`). Keys stay.
