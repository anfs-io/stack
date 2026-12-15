---
type: note
title: Converting a project to chorus format 2
---

# Converting a project to chorus format 2

For a project that plans in its own Markdown, outside chorus: a **feature list per component**
(`<engine>/FEATURES.md`: tables `| P | Feature | What | Where |`, P1-P3 with stated meanings, `✓`
when done, Deferred, a Not planned section, a numbered build order, provenance per row, dated
decisions in prose), **ROADMAP.md checklists** (phases, `- [ ]` lines, done lines with commits,
decisions inline), per-gem `progress.md` logs and an ADR directory. [FORMAT.md](FORMAT.md) is the
format; this is the way in. Nothing here is converted by a tool: the tables paste in unchanged,
and the rest needs reading (see the end).

## The shape after

One docs repo is the project's source (like anfs's `anfs-dev/docs`), holding everything that plans:

```
<docs>/
  chorus.yml                  the project: name, prefix, repos, planned, priorities, adr (2.6)
  README.md                   "chorus-format: 2" on a line of its own
  units/<engine>.md           a unit per engine (or gem, or app): objective, areas, boundary, decisions
  units/<engine>.features.md  its feature catalog: the FEATURES.md, moved (2.7)
  items/<id>-<slug>.md        a piece of work that needs more than a catalog row (2.3)
  adrs/NNNN-title.md          the ADRs, under the names they were published with (adr: in chorus.yml)
  ROADMAP.md                  Now / Next / Later: links to items and units (5)
```

The code repos keep their READMEs, ARCHITECTURE.md and diagrams: what describes the code stays
with it. What plans the work (catalogs, roadmaps, progress, decisions) moves to the docs repo, so
every host reads one record from `git pull`, and the guard keeps a code repo's default branch for
reviewed work.

## What maps to what

| Today | Format 2 |
|---|---|
| a project (a space of several repos) | one project, `chorus.yml` in the docs repo; one `prefix` (`cnfs`), engines as units |
| an engine, a gem, an app | a unit, `units/<engine>.md`; its repo in `repos:` (a gem of a monorepo: the monorepo) |
| a repo that does not exist yet ("a future mail engine") | `planned: [mail]` in chorus.yml |
| P1-P3 and their definitions | the row's `P`; the definitions in chorus.yml's `priorities:` (`1: a small team misses it in week one`) |
| a feature row | a catalog row, as it is; its id the slug `<unit>#<slug>` |
| `✓` on a row (`P1 ✓`) | the same; once the row has an item, its `state: done` too (lint checks they agree) |
| Deferred | `Deferred` in the row's `P`; its item, when it has one, `state: draft` and the tag `deferred` |
| Not planned (with the reason) | the unit's `## Decisions`: `### D<n>. Not planned: <feature>`, the reason below |
| "Where the engine stops" (the boundary) | the unit's body, a `## Boundary` section |
| the product areas (a table per area) | `### <area>` headings in the catalog; the unit's `tags: [area/records, ...]` |
| provenance per row (Twenty, HubSpot) | a `Ref` column (words); on an item, tags `ref/twenty` |
| "Where" (the owning gem) | the column stays (chorus does not read it); an item's `repos:` once scheduled |
| the numbered build order ("Suggested order for P1") | the rows' order (2.7): the catalog is reordered once |
| dependency reasons in the order | the items' `after:` once scheduled; until then the row's What |
| dated decisions in prose ("Decided 2026-12-16: own engine") | the unit's `### D<n>.` with `*Decided 2026-12-16 by <actor>.*` |
| an engine proposal "not decided", open questions | the unit's `## Open questions` |
| survey tables, platform APIs, the gem table | stay in the catalog file as its own tables (chorus reads only tables with P and Feature) |
| ROADMAP.md `- [ ]` line | an item, or a catalog row when it is a feature (below) |
| ROADMAP.md done line with commits | history: the item's `## Log` (`repo@sha`), `state: done` |
| a phase (D1-D8, S1-S7) | DELIVERABLE.md's milestones (`M<n>`), the units it serves; or ROADMAP's Now/Next/Later |
| progress.md (a gem's status log) | `units/<gem>.progress.md`, kept as it is (a unit's attachment), new entries in items' logs |
| ADRs `adrs/0002-x.md` | the same files; `adr: {dir: adrs, pattern: "[0-9][0-9][0-9][0-9]-*.md"}` |
| commit subject prefixes (`crm: ...`) | kept; plus the trailer `Chorus-Item: <id or unit#slug>` on every commit of the work |

