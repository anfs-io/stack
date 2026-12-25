# claude

Claude Code, installed by mise (`.config/mise/conf.d/claude.toml`), the `cc` shortcuts (`.config/sh/20-tools/claude.sh`, in zsh and bash), `claude-import` (a project's sessions and memory brought from another Mac), anfs's coordinator adapter for Claude Code, and `ANFS_TEST_UNSET`'s `CLAUDE` (`.config/sh/00-env/claude.sh`: anfs's tests clear every variable under the prefixes it names, so core's tests name no harness; core AGENTS.md, "Testing").

## The cc shortcuts

| Shortcut | Runs |
| --- | --- |
| `cc [args]` | `claude [args]` on a cleared screen |
| `cc-continue [args]` | `cc --continue` |
| `cc-resume [id] [args]` | `cc --resume <id>`: the id given, else this shell's last session, else none (the picker) |
| `cc-yolo`, `cc-yolo-continue`, `cc-yolo-resume` | the same with `--dangerously-skip-permissions` |
| `cc-version` | `claude --version` |

Each shell remembers the session its last `cc*` ran, in `CC_SESSION_ID` (a plain shell variable, not exported): quit Claude, then `cc-resume` (or `cc-yolo-resume`) with no argument brings that session back, as often as you like. Another shell has its own; nothing is written to a file shared between shells. claude's screen, output and exit status are untouched.

How the id is known, without reading claude's output:

- **A new session**: `cc` makes the id (`uuidgen`, lowercased; else `/proc/sys/kernel/random/uuid`) and passes `--session-id <id>`.
- **`--resume <uuid>`** (`cc-resume <id>`, or the remembered one): that id; claude keeps a resumed session's id unless `--fork-session` (`claude --help`). A `--session-id` you pass yourself is used as given.
- **`--continue`, the picker (`--resume` with no id), `--resume <name or search>`, `--fork-session`, `--from-pr`, `--teleport`**: claude decides, so after it exits the id is that of the newest transcript Claude Code wrote during the run, `${CLAUDE_CONFIG_DIR:-~/.claude}/projects/<cwd>/<id>.jsonl` (`<cwd>`: the directory, physical then as given, each character not a letter or digit a `-`), newer than a marker `$TMPDIR/cc-session.<shell pid>` made just before the run and removed after. Only names and mtimes are read. Nothing written in the run (or a session in another directory): the remembered id stays as it was. Two sessions running in the same directory at once can confuse this case only; the first two never.
- **Subcommands** (`cc doctor`, `cc mcp ...`), `--help`, `--version` and `--no-session-persistence` run claude as is and remember nothing.

A session changed inside claude (`/clear`, `/resume`) is not followed: the id remembered is the one the run started with (or, in the third case, the newest written).

## The coordinator adapter

Core does not depend on any one coding agent: it owns what every harness uses (the coordinator's lease, events, `agm __listen --hook`, each space's `agm.coordinator` policy, anfsd's summary of what waits, through `agm message count`), and the glue for one harness is that harness's package. This is Claude Code's (agents/06b, 06b2, the status line; moved out of anfs/anfs and anfs/wsm by agents/06's to-stack). Both scripts are wsm's extension (they implement wsm's contract: the spaces' home, the coordinator's lease, `agm __listen --hook`, the `agm.coordinator` and `wsm.anfs` that `wsm install` records), `~/.local/lib/wsm.d/claude/` (one directory link: core's AGENTS.md, "Linking"), and source core's `~/.local/lib/anfs/*.sh` beside it.

The adapter has no setting of its own (agents/06's anfs-key): whether anfs acts in a space is the space's choice, `wsm.anfs: enabled|none` in its `space.yml` (recorded by `wsm install`), else the machine's `WSM_ANFS` (wsm's setting: `wsm config set WSM_ANFS=none`; default `enabled`), as core's `anfs_space_enabled` answers for every harness. In a space where it is `none`, every entry does nothing: no claim, no listen, no takeover, no brief, no messages line, no status line. `ANFS_COORDINATOR=off` and `ANFS_MESSAGE_HINT=off` stay one session's environment.

| Path | What |
| --- | --- |
| `~/.local/lib/wsm.d/claude/hook <entry>` | The adapter, run by Claude Code from the hooks below: claims and holds a space's `coordinator` lease for its session, listens for the space's events, prints the messages line and the status line |
| `~/.local/lib/wsm.d/claude/settings install\|remove\|status` | The writer of those hooks and the status line into `~/.claude/settings.json`; `post_install` runs `install`, `post_remove` runs `remove` (the package's own copy: `post_remove` runs after the unstow) |

### ~/.claude/settings.json

- User scope: one place, every session on the machine. The package keeps **its own hooks, and nothing else**, there: the file is merged, never overwritten (Claude Code writes it too, `/config`); the person's keys and hooks (herdr's) stay, theirs first in an event's list.
- Its own are the handlers whose `command` ends `/wsm.d/claude/hook`: the adapter's absolute path, exec form (`args`, no shell): SessionStart `session-start` (10 s) and `listen --max 86340` (`asyncRewake`, timeout 86400), Stop `listen` (the same), UserPromptSubmit `prompt` (5 s), SessionEnd `session-end` (3 s), the same for every space.
- Unchanged: not rewritten (`claude settings: up to date`). A file that is not a JSON object, or `settings.json` as a link, is refused, saying so (exit 1; ppm reports it). Remove deletes the file when nothing else is left in it, never `~/.claude/`. `settings.local.json` is never read or written, nor any space's `.claude/`.
- `settings status` prints `claude settings: <state> (~/.claude/settings.json)`: `ok`, `missing` (none of ours there: Claude Code may not be used), or `outdated`, `invalid`, `refused`, which also warn, naming the fix, and exit 1.

### The status line

- In the same writes: `"statusLine": {"type": "command", "command": "'<hook>' statusline"}` (statusLine has no `args`: its command runs in a shell, so the path is single-quoted). Ours is the one whose command ends in the adapter's path and `statusline`; it is written when the file has no statusLine or has ours (assigned in place: its position kept), and taken out by `remove`. Install always writes it when the slot is free or ours: whether a space shows a line is decided by the hook as it runs (`wsm.anfs`, above).
- Every session in a space shows the space and whether it is its coordinator: `space: lgat/next coordinator: yes` in the session that holds it, `space: lgat/next coordinator: no` in the others; outside the spaces nothing (nor in runs, or in a space where anfs is `none`). Claude Code watches the file: a running session picks up a changed `statusLine` without a restart.
- To hide it in a space, say `wsm: {anfs: none}` in its `space.yml` and `wsm install` it (that turns all of anfs off for agent sessions there); on the whole machine, `wsm config set WSM_ANFS=none` (a space's `wsm.anfs: enabled` still shows it). A running session picks it up at its next status line.
- A status line of your own is never touched: install keeps it and prints one line on how to compose. Have your script run ours with the same input and print what it prints, e.g.:

```bash
#!/usr/bin/env bash
input=$(cat)
echo "your line"
printf '%s' "$input" | ~/.local/lib/wsm.d/claude/hook statusline   # space: <space> coordinator: yes|no, or nothing
```

### agm's lifecycle hooks

`~/.local/lib/agm.d/claude/hook` (anfs-1msga; `agm help hooks`) translates Claude Code's events into agm's runner, `agm hook run <event>`; what runs is the space's `agm.hooks`. SessionStart runs `hook start` (15 s): `AGM_AGENT`, `DSM_AGENT` and `DSM_SESSION` into `CLAUDE_ENV_FILE` (an agent's `agm skip` is refused), then `wsm exec` in `<cwd>` with no terminal (anfs-7lsa5: entering the space completes it as its `wsm.on_enter` says; `ask`, the default, makes the links and names the clones and the coordinator's setup it leaves; `wsm help entering`), then `agm hook run start --json --dir <cwd>`; what wsm said, then the runner's text, the session's `additionalContext` (by default the space's context: cxm's CONTEXT.md and `cxm show`). PreToolUse `Edit|Write|MultiEdit|NotebookEdit` runs `hook before-edit` (5 s): the path to `agm hook run before-edit --json`, a `deny` with the runner's text on its decision deny, `additionalContext` on note, nothing otherwise; it exits before running agm unless agm's guard cache lists a repository and the path is in a git work tree. The events it runs are `meta.harness.hooks.events` (start, before-edit): `agm validate installed` warns of a space's others. The settings writer owns these handlers too (a command ending `/agm.d/claude/hook`, or the older `/agm.d/claude/guard`). No agm on PATH: the hook does nothing.

### The hook

- **Cheap outside the spaces**: its first lines, before any library is sourced, exit 0 unless `$PWD` (or the physical directory, `cd -P .`, no fork) is the spaces' home or below it: `$XDG_DATA_HOME/anfs/spaces` (`~/.local/share/anfs/spaces`; core's `anfs_spaces_home`, `ANFS_DATA_HOME`'s `spaces/`), a standard with no setting, worked out from the environment without a fork, so a Claude Code started anywhere (a GUI app too) finds it. Wanted elsewhere, that path is the person's link: a directory below the link's target counts too.
- It reads the hook's JSON on stdin with bash patterns (no jq, no wsm or yq on the prompt path). The space is the one at or above the input's `cwd`, with an id; its policy the `coordinator.policy` wsm install records beside the lease (`claude hooks`, `claude task` or `none`; none recorded: `claude hooks`).
- The holder is the input's `session_id` (in the lease `agm:<name>/<session id>` in a session agm started, `AGM_SESSION_NAME`, so `agm session ls` marks it) and the **verified Claude Code process**: the first ancestor within six levels whose command is `claude` (or a node running `claude-code/cli.js`), a shell wrapper skipped, `CLAUDE_PID` not trusted; none: nothing is claimed. Its events' actor is `claude:<session 8>`.
- `session-start`: take the space's coordinator, or the same holder again on `compact`/`resume`; print the brief (about seven lines: `agm help coordinator` for its instructions, `agm session show <space>` for who holds it), or one line naming the live holder.
- `listen`: SessionStart claims when free, in parallel with `session-start`; Stop only the holder. It runs `agm __listen --hook --max <s>s --claim <id>` in the space (`$ANFS_BIN_DIR/agm`, else PATH's); a SIGTERM (the hook's timeout) ends it with the listener; exit 2 with the batch, or with one line after `--max`; else 0; nothing under `claude task`.
- `prompt`: the holder: nothing, or under `claude task` a line when its listener is gone; a session that lost the lease: one line, once; a live holder elsewhere: nothing; free, released, expired or dead: claim and the takeover brief; then the messages line.
- `session-end`: release when this session holds it (`reason` `clear` or `session-end`).
- `statusline`: the line above. It runs on every assistant message, so it reads the space's `anfs.policy` and the lease once and nothing more: no process walk, no `ps` (the pid's start time is not compared), no wsm, no yq, no event; about 18 ms in a space, 12 outside, on macOS.
- Exit 0 always but `listen`'s 2; nothing at all inside a run (`ANFS_RUN`), for a subagent's input (`agent_id`) or in a space where anfs is `none`; only the messages line with `ANFS_COORDINATOR=off` or `agm.coordinator`'s `harness: none`.
- **Only a session at the space's root is a candidate**: its input's `cwd` is the directory of the deepest space at or above it (the strings, else the physical directories compared), so `<spaces>/lgat` is lgat's candidate and `<spaces>/lgat/next` lgat/next's. A session below the root never claims, takes over or listens, and skips the process walk; its `session-start` names the live holder, or says there is none and that a session at the root becomes it. A holder whose `cwd` later moves below the root stays the holder: silent prompts, Stop re-arms, SessionEnd releases.
- **The messages line**: from `agm message count --json` (anfsd's `~/.local/state/anfsd/inbox/summary.json`, read through anfsd's library), `agm message: 2 waiting here (merge core +3 (r-20261024-2), install anfs/pcm), 1 elsewhere: agm message ls --to person`, printed when it differs from what this session last printed or every 30 minutes while items wait; nothing when nothing waits or anfsd never wrote the file. `ANFS_MESSAGE_HINT=off` for a session. Per session: `$ANFS_STATE_HOME/claude/<session id>.messages` and `.lease` (removed at SessionEnd, a week-old one pruned at a SessionStart).

## claude-import

`claude-import` brings one project's Claude Code conversations (each `<id>.jsonl` and its `<id>/` folder), the files uploaded in them and its memory from another Mac over ssh, and writes `BOOTSTRAP.md` for the agent that resumes here (anfs-4ekph). Run it on the Mac the project moves to; the old Mac needs only Remote Login, never this tool, and nothing there is written. An import is planned first and kept by name, then rehearsed, then made. The noun is implicit (`CLI_NOUN=import`): `claude-import create` is `claude-import import create`, its method `claude-import.import.create`.

| Command | What |
| --- | --- |
| `claude-import create SOURCE [--from DIR] [--to DIR]` (`new`) | Plan an import, connecting to nothing: SOURCE is a Host of your ssh config or `user@host` (checked with `ssh -G`); `--to` defaults to `.`, `--from` to the same path. Saved under a word of core's list no import here has (`--name` chooses); prints `next: claude-import run NAME -n`. Also: `-s ID` (repeatable) those conversations only, `-m` memory only, `-S` sessions only, `--scan DIR` where BOOTSTRAP.md finds repos there, `--no-handoff`, `--no-bootstrap`. `-i` asks for what is missing |
| `claude-import run NAME` | `-n` rehearses all of it and records the result on the import; without it, makes the import. `-f` replaces what differs. A made import is not run again (`remove` it first). Ends with each session's id, date, the start of its first prompt and its resume line |
| `claude-import list` (`ls`) | The imports on this Mac: `planned`, `rehearsed`, `imported`, `changed` (its files changed since), `partial` (stopped part way) |
| `claude-import show NAME` | One import: its plan, state, last rehearsal, sessions and resume lines, what it added and restored, what changed since |
| `claude-import remove NAME` (`rm`) | An import that was made: remove what it added, restore what it changed; `-f` though files changed since (asks first), `-n`. A plan never made: its record is deleted |
| `claude-import help bootstrap` | What BOOTSTRAP.md and the handoff note hold |

`run` and `remove` take `--changes` (THING CHANGE STATUS DETAIL rows) and `--json`. `-i` asks for SOURCE from the ssh config's Hosts (none with a wildcard; or typed), `--from` from the old Mac's Claude Code projects (each by the directory a transcript was worked in), the sessions from a list (date and the start of each first prompt, newest first), then confirms the plan.

- **The import's record**, `~/.local/state/claude-import/imports/<name>/` (0700): the plan (`plan`), the last rehearsal (`rehearsal`, what it refused, its sessions, its BOOTSTRAP.md as `preview.md`), and once made, what undo needs (`ran`, `created`, `keep/`, `dirs`, `sums`).
- **Staged, then checked.** Everything is copied into a staging folder (`~/.local/state/claude-import/staging/<random>`, 0700) and checked before anything here changes: a failed copy, a lost connection or a conflict changes nothing. A staging folder a killed run left is removed by the next run, under the run lock.
- **The checks.** A session that differs here is replaced only with `--force`, unless the copy here is the start of the old Mac's (then it is brought up to date); a memory file that differs, the same; `MEMORY.md` is merged by line (the lines here stay, the old Mac's missing ones are added). A session already here under another project is refused even with `--force` (two copies make `claude --resume <id>` fail), and so is a `BOOTSTRAP.md` that claude-import did not write. The rows say each one (`session:<id>`, `uploads:<id>`, `memory:<file>`, `bootstrap:BOOTSTRAP.md`); a refusal is exit 1.
- **`run -n` is the whole rehearsal**: it connects, copies, asks for the handoff note, writes BOOTSTRAP.md and checks, then throws the copy away; its result (passed, refused, or failed and why) and its BOOTSTRAP.md stay on the import (`show`).
- **Undo.** Before anything is put in place, what undo needs is recorded: the files it adds, a copy of each file it changes, the folders it makes; once in place, each file's checksum. `remove` restores exactly that, and refuses when a file was changed since (that work would be lost) unless `--force`, which asks first at a terminal (`-y`). An import made after another is taken back first. A run that stops part way says so (`partial`): `remove` puts everything back.
- **The first prompt** (60 characters) is transcript text: shown to the person (`-i`, `show`, the end of `run`), never written to the log, a record or `--json`.
- **BOOTSTRAP.md** (`claude-import help bootstrap`): the two machines, the directories, the steps for the agent, the old Mac's repositories (credentials taken out of remote URLs), the files git ignores that a clone lacks (by name, never by content), the memories that name a path, and the handoff note: a throwaway copy of the session (the newest of those imported), `claude -p --resume <id> --fork-session --no-session-persistence --safe-mode --tools ""` with the prompt on stdin (`--tools ""` would take a following argument as its value). Its failure never fails the import; the `handoff.md` in the project's folder there is used instead when there is one.
- **The traps it keeps clear of.** What runs on a side is a script fed to `/bin/bash -s`, the same here and there: over ssh that is macOS's bash 3.2, which cannot parse some heredocs inside `$( )`, so those scripts stay 3.2 (the tool itself runs on bash 5, core's floor). A plain ssh session's PATH lacks claude: `CLAUDE_IMPORT_PATH` (its one setting, `claude-import config list`) puts mise's, Homebrew's and `~/.local/bin` first on each side. The ssh control socket is in `/tmp` (macOS limits a socket's path to about 104 characters). An agent in tmux may hold a dead `SSH_AUTH_SOCK`: a login that fails says `next: ssh HOST true`; `ssh-add -l` tells.
- **Not copied**: `~/.claude/file-history` (rewinding to old checkpoints may not work). Paths over 200 characters are refused. Not tried between two real Macs, nor on Linux.

