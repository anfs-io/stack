# tmux

tmux and its plugin manager, [tpm](https://github.com/tmux-plugins/tpm), and nothing else: with
this package alone tmux behaves as it ships (prefix `C-b`, its own keys and status line). A
framework package (anfs-k0ski): it sets where configuration goes, and your settings, theme and
plugins come from a package of your own (or the example one, `rjayroach/tmux`).

## Where your settings go

`~/.config/tmux/tmux.conf` is this package's: it declares tpm, reads every
`~/.config/tmux/conf.d/*.conf` in name order, then runs tpm, which loads the plugins those files
declare. Put your settings in a file there (a package's own is `conf.d/20-<organisation>.conf`):

```tmux
# ~/.config/tmux/conf.d/20-me.conf
set -g prefix C-a
set -g @plugin 'tmux-plugins/tmux-sensible'
```

`prefix + I` installs a plugin you add (`prefix + U` updates them); a package that ships plugins
installs them from its own `post_install` (`tmux -c ~/.local/share/tmux/plugins/tpm/bin/install_plugins`).
Removing that package removes its file, and tmux is stock again at the next server start; the
plugins' clones stay in `~/.local/share/tmux/plugins` (tpm's `prefix + alt + u` removes the ones no
file declares).
