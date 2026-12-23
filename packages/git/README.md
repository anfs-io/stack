# git

git, gh and git-filter-repo, `git account`, the setup steps (your identity, GitHub, your git
config in your repo) and a global ignore file. A person's own aliases and editor plugins layer
over it from their own package (the person's: anfs/rjayroach-git).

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
