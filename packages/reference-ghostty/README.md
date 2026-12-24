# anfs/reference-ghostty

The anfs reference config (anfs-k0ski): the anfs author's own working setup, published to start from
and to show what can be customised and how. Layer `person`: it depends on its framework package and
writes only into that package's drop-in folders. Over anfs/ghostty (Ghostty, its ssh integration,
the colour helpers and `~/.config/ghostty/config.d/`).

- `~/.config/ghostty/config.d/20-reference.conf`: Option as Alt (for nvim, tmux and readline), copy
  on select, paste protection, the mouse hidden while typing, windows restored, no prompt on closing
  and a long scrollback.
- Per-host colours over ssh: `~/.config/sh/20-tools/ghostty-ssh.sh` handles anfs/ssh's
  `ssh.connecting` and `ssh.disconnected` hooks with anfs/ghostty's `set_bg` and `tab_title`, from
  the table `~/.config/ghostty/sshg-profiles.conf` (a glob, a colour, a title: prod red, staging
  amber, a Raspberry Pi; anything else blue). `$GHOSTTY_SSHG_PROFILES` points at a table of your
  own.

## Making it yours

Install it as it is (`ppm install anfs/reference-ghostty`), then change what you want in a file of
your own that loads after it: `~/.config/ghostty/config.d/30-<you>.conf` (Ghostty reads them in name
order: a later value wins), and `GHOSTTY_SSHG_PROFILES=<your table>` in a `00-env` file of yours. Or
start from a copy: put these files in a package of your own organisation, `<org>/ghostty` (it layers
over anfs/ghostty by name: `ppm install ghostty` brings both), with your own names
(`config.d/20-<you>.conf`), and leave this package out. Removing it gives the program back as
anfs/ghostty alone leaves it (anfs-k0ski).
