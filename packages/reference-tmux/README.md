# anfs/reference-tmux

The anfs reference config (anfs-k0ski): the anfs author's own working setup, published to start from
and to show what can be customised and how. Layer `person`: it depends on its framework package and
writes only into that package's drop-in folders. Over anfs/tmux (tmux, tpm and
`~/.config/tmux/conf.d/`).

- `~/.config/tmux/conf.d/20-reference.conf`: the `C-a` prefix, vi copy mode, the mouse, windows and
  panes from 1, the status line on top, the keys (`|` and `-` split in the pane's directory,
  `H` `J` `K` `L` resize, `B` break the pane out, `P` paste, `R` reload, `S` swap panes, `W` swap
  windows), and the plugins: tmux-sensible, tmux-resurrect and tmux-continuum (saved every 15
  minutes, restored at start), vim-tmux-navigator, tmux-autoreload (with entr) and catppuccin
  (mocha). `@resurrect-processes` includes `~hc`, so a pane attached to a herdr-core terminal
  (`hc attach`, `agm session attach`) comes back attached after a restore.
- `~/.config/sh/20-tools/reference-tmux.sh`: `ta` attach, `tls` list, `tsrc` reload, `trs` and
  `trw` rename, `tsp` and `tsw` swap, `tswv` and `tswh` split, `tbp` break the pane, `tssh` the ssh
  agent's socket again, `tconf` edit the config.
- `~/.config/nvim/lua/plugins/vim-tmux-navigator.lua`: `C-h` `C-j` `C-k` `C-l` move between nvim's
  windows and tmux's panes alike (inside tmux).

## Making it yours

Install it as it is (`ppm install anfs/reference-tmux`), then change what you want in a file of your
own that loads after it: `~/.config/tmux/conf.d/30-<you>.conf` (tmux reads the folder in name order:
a later `set` wins, a `set -g @plugin` adds a plugin, `unbind` takes a key back). Or start from a
copy: put these files in a package of your own organisation, `<org>/tmux` (it layers over anfs/tmux
by name: `ppm install tmux` brings both), with your own names (`conf.d/20-<you>.conf`), and leave
this package out. Removing it gives the program back as anfs/tmux alone leaves it (anfs-k0ski).
