# anfs/reference-herdr-tui

The anfs reference config (anfs-k0ski): the anfs author's own working setup, published to start from
and to show what can be customised and how. Layer `person`: it depends on its framework package.
Over anfs/herdr-tui (herdr's TUI, with herdr's defaults). herdr reads one `config.toml` and no
folder, so this package owns the whole file.

- `~/.config/herdr/config.toml`: herdr's commented defaults, with the prefix `ctrl+a` (tmux's in
  anfs/reference-tmux), `prefix+d` to detach, notifications through the system's service, and no
  pane history kept across server restarts.
- `~/.config/sh/20-tools/reference-herdr-tui.sh`: `hr` (herdr), `hri` `hrii` `hriu` (integration,
  install, uninstall), `hrr` (reload the config).

## Making it yours

The config is one file: start from a copy in a package of your own organisation
(`<org>/herdr-tui`, which layers over anfs/herdr-tui by name) and leave this package out. Removing
it gives herdr's defaults back (anfs-k0ski).