It is Claude Code's alone today: no harness-neutral contract moves an agent session between machines (anfs-4ekph asks the person whether agm should have one, with each harness's adapter behind it). The Claude-specific parts (where Claude Code keeps a project, the handoff prompt) are kept apart in the script from the rest (ssh, staging, checks, the undo record, BOOTSTRAP.md's facts) so it can sit behind one. The names are core's word list (`lib/anfs/words`, dsm's aliases'), which any tool may read.

## agm's harness adapter

agm (core's agent manager) asks Claude Code what it needs through `~/.local/lib/agm.d/claude/adapter` (`meta.harness` in package.yml names the harness `claude`; `agm help harnesses`). Its `interactive`, `turn`, `attach` and `statusline` ran agm's long-running agents, now retired: a space's coordinator is a session that takes it (the hook above, or `agm session claim`), its headless runs are anfsd's.

| Command | What |
| --- | --- |
| `mcp list <dir>` | The servers in `<dir>/.mcp.json` (agm validate installed) |
| `hooks check\|sync` | `settings status\|install` beside it (anfs's hooks in `~/.claude/settings.json`) |
| `guard check` | `settings guard`: agm's before-edit hook (the guard) is in `~/.claude/settings.json` |

Any other command: 69.

## Tests

`bats packages/claude/tests </dev/null`. They need a core checkout: `ANFS_TEST_LIB`'s (a core checkout's `lib/anfs`), else the core checkout beside this stack one, else the installed libraries' source; its wsm runs the spaces, its agm the listener (`agm __listen`). `helper.bash` links the package and core into a temp HOME as ppm would, with every `XDG_*` (so the spaces' home, `SPACES`), the anfs and wsm homes and `ANFSD_STATE_HOME` inside the test's temp directory (`claude_guard` checks), and unsets `ANFS_JOB`, a run's variables, `WSM_ANFS` and every `CLAUDE*`.

- `hook.bats`: a fake Claude Code (a copy of bash named `claude` running a driver that runs the hook as its child on request through two FIFOs, so a session's hooks share its pid); fixture inputs and summaries; the listener's wake, rearm, takeover and death; listen failing open with a stub `agm`; a session agm started holding the lease as `agm:<name>/<id>`; an idle bound for a waiting `listen`; the spaces' home gate before any library (XDG's, `WSM_SPACES_HOME` not read, the home a link), with a copy of the hook whose libraries leave a mark; the recorded policy: `none`, `claude task`, none recorded; the `statusline` entry with `ps` and `wsm` stubs that leave a mark; candidates only at a space's root, a nested space's root its own, a holder below its root; `wsm.anfs: none` silencing every entry and the status line, an absent `wsm.anfs` following `WSM_ANFS` (the environment, `wsm.local.env`, `wsm.env`; anfs's old `ANFS_ENABLED` ignored), the space's value beating it both ways.
- `cc.bats`: the cc shortcuts, each test in a fresh bash (`--norc`) and zsh (`-f`) with a stub `claude` (and `clear`) on PATH that records its arguments and can write a transcript; HOME, `XDG_*` and `TMPDIR` in the test's temp directory: the new session's `--session-id`, resuming the remembered id (twice, yolo), an id given, the picker with nothing remembered, `--continue`/the picker/a fork/a name found on disk (an older transcript ignored, the marker removed), subcommands passed through, `CLAUDE_CONFIG_DIR`, an old `cc` alias not shadowing the functions; claude's output and exit status kept.
- `agm.bats`: the agm adapter with a stub `claude` that must not run: `mcp list`, `hooks check|sync`, 69 for a command it lacks (the retired ones too).
- `guard.bats`: agm's lifecycle hooks (`agm.d/claude/hook`) as Claude Code runs them, against the core checkout's real agm with a stub wsm: deny on a governed default branch (a relative path, a notebook too), nothing on a branch, outside a repo or with no agm, warn and a skip as context; start's `AGM_AGENT`, `DSM_AGENT`, `DSM_SESSION` (a skip refused under them) and its text as context; the writer's handlers beside another owner's, each writer keeping the other's, the adapter's `guard check`.
- `import.bats`: claude-import against stand-ins: the old Mac a HOME of its own, a fake `ssh` (`ssh -G` too) and `scp` first on PATH (each side its own HOME and `CLAUDE_CONFIG_DIR`), a fake `claude` there for the handoff note, synthetic transcripts only (a test checks the fakes are the ones found): the names (generated, `--name`, a clash), SOURCE as an ssh name and as user@host (and one ssh refuses), create then `run -n` (its result recorded) then `run` (a second refused), the rehearsal (the old Mac untouched, the fork's flags and the prompt on stdin), `--json` (no prompt in it), the sessions listed at the end and in `show`, conflicts and `--force`, a copy here that is the start of the old Mac's, a session under another project refused even with `--force`, MEMORY.md merged by line, remove of a plan and of an import, its refusal when files changed since, a later import taken back first, a failure while copying and one part way, no login, no claude (and the handoff.md there), a failing note, `--no-handoff`/`--no-bootstrap`, memory only, `--session` more than once, missing directories, a dropped connection (and the rehearsal's failure recorded), credentials stripped from remote URLs and local-only files by name only, a BOOTSTRAP.md not ours, a path over 200 characters, `-i` with scripted answers.
- `settings.bats`: the merge into the test HOME's `~/.claude/settings.json`, ownership, remove, refusals, `status`, `install.sh`'s hooks; the statusLine: always written when free or ours, the person's kept; no switch (`settings config` gone, no `claude-anfs` config) and no plugin directories. jq checks the JSON.
