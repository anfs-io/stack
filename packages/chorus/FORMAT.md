---
type: note
title: Chorus format 2.4
format: 2.4
---

# Chorus format 2.4

The one source of the rules for a project's docs that chorus reads (its *source*). Version 2,
decided 2026-12-15 (anfs-io/docs `notes/doc-structure-review.md`, recommendation 0 and section 6);
2.1, documents (2.9), decided 2026-12-18 (anfs-io/docs `items/anfs-v19zc-*`); 2.2, references
across stores (2.11), 2026-12-19 (anfs-ivt4w); 2.3, the register's notices (2.12), 2026-12-19
(anfs-zil8n); 2.4, what `after` derives (7.1: blocked, the ready queue, the graph) and `after`
across stores, 2026-12-19 (anfs-rbv2c). 2.1 to 2.4 are additive: a source that declares 2 lints as
before (2.11's and 2.12's checks apply to every source: they find nothing in one that names no
other store and holds no `notices/`; 7.1's find what its `after` already says).
`chorus lint` checks every rule marked **[lint]**; the rule's name is in brackets. MUST, SHOULD
and MAY are normative.

Four rules carry the format (and 2.1 a fifth: **everything else is a document**, typed in its front
matter, 2.9):

1. **Write intent, derive progress.** A document says what is meant (`state`); whether work is
   active or merged comes from git (commit trailers, branches), never from prose.
2. **One record per file.** Every piece of work, plan or backlog entry, is one file under
   `items/`. Two agents never edit the same file to add work.
3. **Ids never change.** An item's id is random, allocated once, and stays when its kind, unit or
   title changes.
4. **A closed set of fields and markers**, checked by `chorus lint`.

## 1. Files

```
<source>/
  README.md                       what the project is; names "chorus-format: 2.1" (or 2) on a line of its own
  chorus.yml                      the store's own settings: its prefix, reports, documents (2.6)
  .anfs/id                        the store's id (2.6)
  units/<unit>.md                 a unit (2.2)
  units/<unit>.<part>.<ext>       a unit's attachment (a README, an old log): MAY
  units/<unit>.features.md        its feature catalog, when not a section of the unit (2.7): MAY
  items/<id>-<slug>.md            an item: every piece of work (2.3)
  items/<id>-<slug>.log.md        its log, when it is long (2.5)
  items/<id>-<slug>.<part>[.<ext>]  its other attachments: research, a review, findings, a directory
                                  of transcripts (2.9). Anything in items/ starting with "<id>-" is the item's
  adr/                            decision records, type adr only (3, 2.9)
  standards/                      standards, type standard only (2.9)
  reports/                        chorus report's (type report)
  notes/ guides/                  loose documents: notes, guides; anywhere else the project's own (2.9)
  ROADMAP.md DELIVERABLE.md       optional: the order, the milestones (5)
  notices/<id>.yml                a notice, in a store that is a register: written by chorus notice only (2.12)
  notices/<id>.qa.yml             its responses (2.12, 2.10's shape)
  MIGRATION.md                    written once by `chorus migrate`: old path → id
```

- **[lint: frontmatter]** a `.md` file directly under `units/` or `items/` (not an attachment of
  an item, and not a log) opens with YAML front matter that closes (`---` ... `---`).
- **[lint: attachment]** a file in `items/` that is not `<id>-<slug>.md` starts with the id of an
  item; one in `units/` that is not `<unit>.md` starts with `<unit>.` of a unit.
- **[lint: path]** nothing under `units/` or `items/` is a directory, but an item's attachment
  directory (`<id>-<slug>.<part>/`). The v1 layout (`units/<unit>/NN-name/plan.md`) is an error:
  `chorus migrate` moves it.
- Files elsewhere are the project's own: chorus reads them for links (**[lint: link]**) and, in 2.1,
  as documents when they have a type (2.9).
- Nothing generated is committed but a unit's item list (2.2) and `MIGRATION.md`.

## 2. Front matter

The front matter is YAML, read by chorus without yq: `key: value`, quoted values, flow lists
(`[a, b]`), block lists, block scalars, nested maps (as text). Dates are `YYYY-MM-DD`; datetimes
ISO 8601 with an offset. Every key not in a type's table is **[lint: field]** a warning, so a
misspelt key is caught. `status` is never work state (OKF and other formats use it for how settled
a document is).

### 2.1 Common, borrowed from OKF

| Field | Type | Rule |
|---|---|---|
| `type` | `unit`, `item`; a document's type (2.9) | required on a unit and an item **[lint: type]**: `unit` under `units/`, `item` under `items/`; on a document, 2.9 |
| `generated` | map `{by: <actor>, at: <datetime>}` | SHOULD when an agent wrote the document; actor `<harness>/<version>` (`claude-code/2.3.1`), `human:<id>`, `process:<id>` |
| `verified` | list of `{by, at}` | MAY: a person's review. A report marks a claim that rests on a document an agent generated and nobody verified since (`verified[].at` ≥ `generated.at`). `chorus verify <id>` adds one (the person's; refused for an agent) |
| `tags` | list of strings | MAY; the namespaces chorus reads are 2.8's |
| `status` | `draft`, `stable`, `deprecated` | MAY: OKF's meaning (settledness), never work state |

### 2.2 Units: `units/<unit>.md`

| Field | Type | Req | Rule |
|---|---|---|---|
| `type` | `unit` | yes | |
| `id` | the file's stem | yes | **[lint: id]** equal to the stem |
| `objective` | one sentence | yes | **[lint: required]** |
| `state` | `idea`, `active`, `paused`, `dropped` | yes | intent only **[lint: enum]**; a unit is *done* when every item of it is `done` or `dropped` (derived) |
| `milestones` | list of `M<n>` | no | DELIVERABLE.md's milestones it serves |
| `tags` | list | no | its product areas, `area/<x>` (2.8), when it has some |
| `v1_status` | string | no | the status sentence format 1 wrote; kept by the migration for one release, then removed |

Body: the case; `## Features`, its feature catalog (2.7), when it keeps one; `## Decisions` (3);
`## Open questions`; `## Completion criteria`; and the generated list of its items, between two comment lines that `chorus units sync` rewrites:

```
## Items

<!-- chorus:items: generated by chorus units sync; edits here are lost -->
- [anfs-7k3q](../items/anfs-7k3q-cloud-init.md) plan, done: cloud-init
<!-- /chorus:items -->
```

**[lint: items-list]** a unit's list differs from what `chorus units sync` would write (warning).

### 2.3 Items: `items/<id>-<slug>.md`

