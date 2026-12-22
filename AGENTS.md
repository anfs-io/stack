# stack

The anfs-io resources (one item each of the catalog, by kind: packages (ppm), containers (pcm), images (pmm, builds them), machine sizes (pmm), skills (psm), stacks (anfs)), in one anfs source. The toolkit and
its conventions are in the `core` source (anfs-io/system): read its AGENTS.md for how packages,
layering, hooks and declared software work.

**Layering: stack may use core; core never uses or names stack** (core AGENTS.md, "Layering"). A
harness's or a stack tool's side of anything is an adapter here, behind a contract core defines.

## Documentation

How anfs works, for consumers (the people who use it), is core's `docs/` (core AGENTS.md,
"Documentation"); stack's own pieces (cim, the lab, chorus, the containers) are reached through its
guides, which link to their READMEs here. How to build or extend anfs (conventions, standards,
internals) is for builders, in anfs-io/docs. A package's README stays its reference: a change that alters how something works
updates the README, and core's `docs/` when a guide or page there describes it, or says why not.
`docs/<category>.md` here is only what each category holds.

## Structure

```
packages/<name>/     package.yml (required), optional install.sh and home/ (stowed to $HOME)
containers/<name>/   pcm
machines/sizes.yml   pmm: the standard machine sizes (small, medium, large, xlarge)
images/<name>/       pmm: VM images (app-host, rails-dev, router, solana-dev), a kind of its own
skills/<name>/       psm
isos/isos.yml        ISO entries (not a kind: inputs for anfs iso, ventoy cp, pmm media)
stacks/<name>/       anfs: stack.yml (chorus: the bus, the dashboard running and anfs/chorus)
agents/<name>/       agm: agent.yml and its instructions (coordinator: the organisation's default)
docs/<category>.md   what each category holds
```

Packages are flat. A package's groups are `categories: [...]` in its package.yml (ai, pde, pdt,
utils); a new category needs no directory, only packages that declare it. `depends:` uses bare
names.

