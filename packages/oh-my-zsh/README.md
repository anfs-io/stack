# stack/oh-my-zsh

oh-my-zsh, its plugins and the powerlevel10k prompt, on top of stack/zsh. stack/zsh is a complete
shell without it (completion, history, options, keys, a prompt, the aliases our files call); this
package adds to that, and `ppm remove stack/oh-my-zsh` leaves the plain shell.

## What it ships

| File | What |
| --- | --- |
| `pins` | the three checkouts and the commit each is held at: oh-my-zsh, powerlevel10k, zsh-history-substring-search |
| `install.sh` | `post_install` clones each into `$XDG_DATA_HOME/omz` (oh-my-zsh at the top, the others in its `custom/`) and checks out its pin, detached; a checkout already at its pin is left alone, a moved pin is fetched and checked out. It also removes `custom/completions`, where stack/zsh kept generated completions before 0.2.0 (they would shadow `$PPM_FPATH`). `post_remove` removes the checkout and the caches (`$XDG_CACHE_HOME/oh-my-zsh`, `$XDG_CACHE_HOME/p10k-*`) |
| `~/.config/zsh/10-lib/oh-my-zsh.zsh` | sets `ZSH`, the theme and the plugins, turns oh-my-zsh's own updater off, puts its caches in `$XDG_CACHE_HOME/oh-my-zsh`, and sources `oh-my-zsh.sh`, once per shell (`zsrc` does not load it again). Returns at once when the checkout is not there |
| `~/.config/zsh/30-ui/p10k.zsh` | powerlevel10k's configuration (`p10k configure` wrote it) |
| `~/.config/zsh/instant-prompt.zsh` | powerlevel10k's instant prompt: stack/zsh's `.zshrc` sources this file, when a package ships it, before anything else |

## How it sits on stack/zsh

- **compinit runs once.** oh-my-zsh runs its own, after putting its plugins' directories on
  `fpath`; `$PPM_FPATH` is on `fpath` before it (stack/zsh's `00-env/zsh.zsh`). `.zshrc` then
  calls stack/zsh's `_zsh_compinit`, which sees compinit has run (`$_comps`) and only replays
  any `compdef` queued before it.
- **The prompt.** The snippet sets `ZSH_PROMPT_OWNER=oh-my-zsh` when a theme is set, and
  stack/zsh's `30-ui/prompt.zsh` then sets nothing.
- **History, options, keys** are stack/zsh's; oh-my-zsh's lib sets much the same. `HISTFILE` stays
  stack/zsh's (`$XDG_STATE_HOME/zsh/history`): oh-my-zsh only sets one when none is set.

## Updating

Change a commit in `pins` (the full id), bump the version, and `ppm install stack/oh-my-zsh`.
Nothing else moves the checkouts: oh-my-zsh's updater is off (`zstyle ':omz:update' mode disabled`).

## Tests

`bats packages/oh-my-zsh/tests </dev/null`: the snippet against a stub `oh-my-zsh.sh` (sourced once,
compinit once, no plain prompt, the plain shell when the checkout or the package is gone), and
`install.sh` against local bare repositories (pins checked out, a moved pin, `post_remove`). No
network. They use stack/zsh's test helper.
