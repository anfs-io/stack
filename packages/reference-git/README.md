# anfs/reference-git

The anfs reference config (anfs-k0ski): the anfs author's own working setup, published to start from
and to show what can be customised and how. Layer `person`: it depends on its framework package and
writes only into that package's drop-in folders. Over anfs/git (git, gh, `git account` and
`~/.config/git/config.d/`). Your own `~/.config/git/config` stays yours: `git config --global`
writes there, and a value there wins over this package's.

- `~/.config/git/config.d/20-reference.conf`: the identity, `main` as the first branch, `pull`
  rebases (with `autoStash` and `updateRefs`), rerere, `fetch` prunes.
- `~/.config/sh/20-tools/reference-git.sh`: `gacp` (add, commit, push), `gmv`, `gpl`, `git-status`,
  `git-reorg`, `gh-create-repos`, in zsh and bash.
- `~/.config/nvim/lua/plugins/git.lua`: gitsigns and vim-fugitive (below).

## In nvim

With the nvim package, nvim shows git right in the editor (gitsigns and vim-fugitive). The leader
key is `,`.

**While editing a file**, the left edge marks lines added, changed or deleted since the last commit.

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

In the status window, on a file: `=` shows its diff inline, `dv` side by side, `s` / `u` stages /
unstages it, `cc` commits, `g?` lists the rest. Any git command also works as `:Git <args>`, e.g.
`:Git diff --staged`.

## Making it yours

Install it as it is (`ppm install anfs/reference-git`), then change what you want in a file of your
own that loads after it: `~/.config/git/config.d/30-<you>.conf` (included after this one: your
`[user]` there is the identity git uses), or a line in your own `~/.config/git/config`, which wins
over every file of config.d. Or start from a copy: put these files in a package of your own
organisation, `<org>/git` (it layers over anfs/git by name: `ppm install git` brings both), with
your own names (`config.d/20-<you>.conf`), and leave this package out. Removing it gives the program
back as anfs/git alone leaves it (anfs-k0ski).
