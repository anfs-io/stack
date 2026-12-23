# tmux

tmux, with its config (`~/.config/tmux/tmux.conf`, catppuccin), tpm and its plugins (installed by
`post_install`), and nvim's pane navigation (vim-tmux-navigator).

## tmux-resurrect

`@resurrect-processes` includes `~hc`, so a pane attached to a herdr-core terminal (`hc attach`,
`agm attach`) comes back attached after a restore. agm's sessions are herdr-core's (anfs/herdr):
tmux is no session host of agm's.
