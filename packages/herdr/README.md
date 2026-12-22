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
| config (optional: `shell`, `draft_wait`, templates) | `~/.config/herdr-core/` | yours; nothing is shipped |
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
- Linux: as `systemd-run --user` units. On a server, a core that should outlive your SSH login
  needs `sudo loginctl enable-linger <user>`, once. hc says so.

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

agm (the kernel's agent manager) runs a space's long-running agents interactively, each in a
terminal you can join, on a session host (`agm help hosts`). This package is one:
`meta.session_host` names it `herdr-core`, at priority 20 (tmux's is 10), so agm uses it when both
are installed, unless `AGM_SESSION_HOST` says otherwise. Its adapter,
`~/.local/lib/agm.d/herdr/session-host`, speaks the core's socket API (JSON-RPC, through
`hc connect`):

| agm | herdr-core |
|---|---|
| start `<id>` --cwd --env-file -- argv | `terminal.run` with the labels `agm.id`, `agm.space`, `agm.role` and the name `agm-<id>` (1-32 of a-z 0-9 - _; a long id is cut and ends in a hash). The file's variables go in `env`, and a fixed `sh` wrapper unsets every other one (the core's are the login shell's) but the terminal's identity (`TERM`, `TERM_PROGRAM*`, `COLORTERM`, `HC_*`). No `keep` |
| list, status | `terminal.list` by the label. working is running, idle and done are idle, blocked and error are blocked (a second line says why: the program's kind, permission, question or auth, or error; anfsd's `agent.waiting`), never reported is unknown; finished is exited |
| deliver | `terminal.send` with `if: idle`: the core holds it while you are typing a draft, and refuses a blocked program. 75 (agm tries again) when working or blocked. A program that never reports its status is sent to as it is |
| attach, logs | `hc attach`; `terminal.read` (`--follow`: `hc attach --observe` at a terminal, else read again every 2 s) |
| stop | `terminal.kill`, then `terminal.rm` |
| events | `events.subscribe` by the label: a status word a line, `resync` after `missed` or `restarted`, `exited` at the end; the connection lost ends it (1), and agm re-lists |

The adapter checks the core's protocol generation (`hello`) and refuses one it does not know.
After the core stops (`hc server stop`, a reboot) an agent's terminal is finished: agm starts it
again, and its harness's adapter resumes the conversation. A core restart or update leaves it
running.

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
