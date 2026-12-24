# herdr

herdr-core (`hc`): it runs programs and coding agents in terminals that stay alive after you
leave. You can list them, attach, read, send and wait, and agents can start other agents. "Core
draws nothing": the UI is the Herdr desktop app (anfs/herdr-app), herdr mobile (later), or `hc`
itself. This is not herdr's older TUI (`herdr`), which is anfs/herdr-tui.

Why and how it was chosen: `units/remote-agents/01-herdr-laptop/` in the anfs docs (the plan,
and the facts in its log).

## What gets installed, and where

| Piece | Where | How |
|---|---|---|
| herdr-core, at least `HERDR_CORE_MIN` (install.sh) | `~/.local/bin/herdr-core`, `~/.local/bin/hc` | the vendor installer (`https://releases.herdr.dev/core/install.sh`), run by `post_install` with `HC_VERSION` |
| macOS: `Herdr Core.app` (signed by Herdr, team 2W9652Q7QR) | `~/.local/share/herdr-core/` | the same installer; both links point into it |
| `hca`, `hc` completion (bash, zsh) | `~/.config/sh/20-tools/herdr.sh` | linked |
| the `claude` template (agm's ad-hoc Claude) | `~/.config/herdr-core/templates/claude.md` | linked; the rest of `~/.config/herdr-core/` (`shell`, `draft_wait`, your own templates) is yours |
| state: terminals, screens, history, logs, the socket | `~/.local/state/herdr-core/<session>/` | the core's |

The pin is a **minimum**. `ppm install herdr` runs the installer only when no core is installed or
the installed one is older than the pin, so it never downgrades. `ppm upgrade` (or `ppm upgrade
herdr`) moves the core to the newest release: install.sh's `upgrade_check` reads
`https://releases.herdr.dev/core/latest.json` (all `ppm upgrade -n` does), and its `upgrade` runs
the vendor installer for that version when it is newer. The Herdr app and `hc update` move it
forward too. Terminals keep running (on macOS the core restarts and its kept terminals come back). Builds exist for macOS and Linux, on x86_64 and
aarch64. Linux builds are static. On Linux the package declares `curl` and `tar`.

**No service.** `hc`, or the app, starts the core when it needs one:
- macOS: as a one-shot launchd job, so quitting the app doesn't end it. Nothing goes in
  `~/Library/LaunchAgents`.
- Linux: as `systemd-run --user` units (`hc-serve-*`, `hc-hold-*`), which systemd ends with your
  user manager at your last logout unless you linger. anfs/linger, which this package depends on,
  turns linger on at install (shown in the plan; its remove turns it off when anfs did, anfs-fdl9a).
  hc also turns linger on itself when it starts a
  core (`loginctl enable-linger`, where polkit lets you: Debian 13 does) and says so; where it
  cannot, a core that should outlive your SSH logins needs `sudo loginctl enable-linger -- <user>`,
  once. `ppm install` says when linger is off, and `agm validate installed` has a row for it (the
  session host's `check`). Tested on Debian 13 (arm64, a pmm VM, 2026-12-23): with linger on, agents ran on
  through a logout of every SSH session; with it off, the core and every terminal ended with the
  last one.

A newly started core takes its environment from your non-interactive login shell (`.zprofile`,
`.zshenv`), not from whatever started it. `hc server restart --fresh`, run outside herdr, takes the
current shell's.

## Starting agents: the launch rule

| How | Through your interactive shell? | Keys from fnox's wrappers? |
|---|---|---|
| The app's agent menu, or typing `pi` in a pane's shell | yes (`$SHELL -lic …`) | yes |
| `hca pi`, `hca --bg --name fix claude` | yes | yes |
| `hc run pi`, `hc run --bg claude` | no: exec'd directly | **no** |
| a template's `command: pi` | no: `sh -c` | **no**: write `command: zsh -lic pi` |

fnox's wrappers are shell functions defined by your interactive shell, so anything that doesn't go
through it starts pi or opencode without their API keys. Claude Code uses its own login and works
either way.

`hca [hc run options] [--] <agent> [args...]` is `hc run <options> -- "$SHELL" -lic '<agent>
<args...>'`, with each argument single-quoted. `--bg`, `--name`, `--cwd`, `--on`, `--label`,
`--parent`, `--timeout`, `--keep` and the rest go to `hc run`. `HCA_SHELL` picks another shell
than `$SHELL`; with `--on`, give the other machine's path to it.

**After the core restarts** (`hc server stop`/`start`, a reboot), a kept terminal (an app pane, or
`hca --keep`) comes back as a shell in the same folder, not as the agent (tested 2026-12-12 with
pi). That shell is yours, so the keys apply: start the agent again, `pi -c` to continue its last
session. A terminal from `hc run`/`hca` without `--keep` ends with the core.

A template (`~/.config/herdr-core/templates/<name>.md`):

```markdown
---
description: Read-only code review. Give it file paths and scope.
command: zsh -lic pi
---
You are a focused review agent. ...
```

Agents report their own state (working, blocked, done, idle) through OSC 7501. pi, opencode and
Claude Code do so themselves, so nothing is written into their config for herdr-core.
(`herdr integration install` belongs to the TUI: anfs/herdr-tui.)

## agm's session host

agm (the kernel's agent manager) runs a space's sessions (an agent in its harness; one of them may
hold the space's coordinator), each in a terminal you can join, on a session host (`agm help hosts`). This package is one:
`meta.session_host` names it `herdr-core`: agm's only session host. Its adapter,
`~/.local/lib/agm.d/herdr/session-host`, speaks the core's socket API (JSON-RPC, through
`hc connect`), always on one core: **`HC_SESSION=anfs`** for everything agm runs (`AGM_HC_SESSION`
overrides it, for tests), never the calling terminal's (`HC_TERMINAL_SOCKET` is dropped).

Names and labels (anfs-1msga): a terminal's **name** is for machines, agm's: the space's wsm id and a
random suffix (`hw276xomqt-k3f9`). Its **labels** say what it is: `org`, `space` (the rest of the
space's wsm path; none for an organisation's root space), `harness`, `model`. agm
finds its terminals by label through the core's own filter (`terminal.list` labels, as `hc ls
--label`); a terminal without an `org` label is never taken for agm's.

| agm | herdr-core |
|---|---|
| start `<name>` [--cwd] [--env-file] [--label K=V]... [--keep] -- argv | `terminal.run` with that name and labels, `outlive_parent`, `keep` when asked. With a file, its variables go in `env` and a fixed `sh` wrapper unsets every other one (the core's are the login shell's) but the terminal's identity (`TERM`, `TERM_PROGRAM*`, `COLORTERM`, `HC_*`); without one (an ad-hoc session) the core's environment. A program with no `/` is started by its path: hc would take a bare `claude` for the template of that name |
| list [--label K=V]... | `terminal.list` by those labels: name, status, created, labels |
| status | working is running, idle and done are idle, blocked and error are blocked (a second line says why: the program's kind, permission, question or auth, or error; anfsd's `agent.waiting`), never reported is unknown; finished is exited |
| deliver | `terminal.send` with `if: idle` when idle: the core holds it while you are typing a draft, and refuses a blocked program. 75 (agm tries again) when working or blocked. `done` (a turn ended, not yet seen) and a program that never reports are sent to as they are: hc's `--if idle` refuses `done` |
| attach, logs | `hc attach`; `terminal.read` (`--follow`: `hc attach --observe` at a terminal, else read again every 2 s) |
| stop | `terminal.kill`, then `terminal.rm` |
| wait | `terminal.wait`: until it stops working, then its word (`deliver --wait`: `terminal.send` with `wait`) |
| watch [--label K=V]... | one `events.subscribe` by those labels: each change of agm's terminals, name, word, directory (`agm session watch`, which anfsd keeps running); terminals on other machines (`hc machine`) included. It never starts the core (every other hc call does): while the core is stopped it waits (`AGM_HC_POLL`, 2 s), and it ends when the core stops |
| events | `events.subscribe` by the terminal's org, this one's by address: a status word a line, `resync` after `missed` or `restarted`, `exited` at the end; the connection lost ends it (1), and agm re-lists |
| check | not the core's (`hc connect` would start one): macOS ok (launchd); Linux, `loginctl`'s Linger for you, ok when on, 1 when off or there is no systemd user manager (`agm validate installed`'s host row) |

Every program gets `AGM_SESSION_NAME` (its terminal's name: who `agm session send` says a message is
from, and the holder `agm session claim` and anfs/claude's hook record, so `agm session ls` marks the
terminal that holds its space's coordinator).
`AGM_HC_SOCKET` points the adapter at a core with a socket of its own (a scratch core).

The adapter checks the core's protocol generation (`hello`) and refuses one it does not know.
After the core stops (`hc server stop`, a reboot) an agent's terminal is finished; a kept one
(`--keep`) comes back as a shell in its folder, where `claude --continue` carries on. A core
restart or update leaves it running.

## Claude in a space, by hand: the `claude` template

`hc run claude`, from inside a space, starts Claude Code named and labelled as agm's are: the
template runs `agm session create claude --keep`, which starts it in its own terminal on the `anfs`
core (labelled org, space, harness; kept, so after a reboot it comes back as a shell in its folder,
where `claude --continue` carries on) and prints its friendly name. Outside an organisation's spaces
it refuses. A task given to the template (`hc run claude "fix x"`) is not passed on: send it
after (`agm session send <name> "fix x"`, or `HC_SESSION=anfs hc send <name> "fix x"`).

| To | Run |
|---|---|
| start one in this space | `hc run claude` (or `agm session create claude --keep`; `--model <m>`) |
| list them, friendly name beside the raw one | `agm session ls` |
| join one | `agm session attach anfs/marketing/1` (the session holding a space's coordinator: `agm session attach anfs/marketing`) |
| pick one in hc's own picker | `HC_SESSION=anfs hc`, or `HC_SESSION=anfs hc attach <name>` |
| leave it running | `C-\` detaches |

Ad-hoc ones are numbered in their space by start order among the live ones (`anfs/marketing/1`,
`/2`): when the first ends, the second becomes 1. Your own `hc` commands reach the `anfs` core only
with `HC_SESSION=anfs`; your other terminals stay in yours.

## Security

- Anyone who can connect to the core's socket can **run commands, and read and write files, as
  you**. There is no API password and no per-client check. Other programs running as your user
  are inside that boundary.
- On macOS the socket is under `~/.local/state/herdr-core/<session>/`. On Linux it is under
  `$XDG_RUNTIME_DIR/herdr-core/` (`/run/user/<uid>/herdr-core/`).
- The core makes those directories 0700, but doesn't fix the permissions of directories that
  already exist. Keep `HC_SOCKET`, or a custom `socket`, in a directory only you can enter.
- Sessions (`HC_SESSION`) are not security boundaries.
- The state directory holds terminal output and saved screens, which may contain secrets. It is
  not encrypted.
- Remote access is SSH's: it handles login, host keys and encryption, and hc adds nothing on top.
  Never forward the raw socket.
- Updates are checked by SHA-256 against an HTTPS manifest. On macOS the bundle's code signature
  is checked as well.

## Other machines (later)

A Linux host joins with `hc machine add <ssh-host> [--name box]` (`--install` copies this hc there),
then `hc run --on box …`. Its programs and state stay on that machine; your local core lists its
terminals with yours. Setting this up, and the phone, is `units/remote-agents.md`'s later part.

## Removing

`ppm remove herdr` first checks whether the core is running.
- **If it is**, it asks whether to stop it, which ends every terminal and agent in it; kept
  terminals come back at the next start. `-y` stops it without asking. Without a terminal and
  without `-y`, it refuses.
- **Then** it deletes `~/.local/bin/{hc,herdr-core}` and `~/.local/share/herdr-core`.
  `~/.local/bin/hc` is deleted only if it is the installer's link.
- **Kept:** the state (`~/.local/state/herdr-core`) and your config (`~/.config/herdr-core`).

A reinstall (`ppm install -r herdr`) leaves the core alone.

## Tests

`timeout 300 bats packages/herdr/tests/<file>.bats </dev/null`. install.bats and shell.bats use a
stub installer, a stub `hc` and a temp HOME, and never start a real core. session-host.bats runs
the adapter against a real core (skipped without `hc`): one for the file, in a scratch `HC_SESSION`
with its socket and state in the test's temp directories, stopped at the end, and a stub agent
that reports its state as the harnesses do.
