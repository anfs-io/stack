# herdr-tui

herdr's original terminal app (`herdr`, from Homebrew): a TUI with its own background server,
workspaces, tabs and panes. Kept to try some day; not installed on the person's Macs.

It is not herdr-core. Agents run in the TUI's server, which neither the Herdr desktop app nor
herdr mobile see. For agents you want to watch from the app or the phone, use **anfs/herdr**
(herdr-core, `hc`) and **anfs/herdr-app**.

| Piece | How |
|---|---|
| `herdr` | `brew: [herdr]`, not pinned |
| `~/.config/herdr/config.toml` | none: herdr's own defaults. A framework package (anfs-k0ski): herdr reads one file and no folder, so a content package ships the whole file (a prefix, notifications) and its aliases |

`herdr integration install <agent>` is this TUI's: what it writes into Claude Code, OpenCode and
Pi reports only to the TUI's socket (`HERDR_*`), and does nothing under herdr-core. Making the
integrations follow the installed harnesses automatically is the optional unit
`units/herdr-tui.md` in the anfs docs. The facts behind it (what each integration writes, and that
it keeps anfs/claude's hooks) are in `units/remote-agents/01-herdr-laptop/log.md`.

anfs/firstmate runs on this TUI (its sessions and workspaces), so it depends on herdr-tui.
