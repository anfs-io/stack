# chorus

`chorus`, an agent-first project manager (anfs-io/docs, `units/chorus.md`): as Jira or GitHub
issues are for people, but it meets the agent where it works. It knows the docs stores it manages,
tells an agent which one it is in when its session starts, and stops (or warns) a change to a
governed repo's default branch at the agent's first edit, from whatever directory the session
started in. Code repos do not know chorus: there is no chorus file in a code repo; a docs store is
the repository a space's `space.yml` names in `stores: {docs:}`, and chorus finds it through dsm.

The records themselves (units, items, documents, questions, the register) are core/dsm's, which
chorus depends on: `dsm list`, `dsm show`, `dsm new item`, ... (core/dsm's README). chorus is the
workflow on top: the guard, the brief, skips, the harness adapters, reports and notifications. Its
old records verbs (`chorus list`, ...) still work for a while, as aliases of dsm's ("The records",
below).

```bash
dsm ...                          # the records: list, show, new, state, set, search, ask, notice, lint, migrate
chorus store list [--json]       # STORE SPACE LEVEL SOURCE REPOS: the docs stores found here
chorus store show <name>|--repo <wsm repo id>|--space <wsm space>   # its id, space, register, level, settings, the repos the guard covers

chorus check <path> [--json]     # may <path> be changed now: exit 1 for block
chorus brief [dir]               # what an agent should know on starting in <dir>

chorus skip "<reason>" [--store NAME] [--for 2h]   # the person's way past the guard, recorded
chorus skip list | end [--store NAME]               # (--project: its old name, a warning)

chorus hooks status|install|remove   # the harness adapters (Claude Code, OpenCode, Pi)

chorus report tech summary [--since WHEN]   # what was done since the last report of each kind
chorus report facts [kind] [--json]         # the facts a report states, gathered with no AI
chorus report list | check <file>           # the reports written; a report's checks
chorus timer install|remove|status          # the daily reports' user timer (launchd, systemd)
```

## Docs stores

A docs store is the repository its space's `space.yml` names in `stores: {docs:}` (FORMAT.md
2.6, dsm's); what the guard covers and how hard is the space's `guard:`, in the same `space.yml`;
its settings are dsm's `.anfs/store.yml`, chorus's `report:` its `chorus.yml`; its id is `.anfs/id`. All versioned with the work: every host
gets them from `git pull`. Nothing is registered per machine. `chorus project` is gone (chorus
0.26.0): `chorus store`.

```yaml
# ~/spaces/anfs-dev/space.yml (the space's, in its source)
repositories:
  - {url: git@github.com:anfs-io/docs}                  # its name: docs (the URL's last part)
  - {url: git@github.com:anfs-io/runtime}
  - {url: git@github.com:anfs-io/events}
stores: {docs: docs}                                    # register: the parent's, else the top's docs
guard:
  level: block                                          # block (the default) | warn | off
  except: [events]                                      # the tree's, by name: not guarded
  also: [core, stack, anfs-dev]                         # beyond the tree: ids, never paths
```

```yaml
# the store's .anfs/store.yml (dsm's)
prefix: anfs                                            # its items' ids, and its name
```

```yaml
# the store's chorus.yml (chorus's own keys only)
report: {repos: [cnfs, anfs-dev/events]}                # read by its reports, never governed
```

- **Found through wsm.** chorus asks wsm for the installed spaces (`wsm ls --json`, each with its
  `space.yml`) and their repositories (`wsm repo list --json`, each with its `name`), and anfs
  for the sources (`anfs src ls --json`); it reads each `space.yml`'s `stores:` itself (one yq).
  A space with no `stores: {docs:}` reads its parent's, up the tree. Each cloned store is one;
  `--repo <wsm id>` and `--space` address one from anywhere (from the cache, no wsm, once found).
  A store is named by its prefix (its label in briefs, skips, `CHORUS_LEVEL` and `--store`);
  `store list` says its space beside it.
- **Two halves** (anfs-hgiui). The store finder is dsm's (`~/.local/lib/dsm/stores.sh`, sourced
  through `dsm.sh`): the stores, their ids, the tree, the register, `stores.also`. The guard is
  chorus's (`project/guard.sh`): its level, what it covers (`guard.also`, `guard.except`), the
  reports' `report.repos`; what check, brief and lint read.
- **What its items count, what it guards.** The tree: the repositories of every space whose docs
  resolve to it (its own space's and its child spaces' that have no docs of their own), but the
  stores. Then what `guard.also` names: ids, never paths, a source's alias (`core`) or a wsm
  repository id (`anfs-dev/runtime`; one with a `/`), resolved through those two lists. Its items
  count their commits (`Dsm-Item:`; dsm counts the tree and `stores.also`). The guard covers them but what `guard.except` names (by
  name, `<space>/<name>` for a child space's); the store itself only when `also` names it. An id
  that names no repo (no such source or wsm repository, or a path) is a `chorus lint` error naming
  it (rule `project`), and a warning from the other commands (not check's: the brief names them);
  one known but not cloned on this host is a lint warning, and not governed here until it is (a
  tree repository not cloned is left out). Settings that cannot be read (a `.anfs/store.yml` or `chorus.yml` that is not
  YAML or not a map, a bad prefix) are a warning naming the file, and that store is skipped; a
  `guard:` that is not a map, or a level that is not block, warn or off, skips its guard only. It
  never blocks anything.
- **Its id and index.** `.anfs/id` on the store's default branch (`wsm repo id --new <repo>`,
  then commit it; lib/anfs/repo.sh's `anfs_repo_id`) is the store's id; its index is
  `$XDG_CACHE_HOME/dsm/<id>.sqlite3` (the label's without one, which `dsm lint` warns of).
- **Read for a while** (deprecated, linted): the old shape of a `space.yml` with no `stores:`
  (`role: docs`, `role: register`, `role: reference` as except, `policy.guard`, `policy.governs`,
  `policy.notices`; `wsm migrate` rewrites it); an older wsm (no `file` in `wsm ls --json`): the
  roles from `wsm role list`. `chorus.yml`'s `name:`, `level:` (when the space has no guard
  level) and `repos:` (in place of the tree, when the guard has no `also`); a repo anfs knows
  whose `chorus.yml` has `name:` and that no space calls its docs is still a project (SPACE `-`).
- A repo is matched by its **git common directory**, so every worktree of a governed clone,
  wherever it is (`~/work/<job>/core`), is governed too.
- `report.repos` (optional, default none): repos the store's reports read too (their commits
  and version bumps, as a governed repo's), without governing them: `check` never blocks there.
- **Per machine, only the level.** `CHORUS_LEVEL`, chorus's setting (`chorus config set
  CHORUS_LEVEL='anfs=warn'`, in `chorus.local.env`): `<store>=<level>` for one store, a bare
  `<level>` for every one (spaces or commas between). It wins over the space's; `store show`
  says which is in effect (`level_from`). `off`: check allows (and says why), the brief says the
  change is not checked.
- **The cost.** Finding them runs `anfs src ls`, `wsm repo list`, `wsm ls` (each installed
  space's directory, the store its docs resolve to and its register: `#d` lines), a yq over every
  `space.yml` and one per store, so dsm does it once into `$XDG_CACHE_HOME/dsm/stores.tsv`
  with the paths it was found from: the source lists, the sources' directory, the spaces'
  directory and each installed space's (and its `space.yml`), each clone, each `.anfs/store.yml` (or old
  `chorus.yml`) and `.anfs/id`. The guard is cached in chorus's (`$XDG_CACHE_HOME/chorus/projects.tsv`, the name the harness adapters
  read), found again when `stores.tsv` or a store's `space.yml` or `chorus.yml` changes. A later
  run stats those (no process) and finds them again only when one changed. `check` and `brief`
  read only the caches.
- **No writers.** A store is made by its `space.yml` (`stores:`, `guard:`), its `.anfs/store.yml`
  and its `chorus.yml`,
  edited and committed in their repos.

## check

The rule, in order:

1. The path's git work tree: the nearest existing directory at or above it, so a new file is
   checked by where it will go. None: **not governed**.
2. Its common directory matched against every project's repos. No match: **not governed**.
3. The work tree's branch. Not the repo's default branch (`origin/HEAD`, else `main`, else
   `master`, else `main`), or a detached HEAD: **allowed**.
4. On the default branch: a live `chorus skip` for the project: **allowed**, with a one-line
   reminder. Else the project's level: **warn** or **block**.

A person sees one line per finding (nothing when it is not governed or allowed). `--json` is one
object: `path`, `project`, `repo` (the work tree), `branch` (null: detached), `default`,
`verdict` (`not governed`, `allowed`, `warn`, `block`), `level`, `reason`, `brief` (the brief
for the repo; null when not governed), `skip` (a live skip's end; null). Exit 1 for block, 0
otherwise. One `git rev-parse`, the rest read from files: about 35 ms on the Mac it was written
on for a governed path (the slow test holds it under 50).

## brief

For a directory in a governed repo, in a project's source (or a worktree of it), one that holds
a project's source or a governed repo directly (a wsm space's directory: `~/spaces/anfs-dev`, which
holds `docs/`), or else any directory of an installed space (the store its docs resolve to: a
department with no docs or repos of its own is its parent's; `list`, `show` and `search` read it
there too, chorus 0.29.1): about ten lines for an agent's context. The project and its level; its source;
where this is (the repo and branch, and what check would say); the repos it governs; what the
project expects (work off the default branch, findings to the source, the `chorus` skill); that a
skip is the person's to run; the live skip, if any. Outside every project: nothing, exit 0.

## skip

