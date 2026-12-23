# ghostty

The Ghostty terminal (macOS), its ssh integration (`shell-integration-features = ssh-terminfo,ssh-env`,
which anfs/ssh's wrapper chains to), per-host colours and titles over ssh
(`~/.config/sh/20-tools/ghostty-ssh.sh`, its table `~/.config/ghostty/sshg-profiles.conf`), and
nothing else: Ghostty's own defaults otherwise. A framework package (anfs-k0ski): your settings
come from a package of your own (or the example one, `rjayroach/ghostty`).

## Where your settings go

`~/.config/ghostty/config` is this package's. Ghostty reads no folder, so the config includes
`~/.config/ghostty/config.d.index`, which this package writes: an optional `config-file` for each
`~/.config/ghostty/config.d/*.conf`, in name order, written again after every ppm run, so a
package's file (`config.d/20-<organisation>.conf`) comes and goes with the package. Ghostty reads
it at its next start, or on its reload (`cmd+shift+,`).

```
# ~/.config/ghostty/config.d/20-me.conf
macos-option-as-alt = true
```

A file you add by hand is included after the next ppm run. Removing the package removes the index
and `config.d/` when it is empty.
