# rjayroach-git

The person's git aliases and helpers (`gacp`, `gmv`, `gpl`, `git-status`, `git-reorg`,
`gh-create-repos`, in `rjayroach-git.sh`, zsh and bash) and nvim's git plugins, over anfs/git
(anfs-k61py: anfs/git is common, a person's own config is theirs). Here until the person's own
extensions repo exists; then it moves there.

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
