# anfs/oh-my-zsh

oh-my-zsh on top of anfs/zsh, with oh-my-zsh's own defaults (the `robbyrussell` theme, the `git`
plugin). anfs/zsh is a complete shell without it (completion, history, options, keys, a prompt,
the aliases our files call); this package adds to that, and `ppm remove anfs/oh-my-zsh` leaves the
plain shell. A framework package (anfs-k0ski): the theme, the plugins and powerlevel10k's
configuration are a content package's.

## Your theme and plugins

Set them in the `00-env` band, which loads before this package's `10-lib` file, in a content
package of your own (or by hand, `~/.config/zsh/00-env/90-local.zsh`):

```zsh
# ~/.config/zsh/00-env/20-me.zsh
ZSH_THEME="powerlevel10k/powerlevel10k"    # checked out by this package; empty: anfs/zsh's prompt
plugins=(git docker kubectl)
```

powerlevel10k's own configuration (`p10k configure` writes it) goes in a `30-ui/` file of the same
package, and its instant prompt in `~/.config/zsh/instant-prompt.zsh`, which anfs/zsh's `.zshrc`
sources first when a package ships it.

## What it ships

| File | What |
| --- | --- |
| `pins` | the three checkouts and the commit each is held at: oh-my-zsh, powerlevel10k, zsh-history-substring-search |
| `install.sh` | `post_install` clones each into `$XDG_DATA_HOME/omz` (oh-my-zsh at the top, the others in its `custom/`) and checks out its pin, detached; a checkout already at its pin is left alone, a moved pin is fetched and checked out. It also removes `custom/completions`, where anfs/zsh kept generated completions before 0.2.0 (they would shadow `$PPM_FPATH`). `post_remove` removes the checkout and the caches (`$XDG_CACHE_HOME/oh-my-zsh`, `$XDG_CACHE_HOME/p10k-*`) |
| `~/.config/zsh/10-lib/oh-my-zsh.zsh` | sets `ZSH`, the theme and the plugins when nothing earlier did (oh-my-zsh's defaults), turns oh-my-zsh's own updater off, puts its caches in `$XDG_CACHE_HOME/oh-my-zsh`, and sources `oh-my-zsh.sh`, once per shell (`zsrc` does not load it again). Returns at once when the checkout is not there |

## How it sits on anfs/zsh

- **compinit runs once.** oh-my-zsh runs its own, after putting its plugins' directories on
  `fpath`; `$PPM_FPATH` is on `fpath` before it (anfs/zsh's `00-env/zsh.zsh`). `.zshrc` then
  calls anfs/zsh's `_zsh_compinit`, which sees compinit has run (`$_comps`) and only replays
  any `compdef` queued before it.
- **The prompt.** The snippet sets `ZSH_PROMPT_OWNER=oh-my-zsh` when a theme is set, and
  anfs/zsh's `30-ui/prompt.zsh` then sets nothing.
- **History, options, keys** are anfs/zsh's; oh-my-zsh's lib sets much the same. `HISTFILE` stays
  anfs/zsh's (`$XDG_STATE_HOME/zsh/history`): oh-my-zsh only sets one when none is set.

## Updating

Change a commit in `pins` (the full id), bump the version, and `ppm install anfs/oh-my-zsh`.
Nothing else moves the checkouts: oh-my-zsh's updater is off (`zstyle ':omz:update' mode disabled`).

## Tests

`bats packages/oh-my-zsh/tests </dev/null`: the snippet against a stub `oh-my-zsh.sh` (sourced once,
compinit once, no plain prompt, the plain shell when the checkout or the package is gone), and
`install.sh` against local bare repositories (pins checked out, a moved pin, `post_remove`). No
network. They use anfs/zsh's test helper.
