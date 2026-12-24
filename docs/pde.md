
# PDE - Personal Development Environment

## Usage

The `pde` category of [stack](../README.md), an anfs default source: the packages that declare
`categories: [pde]`. wsm, which used to live here, is part of anfs now.

```bash
ppm list --categories=pde
ppm install [PACKAGE]
```

## Framework and content

The packages here that configure a program are frameworks (anfs-k0ski): each installs the program
and its plugin manager and gives it a drop-in folder its main file loads, with the program's own
defaults and no one's opinions. What makes it yours (a prefix, a theme, plugins, keys, aliases) is
a content package: one of your own source's, layer `person`, which depends on the framework and
writes only into its folders, so removing it gives the program back stock. anfs's reference config,
the packages `anfs/reference-<program>` ([the reference](reference.md)), is one to start from.

| Framework | Drop-in folder |
| --- | --- |
| tmux | `~/.config/tmux/conf.d/*.conf` |
| nvim | `~/.config/nvim/lua/config/*.lua`, `lua/plugins/*.lua` (and `lsp/`, `treesitter/`), `lua/filetypes/*.lua` |
| git | `~/.config/git/config.d/*.conf` |
| ghostty | `~/.config/ghostty/config.d/*.conf` |
| zsh, bash, cli | the shell's bands: `~/.config/sh/<band>/*.sh`, `~/.config/zsh/<band>/*.zsh`, `~/.config/bash/<band>/*.bash` |
| oh-my-zsh, oh-my-bash | their settings (`ZSH_THEME`, `plugins`; `OSH_THEME`, `plugins`, `aliases`) in the `00-env` band |
| ssh | `~/.ssh/config.d/*.conf` |
| hammerspoon | `~/.hammerspoon/init.d/*.lua` |
| mise | `~/.config/mise/conf.d/*.toml` |

## Common Packages

```bash
ppm install zsh git nvim tmux
```

### Shortcut to install all packages

```bash
ppm install @pde
```


### 1Password

Installs the 1Password CLI and desktop app, points ssh at the 1Password SSH agent so private
keys stay off the filesystem, and forwards a service account token to remote hosts so the `op`
there can authenticate. Secrets themselves are declared in fnox; `opm` creates and
rotates the vaults and service accounts. See `packages/1password/README.md`.

```bash
opm create lgat          # vault + service account + token
cd ~/spaces/lgat && opm link lgat
ssh vm1                           # credentials follow you to the remote
```

### Claude

Installs the latest claude code via mise. claude code depends on Node

### Cli

The command-line toolset every shell gets (bat, fzf, htop, tree) and fzf's key bindings for bash
and zsh. `bash` and `zsh` both depend on it, so the tools are the same whichever shell is
installed. Aliases, functions, a pager and readline's keys (`~/.inputrc`) are a content package's
(below).

### Git

git, gh and git-filter-repo, a global ignore file, `git account`, and `~/.config/git/config.d/`
for your settings (a content package's file there, or yours)

### Mise

mise is part of anfs's base install (install.sh brews it); packages declare the tools they want
in `home/.config/mise/conf.d/<tool>.toml`. Node is `anfs/node`.

### Nvim

Neovim, its plugin manager (lazy.nvim), the language packages' extension points (Mason,
lspconfig, nvim-treesitter) and the folders a content package fills: `lua/config/`,
`lua/plugins/`

### Oh My Bash

oh-my-bash on top of anfs/bash, at a pinned commit, with its own defaults (the `font` theme, the
`git` plugin, the `general` aliases) unless an earlier band sets `OSH_THEME`, `plugins` or
`aliases`. Removing it leaves the plain shell.

### Oh My Zsh

oh-my-zsh on top of anfs/zsh, at a pinned commit (powerlevel10k and
zsh-history-substring-search checked out beside it, there to choose), with its own defaults (the
`robbyrussell` theme, the `git` plugin) unless an earlier band sets `ZSH_THEME` or `plugins`.
Removing it leaves the plain shell.

### SSH

- Wraps `ssh` once, in bash and zsh, and runs `ssh.connecting` and `ssh.disconnected`: packages
  extend ssh by adding handlers with `anfs_hook_add` (1password forwards its token, ghostty themes the terminal),
  rather than each defining a competing wrapper or a separate command you have to remember to
  type. See `packages/ssh/README.md`.
- Mounting directories on remote hosts over ssh is its own package: `remotefs` (utils)
-  to pull a keys file to `$HOME/.ssh/authorizied_keys`:
```bash
PPM_SSH_AUTHORIZED_KEYS_URL=https://github.com/[USERNAME].keys ppm install ssh
```
- mount/unmount remote host directories at `$HOME/mnt/host`
```bash
ssh_mount host path
ssh_umount host
```

### Tmux

tmux and its plugin manager (tpm), stock tmux otherwise: your settings and plugins go in
`~/.config/tmux/conf.d/*.conf`

### Vsm

Your vaults and secrets for fnox, on any backend through a plugin per backend (anfs/1password ships
1Password's). `vsm init` records your accounts in your source and gives fnox a provider per
account; `vsm vault add` declares and makes the vaults working secrets live in; `vsm item`
lists, adds and moves the items in them, each beside the fnox secrets that use it; `vsm validate`
checks the rules, such as no working secret in Private (`validate installed`), and `vsm status`
the accounts and vaults now. See `packages/vsm/README.md`.

```bash
vsm init                                  # your accounts, from the backends
vsm vault add my-dev --purpose dev
vsm item ls                               # items, their fields' names, who uses them
vsm item add OpenAI --vault my-dev        # the value at a hidden prompt, or piped in
vsm item mv github --to my-dev            # and the references to it rewritten
vsm status                                # accounts signed in, vaults there and stamped
vsm validate; vsm validate installed      # references, committed; providers, private vaults
```

### Zsh

Plain zsh, complete with no framework: completion, history in XDG state, options, keys, a fast
prompt with the git branch, and `zsrc` to reload. Every package's aliases and functions are in the
`sh/` tier, the same in zsh and bash.