## Steps

Each step is a commit in the docs repo (`git commit --only -- <paths>`); `chorus lint` after each.

1. **The project.** `chorus project add <name> --source <docs repo id> --repo <code repo id>...`
   writes `chorus.yml`; add `prefix`, `planned`, `priorities` (each P's meaning, from the
   FEATURES.md definitions: write it once here, not per file) and `adr` by hand. Add
   `chorus-format: 2` to the README. `chorus project show <name>` says what it found.
2. **The units.** One per engine: `units/<engine>.md` with `type: unit`, `id`, `objective` (one
   sentence), `state` (`active` for one being built, `idea` for one surveyed only), and `tags`: an
   `area/<x>` for each area heading of its FEATURES.md. Its body: the boundary, the decisions
   (`### D1.`, `### D2.` ... from the dated prose and the Not planned section), the open
   questions. `chorus units sync` writes its item list.
3. **The catalogs.** Move each `<engine>/FEATURES.md` to `units/<engine>.features.md` (front matter
   `type: note`, `title`). The tables stay as they are: chorus reads `P`, `Feature`, `What`, and an
   `Item`, `Area`, `Slug` or `Ref` column when there is one; `Where` and any other column stay the
   file's. Then the one judgement pass: **put the rows in build order**. Either keep a table per
   area and order the areas and rows (when the order follows the areas), or make one table with an
   `Area` column, in the order of the "Suggested order" list, and delete the list (its ✓ marks
   become the rows'). Add an empty `Item` column where rows will be scheduled. Rename a feature
   later with a `Slug` cell holding its old slug, so commits that named it still find it.
   `chorus features <engine>` shows the result; check it against the file once.
4. **The schedule.** A row is worked on as it is: commits carry `Chorus-Item: <engine>#<slug>`
   (`chorus features` shows each row's slug in `--json`), and the row's `P` gets `✓` when it is
   done. When a row needs a spec, a plan, a log or the person, `chorus promote <engine>#<slug>`
   makes it an item and names it in the row; the item keeps the slug in `aka`, so earlier commits
   stay its.
5. **The roadmaps.** For each ROADMAP.md line: an open line that is a feature of a catalog is that
   row (move it there, in its place in the order); any other open line is an item (`chorus new
   item --kind task --unit <unit> "<line>"`, `after:` from the phase order). A done line becomes
   history where it belongs: the item it finished gets `state: done` and a `## Log` entry naming the
   commits (`appwork@1a2b3c4`); a done line with no item is said once in the unit's log attachment
   (`units/<unit>.log.md`, dated). Decisions written inline go to the unit's `## Decisions`. The
   phases become DELIVERABLE.md's milestones (a table: `#`, Milestone, Done when, Units, Status)
   or ROADMAP.md's `## Now`, `## Next`, `## Later` lists of links (section 5 of the format: no
   done lines, no hashes). Then delete the old ROADMAP.md from the code repo (one commit there,
   with the trailer of the conversion's item).
6. **The progress logs.** `<gem>/progress.md` moves to `units/<gem>.progress.md` as it is (an
   old log, its own front matter or none); new progress is git's (trailers), and what happened goes
   to the items' logs.
7. **The ADRs.** Stay where they are, under their names; `adr:` in chorus.yml declares the
   directory and pattern; `chorus lint` checks the names. Code comments citing "ADR 0008" stay
   right.
8. **The agents.** The project's AGENTS.md (or the subagents' briefs) say: plans are in the docs
   repo; a commit for a row carries `Chorus-Item: <unit>#<slug>`, for an item `Chorus-Item:
   <id>`; a new piece of work is `chorus new item` (it allocates the id) or a new catalog row; `✓`
   on a row and `chorus state <id> done` say it is done; never edit another agent's item to add
   work. The `chorus` skill says the rest.
9. **Check.** `chorus lint` clean; `chorus features` and `chorus list` read as the old files did;
   the ui's Items pages show each unit's catalog.

## Why no importer

`chorus import features <FEATURES.md> --unit <u>` was considered: it would write the catalog
section from the file's tables. It is not built, because the catalog reads the tables as they are
(step 3 is a `git mv` and a front matter), and what is left needs reading, not parsing: the build
order (merging a numbered list into the rows), the decisions and boundary (prose into `### D<n>.`),
the roadmap's history (done lines into item logs). A project converts once, a handful of files;
an agent does it in a pass with `chorus lint` and `chorus features` as the check. If a third
project arrives with the same shape, the steps above are the importer's spec.
