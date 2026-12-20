---
type: note
title: "chorus: the guard's and the reports' keys"
format: 2.5
---

# chorus: the guard's and the reports' keys

The records' format (units, items, documents, questions, the register's notices, progress from
git) is dsm's: core/dsm's FORMAT.md, installed at
`~/.local/share/anfs/sources/core/packages/dsm/FORMAT.md`. Format 2.5 of the
records is dsm's; this document is chorus's own keys, the workflow chorus puts on top of a store:
the guard on a governed repo's default branch, the person's skips, and the reports. chorus reads
the records only through dsm (its library, `~/.local/lib/dsm/dsm.sh`, and its CLI with `--json`).

## 1. The guard: a space's `guard:`

What the guard covers, and how hard, is the space's `guard:` in its `space.yml`, beside dsm's
`stores:` (each tool reads only its own top-level keys).

```yaml
# the space's space.yml
repositories:
  - url: git@github.com:anfs-io/docs      # the docs store (dsm's stores.docs)
  - url: git@github.com:anfs-io/runtime   # in the tree: guarded
  - url: git@github.com:anfs-io/events    # left out of the guard: guard.except
stores: {docs: docs, also: [core, stack]} # dsm's (its FORMAT.md 2.6)
guard:
  level: block                  # block | warn | off; default block
  except: [events]              # the tree's repositories it does not cover, by name (<space>/<name> below)
  also: [core, stack]           # beyond the tree: ids, never paths (a source's alias, a wsm repository)
```

- **What it covers.** The store's tree (dsm's: the repositories of every space whose docs resolve
  to it, but the stores) and `guard.also`, but what `guard.except` names (a repository of the
  store's space by name, a child space's as `<space>/<name>`). A repo is covered with every
  worktree of its clone (its git common directory). The store itself only when `guard.also`
  names it. A tree repository not cloned on this host is left out.
- `guard.also` is the guard's own list; dsm counts progress from `stores.also`, which `dsm migrate`
  and `wsm migrate` fill from `guard.also` once. Keep both when a repo joins or leaves.
- **[lint: project]** (`chorus lint`'s guard findings, beside dsm lint's): `guard` a map, its
  `level` block, warn or off (else the guard is skipped, a warning naming it); a name
  `guard.except` gives that is no repository of the tree is a warning; an id in `guard.also` that
  names no repo anfs knows here is an error, one known but not cloned a warning.
- **The old shape, read for a while** (chorus 0.33.0, deprecated; `wsm migrate` rewrites it):
  `role: reference` (now `guard.except`), `policy.guard` (now `guard.level`) and `policy.governs`
  (now `guard.also`). Each is a **[lint: project]** warning.

### 1.1 The level on this machine: `CHORUS_LEVEL`

What is the machine's is only the level: `CHORUS_LEVEL` (chorus's setting: `chorus config set
CHORUS_LEVEL='anfs=warn'`; `<store>=<level>` for one store, a bare level for every one) wins over
the space's. `chorus store show` says which is in effect (`level_from`).

### 1.2 The default branch

`chorus check <path>`: a path in a covered repo may be changed when its work tree is on a branch
that is not the repo's default (`origin/HEAD`, else `main`, else `master`), or detached. On the
default branch, a live skip lets it through; else the level: warn or block. Work happens on a
branch (a worktree).

### 1.3 Skips

`chorus skip "<reason>" [--store NAME] [--for DURATION]` is the person's way past the guard for a
while, recorded in `$XDG_STATE_HOME/chorus/skips.jsonl` (append only; `skip end` appends an end).
An agent's skip is refused (exit 77): the harness adapters put `CHORUS_AGENT` in the agent's
environment. Only the person runs it; an agent never asks for one.

## 2. The store's `chorus.yml`: the reports' repos

dsm's settings are the store's `.anfs/store.yml`. What is chorus's stays in the store's
`chorus.yml`, beside it, read by chorus only:

```yaml
# the store's chorus.yml
report:
  repos: [cnfs, anfs-dev/events]   # optional: read by its reports (commits, version bumps), never guarded
```

- `report.repos`: ids, never paths, resolved through anfs (`anfs src ls`, `wsm repo list`). An id
  that names no repo here is a **[lint: project]** error; one not cloned a warning. `check` never
  blocks there.
- **Read for a while** (chorus 0.26.0, deprecated): `chorus.yml`'s `level:` (the guard, when the
  space's has none), `repos:` (what it covers, in place of the tree, when the space's `guard` has
  no `also`) and `name:` (the label; now dsm's `prefix:` in `.anfs/store.yml`). Each is a **[lint:
  project]** warning saying where it goes now.
- `dsm migrate` moves dsm's keys out of `chorus.yml` and removes the file when nothing is left.

## 3. Reports

`chorus report` writes `reports/<date>-<kind>.md` in the store (a document of type `report`, dsm's
FORMAT.md 2.9), from facts gathered with no AI: the records read through dsm (items, their
progress from `Dsm-Item:` trailers and the commits' map), the commits and version bumps of the
store's repos and of `report.repos`. Its commit scan reads both trailers, `Dsm-Item:` and the old
`Chorus-Item:`, so a host not yet on dsm is still reported.

## 4. The records verbs, for a while

chorus's records verbs (`chorus list`, `show`, `new`, `state`, `set`, `units`, `search`, `ask`,
`notice`, `migrate`, ...) run dsm's for a compatibility window: the same output, nothing extra (a
one-line deprecation note on stderr with `-v`). Use `dsm ...`. Two stay chorus's own:

- `chorus lint` is dsm lint plus the guard's findings (1, 2).
- `chorus store list|show` are dsm's store, with the guard's level and the repos it covers added.

## 5. Changes

- **2.5**, 2026-12-20 (chorus 0.34.0, dsm 0.1.0, anfs-hgiui): the records moved to dsm (core/dsm),
  their format with them; this document keeps chorus's own keys. Commits carry `Dsm-Item:`.
- Earlier versions: dsm's FORMAT.md section 11.