`chorus skip <reason> [--store NAME] [--for DURATION]` (`--project`, its old name, with a warning) (`skip new`; the word after `skip` that is
not a sub-command is the reason) lets changes on the project's governed default branches through
for a while: `--for` `30m`, `2h`, `1h30m`, default 1h, at most 24h. The project is the current
directory's unless named. It appends `{at, project, until, reason, by}` to
`$XDG_STATE_HOME/chorus/skips.jsonl`; `by` is the user. **An agent's skip is refused** (exit 77):
the Claude Code adapter puts `CHORUS_AGENT` in every session's Bash environment, and `skip new`
refuses when it is set. It guards a willing agent, not a determined one (unsetting the variable
gets past it). The brief and a block say a skip is the person's. `skip list` is the live ones and the last 20
(`PROJECT STATUS UNTIL REASON BY`; `live`, `ended`, `expired`); `skip end` ends the project's live
skip early (an end record: the file is only appended to).

## The harness adapters

Each harness gets a thin adapter that only translates its events into `chorus brief` and `chorus
check`, in `~/.local/lib/chorus/<harness>/` (one link): Claude Code, OpenCode and Pi. `chorus hooks
status` lists the three (`HARNESS STATUS PACKAGE VERSION TESTED`): `VERSION` is the installed
harness's own (`opencode --version`, `pi --version`; `-` unknown), `TESTED` the versions its adapter
was tested with (the adapter's `const TESTED = "<range>";` line; Claude Code's declares none), and
`STATUS` the adapter's state: `ok`, `untested` (in place, but the harness's version is outside
`TESTED`; a warning names both), `failed` (`--probe` only: the harness will not load it, with its
reason), `missing`, `outdated`, `invalid`, `refused`, or `not installed` when no installed package
declares the harness's `meta.agent` and nothing of ours is there. `--json` adds `adapter` (the
adapter's file), `target` (where it is written), and with `--probe`, `loaded` (`active`, `failed`)
and `error`. `hooks install` writes the adapter of each installed harness and says which it
skipped; `hooks remove` takes every one out. `install.sh` runs `install` and `remove`.
**Installing a harness after chorus does not wire it: run `chorus hooks install`.**

**What `ok` proves, and what it does not.** `ok` says the adapter is where the harness loads it
from (our link, to the installed adapter; Claude Code's handlers in its settings) and that the
harness's version is one the adapter was tested with. It does not say the harness loads it: a
harness that fails to load a plugin only logs it (OpenCode 2.5.1 rejected 0.2.0's plugin with a
warning in its log, and chorus failed open while `status` said `ok`: 02b). `--probe` asks the
harness itself, for OpenCode and Pi:

- OpenCode: its server's plugin list (`opencode api GET /api/plugin`), our link's entry `active`
  or `failed` with OpenCode's reason. It starts OpenCode's background service when none is running.
  A service that is already running keeps a plugin it loaded before: after an adapter changes,
  `opencode service restart`, then probe.
- Pi: `pi --offline -ne -e <our link> --list-models`, which loads only our extension and needs no
  model; a load failure is a `Failed to load extension` line on its stderr.

Neither proves the adapter's handlers behave in that version: that is what `TESTED` records (real
sessions, `02-harnesses/log.md`). A harness upgraded past `TESTED` shows `untested` until stack/chorus
ships an adapter tested with it.

Every adapter does the same three things, and no rule of its own: the brief at the start (`chorus
brief` of the session's directory); every edit checked (`chorus --json check -- <absolute path>`,
a relative path joined to the session's directory): block stops it with the reason and the brief,
warn and a skip's let-through tell the agent, not governed says nothing; and `CHORUS_AGENT` in the
agent's shell, so a skip it runs is refused (77). Each is cheap where it does nothing (an edit runs no chorus
process unless chorus's cache of the projects it found lists one, or there is none yet, and the
path is in a git work tree; the brief at a session's start always asks chorus, which finds the
projects when its cache is stale) and fails open,
loudly: chorus missing, failing or past its 5 s lets the edit through and tells the agent chorus
could not check. Bash commands that change files are not checked in any harness (plan 03).

### Claude Code

`~/.local/lib/chorus/claude/hook <entry>` and its writer `~/.local/lib/chorus/claude/settings
install|remove|status [--json]`, built on stack/claude's: the same merge into the shared
`~/.claude/settings.json`. Ours are the handlers whose command ends `/chorus/claude/hook`; each
write takes every one of them out and puts them back at the end of each event's list, and keeps
everyone else's (the person's, stack/claude's `/wsm.d/claude/hook`). A file that is not a JSON
object, or a link, is refused. Remove deletes the file when nothing else is left in it.

| Event | Handler | What |
| --- | --- | --- |
| SessionStart | `hook session-start` (sync, 5 s) | `chorus brief` of the session's `cwd` on stdout (Claude's context); nothing outside a project. Also `export CHORUS_AGENT=claude-code` and `export DSM_AGENT=claude-code` into `CLAUDE_ENV_FILE` |
| PreToolUse `Edit\|Write\|MultiEdit\|NotebookEdit` | `hook pre-edit` (sync, 5 s) | the tool input's `file_path` (or `notebook_path`) to `chorus check --json`. block: `permissionDecision: deny`, the reason and the brief; warn, or a change a skip lets through: the message as `additionalContext`, no decision; otherwise nothing |

- The output fields are Claude Code's hooks documentation's of 2026-12-11. A warn sends no
  `allow`: `allow` would skip the person's permission prompt.
- Cheap where it does nothing: no library; `pre-edit` exits before running chorus unless
  chorus's cache (`projects.tsv`) lists a project, or there is none yet, and the path is in a git
  work tree (a walk up for `.git`, no fork).
  The JSON is read with bash patterns, no jq; it runs under macOS's bash 3.2 too.
- Bash commands are not inspected: a shell `git commit` on a default branch is not checked (the
  pre-commit backstop is plan 03's).

### OpenCode

`~/.local/lib/chorus/opencode/chorus.ts`, a plugin (TypeScript, run by OpenCode under Bun; no
dependency beyond Node's built-ins), linked as `~/.config/opencode/plugins/chorus.ts`
(`$XDG_CONFIG_HOME/opencode/plugins/`, OpenCode's global plugin directory; its `opencode.json` is
not touched). Written for OpenCode 2's plugin API (`@opencode/plugin` 2.5.1, tested with OpenCode
2.5.1: `TESTED` `>=2.5.1 <2.6.0`): one export, the default `{id: "chorus", setup}`; `setup(ctx)`
registers the hooks below. OpenCode 1's `{id, server}` (chorus 0.2.0) does not load in 2.x.

| Hook | What |
| --- | --- |
| `ctx.session.hook("context")` | before each model request: `chorus brief` of the session's directory pushed onto `event.system` as a text part, worked out once per session (cached by `sessionID`); nothing outside a project |
| `ctx.tool.hook("execute.before")` | `edit`, `write` (`input.path`; OpenCode 1's `filePath` and `multiedit` too), `patch` and its other name `apply_patch` (every `*** Add/Update/Delete File:` and `*** Move to:` path in `input.patchText`). block: throws, the message the reason and the brief (OpenCode fails the call with it, and the model reads it); warn, a skip's let-through, chorus unable to check: added to the tool's result as a text part (`execute.after`) |
| `ctx.shell.hook("create.before")` | `CHORUS_AGENT=opencode` in every shell the session runs |

The session's directory is the session's own location (`ctx.session.get`: OpenCode 2 has a `cd`
tool), else `ctx.location.directory`, where the plugin was loaded.

### Pi

`~/.local/lib/chorus/pi/chorus.ts`, an extension (TypeScript, loaded by Pi through jiti),
linked as `~/.pi/agent/extensions/chorus.ts` (`$PI_CODING_AGENT_DIR/extensions/` when set).
Tested with Pi 1.9.0 (`TESTED` `>=1.9.0 <1.10.0`); the events it uses are 1.4.0's, unchanged. A
codemode script's tool calls reach `tool_call` too, and are checked the same way.

| Event | What |
| --- | --- |
| `before_agent_start` | `chorus brief` of the run's directory (`ctx.cwd`) as the system prompt section `chorus` (a section, not a replaced `systemPrompt`); the section taken out outside a project |
| `tool_call` | `write`, `edit` (`input.path`; a leading `@` and `~` read as Pi reads them). block: `{block: true, reason}` with the reason and the brief; warn, a skip's let-through, chorus unable to check: added to the tool's result (`tool_result`) and shown to the person (`ctx.ui.notify`) when Pi has a UI. The handler never throws (Pi blocks a tool whose `tool_call` handler throws) |
| the bash tool | `CHORUS_AGENT=pi` set in Pi's own environment when the extension loads: Pi copies it into every bash call's (and a `!` command's) |

## The skill

stack's `skills/chorus/SKILL.md` (psm), with the default format's method in its
`references/method.md` (the old `skills/methodology.md`).

## The records: dsm's (format 2.5)

**The records moved to core/dsm** (chorus 0.34.0, anfs-hgiui): units, items, documents, questions,
the register, the index and search are dsm's, and so is their format (core/dsm's FORMAT.md; this
package's [FORMAT.md](FORMAT.md) keeps only chorus's own keys). chorus depends on core/dsm and
reads the stores through its library (`~/.local/lib/dsm/dsm.sh`). What follows describes the
records as dsm has them; core/dsm's README is the reference.

- **Aliases, for a compatibility window.** `chorus list`, `show`, `new`, `state`, `set`, `units`,
  `search`, `ask`, `notice`, `migrate` and the other records verbs exec `dsm` with the same
  arguments: the same output, nothing extra (with `-v`, a one-line deprecation note on stderr).
  Use `dsm ...`. `chorus lint` stays chorus's (dsm lint plus the guard's findings), and so do
  `chorus store list|show` (dsm's store, with the guard's level and the repos it covers).
- **The trailer** is `Dsm-Item: <id>`. Commits made before with `Chorus-Item:` keep counting
  through the store's `.anfs/commits-map.tsv`, which `dsm migrate` writes (run it again to map
  what a host still on chorus 0.33 commits meanwhile). chorus's reports read both trailers.
