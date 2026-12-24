# anfs/oh-my-bash

oh-my-bash on top of anfs/bash, with its own theme, plugins and aliases unless a content package
sets others (anfs-k0ski). anfs/bash is a
complete shell without it (every package's aliases, functions and completions, through the `sh/`
tier); this package adds to that, and `ppm remove anfs/oh-my-bash` leaves the plain shell. It is
for interactive bash only: the login shell is not changed (`ppm_login_shell` stays anfs/zsh's).

## What it ships

| File | What |
| --- | --- |
| `pins` | the checkout and the commit it is held at |
| `install.sh` | `post_install` clones oh-my-bash into `$XDG_DATA_HOME/omb` and checks out its pin, detached; a checkout already at its pin is left alone, a moved pin is fetched and checked out. `post_remove` removes the checkout and its cache (`$XDG_CACHE_HOME/oh-my-bash`) |
| `~/.config/bash/10-lib/oh-my-bash.bash` | sets `OSH`, the theme, the plugins and the aliases when nothing earlier set them (oh-my-bash's template's: `font`, `git bashmarks`, `general`; a content package sets its own in the `00-env` band, anfs-k0ski) and the completions (`git ssh`, only where nothing else completes the command), turns oh-my-bash's updater off, puts its cache in `$XDG_CACHE_HOME/oh-my-bash` and `OSH_CUSTOM` in `~/.config/oh-my-bash`, and sources `oh-my-bash.sh`, once per shell. Returns at once when the checkout is not there |
| `~/.config/oh-my-bash/lib/bourne-shell.sh` | in place of oh-my-bash's own (a copy of Debian's `.bashrc`, which loads bash-completion a second time) |

Your own oh-my-bash plugins, aliases, themes and `*.sh` go in `~/.config/oh-my-bash/` (`OSH_CUSTOM`).

## How it sits on anfs/bash

- **Our aliases win.** The rc loads band-major: this file is `bash/10-lib`, so every package's
  `sh/20-tools` and `sh/30-ui` come after it and win a name both define.
- **The prompt.** The theme sets `PS1` from its prompt hook, which oh-my-bash appends to
  `PROMPT_COMMAND`. What other packages put there (mise's hook, before; ssh's, after) stays; an
  entry a theme dropped by assigning is put back.
- **Completion.** bash-completion is anfs/bash's, loaded once. oh-my-bash's completions are
  loaded only for a command with none and none bash-completion would load on first use; a tool's
  own (`anfs_complete`, in 20-tools) is not pre-empted.
- **cd.** oh-my-bash's `cd` alias (its directory stack, and `2`..`9`) is removed: it calls
  `builtin cd`, past mise's `cd` function.
- **History, options, keys** are oh-my-bash's (anfs/bash sets none): `histappend`, a large
  history with `history -a` at each prompt, `autocd`, `cdspell`, case-insensitive
  completion, Up/Down prefix search.

## Updating

Change the commit in `pins` (the full id), bump the version, and `ppm install anfs/oh-my-bash`.
Nothing else moves the checkout: oh-my-bash's updater is off (`DISABLE_AUTO_UPDATE=true`); don't
run `omb update`.

## Tests

`bats packages/oh-my-bash/tests </dev/null`: the snippet against a stub `oh-my-bash.sh` (sourced
once, the prompt, `PROMPT_COMMAND` chained, a tool's completion, our aliases, the cd alias gone, the
plain shell when the checkout or the package is gone), and `install.sh` against a local bare
repository. No network. They use anfs/zsh's test helper.