A package that extends a tool puts its files in `home/.local/lib/<tool>.d/<package>/`, linked as one directory (`links: [.local/lib/<tool>.d/<package>/]`; core AGENTS.md, "Linking"); never in the tool's own `~/.local/lib/<tool>/`. Here: `anfs/ruby`'s ppm extension, `~/.local/lib/ppm.d/ruby/ruby.sh` (`install_gem`, for other packages' hooks), `anfs/claude`'s wsm extension, `~/.local/lib/wsm.d/claude/` (the adapter and its settings writer, below: it implements wsm's contract, the spaces, `wsm lease`, `wsm wait --hook` and the policy `wsm install` records), and a backend's vsm plugin, `~/.local/lib/vsm.d/<package>/<type>.sh` (anfs/vsm's README has the contract). A tool a stack package ships (ovm) has its own `~/.local/lib/<tool>/`, one link.

Every package says what it is for in one line, `description:` in its package.yml (under ~80 characters; core AGENTS.md, package.yml): `ppm show` prints it and the ui shows it on hovering the package's name. A new package gets one.

A package whose command reads secrets (API keys, tokens) declares the variables in its package.yml, `meta.fnox.wrap: {<command>: [<VAR>...]}`, every one the command can read; anfs/fnox wraps the command from that (its AGENTS.md, "Declared wraps"). No package ships a `*-secrets.sh` or calls `fnox_wrap` itself.

## Stacks

`stacks/chorus` is **scaling up** (anfs-io/docs `units/chorus.md` decision 20): `stacks:
[anfs/system]`, `anfs/nats` and `anfs/anfsd` (the bus, user services), `anfs/ui` (`status:
running`) and `anfs/chorus`. It lives here because core's base stack (`anfs/system`, no background
process) can name nothing of this source (the layering rule); its `description:` is written for a
person deciding to scale up. core's `packages/anfs/tests/system.bats` checks it from the checkout
beside core. The chorus *package* (`anfs/chorus`, the tool, its guard and adapters) installs on
its own and needs no bus; the chorus *stack* is the bus.

`stacks/cim-lab` is a lab host's software (anfs-j0v8 G9): `stacks: [anfs/system]`, anfs/pmm, anfs/qemu, anfs/pmm-network, anfs/pmm-installers, anfs/cloud-infrastructure-manager, anfs/fnox and the anfs/pmm-images skill.

## Tools shipped by packages

A new tool starts from core's generator, `anfs tool new <name> --source stack`, and any tool is
held to the standard's mechanical rules with `anfs tool check <package>` (core's AGENTS.md,
"Writing a tool: anfs tool"); core's `anfs-tool` skill has the rules that need judgement.
A script a package puts in `~/.local/bin` is an anfs tool like the core ones: it sources
the installed anfs's `lib/anfs/{bash,paths,log,cli,table}.sh` (the preamble: core AGENTS.md, "Where the library is"), declares its commands with `cli_cmd`, prints
lists through `anfs_table`, and speaks through `anfs_info`/`anfs_warn`/`anfs_die`. Help, the check
of the line, completion (`anfs_complete <tool>` in the package's `home/.config/sh/20-tools/` file, core's, for zsh and bash), `--json`, `-d`, `--version`,
the log and the exit codes (64 usage, 69 missing) all come from there. A tool with settings calls
`anfs_tool_paths <tool>` after `paths.sh` and ships `home/.config/<tool>/<tool>.env` documenting
every one (`#NAME=default`, prefixed with the tool's name); a machine's values go in
`<tool>.local.env` beside it (core's AGENTS.md, "Configuration"), and has the `config` group:
it sources `config.sh` when core has it and calls `anfs_config_declare` before `cli_standard`
(`! declare -F anfs_config_declare >/dev/null || anfs_config_declare`). remotefs, ventoy, pikvm,
opm, ovm, vsm and bitwarden do. Core's AGENTS.md has the
rules ("The Command Line", "Lists and --json", "Messages, Debugging and the Log");
core's `packages/ppm/home/.local/bin/ppm` is the model (its help, topics, lists and per-item
output: units/cli/03), and each tool has `tests/*.bats`
(`bats packages/<name>/tests </dev/null`). A tool's `cd` is core's pattern too: `cli_cmd cd` whose
`cmd_cd` only says the shell function is missing, and a wrapper in the package's
`home/.config/sh/20-tools/<tool>.sh` through `_anfs_cd` (core's AGENTS.md, "Shell Integration"); `ovm cd`
is the one here.

`isos/isos.yml` holds this source's ISO entries (core's `lib/anfs/iso.sh`; most entries are products that find their releases, `iso catalog update`): what `iso pull <id>`
downloads into the shared store (`~/.cache/anfs/isos`), what `ventoy cp store:<id> disk:` puts on a Ventoy disk
and what a pmm machine names in `media:`. The entries and the store have one command, core's
`iso` (anfs/anfs's `bin/iso`, the only caller of `anfs_iso_cli`: `ls`, `pull`, `rm`, `path`,
`prune`, `catalog ls|show|add|rm|update`, `src ls|path|cd`); `ventoy` calls `lib/anfs/iso.sh`'s
functions, not its commands. Its keys are in core's table.

On it: `ventoy`, `cim`, `gem-local` (ruby), `opm` (1password), `remotefs`, `pikvm`, `ssh-key`
(ssh), `git-account` (git: run as `git account`), `ovm` (obsidian), `chorus` (chorus), `vsm` (vsm) and `bitwarden` (bitwarden). Not yet:
`rpi-imager`, `firstmate`.

| Command | Keys |
| --- | --- |
| `ventoy disk list` | `device`, `size`, `ventoy` (`yes`: a VTOYEFI partition, so Ventoy is on it; `no`), `usb_id`, `bus_addr`, `mounted`, `name` |
| `ventoy list disk:` | `iso` (`<source>/<id>`, as `iso list`'s; null: none names it), `status` (`current`, `replaced`: a newer release of it is on the disk, `ventoy disk prune` deletes it, `outdated`: a newer release is known, `unchecked`: none found yet, `unlisted`: no entry names it), `architecture`, `version` (null: an entry with none), `file` (its path on the disk), `size`, `newest` (the newest release known; null: none; `--json` only) |
| `ventoy list [store:]` (the default) | `iso`, `status` (`on disk`, `not on disk`; null: the disk is not mounted), `architecture`, `version`, `file`, `size`: `iso list`'s columns; `newest` (null) |
| `ventoy plugin list` | `file` (its path under the disk's `ventoy/`; the record `anfs.json` is left out), `size` |
| `ventoy plugin sync <dir>` | `file`, `status` (`added`, `updated`, `removed`, `same`; with `-n`: `would add`, `would update`, `would remove`) |
| `ventoy disk status [--json]` | one object (lib/anfs/detail.sh; the text `Name:` the disk, `Model:` its name, the state's meaning its note): `disk`, `from` (how it was picked: `found`, `VENTOY_DISK`), `size`, `name`, `mounted` (null: not mounted), `ventoy` (the version `disk prepare` recorded on it, `ventoy/anfs.json`; null: none), `prepared` (its date), `pinned` (the release `pins.yml` pins, or `VENTOY_HOME`'s), `state` (`current`, `outdated`, `newer`, `unknown`) |
| `cim site list` | `site`, `status` (`ok`, `no inventory`, `no name in site.yml`), `current` (`true` for the site a command works on when none is named), `name`, `lan`, `dir` |
| `cim device list` | `device` (a defined device's name; a discovered one's address), `status` (`discovered`, `defined`, `present`, `prepared`, `enrolled`), `next` (the command that takes it on, in full; `-`: unmanaged, or a host), `role`, `os`, `mac`, `ip`, `target`, `vendor`, `entry` (the network or service entry that put it on the LAN; `--json` only, with `vendor`) |
| `cim network list`, `cim service list` | `entry`, `status` (`pending`, `ok`, `changed`, `failed`, `invalid`), `next`, `kind`, `applied` (its last passing apply), `detail`, `dir` (its run directory; `--json` only, with `detail`) |
| `cim host list` | `host`, `status` (`enrolled`, `ok`, `changed`, `failed`, `missing`), `next` (the command, in full), `role`, `os`, `target`, `updated` (its last passing update; ISO 8601, UTC), `mac`, `current`, `storage` (`--json` only, the last three) |
| `cim setup` | `item` (`uv`, `tofu`, `nmap`, `yq`, `ssh-keygen`, `ssh-agent`, `venv`, `collections`, `plugins`), `status` (`ok`, `missing`, `wrong`, `made`, `updated`, `installed`, `not made`; with `-n`: `would be made`, `would be updated`, `would be installed`), `detail` |
| `cim site show --json`, `cim site key --json` | one object: `site show`: `site`, `name`, `from` (why it is the site, in words: `--site`, the directory, `CIM_SITE`, the only site), `dir`, `conf`, `inventory`, `hosts`, `state`, `data`, `discovered` (null: none yet), `discovered_age`, `key_source` (`env`, `file`, `none`), `key` (the fingerprint), `key_authorized`, `agent`, `playbook` (the line to run one by hand), `outputs` (`network`, `services`: what each applied entry publishes); `site key`: `site`, `source`, `file`, `key`, `authorized`, `keys` (how many the site allows) |
| `gem-local list` | `gem`, `status` (`ok`, `missing`: the link's repo dir is gone), `dir` |
| `gem-local source list` | `path`, `status` (`ok`, `missing`) |
| `remotefs list` | `label`, `remote`, `mountpoint`, `state` (`mounted`, `unmounted`, `stale`) |
| `pikvm msd list` | `image`, `size` |
| `pikvm msd reset --json` | one object: `host`, `reset` (`true`); refused (exit 1) while an image is connected |
| `pikvm update --check` | `package`, `from`, `to` (the installed and the newer version) |
| `pikvm status --json` | one object: `host`, `hostname`, `model`, `platform`, `kvmd`, `kvmd_state`, `ustreamer`, `updater`, `msd_auth` (`root`, `no root`: `msd setup` adds it, `unsupported`: kvmd too old, `unknown`: `kvmd -m` failed), `uptime`, `temp` (°C), `root` (`ro`, `rw`), `root_used`, `root_free`, `msd_used`, `msd_free` (null: no msd storage mounted), `address` (comma-separated), `addresses` (a list: its items). lib/anfs/detail.sh: the text on stdout, `Name:` the host |
| `ssh-key list` | `key` (the fingerprint), `status` (`local`, `agent`), `file`, `type`, `comment`, `public` |
| `git account list` | `account` (`<host>/<user>`), `status` (`key on account`, `no key here`, `key not on account`, `unreachable`), `keys` (how many the account has), `host`, `user` |
| `ovm list` | `name`, `id`, `status` (`ok`, `unreachable`, `not a vault`), `path` (the entries of `~/vaults`) |
| `ovm space list` | `space` (a vault space's path: `anfs/product`), `to` (a wsm space), `as`, `status` (`ok`, `pending`, `unlinked`, `missing`, `conflict`, `unknown`, `no folder`, `dangling`, `no vault`, `orphan`), `link`, `vault`, `path` (the folder) |
| `ovm docs` | `id`, `type`, `title`, `space` (the deepest linked vault space holding it, else the first folder), `path`, `vault` |
| `ovm tasks` | `vault_id`, `vault`, `file`, `line`, `doc`, `space` (`<vault>/<path>`: the document's space, as `ovm docs` says it), `section`, `parent`, `tags` (a list), `text`: exactly user/pjm's ten (its source contract; no key added without pjm) |
| `ovm validate` | `path`, `finding` |
| `ovm sync`, `ovm update` | `vault`, `id`, `path`, `placed`, `updated`, `kept`, `steps_left` (each a list of plugin ids or steps), one per vault |
| `chorus store list` | `store` (its label: the prefix), `space` (the space it is the docs of; `-`: a project of chorus 0.25), `level` (`block`, `warn`, `off`), `source` (the store's path), `repos` (a list: the governed clones' paths), then `--json` only: `id` (`.anfs/id`; null: none), `source_type` (`chorus`), `file` (its space.yml, a project's chorus.yml), `source_id`, `prefix`, `ids` (the governed repos' ids), `deprecated` (the old chorus.yml keys it is read from), `project` (a boolean: a chorus 0.25 project). Settings that cannot be read are a warning and the store is left out |
| `chorus check <path> --json` | one object: `path`, `project`, `repo` (the work tree), `branch` (null: detached), `default` (the repo's default branch), `verdict` (`not governed`, `allowed`, `warn`, `block`), `level`, `reason`, `brief` (null: not governed), `skip` (a live skip's end; null) |
| `chorus skip list` | `project`, `status` (`live`, `ended`, `expired`), `until`, `reason`, `by` (the user, or `agent`), `at` (`--json` only) |
| `chorus hook status` | `harness` (`claude-code`, `opencode`, `pi`), `status` (the adapter's: `ok`, `untested` (the harness's version outside `tested`), `failed` (`--probe`: the harness does not load it), `missing`, `outdated`, `invalid`, `refused`; `not installed`: no package declares the harness and nothing of ours is there), `package` (the installed packages that declare the harness's `meta.agent`; null: none), `version` (the harness's `--version`; null: unknown), `tested` (the versions the adapter was tested with; null: none declared), `adapter` (the adapter's file: Claude Code's settings writer, the others' `chorus.ts`), `target` (where it is written: `~/.claude/settings.json`, or the link in the harness's plugin or extension directory), `loaded`, `error` (`--probe`: `active` or `failed`, and the harness's reason; the last four `--json` only) |
| `chorus list` | `id`, `kind`, `state`, `progress` (`active`, `merged`; null: nothing in the code repos), `unit`, `title`, then `--json` only: `path`, `needs`, `needs_line`, `after`, `blocks`, `aka`, `created`, `closed`, `priority` (a number), `assignee`, `tags`, `repos`, `merged`, `unmerged` (numbers), `branches`, `commits`, `tasks_done`, `tasks_total` (the lists arrays); the table is ID KIND STATE PROGRESS UNIT TITLE. `chorus show --json` adds `commit_log` (`[{sha, repo, subject, merged}]`), `items`, `files`, `body`, `sections` (by heading), `fields`; `chorus state`, `promote`, `set --json` give `{"result":{id, path, field, from, to, commit, units}}` (the package's README) |
| `opm list` | `scope`, `shared`, `service_account`, `token_item`, `token_vault`, `provisioned` |
| `vsm account list` | `account` (the short name: `--account`'s, the fnox provider's), `status` (`signed in`: the backend sees it; `not signed in`; `no plugin`: no package ships one for its type; `unreachable`: the plugin could not list its accounts), `type`, `url`, `remote` (`true`: it can have remote identities), `default`, `id` (what the backend calls it; `--json` only) |
| `vsm vault list` | `vault`, `status` (`ok`, `missing`: not in the backend, `unstamped`: the stamp absent or another, where the type stamps, `unknown account`, `no plugin`, `unreachable`), `account`, `type`, `kind` (`user`, `space`), `purpose` (`dev`, `ops`), `description` (the backend's; `--json` only) |
| `vsm item list` | `item` (the title; a `missing` row: the title or id a reference names), `status` (`ok`: a fnox secret refers to it; `unused`; `missing`: a reference to an item the vault does not have), `vault`, `account`, `fields` (a list: the names of the fields that hold something, never a value), `updated`, `used_by` (a list: `<file>:<NAME>`), `id`, `category` (the last two `--json` only) |
| `vsm secret list` | `secret` (the name as declared: `PI__ANTHROPIC_API_KEY`), `status` (`ok`; `missing`: a declared vault lacks the item; `unwrapped`: no command gets it; `unchecked`: its vault is not declared or not reachable; `shadowed`: another definition wins, a nearer scope's or the first of the person's files), `file` (the person's by name, `secrets.toml`; a project's by path), `item` (`vault/item`, as the reference names it), `for` (a list: the commands that get it, from anfs/fnox's wraps file and its prefix rule), `reference`, `account` (the secret's provider, as written), `scope` (`person`, `project`) (the last three `--json` only) |
| `vsm status` | `check` (`accounts`, `account <name>`, `vault <name>`, `providers`, `private vault`, `references`, `uncommitted`), `status` (`ok`, `warn`, `fail`; exit 1 on a `fail`), `detail` |

## Harness adapters

Core does not depend on any one coding agent (agents/06's to-stack): it owns what every harness uses (leases, events, `wsm wait --hook`, each space's `coordinator:` policy and its recorded `coordinator.policy`, anfsd's inbox summary), and the glue for one harness is that harness's package, `stack/<harness>`, sourcing core's `~/.local/lib/anfs/*.sh` (the layering rule). A second harness (Codex, OpenCode, Gemini) is a new `stack/<harness>`, with no change in core.

A harness's package also says where the harness reads skills, beside its `meta.agent`: `meta.skills: {user: <folder>, project: <folder>}` (anfs/claude: `~/.claude/skills`, `.claude/skills`; opencode and pi read the shared `~/.agents/skills` and `.agents/skills` themselves and declare those). psm links a source's skill into the user folder, wsm into a space's project folder (core AGENTS.md "psm: skills"), so a new harness changes no psm or wsm code.

agm (core's agent manager) has two contracts packages adapt, both under `~/.local/lib/agm.d/<package>/` (one link each; `agm help harnesses`, `agm help hosts`):

- **A harness**: `meta.harness: {name, title, command, instructions: {user, project}, mcp: {project}, hooks: {user}}` beside `meta.agent`, and the adapter `agm.d/<package>/adapter` (`interactive`, `turn`, `attach`, `mcp list`, `hooks check|sync`; 69 for one it lacks). anfs/claude has both (its README, "agm's harness adapter"); anfs/opencode and anfs/pi declare `meta.harness` only, so agm links their instructions and skills but runs no agent on them (`no-adapter`) until each ships an adapter.
- **A session host**: `meta.session_host: {name, title, priority}` and the adapter `agm.d/<package>/session-host` (`start`, `list`, `status`, `deliver`, `attach`, `logs`, `stop`, optional `events`). agm uses `AGM_SESSION_HOST`, else the installed host with the highest `priority`: anfs/herdr (herdr-core, 20) is the default, anfs/tmux (10) the fallback. Their tests run the adapter against the real host on a private server (a scratch `HC_SESSION`, `tmux -L`) in a temp HOME, stopped at the end.

`agents/coordinator` is the organisation's default coordinator (`agent: anfs/coordinator` in a space's `agents:`); `agents/tests/agents.bats` checks every definition against agm's schema.

`anfs/chorus` has adapters of its own, for chorus rather than core: `~/.local/lib/chorus/<harness>/` (chorus's own lib directory, one link): `claude/{hook,settings}`, Claude Code's; `opencode/chorus.ts` and `pi/chorus.ts`, OpenCode's plugin and Pi's extension, each one link into the harness's global place (`~/.config/opencode/plugins/chorus.ts`, `~/.pi/agent/extensions/chorus.ts`), never its config file. They merge into the same `~/.claude/settings.json` the same way (the handlers whose command ends `/chorus/claude/hook` are chorus's; anfs/claude's and the person's are kept), and are written only where the harness is installed (a package that declares its `meta.agent`): `chorus hook install|remove|status`, run by anfs/chorus's install.sh. The package's README has the detail.

`anfs/claude` is Claude Code's: the adapter `~/.local/lib/wsm.d/claude/hook <entry>` (session-start, listen, prompt, session-end, statusline) and the writer of its hooks and status line into `~/.claude/settings.json`, `~/.local/lib/wsm.d/claude/settings install|remove|status` (`post_install` and `post_remove` run the package's own copy; on cli.sh as the tool `claude-anfs`, with no settings). An adapter has no on/off setting of its own: whether anfs acts in a space is the space's `anfs: enabled|none`, else the machine's `WSM_ANFS` (wsm's setting: `wsm config set WSM_ANFS=none`), and every adapter asks core's `anfs_space_enabled <space id>` (lib/anfs/lease.sh) before anything else in every entry, so a second harness gets the same answer without copying the logic. The package's README has the hooks, the merge's ownership rule (the handlers whose command ends `/wsm.d/claude/hook`), the status line and the tests (`bats packages/claude/tests </dev/null`, against the core checkout beside this one or `ANFS_TEST_LIB`'s).