- **Settings.** `CHORUS_UI_URL` and `CHORUS_INDEX` are dsm's now, `DSM_UI_URL` and `DSM_INDEX`
  (`dsm config set ...`). chorus passes `CHORUS_UI_URL` on as `DSM_UI_URL` when that is unset, and
  its `install.sh` copies it into dsm's settings once.
- **The caches** move to `~/.cache/dsm/` (`<store id>.sqlite3`, `stores.tsv`); the guard's
  `projects.tsv` stays in chorus's.
- **The store's settings** are `.anfs/store.yml` (`prefix`, `format`, `planned`, `priorities`,
  `docs`); `chorus.yml` keeps only `report:` (`dsm migrate` moves the rest).

A store's source is in format 2 (2.1 adds documents, below; core/dsm's FORMAT.md is the one source
of its rules, versioned; `dsm lint` checks them). In short: `units/<unit>.md` (an objective, decisions as
`### D<n>.`, a generated list of its items), and `items/<id>-<slug>.md`, one file per piece of
work, `kind` plan, bug, idea or task, `state` draft, ready, done or dropped. Ids are beads-style,
`<prefix>-<base36>` (`anfs-7k3q`; the prefix its `.anfs/store.yml`'s `prefix:`). Whether
an item is active or merged comes from git: the trailer `Dsm-Item: <id>` on its commits, and a
branch named for it. A unit may keep a **feature catalog** (FORMAT.md 2.7): a table row per
feature, in build order, in its `## Features` section or `units/<unit>.features.md`; a row is
addressed by its slug, `<unit>#<slug>` (`dsm show`, and the trailer `Dsm-Item:
crm#deal-outcome`), and becomes an item only when it needs more than a row (`dsm promote
crm#deal-outcome`). Tags with a meaning (2.8): `area/<x>` (a unit's product areas), `ref/<x>`
(provenance), `deferred`. A project that plans in FEATURES.md and ROADMAP.md files converts by
[CONVERTING.md](CONVERTING.md).

```bash
dsm ls [dir] [--state s,s] [--kind k] [--unit u] [--needs person] [--assignee a] [--unblocked]   # ID KIND STATE PROGRESS UNIT TITLE
dsm next [dir]                                    # what can start: ready, nothing open in its after:; by priority, then unblocks
dsm graph [<id>] [--unit u] [--format mermaid]    # the after: graph as layers: DEPTH ID STATE UNBLOCKS TITLE, or Mermaid
dsm show <id|old name|path|unit|unit#slug>       # an item's fields, its progress, its files
dsm features [unit]                               # a unit's feature catalog: # UNIT P STATE PROGRESS ITEM FEATURE AREA
dsm units [ls|sync [-n]]                          # the units; rewrite their generated lists
dsm new item --kind bug --unit cli Title words    # a fresh id; prints the commit to make
dsm state <id> <draft|ready|done|dropped> [--note TEXT]   # state, closed:, a log line; one commit
dsm promote <id>|<unit#slug>                      # kind plan, the plan's sections it lacks; a catalog's row made an item
dsm set <id> priority|assignee|unit|after|tags <value>    # one field ('-' takes it out); one commit
dsm verify <id> [--by actor]                      # the person's review: verified: {by, at}; one commit
dsm lint [dir] [--warn-ok]                        # FILE LINE RULE SEVERITY MESSAGE; 1 errors, 2 warnings
dsm format github --out <repo>/.github/ISSUE_TEMPLATE   # issue forms from the format (FORMAT.md 6.1)
dsm migrate [-n] [--commit] [--trailer t] [dir]   # format 1 to 2: git mv, BACKLOG split, links, MIGRATION.md
dsm docs [dir] [--type t] [--unit u] [--status s] [--tags x] [--all]   # PATH TYPE DATE STATUS UNIT TITLE (2.1)
dsm decisions [dir]                               # every ADR and unit decision, newest first: DATE DECISION STATUS UNIT TITLE
dsm show <path>                                   # a document: its fields, both directions of every relation
dsm new doc --type adr|standard|guide|note [--unit u] [--items ids] [--description text] Title words   # at its type's home
dsm new item --attach research|review|findings <id> [description]   # a typed attachment of an item
dsm migrate --to 2.1 [-n] [--commit] [--move] [dir]   # 2 to 2.1: documents given front matter in place
dsm show <id|path|unit> --url                     # only its page in the anfs ui (DSM_UI_URL)
dsm ask <id> --question TEXT [--type bool|select|multi|text] [--options a,b] | --from FILE   # questions beside it (2.10); its link
dsm answer <id> <Q> [value] [--note TEXT] [--discuss|--withdraw]   # the ui's write path too; one commit, question.answered
dsm wait <id> [--answered all|any] [--timeout S]  # in the background: 0 once answered, 1 at the timeout
dsm questions [id] [--state open,...]             # ITEM Q STATE TYPE ANSWER PROMPT, every item's
dsm notice publish TITLE --summary TEXT [--document REF] [--audience S] [--responsible S] [--consulted S] [--informed S] [--comment-by D|--proposed] [--supersedes ID] [--expires D]   # to the register (2.12)
dsm notice list [--in-force] [--space S]          # the register, oldest first: ID STATE DATE PUBLISHER ROLE STATUS TITLE
dsm notice show <id>                              # one notice: RACI and each space's status, its responses, what names it
dsm notice respond <id> [--question Q] [--ack yes|no] [--comment TEXT] [--discuss]   # the asking space's response
dsm notice final <id> | withdraw <id> [--reason TEXT]   # the publisher's, or a space's above it
```

**Questions beside an item** (FORMAT.md 2.10, anfs-nvjor): a long proposal asks with `dsm ask`
(its questions in `items/<id>.qa.yml`, never in the item's prose or the chat), gives the person the
link it prints, and runs `dsm wait <id>` as a background command; the person answers in the ui's
answer panel (or `dsm answer`), each answer a commit and a `question.answered` event that wakes
the wait (which also sees the file change, a pull). `format/qa.sh` holds the four commands and
lint's `qa` rule; `_qa_follow` is the one way chorus waits on the bus for an item (subject, types,
the file).

**The register** (FORMAT.md 2.12, anfs-zil8n): `dsm notice` publishes a notice to the register
the asking space resolves to (its `stores: {register:}` up the tree; the top's docs store by default):
`notices/<id>.yml`, one commit with `Dsm-Item: <id>`, then a `notice.published` event. RACI per
notice; Consulted spaces respond through a Q&A sidecar (`notices/<id>.qa.yml`, the answer panel on
the notice's page), Responsible ones act through an item whose `refs:` names the notice; each
space's status is computed from those, never kept. Naming a space Responsible or Consulted needs
authority over it (the publisher is it or above it, or `notices.demand` in a space.yml on its
way up). `dsm notice list --in-force` is what the brief's Above line names and the orient skill
reads first. `format/notice.sh` holds the commands and lint's `notice` rule.

**Links to the ui** (FORMAT.md 2.9.7, anfs-xvz2x): `DSM_UI_URL` is the anfs ui's base URL on
this machine (`dsm config set DSM_UI_URL=https://<host>.<tailnet>.ts.net`; empty, the
default: no links). Set, `new item`, `new doc` and `new item --attach` print the record's page
after its path, `show --url` prints only it (exit 69 when the setting is empty), and the `--json`
of `list`, `show`, `docs`, `units list` and `new` carries it as `url`: `/items/<id>`,
`/units/<unit>`, `/docs/<path>`, with `?repo=<id>` when the source is a wsm repository. It is
dsm's setting, not anfs's: dsm is what prints the links and the routes are the ui plugin's
(core's ui serves them, and has its own address from `tsm serve ls`); a setting lives with the tool
that reads it. Agents give the person the printed link, never one built by hand.

Every one of these takes `--repo <id>` or `--space <id>` in place of the current directory (the
ui calls chorus through `anfs rpc`, which runs in `~`): `list`, `show`, `features`, `units`, `new
item`, `new doc`, `docs`, `decisions`, `lint`, `state`, `promote`, `set`, `verify`, and `store list|show`. `--repo` is a wsm repository's id
(`anfs-dev/docs`: `<space id>/<path>`, as `wsm repo list` prints it); `--space` a wsm space's id,
when exactly one of its repositories here is a format 2 source (`items/`, or `.anfs/store.yml`; several: exit 2, naming them). Both are resolved by `wsm repo list --json`, never
by guessing paths; dsm then finds the project by that source (the repo whose `.anfs/store.yml`
defines it, or a worktree of it).

**Progress** is read from the project's code repos only: the item's `repos:` (a governed clone's
directory name), else every governed repo but the source (FORMAT.md 7), so the docs commit that
writes an item is not its progress.

**`list`** is a toolkit list (core AGENTS.md, "Lists and --json"): every key filters (`--state
ready,draft`, `--needs person`, `--assignee 'claude*'`, `--tags ui`, `--priority 0`; a leading `^`
negates), `--sort`, `--columns`. Its `--json` keys: `id`, `kind`, `state`, `progress` (`active`,
`merged`; null: nothing), `unit`, `title`, `path`, `needs`, `needs_line` (the `**Needs the
person:**` paragraph, its lines joined), `after`, `blocks` (the items whose `after` names it), `aka`, `created`,
`closed`, `priority` (a number), `assignee`, `tags`, `repos`, `merged`, `unmerged` (numbers: its
trailered commits on a default branch, on a branch not merged), `branches` (`repo:branch`, named
for it), `commits` (`repo@sha`), `tasks_done`, `tasks_total` (the `## Tasks` checkboxes; null: no
such section), `url`, `store`, and what `after` derives (FORMAT.md 7.1, `format/graph.sh`; 0.31.0):
`blocked` (an open item with an `after` entry that is not done or dropped), `blocked_by` (those
entries), `depth` and `unblocks` (an open item's: the longest chain of open items before it, 0
when it can start; how many open items wait on it, directly or through others; null for a closed
one). Lists are arrays, always. `--unblocked` is `--blocked false`.

**The ready queue** (anfs-rbv2c, from anfs-ha6fp's evaluation: beads' `bd ready`, Backlog.md 2.0's
`--ready` and Flow). Derived at every read, never written, from each item's `state` and `after`
over the index's rows (or the files'): one awk pass in `format/graph.sh` that both readers share,
so the index and the files say the same. An `after` entry of another store (`<store id>:<id>`, or
an id whose prefix is another store's: FORMAT.md 2.11) is read from that store's clone; one whose
store is not on this machine, one found in several stores, and one that names nothing are never
satisfied. Not stored in the index: another store's item changes without this index knowing.
`dsm next` lists what can start (ready, not blocked) by priority, then `unblocks` (most first),
then the oldest. `dsm graph` prints the graph as layers (a row per item, by depth: layer 0 can
start, a layer's items may run side by side; `<id>`: both ways from it, through every edge, closed
items last; `--unit`: the unit's open items with an edge and what they wait on), or
`--format mermaid`. No critical path is weighed: dsm has no durations. `dsm set <id> after`
and `new item --after` take another store's item (written bare when its prefix is that store's
alone, else qualified) and refuse a loop; `[lint: cycle]` finds one written by hand and
`[lint: after]` a done item whose `after` is still open.

**`show --json`** has the list's keys, then `commit_log` (`[{sha, repo, subject, merged}]`),
`items` (a unit's), `files` (the item's attachments), `body` (below the front matter), `sections`
(each `## ` section's text, keyed by its heading in lowercase, `_` between words: `spec`, `plan`,
`tasks`, `log`, `test_spec`), `fields` (the front matter, every key).

**`features [unit]`** is the units' feature catalogs as one table, a row per feature in build
order (every unit's, with no unit): `#` (its place in its unit's order), `UNIT`, `P` (its priority,
0-4), `STATE` (its item's state, else `done` for a ✓ row, `deferred`, or nothing), `PROGRESS` (its
item's, else that of commits whose trailer is its slug), `ITEM`, `FEATURE`, `AREA` (its Area cell,
else the heading above its table). `--json` adds `slug`, `what`, `ref`, `done`, `deferred`, `p` (the
P cell as written), `file`, `line`. `show <unit>` adds `catalog` (the file) and `features` (the
rows: slug, priority, feature, item, state, progress); `show <unit>#<slug>` is the row's item, or
the row itself (`kind: feature`, its What as the body, its commits). `store show` adds
`planned`, `priorities` (what each priority means) and `adr` (the ADRs' directory and names:
`docs.adr`, else its alias `adr`), `.anfs/store.yml`'s keys of FORMAT.md 2.6.

**The write commands** (`~/.local/lib/dsm/format/write.sh`; anfs-zr85) each change the one
item's file, written atomically, rewrite the generated list of the units whose list changed, and
commit those files with `git commit --only` and the trailer `Dsm-Item: <id>` (`--trailer` adds
more, `-m` sets the subject, `--no-commit` commits nothing). `--json` is the result,
`{"result":{id, path, field, from, to, commit, units}}`. Exit 64 used wrongly, 1 otherwise.

- `state`: `state:`; `closed:` today for done and dropped (taken out for draft and ready); a line
  in its `## Log` (`- state: ready → done (<who>): <note>` under today's `### YYYY-MM-DD`, a new
  entry or section when there is none); `<who>` is `CHORUS_AGENT`, else `human:<user>`. `done` is
  refused while its commits are on a branch not merged (lint's unmerged rule), naming the branch.
- `promote`: `kind: plan`, and `## Spec` (an acceptance line to write), `## Plan`, `## Tasks` for
  each it lacks, below the body and before its `## Log`; nothing removed, state unchanged; a log
  line.
- `promote <unit>#<slug>`: a catalog's row made a plan item: its title the feature, its Spec the
  row's What (and its Ref), its unit, `priority`, the area tag when the unit declares it,
  `deferred`, state `done` for a ✓ row, `aka: [<unit>#<slug>]`; the row's Item cell then links it
  (refused when the row has an item, or its table no Item column). One commit: the item, the
  catalog, the unit's list.
- `verify`: a `{by, at}` entry added to the item's `verified:` (a block list; begun when it has
  none), `by` `--by`'s, else `human:<user>`. The person's review: refused under `CHORUS_AGENT`
  (77), as `skip` is.
- `set`: `priority` 0 to 4, `assignee`, `unit` (a unit of the source), `after` (items of the
  source, comma-separated; an old name is written as its id; an item of another store on this
  machine, `<store id>:<id>` or its id; a loop refused), `tags` (comma-separated words); `-` or
  empty takes the field out.

### Documents (format 2.1)

A source that declares `format: 2.1` in its `.anfs/store.yml` has **documents** beside its work
(FORMAT.md 2.9; `~/.local/lib/dsm/format/docs.sh`): every `.md` that is not a unit's or an
item's own file and has a type, in its front matter or by its place (an item's `.research.md`,
`.review.md`, `.findings.md`; `adr/`, `standards/`, `notes/`, `guides/`, `reports/`, `ROADMAP*.md`,
`DELIVERABLE.md`). dsm derives the other side of each relation: a unit's and an item's
documents, the standards an ADR or a unit's decision justifies, a superseded document's successor,
and what links to a document. `lint` adds the 2.1 rules (`doc-type`, `doc-required`, `frozen`,
`superseded`, `untyped`; `enum`, `ref`, `field` over documents); a source that declares 2 is
linted as before.

**`docs`** is a toolkit list, `PATH TYPE DATE STATUS UNIT TITLE`, every key a filter (`--type
review,research`, `--unit chorus`, `--status accepted`, `--tags proposal`); logs and transcripts
(records, by the hundred) only when `--type` names them, or with `--all`. Its `--json` keys:
`path` (relative to the source: a document's id), `type`, `date`, `status`, `unit` (written, else
its item's or its unit's), `title` (written, else its `#` heading), `description`, `items`,
`attached_to` and `attached_kind` (`item`, `unit`; null: standalone), `decisions`, `supersedes`,
`superseded_by` (written and derived), `justifies` (the standards and guides whose `decisions`
name it), `linked_from`, `updated` (its last commit's date), `generated` (the actor), `verified`
(the last review's time), `tags`, `typed` (false: typed by its place only), `frozen` (an accepted
ADR), `file` (absolute).

**`decisions`** is every ADR and every unit's decision (`### D<n>.`, and a list numbered under `##
Decisions` before format 2, dated by its heading) as one list, newest first: `DATE DECISION STATUS
UNIT TITLE`. A unit's decision is `accepted`, or `superseded` when a later one's `supersedes D<m>`
names it. `--json` adds `ref` (an ADR's path; `units/<unit>.md#d<n>`), `kind` (`adr`, `unit`),
`path`, `line`, `by`, `supersedes`, `superseded_by`, `justifies`.

**`show <path>`** (relative to the source or the current directory, or absolute; an item's
attachment is shown as the document it is) has `kind: document`, `type`, `title`, `description`,
`date`, `updated`, `status`, `frozen`, `unit`, `attached_to`, `generated`, `verified`,
`decision_makers`, and the lists `items`, `decisions`, `justifies`, `supersedes`,
`superseded_by`, `linked_from`, `links_to`, `tags`, then `body`. `show <item|unit>` adds
`documents` (`[{path, type, date, status, title, description, relation, attached_to}]`: relation
`attached`, `names` (its `items` names it), `unit`, or `item` (a unit's item's)); `show <unit>`
adds its `body` too.

**`new doc`** writes `type`, `title`, the description, `unit`, `items`, `generated` (under
`CHORUS_AGENT`) and by type: an ADR at `adr/<prefix>-NNN-<slug>.md` (one past the highest; with
`.anfs/store.yml`'s `docs.adr.pattern` its numbering, `0009-<slug>.md`), `date` and `status: proposed`,
and MADR's sections; a standard at `standards/` and a guide at `guides/`, `status: draft`; a note
at `notes/`; a project's own type at its `docs.<type>.dir`. **`new item --attach <type> <id>
[description]`** writes `items/<id>-<slug>.<type>.md` (research, review, findings) with `type`,
`date` and the description (what it concluded); a second one of the same type is refused (73).

**`migrate --to 2.1`** writes the front matter of every document that lacks it, in place: `type`
(its place), `title` (its `#` heading; a standalone document's), `date` on the dated types (a
`**Date:**` line, else a date in its heading or its first lines, else its first commit), an ADR's
`status`, `decision-makers` (Deciders, Authors) and `supersedes` from its MADR or Nygard lines
(left in the body), legacy status words mapped (proposed, in progress: `draft`; a snapshot's
dropped), `objective` made `description`; `format: 2.1` written in `.anfs/store.yml`. Logs are left
as they are. `--move` then moves a document whose type has a home (a standard, an ADR) there with
`git mv` and rewrites every link to it (format 1's link rewriting). `-n` says what it would do;
`--commit` commits what it changed (`--trailer` adds trailers), refused while the source has
changes not committed. What it cannot know (a note that is research, a proposal's tag) is the
person's or an agent's edit after it.

Format 1 (`units/<unit>/NN-name/plan.md`, BACKLOG.md) is not read: list, show and lint say to run
`dsm migrate`, which is idempotent (MIGRATION.md keeps the ids) and makes a series of commits,
only the paths it changed. The front matter is read by awk, not yq (quotes, flow and block lists,
block scalars, continued values, CRLF); `--json` gives every field.

Exit codes: 0 done (an empty list too); 1 not found, or lint's errors; 2 lint's warnings only;
64 used wrongly.

## Reports

`chorus report <kind>...` writes what was done over a period, for three readers (anfs-io/docs,
`units/workflow/01-report`). It is the workflow package's (`units/chorus.md` decision 14; its name
is open question 6) and lives here until that package exists: `report.sh` and the kinds' specs
are in `~/.local/lib/chorus/report/`, sourced only by the report and timer commands. It needs no
bus and no daemon.

| Kind | Reader | Measured against |
| --- | --- | --- |
| `tech` | the person: internals welcome | commits, versions, plans, backlog |
| `summary` | a project or product manager: plain, no internals | the same facts, as outcomes |
| `direction` | the CEO, weekly or per milestone | the source's `DELIVERABLE.md` milestones, in words, no percentages |

**The period.** The first line under the title is `**Period: <start> → <end> (<tz>)**`, local
time. A report starts where the last report of the same kind of the same project ended, so there
is no gap and no overlap: `$XDG_STATE_HOME/chorus/reports.jsonl` (STATE) records each report's
`{at, project, kind, start_epoch, end_epoch, file, findings}`; `chorus report list` shows them. The
end is now (to the minute) unless `--until`; the first report of a kind needs `--since` (or `-i`).
`--since`/`--until` take `now`, `30m`/`12h`/`2d`/`1w` ago, `2026-12-15` (local midnight),
`2026-12-15 13:05`, either with a zone (`Z`, `+08`, `+0800`, `+08:00`). The file is
`<source>/reports/<YYYY-MM-DD>THHMM-<kind>.md` (the end; `CHORUS_REPORT_DIR`); the same end again
is 73 unless `-f`. The project: `--project`, else the current directory's, else the only one.

**1. The facts, no AI** (`chorus report facts [kind] --json`; `chorus report --facts` is the same),
from this machine's checkouts, read-only:

- each governed repo (by its git common directory; one not there is a source `missing`): its
  default branch's commits whose committer time is in the period (subject, body without the
  trailers, files), each grouped by plan (`unit/NN` in the message, else a `units/<unit>/NN-*/`
  path, else `units/<unit>.md`, else "<unit> decision"); version bumps (`version:` in a
  `package.yml` or `stack.yml`); local branches not merged with commits in the period;
- each repo of its `chorus.yml`'s `report.repos` the same way, marked `governed: false`;
- the source (a git repo; its diff from the last commit before the start to the last before the
  end, `reports/` left out): plans and units whose frontmatter `status:` changed, ROADMAP lines
  ticked (`[x]`, `~~`), BACKLOG entries added and done (`**Done**`, struck through), decisions
  added ("Decided/Decision N/Agreed (the person ...)", such headings, a unit's new numbered bold
  items), documents added and changed (note, review, adr, log, plan, unit, doc), the open plans,
  and **what waits on the person** (BACKLOG, ROADMAP, the open plans and the plans changed): a
  line with the marker `**Needs the person:**` (exact, bold or not; `marked: true`, listed first),
  else, as a fallback, one saying "waits for the person", "the person's step", "needs you", "by
  hand, before" and the like (`marked: false`); outside a done entry (`**Done**`, `**Done:`,
  struck through), and not in quotes or backticks (a document that names the convention);
- with no kind: `DELIVERABLE.md`'s milestone table at the start and the end (each milestone's
  status, whether it changed, the units it names, and the commits and plan changes of those
  units), milestones added or dropped, and the document itself;
- for `direction`, the facts are trimmed to what it needs (from 600 KB to 40 KB for a busy week):
  per milestone, the units and plans it names (`cli/03`, a range `machines/06-08`; a unit by a
  plan of it, by its name in the milestone's name, or anywhere in the row outside backticks)
  with their status at the end and a plan's log, their status changes in the period, and the
  commits counted by unit or plan (no subjects); a unit's commits go to the milestones that name
  it most closely, a plan's to those naming the plan, and a commit with no plan is its package's
  unit when a unit has the package's name. Also: commits counted outside every milestone and with
  no unit; ROADMAP ticks; the person's decisions ("(the person" in the heading); DELIVERABLE.md
  added, changed (its lines) or unchanged; what waits on the person; and the facts'
  identifiers, for the check. No version, branch, event item or document list;
- the event log, through `anfs events ls --all --since`: counts per type and the items (type,
  subject, actor, version).

**2. The narrative.** `CHORUS_REPORT_NARRATIVE` (default `claude -p --safe-mode --tools ""
--no-session-persistence`: Claude Code headless, with no CLAUDE.md, hooks or tools) is run by `sh`
in an empty directory, the prompt on its stdin: `report/common.md` and `report/<kind>.md` (the
rules and the kind's sections), the newest report of the kind in the reports directory as the
example of its format, and the facts. Its stdout is the body: a fence, a title or a Period line
it writes anyway is taken out, and chorus writes the title and the Period line itself. It is
stopped after `CHORUS_REPORT_TIMEOUT` seconds (900). Any headless harness that reads a prompt on
stdin and prints Markdown will do. Nothing done in the period (no commit, document or event):
nothing is written, the narrative is not run and the state is kept.

**3. The checks** (`chorus report check <file>`: `CHECK DETAIL`, exit 1 on a finding; the period
from the state, else the file's Period line, and the facts gathered again):

- every kind: each commit hash it names is a commit of the period; each version (`x.y.z`) is in
  the facts; each plan (`unit/NN`) is in the facts;
- `summary` and `direction`: no internals: no code span, path, URL, IP address, `.local`-style
  host, commit, version or plan, and none of the facts' identifiers (the repos', the packages'
  whose version changed, the events' subjects', `anfs`, `chorus`, `git`, this host's name) as a
  lowercase word; `CHORUS_REPORT_PLAIN_WORDS` are names that are plain English too (core, stack,
  docs, ...). A product's name as people write it (Bitwarden) is not a finding;
- `direction`: no percentages; every milestone named.

A finding makes `report new` ask the narrative again with the findings, `CHORUS_REPORT_RETRIES`
times (1); what is left is written and recorded, each finding a warning, exit 1.

**Delivery.** The files; `--notify` adds an OS notification (`osascript` on macOS,
`notify-send` on Linux). `chorus timer install [--at 18:00]` writes and loads a user timer that
runs `chorus report new tech summary --notify --project <project>` each day: a launchd agent
(`~/Library/LaunchAgents/io.anfs.chorus-report.plist`, `StartCalendarInterval`) or a systemd
user service and timer (`chorus-report.{service,timer}`, `Persistent=true`), from the templates
in `report/timer/`, with the PATH it was installed with (the narrative command must be on it);
its output goes to `$XDG_STATE_HOME/chorus/timer.log`. `-n` prints the files. `chorus timer
status` says whether it is loaded and when; `chorus timer remove` unloads and deletes it.
`direction` is not on the timer: it is weekly or per milestone, by hand.

**Settings** (`chorus config list`; `~/.config/chorus/chorus.env` documents them): `CHORUS_LEVEL`
(the guard's level on this machine: Projects), `CHORUS_REPORT_NARRATIVE`, `CHORUS_REPORT_TIMEOUT`, `CHORUS_REPORT_RETRIES`, `CHORUS_REPORT_DIR`,
`CHORUS_REPORT_PLAIN_WORDS`.

**The hot path.** `chorus check` and `chorus brief` run at every edit and session start, so on
their command lines the report's and the timer's commands and the config group are not declared
(check.bats's timing test: under 50 ms).

## Notifications from every host (chorus notify)

With the chorus stack, the bus joins hosts (core/nats: a hub and its leaves, units/remote-agents
03). `chorus-notify`, a user service written at install (launchd `io.anfs.chorus-notify`, systemd
`chorus-notify.service`, after the bus), runs `chorus notify run`: a durable consumer,
`chorus-notify-<host>`, on the stream `ANFS` (the hub's, through its JetStream domain, on a leaf),
filtered to the types of `CHORUS_NOTIFY_EVENTS`, as the bus's reader user. Each event from a host
of `CHORUS_NOTIFY_HOSTS` (empty: every host) becomes one OS notification (osascript, notify-send;
`CHORUS_NOTIFY_CMD` in their place) naming the next command:

    chorus: a report filed on mbp2
    r-20261215-1: the build is red. Next: anfs report show r-20261215-1 --host mbp2

Once each: the ids notified are kept in `$XDG_STATE_HOME/chorus/notify.seen`. `CHORUS_NOTIFY=off`
writes no service. `chorus notify status` shows the service, the bus it reads and the settings;
`chorus notify handle -v` notifies the event lines on its stdin, as run does, and says why not.

## The stores above (anfs-hw0r8)

Information flows down the tree (anfs-ici0c): what a space's parent spaces' docs say holds in it
too. So a reader in a store reads it, then the store above it (the docs its space's parent resolves
to: the nearest `stores: {docs:}` up the tree), up to the top, nearest first. Governance is
unchanged: each code repo is still governed by the nearest store only.

- `dsm store list --json`: `up` (the store above, by label) and `above` (every one, nearest
  first); `dsm store show`: `Above:`, each with its space, id and source id.
- `chorus brief`: "Above it, and read with it: org (space org)", when there is one; nothing more at
  the top.
- `dsm list --up`: its rows and each store above's, every row's `store` its label (a key of
  every list's `--json` since 0.27.0), STORE after ID. Each store is read from its own index
  (federated, never copied), or its files where it has none. The default (no `--up`) is the store's
  own list, as before.
- `dsm show <id>`: an id with the prefix of a store above is read from that store (its link
  names it: `?repo=`); `--up` looks for any ref (a unit, a document's path) up the tree.
- `dsm search <word>...` (anfs-yntw1): the words in the store's index and each store above's,
  ATTACHed to one SQLite query: items (title, body, and their id and aka: `dsm search h6hz7`
  finds the item, then what names it), units, documents, Q&A questions and commit subjects through
  FTS5, the event log's lines by their words. A word is a phrase as written (`anfs-7k3q` is its two
  tokens in order), all of them; `word*` a prefix; `OR`, `NOT` FTS5's, for the events too (`a NOT
  b`: a without b; anfs-r06oj); `title:word` and `body:word` that field only (a unit's title is
  its objective, a question's its prompt, a commit's its subject and it has no body). Exact words,
  no stemming (`index*` for its forms). The index holds letters and digits only: a word of neither
  (`->>`) is left out with a note, and a query of nothing else is a usage error that names
  `--grep`; two operators in a row (`a NOT NOT b`) are one, named. One quoted argument of several
  words is one phrase: when it finds nothing, a note on stderr says so and gives the words unquoted
  (anfs-rbv2c). The work first (items, units, documents, questions), then the history (commits,
  events), each by bm25, the nearest store first on a tie; a result in two stores is the nearer's.
  `REF TYPE STORE SNIPPET` (what matched in « »), `--json` adds title, kind, state, unit, date,
  path, url, store_id. `--here` (its store only), `--since` (a date or an age: what has one),
  `--limit` (20; 0 all), and every key as the list's filter (`--type item,doc --kind bug --store
  anfs`), applied before the limit. The ui's search reads it through anfs rpc (`meta.rpc`'s
  `search`).
  - **What it costs** (chorus 0.32.0, anfs-k5trr; `bin/bench-search`): the matches are ranked
    first and only the rows kept get a snippet (`dsm -d search` says how many of each); the
    filters on ref, type, store, title, kind, state, unit, date and store_id are SQL, before the
    limit (a glob SQL cannot say, `[...]` or a non-ASCII one, is also matched in bash over at most
    2,000 rows, as before); the rows go to the table as SQLite writes them, no fork a row; the
    one-phrase note tests emptiness without a pass over the output. `bin/bench-search <store dir>` (a builder's script
    in this package, not installed) times search over the store and synthetic copies of it (1x,
    10x, 100x: `--scales`) and prints a table: run it before and after a change to search.
  - **`--grep`**: the words are one regular expression (rg's, smart case) over the stores' files,
    the same walk: items, units, documents, Q&A and notices (no commits, no events), unranked, each
    file once (the nearest store's), its first matching line the snippet (what matched in « »),
    the row's keys read from its front matter (a document's title else its first heading; a
    question the one the line is in). For regex, substrings, punctuation and code tokens (`chorus
    search --grep -- '->>'`). With no index here (`DSM_INDEX=off`, or no sqlite3) search reads
    the files so too, each word as written (fixed, any case), every one in the file, none after
    `NOT` (no `OR`, ranking, `--since`, commits or events; a note says so). ripgrep is needed then
    (`rg`: its system package; chorus does not install it).

**References across stores** (FORMAT.md 2.11, anfs-ivt4w; `~/.local/lib/dsm/format/refs.sh`): a
reference is `{store: <store id>, id: <item id or doc path>}`, listed in front matter under
`refs:` (or `<store id>:<id>`, or an id alone); an id in prose resolves by its prefix through every
store on the machine (qualified, `<store id>:<id>`, when two stores share a prefix: the second is
named `<prefix>.<space>`); a link to an item's file is one too.

- `dsm show <id>` reads any store's id (by its prefix; `<store id>:<id>` for one store), warns
  when an id is in two; its `refs` (what it names) and `backlinks` (what names it: every store's
  index ATTACHed, its `links` table) in the text and `--json`; `dsm show <doc path>` a
  document's too (chorus 0.29.1). The ui's item page lists both.
- `dsm lint` `[lint: xref]`: a `refs:` entry resolves; a store not here is a warning; a bare id
  whose prefix is several stores' is a warning.

Not here yet: a notice's `document` is not a backlink of that document (`dsm notice show`'s
Named by lists what names the notice); an item cannot move between stores (its id keeps its
store's prefix); the ui's document page has no References section. Filed from anfs-kkeka.

## An organisation's documents: importing them (anfs-kkeka)

`tests/org.bats` runs this over an LGAT-shaped tree (`tests/fixtures/org-tree.bash`: lgat, its
departments technical, marketing and product); the same steps hold for real documents.

1. **The tree.** One wsm space per department under the top (`wsm new lgat/technical`), each with
   an id (`wsm id --new lgat/technical`). A department that keeps its own records gets a docs
   store: a repository in its `space.yml` named in `stores: {docs: <name>}`, cloned by
   `wsm install`, with a `.anfs/store.yml` (`prefix: tech`, unique along the branch) and `.anfs/id`
   (`wsm repo id --new <repo>`, committed). One with none reads its parent's: start with one store
   at the top and split later. Code repositories are the space's other `repositories:`; the
   nearest store up the tree guards them, at its space's `guard.level` (but those its
   `guard.except` names). `dsm store list` and `chorus brief <dir>` show what each resolves to.
2. **Where files go.** In the store of the space that owns the document: living documents by type
   (`dsm new doc --type guide|standard|note|adr <title>`, or a file copied into `guides/`,
   `standards/`, `notes/`, `adr/` with `type` and `title` front matter: FORMAT.md 2.9), work as
   items (`dsm new item --kind plan|task|bug|idea <title>`, `items/<id>-<slug>.md`). What every
   department follows (the brand guideline, the vision) goes in the top store; a department's own
   in its store. `dsm lint` after each batch; commit in the store's repo (`git commit --only --
   <paths>`, a `Dsm-Item: <id>` trailer when it is an item's).
3. **References.** Name a record of another store in front matter, `refs: [{store: <its .anfs/id>,
   id: <item id or doc path>}]`, or an item id in prose (`lgat-v1s0`: its prefix says which store).
   `dsm show <id>` lists what it names and what names it (Backlinks), across stores; lint
   checks every `refs:` entry resolves.
4. **Notices.** What everyone must know is published to the register (the top's store), not
   copied into each department: `dsm notice publish 'Brand guideline v1' --summary '...'
   --document '{store: <lgat id>, id: guides/brand-guideline.md}' --responsible lgat/technical
   --consulted lgat/product --comment-by <date>` from the publisher's directory (or `--space`).
   Demanding of a peer needs `notices: {demand: [lgat/marketing]}` in a space.yml at or above
   the peer. Consulted spaces answer (`dsm notice respond <id> --comment ...`), the publisher
   makes it final (`dsm notice final <id>`), Responsible spaces act through an item whose
   `refs:` names the notice; `dsm notice show <id>` has each space's status. A new version is
   `--supersedes <old id>`; `dsm notice list --in-force` (what any space, a new one too, reads
   first) shows only it.
5. **A split.** When a department wants its own store, add its docs repository to its
   `space.yml` and name it in `stores: {docs:}`: its code repos move to it, references by `{store, id}` and by id keep resolving,
   and its notices still go to the top's register. Its earlier items stay where they were written.

## The index (anfs-adru2)

Each source has an index: one SQLite database in dsm's cache,
`$XDG_CACHE_HOME/dsm/<store id>.sqlite3` (its `.anfs/id`; without one its label; a worktree of it, or a source no store has:
`<directory>-<hash>.sqlite3`), never in the repo (`~/.local/lib/dsm/index/index.sh`). Git stays
the single truth: the index holds only what can be read again from git and the event log's files,
so deleting it loses nothing. It holds the items (their front matter as columns, what their bodies
say, the bodies), the units and their catalogs' rows, every other document, the attachments
(research, review, findings, log, qa, session), the questions of the Q&A sidecars
(`items/<id>.qa.yml`), the project's repos' commits with their `Dsm-Item` trailers and branches,
and the event log's lines of the spaces the project lives in (its source's and repos'; `host` for a
repo in none). Titles, bodies, questions and commit subjects are in FTS5 (`items_fts`, `units_fts`,
`docs_fts`, `questions_fts`, `commits_fts`: external content, so `snippet()` works; `items_fts`
has the item's id and aka as a third column, schema 5). Each file's row
is stamped with its blob (git's hash of it as read) and the last commit that changed it (none: read
from a working tree that differs).

**Every read checks it is current first**, cheaply (one `git status` of the source, one `git
for-each-ref` per repo, one `stat` of the event log's month files), and reads again only what
changed: the source's paths changed between the commit indexed and HEAD and those that differ from
HEAD (now, or when it was indexed), a repo's commits since its default branch was indexed (all of
them after a rewrite) and its other branches when they moved, each month file from the offset
reached (a line not yet whole waits). One guarded transaction: a refresh another finished first is
done again from what that one wrote. `dsm index` does it now and says what it read; `--rebuild`
from nothing; `--check` exits 1 when it is stale; `--path` prints the file. `dsm index stats
[dir]` (chorus 0.32.0) says per store, the source's and each above it (`--here` its own): its rows
by type, its size and schema, when it was last built and how long that took (a full build or an
update), whether it is current, and one sample query's time (the items' most common word, ranked,
the top 20 with snippets); `--json` an array of those. A build reads its paths in batches (one
awk's arguments are limited: ~8k paths on macOS), and stops when a batch fails rather than go on
without the items' bodies (anfs-939eo). sqlite3 (3.38 or later,
with FTS5 and JSON: macOS's own, Debian's `sqlite3`, a system package of this one) is needed; without
it, or with `DSM_INDEX=off`, or for a source that is not the top of a git work tree, dsm reads
the files as it did.

**Readers.** `dsm list` reads it (the same rows: the specs compare it with the files' read; with
`--json` and no list flags, SQLite writes the JSON; else the rows go through the toolkit's table, its
filters and forms): 0.2 s for 588 items, where reading the files took 2.6 s. The ui's lists read
`dsm list --json` through anfs rpc, so they read it too; their filters, counts and sorting stay in
the ui's `Anfs::Facets` (a few milliseconds over the rows): the ui runs in a container on macOS, and
SQLite over that bind mount has no locking the host's writer shares. The display still reads the
files (`dsm show`, an item's page).

## Items in the ui (anfs-skck)

`ui/` is a core/ui plugin (chorus 0.23 needs core/ui 0.25: its entries in the rail, Items and Documents in Work with their pages as their trees (`nav`'s `section:`, `icon:` and block); 0.23's `Anfs::Facets`, the filters' model `ChorusUi::Filters` subclasses, and `Views::ListPage` and `ListTable`, the page and the table List and Board are built from; 0.21's `FilterLayout` `head:`, the page's header above the panes; 0.19's `Views::FilterSidebar`, `FilterLayout`, `FilterFold` and `FilterOpen` with their script; 0.16's `matcher`, `path` and `plugin_act`, 0.15's `Anfs::Plugin#branch` for `/units` and `/docs`, and 0.12's `Anfs::Sort`, `Anfs::Back`, `Views::SortHead`, `Views::SortSelect` and `Views::Crumbs`; an older ui skips the plugin and names it on Home): the Items pages, a Linear-like front end on a project's items for
people who don't work in chat. package.yml declares it (`meta: {ui: {plugin: ui}}`), so installing
chorus brings the pages (pcm mounts `ui/` into the ui at its next `pcm up ui`), and declares the
verbs the ui may run through `anfs rpc` (`meta.rpc`: reads `list show search features units docs decisions
questions "store list" "store show"`, writes `state promote set answer`; nothing else of chorus is reachable over
the API). Its routes are the Roda conventions' (anfs-dev's `standards/roda-apps.md`): a unit and the
documents are top-level resources of their own (the plugin's branches), ids, units and documents'
paths are Roda's named matchers (`:item_id`, `:unit`, `:doc_path`) and every URL one of Roda's
paths (`item_path`, `unit_path`, `items_path`, `docs_path`, `decisions_path`, `doc_path`), both
declared once in `ui/plugin.rb` (`matcher`, `path`); a write is `PATCH /items/:id`.

| Page | Path | What |
|---|---|---|
| List | `/items` | a table, one line per item: ID, Title, State, Kind, Priority, Unit, Waiting on (you, else the assignee), Updated (closed, else created), each header sorting the whole filtered list on the server (below); not grouped unless the sidebar's Group asks (state, unit, area); done and dropped left out unless a state filter asks (this week's folded at the bottom after the last page, all of them a link away); on a phone two lines a row and a Sort select; 50 a page (`?page=`, `?per=` 1-200: below); the store's items and those of the stores above it (`chorus list --up`, anfs-hw0r8), a Store facet when there are two, each item linked (and written) in its own store |
| Board | `/items/board` | the filtered items: active (derived from git: read only), ready (what can start), blocked (ready, but an item of its `after` is open: chorus list's derived `blocked`, read only, each card saying what it waits on; the column only when one is), draft, done (the latest 30); on a phone one column at a time (`?column=`, Ready by default). A blocked draft is marked on its card |
| Search | `/items/search?q=` | `chorus search` over the store and those above it (anfs-hw0r8): Ref, what was found (its title, the snippet under it, what matched marked), Type, Store; each linked to its page in its own store (a commit or an event has none); a sidebar of what it found (Type, Store when there are two, Kind, State, Unit), the words kept by Clear; the top bar's box (core/ui 0.31's `search`) sends its words here |
| Item | `/items/<id>` | its breadcrumb (Work › Items › its id: Items goes back to the list, board, Waiting on you or unit it was opened from, as it was), its id, state and unit, the title, what it needs from you (the whole ask, once), then the body's sections as Markdown on the left and its properties on the right (folded under the title on a phone); its documents (its typed attachments, the documents naming it: type, title, what it concluded); its commits folded to a line ("11 commits, all merged"), then its Log. Its properties say After, Blocked by (the open ones), Blocks, Depth and Unblocks; its **Dependencies** (`chorus graph <id>`, anfs-rbv2c) are a Mermaid flowchart, both ways (core/ui's diagram), then the same as layers, each item linked (mermaid's strict security makes no node a link), none when it has no graph |
| Unit | `/units/<unit>` | its objective and state, its items (the List's component over the items of the unit: open ones, sorted and paged in its own address; a link to `/items?unit=<unit>`), its feature catalog in build order (`chorus features <unit>`: #, P, feature and what, area, state, the item or the row's slug; what each priority means), its documents (its own, its items' attachments, those naming its items) and its file's text; the dependencies of its open items (`chorus graph --unit <unit>`, as on an item's page); `/items/units/<unit>` redirects here |
| Documents | `/docs` | `chorus docs`: a row per document (logs left out), its title and under it its description, then type, date, status, unit; newest first, paged; a select per filter (type, status, unit, tag, month: the choices the documents have) and a search over the title, description and path, in the URL |
| Decisions | `/docs/decisions` | `chorus decisions`: every ADR and every unit's decision, newest first: date, the decision (`<unit> D<n>`, ADR), status, unit, title (superseded by what); filtered by kind, status, unit, month; each opens where it is written (the ADR's page; the unit's page at `#d<n>`) |
| Document | `/docs/<path>` | `chorus show <path>`: type, status, date, the title and its description, superseded by what, then its text on the left and its relations on the right, both ways (unit, attached to, items, decisions, justifies, supersedes, superseded by, linked from, links to: each a link to its page) |
| Questions | `/items/questions` | every project's open questions (`chorus questions`, FORMAT.md 2.10), the oldest asked first, beside the shared filter sidebar (state: open by default, project, unit, item, type, asked by) and sortable by question, item, type, asker and age; each opens its item's page at its form (`#qa-Q1`). Its count is the rail's under Items, and the questions are a section of Home (the plugin's `attention`). It reads the files through chorus now; the index once anfs-adru2 lands |
| Register | `/register` | the register of the store's space (`chorus notice list --repo`, FORMAT.md 2.12): a row per notice, newest first, its state, publisher, the space's role and status, beside the shared filter sidebar (state, published by, my role) and sortable by each column. A notice's page (`/register/<id>`) is what it says, each addressed space's role and status with its response and the items acting on it, what names it, and the answer panel (the responses, posted as `chorus notice respond`). Its count, what the stores' spaces owe a response or an action, is the rail's under Work, and the notices are a section of Home ("Notices for you") |
| On a space's page | `/spaces/<space>` | core/ui 0.33's `space_section` (anfs-qen3r; an older ui has none): the docs store the space reads (`chorus store show --space`, 0.33: this space's, or inherited from the space above that has it), its prefix and id, its register, the guard in effect (the store's space's `guard.level`, or this machine's `CHORUS_LEVEL`) and the repos it covers, its open items and how many wait on you, the notices in force for the space (`chorus notice list --space <space> --in-force`), and links to Items, Register and Search on that store. None for a space with no docs store, here or above |
| Waiting on you | `/items/waiting` | every project's `needs: person` items not done or dropped, the longest waiting first, each with its whole ask; on a phone one at a time (`?at=`, Previous, Next); then `anfs inbox ls`. Its count is on the ui's Work place, and the items are the first section of Home (the plugin's `attention`) |

**The filter sidebar** (List and Board, the same filters; anfs-oyg9s): beside the list, core/ui's
`Views::FilterSidebar` (the one Activity has, used through the plugin interface: `Views::Items::Sidebar`
subclasses it, and its script is the ui's, `facets` and `filter-sidebar`, not a copy). A search over
id and title (`/`); every filter's choices as checkboxes, each with how many items it would show given
the other filters (a long list, units or tags, has a search of its own, in the page), the ticked left
out or shown only by the link beside its title (`not=<key>`); on the List **Group** (none, the
default, state, unit, area when an item has an `area/` tag: Linear's). The count and Clear are in the
page's header with the tabs, fixed above the sidebar and the list on a desktop. On a desktop the sidebar's « or the arrow at the table's top-left corner folds it away (the
arrow then brings it back), kept per browser for every page that has one; on a phone it is a sheet
the Filters button opens. Filtered here, over the one `chorus list` read (`ui/lib/filters.rb`, core/ui's `Anfs::Facets`: the parse, match, counts and links Events' filters share), not by passing chorus
its flags: the choices and counts need every item anyway, and one cached read serves every change.
The filters are declared once (state, kind, unit, priority, needs, blocked: yes or no for an open item, chorus's derived `blocked`; assignee, tags), only declared
params are read and a value must be one of its filter's choices (from the items; `none`: no value),
so nothing else reaches a match or a link. **The URL is the view** (share it, bookmark it: saved
views): `?state=ready&state=draft&unit=chorus&not=unit&q=rpc&group=unit&sort=updated&dir=desc` (repeated or comma lists;
`not=<key>` or chorus's leading `^` negates; filters AND), and the project the page named (`?repo=`)
rides along in the form and every link. The sidebar is a GET form reloading the page's Turbo frame
with `data-turbo-action="advance"` (the address bar and Back follow); a box sends it as it is ticked,
the search after a pause, and the focus comes back after; without JS its Apply button sends it.

**Order** (anfs-6vcb): a header of the List is a link (the ui's `Views::SortHead`: `aria-sort` and an arrow on the sorted one) to `?sort=<column>&dir=asc|desc`, its first click A to Z (Updated's the newest first), the sorted one's the other way, from page 1; the whole filtered list is sorted (the ui's `Anfs::Sort` over `ui/lib/sorting.rb`'s columns) before it is paged, and grouped, within each group. State sorts as the board reads (active, ready, blocked, draft, done, dropped), Priority as a number (none last either way), Waiting on with you first, Updated by date; ties the latest changed first, then by id. The default is Priority, the most urgent first, and is left out of links. On a phone the headers are hidden and a Sort select (the column and the order) makes the same choice. Every item link carries the page it is on as `?back=` (the ui's `Anfs::Back`; `ChorusUi.back` takes only an Items page), so the item's breadcrumb goes back to it as it was.

**Pages** (anfs-i1rk): the List shows 50 items a page with the ui's pager (`Anfs::Pager`, pagy's
maths; `Views::Pager`, ruby_ui's Pagination: core/containers/ui's README), `?page=2`, `?per=` 1 to
200, kept with the filters in every link and the sidebar's form (a changed filter starts at page 1).
What is paged is the filtered list in its order, and when grouped in its grouped order: the groups are within the page, a group's
header counts all of it, and one that began on the page before says "continued". The Board is not
paged (its columns; Done the latest 30). chorus is read whole and paged here: `chorus list` has no
limit or offset, and one would save nothing, the cost being the read of every item and git's log,
which the sidebar's counts and the groups need whole.

**The answer panel** (anfs-nvjor): on an item's page, beside the document (above its properties
in the side column; above the body on a phone), the item's questions (`chorus questions <id>`), each
a form of its own: a checkbox for bool (unticked is No), a select, checkboxes for multi, a textarea
for text, and a note. Save is `POST /items/<id>/answers` (q, value, note; act answer or discuss), a
job running `chorus answer <id> <Q> --repo <repo> [--note ...] [--discuss] -- <value>` (the plugin's
action `answer`, `ui/lib/questions.rb`): one commit, then `question.answered`, which wakes the
asker's `chorus wait`. A question saved is saved alone (the rest stay open); answered ones say by
whom and when and can be changed; Discuss sends one back to a conversation. Read-only elsewhere.

Writes are offered only to a viewer who may act (the ui's `may_act?`: the machine running it,
unless `ANFS_UI_REMOTE_ACTIONS=1`); elsewhere the pages say "Read-only here". The bar of verbs shows
once a row is selected, never on a touch screen.

Keys (`?` lists them): J/K move, Enter opens, `/` searches, F adds a filter, S sets the state (draft, ready, done,
dropped), P the priority (0-4), ⌘K every verb for the selection, ⌘. copies the id, ⌘⇧. the
branch name (`<id>-<slug>`, a branch chorus derives progress from), Esc goes back. A write is one
job (Activity) running `chorus state <id> <state> --repo <repo>` or `chorus set <id> priority <n>
--repo <repo>` (one commit, with the trailer); the page refreshes when it ends. The body is edited
in an editor, never here.

The project is a docs store, chorus's `--repo <wsm repository id>`: a setting per browser (the
select, each store labelled by its space, `anfs-dev (anfs-dev/docs)`; a cookie; `?repo=anfs-dev/docs`
too), by default the first store chorus found (`store list`) whose source is a wsm repository (its `source_id`, else its directory in `wsm repo list`); the
page says which; the same setting for the Items, the units' and the documents' pages. A page that
named its project (`?repo=`) keeps it in every link it has (the plugin's path declarations, and the
filters, which keep it with the view), so another project's item opens that project's unit, list and
documents; a page that named none links without it, the next page choosing the same project. Its specs
(`items_spec.rb`, `docs_spec.rb`, `questions_spec.rb`), with the ui's bundle and recorded `chorus`/`wsm` JSON
(`ui/spec/fixtures`): `core/containers/ui/bin/plugin-spec packages/chorus/ui` (the sidebar's JS is
core/ui's, tested there).

## Tests

The records' tests (list, show, docs, features, graph, index, search, write, qa, notices, refs,
migrate) moved with the code to core/dsm's `tests/` (chorus 0.34.0); the files named below that
test the records are there now. What stays here tests the guard, the brief, skips, the hooks,
reports and the aliases.

`bats packages/chorus/tests/<file>.bats </dev/null`, against the installed core libraries (or
`ANFS_TEST_LIB`'s). Each test runs the package's scripts linked into a temp `HOME`, as ppm links
them, with git repositories made in the test, and stub `anfs` and `wsm` that list the sources and
repositories the test registers (helper.bash: `src`, `wsm_repo`; `project` writes a source's
`chorus.yml`, each path made an id); no test has a `~/.config/chorus/projects`. `project.bats`
(found, not registered; the acceptance: brief, check, report facts, list and show from a space's
docs repo; unresolved ids; files that cannot be read; `CHORUS_LEVEL`; add, remove, import), `check.bats` (its timing test is
tagged `slow`: `bats --filter-tags '!slow'` skips it), `brief.bats`, `skip.bats`, `claude.bats`
(the hook with fixture inputs; the writer's merge, ownership, refusals and states), `opencode.bats`
and `pi.bats` (each adapter loaded by `tests/adapter.mjs` under Node 22.6 or later, its types
stripped, with a fake API and recorded events; Node from `CHORUS_TEST_NODE`, else mise's install,
else PATH; skipped without one; `pi.bats`'s 5 s timeout test is `slow`; OpenCode's fake is OpenCode
2's plugin context), `hooks.bats` (install, status, remove for the three; the version against
`TESTED` and `--probe`, with stub `opencode` and `pi`), `chorus.bats` (the documents: list, show, their JSON, filters, progress, `--repo` and `--space` with a stub wsm), `docs.bats` (format 2.1's documents: docs, decisions, show of a path and an item's and a unit's documents, the 2.1 lint rules and the opt-in, new doc, new item --attach, migrate --to 2.1 and --move, chorus.yml's docs), `write.bats` (state, promote, set), `qa.bats` (ask, answer, wait, questions, the events, lint's qa), `org.bats` (an organisation end to end, anfs-kkeka, over `fixtures/org-tree.bash`'s LGAT-shaped
tree, reusable by `load fixtures/org-tree`: governance by the nearest store, inherited reads, a
reference and its backlink, a notice with its responses and the in-force view of a space made
later, supersession, a split), `notices.bats` (the register, anfs-zil8n: a temp tree org, org/marketing, org/tech, org/product; publish with Responsible and Consulted peers, the statuses from responses and items, who may publish and the grant, order, in force, visibility, supersession, expiry, withdrawal, lint's notice, search and the brief), `index.bats` (the index: list from it equals list from the files, what it holds and its stamps, FTS5, a stale index found and refreshed before a read, a rebuild equals the incremental refreshes), `hierarchy.bats` (the stores above, anfs-hw0r8: a temp tree org, org/tech, org/tech/mobile with no docs; store list and show, the brief, `list --up` from the index and the files, `show` up the tree, `search` over every store with its types, filters, `--here`, `--since`, events and links), `graph.bats` (the ready queue, anfs-rbv2c: a temp machine of two stores; blocked, depth and unblocks from the index and the files, another store's entry, `next`, `graph` as layers and Mermaid, `[lint: cycle]`, `[lint: after]`, `set after` refusing a loop, the search's one-phrase note), `search.bats` (search's work, anfs-k5trr: snippets only for the rows kept and the filters in SQL, counted with `-d`, the one-phrase note over 300 rows; an item's id and aka, `title:` and `body:`, the parse's errors, the events' OR and NOT, `--grep` and the fallback with no index, `index stats`, a source no store owns), `features.bats` (feature catalogs: the view, show, progress by slug, promote of a row, lint's features and tags rules, chorus.yml's planned, priorities and adr, verify), and the
reports': `report-facts.bats` (the facts from fixture repos and docs with commits at set times,
`TZ` +08 and `CHORUS_NOW`, and a stub `anfs` for the event log), `report.bats` (the period from
the state, the file, the narrative through a stub command that keeps its prompt: no model is
ever called, the cleaning, retries, failures, the timeout, `-n`, `--notify`), `report-check.bats`
(the checks), `report-direction.bats` (direction's trimmed facts and a run), `report-waits.bats`
(the marker and the phrases), `report-repos.bats` (`report.repos`), `help.bats` (every summary one
line, its details after a blank line) and `timer.bats` (the launchd and systemd files, with stub `launchctl` and
`systemctl`: nothing is loaded). The
adapters in the harnesses themselves (real OpenCode 2.5.1 sessions; Pi 1.9.0 driven by a scripted
model) were run by hand: `02-harnesses/log.md`, 02b.
