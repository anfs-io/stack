# anfs/chorus 1.0.0: emptied

chorus was the workflow over a space's docs store: a guard on its repositories' default branches,
skips, a brief at a session's start, its harness adapters. Each is somewhere else now
(anfs-1cmao, anfs-ov2uo):

| chorus 0.x | now |
| --- | --- |
| the guard (`chorus check`, space.yml's top-level `guard:`) | agm's before-edit hook, `agents: {hooks: {before-edit: {guard: ...}}}`; `agm guard check <path>` (`agm help guard`; `wsm migrate` moves the old key) |
| `chorus skip` | `agm skip`, the person's, at a terminal |
| `chorus brief` | agm's start hook: `agm guard show`, cxm's `CONTEXT.md` and `cxm show` (`agm help hooks`) |
| `chorus store` | `dsm store` (the stores), `agm guard ls\|show` (what each guard covers) |
| the records verbs, `chorus lint` | dsm |
| reports | rsm |
| the harness adapters | anfs/claude, anfs/opencode, anfs/pi, written by `agm sync` |
| the space page's Guard section | agm's ui plugin |
| the `chorus` skill | the `agm` and `dsm` skills; `chorus-hello` is gone |
| the `chorus` stack | core's `agents` and `ui` stacks |

## Removing it

The package is its `install.sh`: `ppm remove anfs/chorus` undoes what 0.x did to the machine.

- Claude Code: chorus's handlers out of `~/.claude/settings.json` (the ones whose command ends in
  `/chorus/claude/hook`), everyone else's kept; OpenCode's `plugins/chorus.ts` and Pi's
  `extensions/chorus.ts` links out.
- Its links (`~/.local/bin/chorus`, `~/.local/lib/chorus`, `~/.config/chorus/chorus.env`, the
  shell snippet): ppm's, from its record.
- `~/.config/chorus` as it was before chorus (not there): `CHORUS_LEVEL` copied to agm's
  `AGM_GUARD_LEVEL`, `CHORUS_UI_URL` to dsm's `DSM_UI_URL`, `CHORUS_NOTIFY_CMD` to anfs's
  `ANFS_NOTIFY_CMD` (each when that tool has none), then `chorus.local.env` goes, and the links
  there that point nowhere; anything else is left and said.
- `$XDG_CACHE_HOME/chorus` goes; the old notify service and reports' timer, when there.
- Left, and said: `$XDG_STATE_HOME/chorus` (0.x's skips and reports: history).

It refuses (pre_remove) until agm guards in chorus's place, so a repository is never left
unguarded: agm installed, its hooks in each harness (`agm sync`, then `agm check`), and no space
still stating the old top-level `guard:` (`wsm migrate <space>`). `-f` removes it anyway, and the
guard with it.

An upgrade to 1.0.0 (`ppm upgrade anfs/chorus`) does the harness part at once, with the same
refusal; then remove it.

The name `chorus` is reserved.