| Field | Type | Req | Rule |
|---|---|---|---|
| `type` | `item` | yes | |
| `id` | `<prefix>-<hash>` (2.4) | yes | **[lint: id]** the file starts with it; unique; the project's prefix; never changed (**[lint: renamed]**, from git's renames under `items/`) |
| `title` | one line, ≤ 100 characters | yes | **[lint: required]**, **[lint: title]** |
| `kind` | `plan`, `bug`, `idea`, `task` | yes | **[lint: enum]**. Promoting an idea to a plan changes `kind`, never the file or the id |
| `state` | `draft`, `ready`, `done`, `dropped` | yes | **[lint: enum]**: the only status written by hand |
| `unit` | a unit's id | no | **[lint: ref]** resolves |
| `after` | list of item ids: the store's own, or another store's (`<store id>:<id>`, or an id whose prefix is another store's: 2.11) | no | what must be done first **[lint: ref]**; what it derives (blocked, depth, unblocks) and its checks (**[lint: cycle]**, **[lint: after]**): 7.1 |
| `needs` | `person` (or a list holding it) | no | a step only the person can take (4) |
| `created` | date | SHOULD | |
| `closed` | date | no | when it became `done` or `dropped` |
| `repos` | list of repo names | no | where its commits are expected |
| `report` | an `anfs report` id (`r-20261022-1`) | no | a bug filed by `anfs report` |
| `issue` | `<owner>/<repo>#<n>` | no | the GitHub issue it came from or was filed as (6.1); one item per issue |
| `aka` | list | no | the names it had before (format 1's `machines/09`); `chorus show` and the report resolve them |
| `objective` | one sentence | no | |
| `priority` | 0 (highest) to 4 | no | beads' scale; Backlog.md's high, medium, low are 1, 2, 3 |
| `assignee` | an actor | no | who has it, when someone does |
| `v1_status` | string | no | as a unit's |
| `generated`, `verified`, `tags`, `status` | | no | 2.1 |

The body is the spec. A bug says what was expected, what happened, how to reproduce. An idea may
be one paragraph. A plan MAY use these sections, in this order (the shapes of spec-kit and
Backlog.md, so an adapter maps them one to one; section 6):

| Section | What | spec-kit | Backlog.md |
|---|---|---|---|
| `## Spec` | what and why; acceptance criteria as checkable lines ("When ..., the tool shall ...") | `spec.md` | Description, Acceptance Criteria |
| `## Plan` | the approach: files to read first, the implementation, the test spec | `plan.md` (and `research.md`, `data-model.md`) | Implementation Plan |
| `## Tasks` | a checkbox list, `- [ ] T001 [P] text`: `[P]` may run in parallel with the others | `tasks.md` | Definition of Done, subtasks |
| `## Log` | what happened (2.5) | | Implementation Notes, Final Summary |

Plans written before format 2 keep their own sections (Context, Overview, Implementation, Test
spec, Verification) and are not rewritten. A ticked task box is a task's progress inside a plan,
not the plan's state.

### 2.4 Ids

An id is `<prefix>-<hash>`, the shape beads gives its issues, so an item keeps one id if it is
ever fed to beads (or carried into Linear as an external id):

- **The prefix** is the store's: `prefix:` in the source's `chorus.yml` (2.6), else its
  deprecated `name:`; lowercase letters and digits, a letter first, at most 12, no `-`. anfs's items
  are `anfs-7k3q`.
- **The hash** is lowercase base36 (`0-9a-z`), random, 4 characters while the source holds up to
  500 items, 5 up to 1500, then 6 (beads' adaptive lengths, at most 8). `chorus new item`
  allocates one and retries on a clash; nothing ever reuses one.
- One id space for every kind: the kind can change, the id cannot, so the prefix never encodes it.
  Old names (format 1's `machines/09`) stay findable in `aka`.

### 2.5 Logs

What happened, apart from the spec: `## Log` at the end of the item, or a sibling
`<id>-<slug>.log.md` when it is long. Entries are `### YYYY-MM-DD` (in the item) or
`## YYYY-MM-DD` (in the log file), newest first: what was done, deviations, decisions, commits
named `repo@sha`. A new log file has no front matter (OKF's `log.md`); a log migrated from format
1 keeps its own.

### 2.6 The store: a space's `stores:`, its `guard:`, `chorus.yml`

A source is a **docs store**: the repository its space's `space.yml` names in `stores: {docs:}`,
by its name (wsm's: the URL's last part, or the entry's `name:`; `wsm repo list --json`). Every
host gets the same definition from `git pull`, and chorus *finds* the stores, never registers
them: through wsm (`wsm ls`, `wsm repo list`). What the guard covers, and how hard, is the
space's `guard:` in the same `space.yml`; what is the store's own (its prefix, its reports, its
documents) is its `chorus.yml`. Its id is the repository's, `.anfs/id` on its default branch
(`wsm repo id --new <repository>`, then commit it); its index is named by it. Each tool reads
only its own top-level keys of a `space.yml` (wsm's `repositories`, `links`; anfsd's `rules`,
`approvals`; ...).

```yaml
# the space's space.yml (one YAML document)
repositories:
  - url: git@github.com:anfs-io/docs      # its name: docs (the URL's last part)
  - url: git@github.com:anfs-io/runtime   # in the tree: guarded
  - url: git@github.com:anfs-io/events    # left out of the guard: guard.except
stores:
  docs: docs                    # the space's docs store, by name
  register: docs                # optional: its register (2.12); default the parent space's, else the top's docs
notices:
  demand: [lgat/marketing]      # optional: the spaces it may name Responsible or Consulted (2.12)
guard:
  level: block                  # block | warn | off; default block
  except: [events]              # the tree's repositories it does not cover, by name (<space>/<name> below)
  also: [core, stack]           # beyond the tree: ids, never paths (a source's alias, a wsm repository)
approvals: {merge: person}      # anfsd's
```

```yaml
# the store's chorus.yml, at its root
prefix: anfs                    # its items' id prefix (2.4), and its name (its label; a second store
                                # with the same prefix is named <prefix>.<space>, its ids ambiguous: 2.11)
report:
  repos: [cnfs, anfs-dev/events]   # optional: read by its reports, never governed
planned: [mail]                 # optional: repos to come, by the name they will have
priorities:                     # optional: what each priority (0-4) means in this project
  1: a small team misses it in week one
  2: wanted in the first months
docs:                           # optional: its documents (2.9)
  adr: {dir: adrs, pattern: "[0-9][0-9][0-9][0-9]-*.md"}   # where its ADRs are (3); adr: is its alias
  standard: {dir: standards}    # where its standards are
  types: [canon]                # its own document types
  status: {canon: [ground-truth, decided, draft, proposed, superseded]}   # its own words, per type
  canon: {dir: canon}           # a home for one of its own types
```

- **The tree.** A store's tree is the repositories of every space whose docs resolve to it: its
  own space's, and a child space's with no `stores: {docs:}` of its own (the nearest up the tree),
  but the stores themselves. Its items count the commits of the tree and of `guard.also` (their
  `Chorus-Item:` trailers). The guard covers the same repos but those `guard.except` names (a
  repository of the store's space by name, a child space's as `<space>/<name>`); a repo is
  covered with every worktree of its clone (its git common directory). The store itself is
  covered only when `guard.also` names it. A tree repository not cloned on this host is left out.
- **Read up the tree** (chorus 0.27.0, anfs-hw0r8). A reader in a store reads it, then the store
  above it (the docs its space's parent resolves to), up to the top: `chorus list --up`, `chorus
  search`, and `chorus show` of an id whose prefix is a store's above. Reading is not governing: a
  code repo is governed by the nearest store only. So prefixes stay unique along a branch of the
  tree: an id's prefix says which store it is.
- **Ids, never paths.** An id with a `/` is a wsm repository's, else a source's alias; each is
  resolved through anfs (`anfs src ls`, `wsm repo list`), never by guessing a path.
- **The name** of a store is its prefix (its label in briefs, `chorus store list`, skips,
  `CHORUS_LEVEL` and `--store`); `chorus store list` says its space beside it.
- **[lint: project]** `chorus.yml` is YAML, a map; `prefix` an id prefix (2.4); `report.repos` a
  list of ids; the space's `guard` a map, its `level` block, warn or off. A file that is not right
  is an error and the store is skipped (a `guard:` that is not right: the guard only; elsewhere: a
  warning naming it). A name `guard.except` gives that is no repository of the tree is a warning. An id that names no repo anfs knows
  here (no such source, no such wsm repository, a path) is an error naming it, and a warning
  elsewhere; one known but not cloned on this host is a warning (it is not governed here until
  it is). A store with no `.anfs/id` is a warning.
- **The old shape, read for a while** (chorus 0.33.0, deprecated; `wsm migrate` rewrites it): a
  repository's `role: docs` and `role: register` (now `stores:`), `role: reference` (now
  `guard.except`), `policy.guard` (now `guard.level`), `policy.governs` (now `guard.also`) and
  `policy.notices` (now `notices`). A space.yml with `stores:` is read in the new shape only.
  Each is a **[lint: project]** warning.
- **Read for a while** (chorus 0.26.0, deprecated): `chorus.yml`'s `name:` (the label), `level:`
  (the guard, when the space's has none) and `repos:` (what it governs, in place of the tree, when
  the space's `guard` has no `also`; with one, `repos:` is ignored); each is a **[lint: project]**
  warning saying where it goes now. A repo anfs knows whose `chorus.yml` has
  `name:` and that no space calls its docs is still a project, with a warning to make it its
  space's docs store.
- **`planned`**: the repos the project will have and does not yet (an engine not split out, a
  service to come), by the name they will have. Named, never resolved or governed: an item's
  `repos:` and a catalog's own columns may name one. **[lint: project]** a name that is a repo anfs
  knows here now is a warning: move it to its space (or its `guard.also`, or `report.repos`).
- **`priorities`**: what `priority` 0-4 means here, in words (a product's P1 is "a small team misses
  it in week one", not beads' urgency). `P1` in a catalog's row is `priority: 1`. A key that is not
  0-4, or a meaning that is not a string, is **[lint: project]** an error. `chorus store show`
  prints them.
- **`docs`** (2.9): per type, its home (`dir`, relative to the source) and, for `adr`, its file
  names (`pattern`, a glob; default section 3's), for a project whose ADRs were published before it
  adopted the format and are cited by their names ("ADR 0008"); `types`, the project's own document
  types; `status`, its own status words per type. **`adr`** at the top level, format 2's, is the
  alias of `docs.adr` (`docs.adr` wins when both are there). A record keeps its name and its own
  shape there; **[lint: adr]** the directory exists (error) and a `.md` in it that does not match
  the pattern is a warning (a README or index.md aside). Anything else in `docs` that is not a map
  is **[lint: project]** an error.
- **What is the machine's** is only the level: `CHORUS_LEVEL` (chorus's setting: `chorus config
  set CHORUS_LEVEL='anfs=warn'`; a bare level is every store's) wins over the policy's.

### 2.7 Feature catalogs

A unit MAY keep a **feature catalog**: what the product is to do, one table row per feature, read
by a person as one page. It is the unit's product document as much as its backlog: a row is the
record of a feature until the feature needs more than a row, and then it becomes an item (one
file, 2.3) that the row names. Any project may keep one; none has to.

- **Where**: the section `## Features` of `units/<unit>.md` (its `###` headings name its areas),
  else the file `units/<unit>.features.md` (OKF `type: note`; read whole, its `##` and `###`
  headings the areas). Both: the section is read, and **[lint: features]** warns.
- **Its rows** are those of each Markdown table there whose header has a `P` (or `Priority`) column
  and a `Feature` column; other tables (a survey's, a gem table) and other columns (`Where`, a
  survey's notes) are the document's own and are not read. The columns chorus reads, by header:

  | Column | What |
  |---|---|
  | `P` | the priority, `P0`-`P4` (`P1` is `priority: 1`; the project says what each means, 2.6); `✓` when the feature is done (`P1 ✓`); `Deferred` for not now, kept (2.8) |
  | `Feature` | its name, one line |
  | `What` | what it does, one or two sentences (MAY) |
  | `Item` | the item it became: its id, or a link to its file (MAY; empty until it is scheduled) |
  | `Area` | its product area, when the table holds several (MAY; else the heading above the table) |
  | `Slug` | its slug, when the name's is not wanted (MAY: a name changed, a slug kept) |
  | `Ref` | where it was surveyed from, as words (MAY: `Twenty, HubSpot`; features only, never code) |

- **Row order is the build order**: the first row of the unit's catalog is built first. No `rank:`
  key; to change the order, move the row. Priority (how much it matters) and order (when it is
  built) are apart; dependencies between scheduled rows are their items' `after:`.
- **A row's id is its slug**, `<unit>#<slug>`: the `Slug` cell, else the feature's name as an
  item's file name makes it (lowercase words of a-z and 0-9 joined by `-`, at most 40 characters):
  `crm#filters-sort-search`. It is valid wherever an item's id is read: `chorus show
  crm#filters-sort-search`, and the trailer `Chorus-Item: crm#filters-sort-search` (7), so work on
  a row needs no item file. A feature renamed keeps its slug with a `Slug` cell.
- **A row becomes an item** when it needs more than a row (a spec, a plan, a log, `needs`):
  `chorus promote <unit>#<slug>` writes a plan item (its title the feature, its Spec the row's What,
  its unit, `priority`, area tag, `deferred`, state `done` for a ✓ row, and `aka: [<unit>#<slug>]`,
  so trailers already written with the slug stay its) and names it in the row's `Item` cell.
- **[lint: features]**: an item a row names exists (error), is named by no other row (error) and
  belongs to the catalog's unit (warning); a done item's row shows `✓`, and a `✓` row's item is
  done; a row's priority is its item's; a `Deferred` row's item is tagged `deferred` (warnings);
  a slug is unique in its unit and plain (errors); a `P` cell is one of the forms above, and an
  `Area` cell an area the unit declares when it declares any (warnings).
- `chorus features [<unit>]` is the catalog as one table (`# UNIT P STATE PROGRESS ITEM FEATURE
  AREA`, `--json` every column); `chorus show <unit>` lists it; the ui's Items pages show a unit's
  catalog.

```markdown
## Features

### Records

| P | Feature | What | Item | Where |
|---|---|---|---|---|
| P1 ✓ | Contacts | People and companies, merged by email | [cnfs-7k3q](../items/cnfs-7k3q-contacts.md) | crm |
| P1 | Filters, sort, search | Every list filtered, sorted and searched alike | | partitia |
| Deferred | Duplicate merge | Two records made one, by hand | | |
```

### 2.8 Tags with a meaning

`tags` is OKF's field (2.1): free words, on any document. Chorus reads three namespaces; every
other tag is the project's own.

| Tag | On | Means | Checked |
|---|---|---|---|
| `area/<x>` | a unit: the product areas it has; an item: the area it is in | a grouping inside a unit (records, pipeline) | **[lint: tags]** an item's `area/<x>` is one its unit declares (warning) |
| `ref/<x>` | an item | where it was surveyed from (`ref/twenty`, `ref/hubspot`): provenance, features only | no |
| `deferred` | an item | not now, kept: a `draft` put off on purpose (not `dropped`) | **[lint: tags]** on an item that is not `draft` (warning) |

`chorus list --tags area/records` filters by them; the ui's filter bar offers each.

### 2.9 Documents (format 2.1)

Everything in a source is either **work** (a unit or an item: it has a state, and progress from
git) or a **document** (it has a type and, where it matters, a status, a date and relations). A
source opts in by `chorus-format: 2.1` in its README; the rules below marked **[lint]** apply only
then. `chorus migrate --to 2.1` writes the front matter (10 below).

**A document** is a `.md` file of the source that is not a unit's or an item's own file and has a
type: its front matter's `type`, else the one its place gives it (the table's Where), so one scan
finds every document wherever it lives. Its path, relative to the source, is its identity (no ids:
OKF); it is moved with `git mv`, and **[lint: link]** finds every link it broke. A file in an
attachment's directory, or in the directory beside a document of the same name (`notes/x/` beside
`notes/x.md`), is part of that one, never a document of its own.

#### 2.9.1 The types

| Class | `type` | What | Where | |
|---|---|---|---|---|
| decision | `adr` | a decision that crosses units, layers or projects (MADR 4) | `adr/` (`docs.adr`) | standalone; a unit's own decisions stay `### D<n>.` (3) |
| norm | `standard` | a living rule builders follow: a convention, a contract, a style | `standards/` (`docs.standard`) | standalone, owned by its `unit` |
| norm | `guide` | a builders' explanation: how something works inside, how the project is developed | anywhere but `units/`, `items/`; `guides/` suggested | standalone |
| snapshot | `research` | an evaluation, a survey, a comparison, an inventory: things outside, options | `<id>-<slug>.research.md`; a unit's `<unit>.research-<topic>.md` | **attached** |
| snapshot | `review` | an assessment of something of ours: a review, an audit, a critique | `<id>-<slug>.review.md` (`.critique.md`, `.audit-<x>.md`); `<unit>.review-<topic>-<date>.md` | **attached** |
| snapshot | `findings` | what a piece of work turned up: residue, a bug hunt's results | `<id>-<slug>.findings.md` (`.inventory.md`, `.residue.md`) | attached |
| snapshot | `report` | `chorus report`'s output | `reports/` | standalone, generated |
| record | `log` | what happened, newest first (2.5) | `.log.md`, `-log.md` | attached; no front matter (OKF) |
| record | `transcript` | raw evidence (sessions, interviews) | an attachment directory | attached; untyped files inside |
| loose | `note` | a working note, a legacy proposal or plan, anything not yet one of the above | `notes/` | standalone |
| project | `roadmap`, `deliverable` | 5 | `ROADMAP*.md`, `DELIVERABLE.md` | |

- **A snapshot attaches to its work**: research (an evaluation, a survey) and a review are an
  attachment of the item (or unit) they serve, typed by their front matter or, without it, by their
  part name (the Where column). `chorus new item --attach research|review|findings <id>` writes one.
- **A proposal is not a type**: it is a plan item with `needs: person`; its long form is the item's
  `.research.md`, its decisions land in the item's log, then in a unit's `D<n>` or an ADR. A legacy
  standalone proposal is `type: note` with `tags: [proposal]`.
- A type not in the list is a warning, not an error (OKF: a consumer accepts unknown types); a
  project adds its own in `docs.types` (2.6).

#### 2.9.2 Front matter

| Field | On | Rule |
|---|---|---|
| `type` | every document | 2.9.1's, or the project's; a document's place gives it when absent (an attachment's part name, a home) |
| `title` | standalone | SHOULD; else its `#` heading, else its file name |
| `description` | every typed document | SHOULD: one sentence. For research, a review or findings, **what it concluded**: the line the ui lists |
| `date` | adr, research, review, findings, report | required on these: when it was decided or written. A living document's "updated" is derived from git, never written |
| `status` | adr: `proposed`, `accepted`, `rejected`, `deprecated`, `superseded` (MADR); standard, guide, note (and roadmap, deliverable): `draft`, `stable`, `deprecated` (OKF; absent is stable); the project's words (`docs.status`) | a snapshot has none: its item's `state` is its lifecycle |
| `unit` | any | the unit it belongs to; a standard's **owner**. An attachment's is its item's or its unit's (derived) |
| `items` | standalone | the items it concerns or came from (ids; an old name resolves) |
| `decisions` | standard, guide | what justifies it: ADR paths (`adr/anfs-001-x.md`) and unit decisions (`units/chorus.md#d20`) |
| `supersedes` | adr, standard | the documents it replaces (paths from the source's root) |
| `superseded_by` | adr, standard | MAY: derived from the newer one's `supersedes`, never required (an accepted ADR stays untouched), kept when written |
| `decision-makers` | adr | MADR's: actors |
| `generated`, `verified`, `tags` | any | 2.1 |
| `x-<name>` | any | the project's own, never checked (OKF's extension prefix; OKF v0.3 SHOULDs `x-<producer>-<name>`, which is one of these: a key shared with other tools SHOULD name its producer, `x-anfs-<name>`) |

**Relations are written on one side and derived on the other**, as `after` and `blocks`. A document
writes `unit`, `items`, `decisions` and `supersedes`; chorus derives for every unit and item its
**documents** (those naming it, its attachments, and a unit's items' documents), for an ADR or a
unit's decision **the standards it justifies**, for a superseded document **its successor**, and
for every document **what links to it** (the relative links [lint: link] reads). Items get no new
field: an item that follows a standard links it in prose, and the backlink makes the relation
visible both ways.

#### 2.9.3 Layout

Only the types that are normative and looked up by kind have a home that lint enforces: `adr/`
holds ADRs only and an ADR lives there; `standards/` holds standards only and a standard lives
there (`docs.adr`, `docs.standard` name others). Every other type lives with its work (an
attachment) or wherever the project puts it (`notes/`, `guides/`, the root): the type in its front
matter is what chorus and the ui read. There is no single `docs/` directory.

#### 2.9.4 Lifecycles

| Type | Lifecycle | Edits |
|---|---|---|
| adr | proposed → accepted or rejected; accepted → deprecated or superseded (a newer ADR's `supersedes`) | **its body frozen once accepted**: only `status` (and the front matter) may change; a correction is a new ADR that supersedes it |
| standard | draft → stable → deprecated (`supersedes` on its replacement) | **living**: edited in place, each change a commit with the trailer of the item that changed it, so `git log` is its history. A change of substance is a unit's `D<n>` or an ADR, named in `decisions` |
| guide | draft → stable → deprecated | living |
| research, review, findings | none of their own: written once, dated, then read-only | a correction is a log entry on the item, or a second dated review |
| report | generated, never edited | |
| log | appended, newest first | |
| note | free | |

A standard SHOULD open with one line naming who it is for ("For builders of anfs's web apps").
Agents find standards by `chorus docs --type standard`.

#### 2.9.5 Checks (2.1)

- **[lint: doc-type]** a document's `type` is 2.9.1's or the project's (warning); `adr/` holds only
  `adr` and an `adr` lives there, `standards/` only `standard` and a `standard` lives there
  (errors); an attachment's front matter type agrees with its part name when both are known
  (warning).
- **[lint: doc-required]** `date` on an adr, research, review, findings or report that has front
  matter (an attachment without any is typed by its name and not asked); a title or a `#` heading
  on a standalone document (warnings).
- **[lint: enum]** `status` by type (2.9.2), or the project's words (`docs.status`); a status on a
  snapshot is a warning.
- **[lint: ref]** `unit`, `items`, `decisions`, `supersedes` and `superseded_by` resolve (errors):
  a unit, an item (or an old name), a file of the source, a unit's `### D<n>.`.
- **[lint: frozen]** an accepted ADR's body (below its front matter, its Status, Date and Deciders
  lines aside) changed since it was accepted, counted from the commit that declared 2.1 (warning).
- **[lint: superseded]** an ADR with `status: superseded` is named by some document's `supersedes`;
  a standard another's `supersedes` names is `deprecated` (warnings).
- **[lint: untyped]** a `.md` under `notes/`, `adr/`, `standards/`, `guides/` or `reports/` (a
  README or index.md aside) with no front matter (warning).
- **[lint: field]** extends to documents: a key outside 2.9.2's table, but `x-*`, is a warning.
  A log or a transcript is a record and is not checked.

#### 2.9.6 The command line, and the ui

- `chorus docs [--type t] [--unit u] [--status s] [--tags x]`: `PATH TYPE DATE STATUS UNIT TITLE`;
  logs and transcripts only when `--type` names them (or `--all`). `--json` adds `description`,
  `items`, `attached_to`, `attached_kind`, `decisions`, `supersedes`, `superseded_by`, `justifies`,
  `linked_from`, `updated` (git), `generated`, `verified`, `tags`, `typed`, `frozen`, `file`.
- `chorus decisions`: every ADR and every unit's decision (its `### D<n>.`, and a list numbered
  under `## Decisions` before format 2) as one log, newest first.
- `chorus show <path>`: a document, its fields and both directions of every relation; `chorus show
  <item|unit>` lists its `documents`.
- `chorus new doc --type adr|standard|guide|note "<title>"` writes the front matter at the type's
  home; an ADR gets the next `<prefix>-NNN` (or the project's `docs.adr.pattern` numbering) and
  `status: proposed`. `chorus new item --attach research|review|findings <id>` writes a typed
  attachment of an item.
- The ui's Documents pages (chorus's plugin): `/docs`, every document, filtered by type, status,
  unit, tags and date, the description its second line; `/docs/decisions`; a document's page with
  its relations both ways; an item's typed attachments; a unit's documents.

#### 2.9.7 Links to the ui

When `CHORUS_UI_URL` is set (chorus's settings: the anfs ui's base URL on this machine), chorus
prints a record's page in the ui: `chorus new item`, `new doc` and `new item --attach` after the
path, `chorus show <ref> --url` alone, and every `--json` of `list`, `show`, `docs`, `units list`
and `new` as `url` (null when the setting is empty). The mapping, the ui plugin's routes
(ui/plugin.rb's `path` declarations, `item_path`, `unit_path`, `doc_path`; the CLI's `_fmt_url`,
format.sh: change them together):

| Record | Page |
|---|---|
| item `<id>` (its own file too) | `/items/<id>` |
| unit `<unit>` (`units/<unit>.md`); a catalog's row `<unit>#<slug>`: its unit's | `/units/<unit>` |
| any other document, by its path in the source | `/docs/<path>` |

`?repo=<id>` follows when the project's source is a wsm repository (`<space>/<path>`): the ui's
choice of project. A link is always the one chorus prints, never built by hand.

### 2.10 Questions: `items/<id>.qa.yml`

A question for the person about an item is a record beside it, not prose in it and not a chat
message (anfs-nvjor): asked with `chorus ask`, answered in the ui's answer panel on the item's
page or with `chorus answer` (the one write path; the ui's is it), waited on with `chorus wait`.
The item's prose refers to its questions by id (Q1, Q2); the document never holds form state.

The sidecar `items/<id>.qa.yml` is YAML that only chorus writes (a header comment says so), its
own lifecycle beside the item's file (an answer does not change the item):

```yaml
type: qa
item: anfs-7k3q
rounds:                        # one per chorus ask, oldest first; round: its place, from 1
  - round: 1
    asked_by: {harness: claude-code, session: <id>}   # CHORUS_AGENT (else human:<user>); the session:
    asked_at: "2026-12-19T14:00:00+08:00"             # CHORUS_SESSION, else CLAUDE_CODE_SESSION_ID
    questions:
      - id: Q1                 # Q<n>, unique in the file, numbered on across rounds, never reused
        prompt: Ship it behind a flag?    # markdown
        type: bool             # bool | select | multi | text
        options: [a, b]        # select and multi only: two or more, unique, no commas
        state: answered        # open | answered | discuss | withdrawn
        value: true            # bool true/false; select an option; multi a list of options (in
                               # their order; [] none); text a string. Absent while open
        note: "..."            # free text, any state
        answered_by: human:rj  # who answered, sent it to discuss, or withdrew it
        answered_at: "2026-12-19T15:02:11+08:00"
```

A key with no value is left out. `discuss` sends the question back to a conversation (the asker
takes it up there; a value may stand); `withdrawn` is the asker's taking it back. Each ask and each
answer is one commit of the sidecar alone, with `Chorus-Item: <id>`; after the commit, an event in
the source's space (anfs events, `io.anfs.question.asked`: data `round`, `questions`;
`io.anfs.question.answered`: data `question`, `state`, `round`; the subject the item's id). Git is
the truth; the event is only what wakes a waiter. What can be rebuilt from git may be indexed
(anfs-adru2); a half-typed answer is the browser's, never the file's.

- `chorus ask <id> --question TEXT [--type t] [--options a,b]`, or `--from FILE` (a list of
  `{prompt, type, options}`, or `{questions: [...]}`): a round; prints the ids and the item's link.
- `chorus answer <id> <Q> [value] [--note TEXT] [--discuss | --withdraw]`: the value checked
  against the question (multi a comma list, `-` none; a value starting with `-` after `--`).
- `chorus wait <id> [--answered all|any] [--timeout S]`: for the questions open when it starts;
  exit 0 when all (or any) are no longer open, 1 at the timeout; woken by the item's
  `question.*` events, any `source.updated`, and the file changing. Built to run in the background.
- `chorus questions [id] [--state s,...]`: `ITEM Q STATE TYPE ANSWER PROMPT`, the oldest asked
  first; `--json` a row per question (item, title, item_state, unit, url, file, round, id, prompt,
  type, options, state, value, note, asked_by, session, asked_at, answered_by, answered_at).
- The ui: the answer panel beside the item's document (a form per question, saved one at a time),
  and the inbox `/items/questions` (every project's open questions; the rail's count, Home).

**[lint: qa]** the file is YAML, `type: qa`, `item:` its file's id and an item; `rounds` a list,
each with its `round`, `asked_by.harness`, `asked_at` and questions; each question has an id
`Q<n>` unique in the file, a prompt, a type and a state of the sets above, options exactly as its
type needs; open has no value, answered has one, and anything not open has `answered_by` and
`answered_at`; a value is of its type (an option, a list of options, true/false, a string).

### 2.11 References across stores (format 2.2)

A reference names a record of any docs store on the machine (2.6: chorus store list), as a
foreign key across databases names a row: a store and an id (anfs-ici0c, "References across
stores"). There are no wiki-style links or embeds: front matter, ids in prose, and plain Markdown
links.

- **The canonical form** is a map, `{store: <store id>, id: <item id or doc path>}`: the store's id
  is its `.anfs/id` (the one that names its index; its wsm repository id, `rws/docs`, is read too),
  the id an item's id, a unit's id, or a document's path from the store's root. It is what a key
  holding a reference to another store takes (a notice's `document`, 2.12).
- **`refs:`** is the list of an item's, a unit's or a document's references, in front matter. An
  entry is the map, `<store id>:<id>` (the same, one string), or an id alone (resolved by its
  prefix, as in prose):

  ```yaml
  refs:
    - {store: j5ftceiysh, id: rws-b1b1}    # canonical
    - store: j5ftceiysh                     # the same map, as a block
      id: notes/pricing.md
    - j5ftceiysh:rws-x1y2                   # the same, one string
    - lgat-x1y2                             # its prefix says which store
  ```

- **In prose**, an item's id alone (`lgat-x1y2`) is a reference when its prefix is a store's: it
  resolves through every store on the machine, this store first, then the one store with that
  prefix. When the prefix is several stores' (a second store named `<prefix>.<space>`, 2.6), the
  id is qualified, `<store id>:<id>` (`j5ftceiysh:rws-x1y2`), or linked. A word that only looks like
  an id (no store has it, a path, inside a fenced block) is no reference.
- **A Markdown link** to an item's file (`[x](../items/rws-x1y2-slug.md)`, a relative path; into
  another store's clone too) is a reference to that item.
- **Backlinks are computed, never written**: chorus's index of each store (anfs-adru2) records the
  references its files make (the `links` table: path, line, via `refs` / `prose` / `link`, store as
  written, target), and a reader ATTACHes every store's index to find what names a record.
- `chorus show <id>` reads an id of any store on the machine (by its prefix: the stores above
  first, then the others) and `<store id>:<id>`; an id found in two stores warns and names the
  other. Its `refs` (what the record names: `id, type, store, store_id, repo, path, title, state,
  via, resolved, ambiguous, url`) and `backlinks` (what names it, from every store: `id, type,
  store, store_id, repo, path, title, state, via, url`), the ui's item page its References section.

**[lint: xref]** a `refs:` entry is a reference (error) and resolves: its store is here (else a
warning: it may be cloned elsewhere) and has the id (error); a bare entry's prefix is a store's
(error); a qualified id in prose resolves (as an entry does); a bare id whose prefix is several
stores' is a warning (qualify it). `refs` is a field of items, units and documents ([lint: field]).

### 2.12 The register: notices (format 2.3)

What the organisation is expected to know is announced, not promoted into a shared store: a space
publishes a **notice** to the **register**, read in order like the Federal Register, and what of it
is **in force** is what a newcomer reads first (anfs-ici0c, "Announcements instead of promotion",
"The register"; anfs-zil8n).

- **Where.** A space's register is its space.yml's `stores: {register:}`, found up the tree
  (none declared anywhere: the top's docs store; the old shape's `register` role is read for a
  while). The register is a docs store chorus reads
  (`chorus store list`); its notices are files of its own, `notices/<id>.yml`, ids with its prefix
  (2.4), written only by `chorus notice`. A store that is no register has no `notices/`.
- **Who asks.** Every `chorus notice` command acts for an asking space: `--space`, else the space of
  `--repo`'s store, else the space the current directory is in. It is the publisher, the responder,
  and the one a list is read for (its role, its status, what it may see).
- **Self-contained.** A notice says what it means without its document: a title and a summary
  (markdown) enough to act on, who owes what and by when; `document` points at the canonical one,
  `{store, id}` (2.11), for those who can read that store.

```yaml
# A notice of the register (chorus FORMAT.md 2.12). Written by chorus notice ...: not by hand.
type: notice
id: org-ffud                   # the register's prefix; the file is notices/<id>.yml
title: Brand guideline v2
summary: Use the new logo from 1 February.   # markdown
publisher: org/marketing       # the publishing space (Accountable)
published_at: "2027-01-05T20:00:00+08:00"
published_by: human:rj         # CHORUS_AGENT, else human:<user>
state: proposed                # as written: proposed | final | withdrawn
document: {store: m1m2m3m4m5, id: mkt-br4n}  # MAY: the canonical document (2.11)
audience: all                  # all (the default), or a list of spaces
raci:                          # each role a list of spaces; a space in one role only
  responsible: [org/tech]      # must act: an item of theirs whose refs: names the notice
  accountable: [org/marketing] # the publisher
  consulted: [org/product]     # must respond
  informed: []                 # told; nothing owed
comment_by: "2027-01-20"       # MAY: a proposal's comment period, through that day
supersedes: org-a1b2           # MAY: the notice this one replaces
expires: "2027-12-31"          # MAY: in force through that day
final_at: "..."                # when a proposal was made final (chorus notice final)
withdrawn: {at: "...", by: human:rj, space: org/marketing, reason: "..."}  # withdrawn only
```

- **States.** Written: `proposed` (`--comment-by` or `--proposed`), `final` (the default, or
  `chorus notice final`), `withdrawn` (`chorus notice withdraw`). Read: `superseded` (a final
  notice names it in `supersedes`; a withdrawn or proposed successor does not, so withdrawing v2
  puts v1 back in force), `expired` (the day after `expires`). Withdrawn wins over superseded,
  superseded over expired.
- **In force**: the state is final (not withdrawn, superseded or expired) and the notice is visible
  to the asking space: the audience is all, it is the publisher, or it, a space above it or a space
  below it is named in the audience or the RACI.
- **Responses** are a Q&A sidecar (2.10's shape), `notices/<id>.qa.yml` (`item:` the notice's id),
  written at publish when the notice names Responsible or Consulted spaces: one `bool` question per
  such space, with `space` and `role` (keys of its own beside 2.10's). `chorus notice respond`
  answers the asking space's question (or `--question Q<n>`): `--ack yes|no`, `--comment TEXT` (the
  note), `--discuss`; the ui's answer panel on the notice's page is it. A response is one commit of
  the sidecar with `Chorus-Item: <notice id>`.
- **Each addressed space's status is computed, never kept**: Responsible `done` (an item naming
  the notice in its `refs:`, in that space's docs store, is done), `acting` (one is draft or
  ready), `commented` (a note, or sent to discuss), `acknowledged`, else `pending`; Consulted
  `commented`, `acknowledged`, `pending`; Informed and Accountable none. The items are the index's
  `links` (2.11), every store's ATTACHed: who has not acted is a space with no such row.
- **Who may publish.** Anyone may inform: any space may publish to the whole organisation, and name
  spaces Informed. Naming a space Responsible or Consulted needs authority over it: the publisher
  is that space or above it, or the space's space.yml, or one above it, grants the publisher (or a
  space above the publisher) `notices.demand: [<space>...]`, or `[all]` (the old shape's
  `policy.notices.demand` is read for a while). Otherwise the
  publish is refused, naming the spaces. Making final and withdrawing are the publisher's, or a
  space's above it. A final notice is held while its comment period is open and a Consulted space
  has not responded.
- **Commits and events.** Each write is one commit in the register (the notice and, at publish, its
  sidecar) with `Chorus-Item: <notice id>`; then an event in the register's space (anfs events:
  `notice.published`, `notice.responded`, `notice.final`, `notice.withdrawn`; the subject the id).
- The command line: `chorus notice publish|list|show|respond|final|withdraw` (`chorus help
  notices`). `list` is the register as published, oldest first (`ID STATE DATE PUBLISHER ROLE
  STATUS TITLE`; `--in-force`); `show` one notice, its statuses, its responses and what names it.
  `chorus brief` names `chorus notice list --in-force` on its Above line; the orient skill reads it
  first. `chorus search` finds notices (type `notice`); `chorus show <id>` and `refs:` resolve them
  (2.11). The ui: the Register page (`/register`), a notice's page with its RACI and the answer
  panel, the rail's count and Home's "Notices for you".

**[lint: notice]** `notices/` holds `<id>.yml` and `<id>.qa.yml` only; a notice is YAML, `type:
notice`, `id:` its file's and of the store's prefix, with `title`, `summary`, `publisher` (a space
id), `published_at` and a written `state`; `audience` all or spaces; `raci` only the four roles,
each a list of spaces, `accountable` the publisher; `comment_by` and `expires` dates; `supersedes`
a notice of this register, not itself; `document` a `{store, id}` that resolves (a store not here:
a warning); a withdrawn notice has `withdrawn.at`. A sidecar belongs to a notice and is 2.10's
shape (`[lint: qa]`'s checks, `item:` the notice).

## 3. Decisions

- In a unit, under `## Decisions`: `### D<n>. <title>`, n allocated as the highest + 1 and never
  reused, then a first line `*Decided YYYY-MM-DD by <actor>[ with <actor>][; supersedes D<m>].*`.
  **[lint: decisions]** the numbers are unique and increase; a superseded D<m> exists. Link one as
  `units/chorus.md#d20`. Decisions numbered in a list before format 2 stay as they are.
- An ADR when a decision crosses units, layers or projects: `adr/<prefix>-NNN-<slug>.md`, MADR 4, a
  document of type `adr` (2.9: its front matter, its lifecycle, frozen once accepted). `chorus new
  doc --type adr` numbers it. A project whose ADRs are published under other names
  (`adrs/0008-sessions.md`, cited as "ADR 0008") keeps them: `docs.adr` in its `chorus.yml` (2.6)
  names their directory and pattern.
- `chorus decisions` lists both, one log, newest first.

## 4. Markers: exactly three

A marker is bold text ending in a colon at the start of a line or a list item, in an item or a
unit. These three, and nothing else:

| Marker | Meaning | Agrees with |
|---|---|---|
| `**Needs the person:**` | a step only the person can take, then the step | `needs: person` on an item that is not done **[lint: needs]**, both ways |
| `**Blocked by:**` | followed by item ids | each id is in `after` **[lint: blocked]** |
| `**Decided:**` | a one-line decision in a log or an item | a unit's decision uses 3 instead |

- **[lint: marker]** any other `**Label:**` at a line's start in an item or a unit (warning).
- **[lint: retired]** in an item that is not `done` or `dropped`: `**Done**`, `**Done:**`, and
  struck-through text `~~...~~` (warning). Done is `state`. A done item's body is history and is
  not checked.

## 5. ROADMAP and DELIVERABLE

- `ROADMAP.md`: the order. `## Now`, `## Next`, `## Later`, each a list whose entries begin with a
  link to an item or a unit and give one line of why. No done lines, no commit hashes.
- `DELIVERABLE.md`: the milestone table: `#` (`M<n>`), `Milestone`, `Done when`, `Units`,
  `Status` (the person's assessment, in words). `chorus report direction` shows the derived
  status beside it.

## 6. Compatibility (adapters come later, per tool, when one is adopted)

Format 2 holds the data of the tools below, so `chorus export|import <tool>` is a mapping when a
tool is adopted (an item of anfs's docs, kind idea). None is built.

**The decision** (anfs-ha6fp, 2026-12-19, the person): compatibility is a rule of the format, not
code. No adapter is built until a project here adopts one of these tools (a unit's decision 17;
anfs-941c and anfs-9lut stay ideas): Backlog.md broke its format the day it was reviewed (2.0) and
beads' JSON changes shape at 2.0, so an adapter now is maintenance with no user. If one is ever
wanted, **beads export comes first**: beads syncs Linear, GitHub, GitLab, Jira, Notion and Azure
DevOps both ways itself, so one export reaches all of them. **Linear is watched only**: no direct
integration (it is an agent platform of its own now: Linear Code, Workbench, Documents). What a
tool adds is checked against this table when a project brings it.

| Format 2 | beads (1.4) | spec-kit (1.5) | Backlog.md (2.0) | Linear | OKF (0.3) |
|---|---|---|---|---|---|
| a source | a `.beads` database (a rig) | a repo's `.specify/` and `specs/` | a project's `backlog/` (a workspace holds several: a store each) | a team | a bundle |
| unit | an epic (`parent-child`) or a label | | a milestone (`backlog/milestones/m-<n> - <title>.md`) or a label | Project | a directory of concepts |
| item, its id `anfs-7k3q` | issue, the same id (`<prefix>-<base36 hash>`) | `specs/NNN-feature/` (a plan item) | `backlog/tasks/` task (`BACK-<n>`, a counter: kept in `aka`, or ours as its id) | Issue (the id as external id) | a concept file; its path is its id |
| `kind` plan, bug, idea, task | `issue_type` feature, bug, feature + label `idea`, task; theirs `story` a plan, `spike` an idea, `decision` a document, `gate`, `message`, `molecule` skipped | a plan is a feature | `type` | issue type or label | `type: item` |
| `state` draft, ready, done, dropped | `status` deferred, open, closed, closed + label `dropped`; `in_progress`, `blocked`, `pinned`, `hooked` read as progress or ignored | `**Status**: Draft` in spec.md | `status` To Do (draft: `backlog/drafts/`), To Do, Done (`backlog/completed/`), archived (`backlog/archive/`: dropped) | Backlog, Todo, Done, Canceled | `status` draft, stable, -, deprecated |
| progress (7) | `in_progress` while active | | In Progress; `workflow_history`, `field_updated_at`, `modified_files` (ours from git: dropped on import) | started (from activity) | |
| `after` | `blocks` dependencies (its other edge types, `related`, `discovered-from`, `supersedes`, ..., lost one way); `external:<project>:<capability>` across rigs | phase order in tasks.md | `dependencies` | blocked-by relations | links |
| blocked, the ready queue (7.1, derived) | `bd ready`, `bd blocked`, `bd graph` (its layers) | | `--ready`, `task flow` (step: our depth; `downstreamCount`: our unblocks) | the blocked flag | |
| `needs: person` | `assignee` the person, or a `human` gate | | `assignee`; its "Waiting for you" inbox | assignee (the agent as delegate) | |
| `priority`, `assignee`, `tags` | `priority` 0-4, `assignee` (claims: `--claim`, leases with `--ttl`), `labels` | P1, P2 of a user story | `priority` high/medium/low, `assignee` (`--take-over`), `labels` | priority, assignee, labels | `tags` |
| `refs` (2.11) | | | `references` | | links |
| `created`, `closed` | `created_at`, `closed_at` | `**Created**` | `created_date`, `updated_date` | created, completed | `generated.at` |
| `## Spec` | `description`, `acceptance_criteria` | `spec.md` | `## Description`, `## Acceptance Criteria` (between `<!-- SECTION:...:BEGIN -->` markers) | description | the body |
| `## Plan` | `design` | `plan.md`, `research.md`, `data-model.md`, `contracts/` | `## Implementation Plan` | description | |
| `## Tasks` | child issues `anfs-7k3q.1` | `tasks.md` (`T001 [P] [US1]`) | `## Definition of Done`, `subtasks` | sub-issues | |
| `## Log`, `.log.md` | comments, `notes` | | `## Implementation Notes`, `## Final Summary`, `## Comments` | comments | `log.md` (date headings) |
| questions (2.10: `items/<id>.qa.yml`) | a `human` gate | `clarify` (in chat) | `## Questions & answers` in the body (text: ours of `bool`, `select`, `multi` go back as text); `promote-answer` (an answer to an ADR) | elicitation | |
| a unit's `### D<n>.`, `adr/` | `decision` issues | | `backlog/decisions/` (Context, Decision, Consequences, Alternatives) | project documents | concepts |
| notes/ | | | `backlog/docs/` | Documents | concepts |
| AGENTS.md, the project's principles | | `.specify/memory/constitution.md` | AGENTS.md's and CLAUDE.md's managed block (`backlog agent-instructions`) | | |
| DELIVERABLE milestones | `milestone` issues | | milestones | initiatives, milestones | |
| `generated`, `verified` | | | | | the same fields |
| front matter's own keys | | | | | `x-<producer>-<name>` (2.9.2) |

What changed since 2026-12-15 (anfs-ha6fp's research, read 2026-12-19): **Backlog.md 2.0** (a
breaking release) dropped its MCP server for the CLI and `agent-instructions`, made a project a
folder of a multi-repo workspace (the old `project:` field a label), added `completed/` beside
`archive/`, `references`, `modified_files`, `type`, `workflow_history`, `field_updated_at`, the
SECTION markers, a Q&A inbox (`task ask`, `answer`, `promote-answer`), Dependency Flow and
`--ready`, and JSON schema 2. **beads 1.4** added claim leases, a JSON envelope (the default at
2.0), two-way sync with six trackers, and the statuses and types above. **Spec Kit 1.5**'s files
are unchanged; it reaches trackers through extensions (Linear and Jira mirrors). **GitHub** issue
dependencies are generally available (`blockedBy`, `blocking`: 6.1). **OKF** is still v0.3.

Sources: beads, [README](https://github.com/gastownhall/beads),
[docs/core-concepts](https://github.com/gastownhall/beads/tree/main/docs/core-concepts) and its
CHANGELOG (1.4.0, 2026-12-10); spec-kit, [README](https://github.com/github/spec-kit) and its
[templates](https://github.com/github/spec-kit/tree/main/templates) (1.5.1); Backlog.md,
[README](https://github.com/MrLesk/Backlog.md), MIGRATING-TO-2.0.md,
[serializer.ts](https://github.com/MrLesk/Backlog.md/blob/main/src/markdown/serializer.ts),
[structured-sections.ts](https://github.com/MrLesk/Backlog.md/blob/main/src/markdown/structured-sections.ts)
and src/core/task-flow.ts (2.0.0); GitHub,
[issue dependencies](https://docs.github.com/en/issues/tracking-your-work-with-issues/using-issues/creating-issue-dependencies);
OKF v0.3 ([SPEC.md](https://github.com/open-knowledge-format/open-knowledge-format/blob/main/SPEC.md)).
Read 2026-12-15, again 2026-12-19 (anfs-io/docs `items/anfs-ha6fp-*.research.md`).

### 6.1 GitHub issues

`chorus format github --out <repo>/.github/ISSUE_TEMPLATE` writes GitHub issue forms from this
section, so an issue filed on GitHub carries an item's fields: `bug.yml`, `idea.yml` (idea or
task), `plan.yml` and `config.yml` (blank issues off). They are generated, never edited; run it
again when the units change (the unit is a dropdown of them). Not installed into a repo by
chorus: a repo adopts them with a commit of its own.

A form's fields render in the issue's body as fixed `### <label>` headings, which is what makes an
issue parseable back into an item (`chorus import gh`, an item of anfs's docs, kind idea):

| Form field (`### <label>`) | Item |
|---|---|
| the form (bug, idea or task, plan), and Kind on the idea form | `kind` |
| Unit (dropdown; `(none)`) | `unit` |
| Spec | `## Spec` |
| Acceptance criteria | `## Spec`'s checkable lines |
| Plan | `## Plan` |
| Tasks | `## Tasks` |
| What was expected, What happened, Steps to reproduce, Diagnostics (bug) | the body, those headings |
| Needs the person (checkbox; the label `needs-person`) | `needs: person` |
| the issue's title, number, labels, state (open, closed as completed, as not planned) | `title`, `issue: <owner>/<repo>#<n>`, `tags`, `state` (open: `draft`; completed: `done`; not planned: `dropped`) |
| the issue's comments | `## Log` |
| the issue's dependencies (`gh issue view --json blockedBy`) | `after` (the issues' items) |

An item imported from an issue keeps `issue:`; a second import of the same issue updates that
item, never a new one (the report's GitHub facts dedupe by it too). `--types` also sets GitHub's
issue types (Bug, Task, Feature), only for an organization that has them.

## 7. Progress, derived

| What | From |
|---|---|
| *merged* | commits with the trailer `Chorus-Item: <id>` on a governed code repo's default branch |
| *active* | a local branch whose name holds the id (`anfs-7k3q-cloud-init`, `work/anfs-7k3q`), or trailered commits on a branch not merged into the default |
| *done* | `state: done`; **[lint: unmerged]** error when its trailered commits are on a branch not merged into the default ("done but not merged") |
| a unit's progress | its items, counted by state and by derived progress |
| waits on the person | `needs: person` on an item that is not done or dropped, with its marker's line |

- **The code repos** are the item's `repos:` (by name: a governed clone's directory name), else
  every governed repo but the project's source. Progress is read from them only: the commit that
  writes an item's own file (which carries its trailer) is never its progress, nor is a branch of
  the source (chorus 0.9.0, anfs-ay5g).
- **Trailers** on every commit of an item, in every repo, the docs included:
  `Chorus-Item: <id>` (provisional; it takes the workflow package's name when that is decided).
  A catalog's row is named by its slug, `Chorus-Item: <unit>#<slug>` (2.7): it counts for the
  row's item when the row names one (or an item's `aka` is the slug), else for the row. Branch
  names are not read for slugs: a topic branch carries several rows; the trailers say which.
  `git log --format='%(trailers:key=Chorus-Item,valueonly)'` reads them.
- Commits from before format 2 carry no trailer. The report groups them by an item's `aka`
  (`machines/09` in the message), an id in the message, or an item's path; such a group is
  `inferred: true`.

### 7.1 Blocked, the ready queue, the graph (format 2.4), derived

Like progress, what `after` means for an item is derived at every read and never written
(anfs-rbv2c; beads' `bd ready`, Backlog.md's `--ready` and Flow). `state: ready` stays intent
("specified, may start"); whether it *can* start is this.

- **Open** is `draft` or `ready`. An `after` entry is **satisfied** when the item it names is
  `done` or `dropped`. An entry that names no item, a bare id found in several stores, and an
  entry of a store not on this machine are **never satisfied** (unknown is not done).
- **`blocked_by`**: an item's unsatisfied entries; **`blocked`**: an open item with any.
- **`depth`** (an open item's): the longest chain of open items before it; 0 when none (it can
  start, if ready); an unsatisfied entry of another store, or a missing one, counts as one step.
  **`unblocks`** (an open item's): how many open items of its store wait on it, directly or through
  others. A closed item has neither. Nothing is weighed by duration: chorus has no estimates.
- **Another store's entry** is read from that store's clone (2.11's resolution): `<store id>:<id>`,
  or an id whose prefix is another store's alone; `chorus set <id> after` writes it so, and
  refuses one that names nothing here or is ambiguous.
- `chorus list` and `show --json` have `blocked`, `blocked_by`, `depth`, `unblocks` (`list
  --unblocked`); `chorus next` is the ready queue (ready and not blocked, by priority, then
  unblocks, then the oldest); `chorus graph [<id>|--unit u] [--format mermaid]` the graph as layers
  (layer 0 can start; a layer's items may run side by side) or a Mermaid flowchart; the ui's List,
  Board (a Blocked column: Ready is what can start), an item's and a unit's pages.

**[lint: cycle]** a loop of `after` edges among the store's items, whatever their states (error,
once per loop, on its first item); `chorus set` refuses to write one. **[lint: after]** a `done`
item whose `after` holds an entry not satisfied (warning: it was closed before what it waited on).
**[lint: ref]** an entry of another store: its store not on this machine, or the id in several
stores, is a warning (it reads as blocked); an id no store has is an error.

## 8. Links

**[lint: link]** a relative Markdown link (`[x](path)`) and a backticked path that starts with
`items/` or `units/`, in any document of the source but `reports/` and `MIGRATION.md`, resolves to
a file or directory (an `#anchor` and a trailing `/` are allowed). Link an item by its path; its
id is the stable part, so a title change that renames the slug is a rename the linter refuses.

## 9. Working

- Commit only your paths: `git add -- <new files>` then `git commit --only -m "..." -- <paths>`;
  never `-a`, never a commit of the whole index.
- An item's state, kind and fields change through chorus where it can: `chorus state <id>
  <state> [--note]` (`closed:` and a `## Log` line), `chorus promote <id>` (a plan, its sections
  added; `<unit>#<slug>`: a catalog's row made an item), `chorus verify <id>` (the person's review), `chorus set <id> priority|assignee|unit|after|tags <value>`, each one commit of the item
  (and the units whose list changed) with its trailer.
- New work, a finding or a bug is a new item: `chorus new item --kind idea --unit <unit> "<title>"`
  allocates the id. Never append to another agent's item to add work.
- A shared file (a unit's decisions, ROADMAP) is changed in one small commit, at once.
- `chorus lint` before committing docs; `chorus units sync` after adding or closing items.

## 10. Checks (`chorus lint`)

`chorus lint [dir]` (default: the current project's source). One finding per line: `FILE LINE
RULE SEVERITY MESSAGE`; `--json` an array of `{file, line, rule, severity, message}`. Exit 0
clean, 1 an error, 2 warnings only (0 with `--warn-ok`). The rules: `frontmatter`, `type`, `id`,
`required`, `enum`, `field`, `title`, `ref`, `attachment`, `path`, `renamed`, `needs`, `blocked`,
`marker`, `retired`, `link`, `xref` (2.11), `cycle` and `after` (7.1), `decisions`, `items-list`, `project` (`chorus.yml`, 2.6), `adr` (2.6),
`features` (2.7), `tags` (2.8), `qa` (2.10), `notice` (2.12), `unmerged`
(the last only when the source belongs to a project chorus manages: it reads the project's repos);
in a 2.1 source, `doc-type`, `doc-required`, `frozen`, `superseded` and `untyped`, and `enum`,
`ref` and `field` over documents too (2.9.5).

## 11. Changes

- **2.4**, 2026-12-20 (chorus 0.33.0, anfs-hgiui, anfs-pvkbg): a space.yml's own keys (2.6): the
  stores in `stores: {docs, register}` by repository name, the guard in `guard: {level, except,
  also}`, `notices:` at the top; a store's items count its tree and `guard.also`, the guard covers
  them but `guard.except`. The old shape (`role:`, `policy:`) is read for a while, linted (`wsm
  migrate`). `--project` is `--store`. Nothing in a source changes.

- **2.4**, 2026-12-19 (chorus 0.31.0, anfs-rbv2c): what `after` derives (7.1): `blocked`,
  `blocked_by`, `depth`, `unblocks`; `chorus next`, `chorus graph`, `list --unblocked`; `after`
  across stores (2.11's references; one not on this machine reads as blocked); `[lint: cycle]` and
  `[lint: after]`; FORMAT 6 refreshed for Backlog.md 2.0, beads 1.4, Spec Kit 1.5, GitHub issue
  dependencies and OKF's `x-<producer>-<name>`, and the decision: no adapter until a project
  adopts a tool, beads export first, Linear watched. Additive.

- **2.3**, 2026-12-19 (chorus 0.29.0, anfs-zil8n): the register (2.12): notices in
  `notices/<id>.yml` of the store a space's `register` role resolves to, their responses in
  `notices/<id>.qa.yml` (2.10's shape, a question per Responsible and Consulted space), RACI,
  computed states (superseded, expired) and statuses, in force, who may publish
  (`policy.notices.demand`); `chorus notice`; `[lint: notice]`. Additive.

- **2.2**, 2026-12-19 (chorus 0.28.0, anfs-ivt4w): references across stores (2.11): the
  `{store, id}` shape, `refs:`, ids in prose resolved by prefix through every store on the machine
  (qualified, `<store id>:<id>`, when a prefix is several stores'), links to items' files;
  backlinks from the index (`links`); `chorus show` of any store's id, its `refs` and `backlinks`;
  `[lint: xref]`; a store whose prefix another has is named `<prefix>.<space>` (2.6). Additive.

- **2.1**, 2026-12-19 (chorus 0.27.0, anfs-hw0r8): read up the tree (2.6): the stores above a
  store (its parent spaces' docs) are read with it (`list --up`, `search`, `show` of their ids).
  Nothing in a source changes.

- **2.1**, 2026-12-19 (chorus 0.26.0, anfs-49apq): a source is a docs store, a space's
  `role: docs` (2.6), found through wsm; what it governs is its space's tree and `policy.governs`,
  its guard `policy.guard`; `chorus.yml` keeps `prefix`, `report`, `planned`, `priorities`,
  `docs`; its id `.anfs/id`. `name`, `level` and `repos` are read for a while, linted; `chorus
  project` is `chorus store`.

- **2.1**, 2026-12-19 (chorus 0.24.0, anfs-nvjor): questions beside an item (2.10):
  `items/<id>.qa.yml`, `chorus ask`, `answer`, `wait`, `questions`, the `question.asked` and
  `question.answered` events, `[lint: qa]`. Additive: a source without a sidecar is unchanged.

- **2.1**, 2026-12-18 (chorus 0.20.0, anfs-xvz2x): links to the ui (2.9.7): `CHORUS_UI_URL`,
  `chorus show --url`, `url` in `--json`. Nothing in a source changes.
- **2.1**, 2026-12-18 (chorus 0.19.0, anfs-v19zc): documents (2.9): one class beside work, typed in
  front matter (`adr`, `standard`, `guide`, `research`, `review`, `findings`, `report`, `log`,
  `transcript`, `note`, `roadmap`, `deliverable`, and a project's own), `description`, `date`,
  `status` by type, relations (`unit`, `items`, `decisions`, `supersedes`) with their inverses
  derived; `standards/` a home; `chorus.yml`'s `docs:` (`adr:` its alias); `[lint: doc-type]`,
  `[lint: doc-required]`, `[lint: frozen]`, `[lint: superseded]`, `[lint: untyped]`; `chorus docs`,
  `chorus decisions`, `chorus show <path>`, `chorus new doc`, `chorus new item --attach`, `chorus
  migrate --to 2.1`; chorus report writes its front matter. Additive: opt in with `chorus-format:
  2.1`.
- **2**, 2026-12-16 (chorus 0.14.0, anfs-krnm): feature catalogs (2.7), rows addressed by slug
  (`<unit>#<slug>`, a trailer too), `chorus features`, `chorus promote <unit>#<slug>`; tags with a
  meaning (2.8: `area/`, `ref/`, `deferred`); `chorus.yml`'s `planned`, `priorities` and `adr`
  (2.6); `chorus verify`; `[lint: features]`, `[lint: tags]`, `[lint: adr]`. Converting a project
  that plans otherwise: [CONVERTING.md](CONVERTING.md).
- **2**, 2026-12-16: the project is defined by the source's `chorus.yml` (2.6), its repos by id;
  `[lint: project]`.
- **2** (2026-12-15): items replace plans' directories and BACKLOG.md; `state` replaces status
  sentences; progress from git; random ids; three markers; `chorus lint`; GitHub issue forms
  (6.1).
- **1**: `units/<unit>/NN-name/plan.md` and `log.md`, BACKLOG.md, status written by hand.
