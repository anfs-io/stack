---
name: chorus
description: How to work in a project chorus manages - its brief, the guard on governed repos' default branches, skips, reports - with the records (items, questions, notices) through the dsm skill. Use it for any change in a project chorus manages, and whenever a chorus brief (at a session's start) or a chorus block (on an edit) says so; also when asked why an edit was blocked on a default branch, which repos a space governs, or for a report of what was done.
---

# chorus

Chorus is the workflow over a space's docs store: it knows which repos the space governs and the
guard's level (block, warn or off). Its brief tells you where you are; its check stops (or warns
about) a change on a governed repo's default branch. The records themselves (items, units,
documents, questions, the register) are dsm's: **load the `dsm` skill** for how to read and write
them, and its FORMAT.md for their rules.

## Before changing anything

1. Run `chorus brief` in the directory you work in (it is what the session's start showed, if it
   started there). Nothing printed: chorus does not manage it; this skill does not apply.
2. Load the `dsm` skill. Find the item for what you are asked to change (`dsm list --unit
   <unit>`, `dsm show <id>`) and read it before changing code; when there is none, say so to the
   person rather than inventing one. Asked to pick work, take it from `dsm next`.
3. `chorus check <path>` says whether a path may be changed now, and why.
4. What the stores above say holds here too (the brief's "Above it"): `dsm notice list
   --in-force` first, then `dsm list --up` and `dsm search <words>`. In a space you have not seen,
   load the orient skill first.

## The guard

- **Governed repos** are the space's repositories (and its child spaces' with no docs of their
  own), less the guard's `except:`, plus its `also:`; `chorus store show` lists them. Every
  worktree of a governed clone is governed too.
- **Work off the default branch**: on a branch, or in a job's worktrees where the project uses
  them. A governed repo's default branch is not changed in place. A warn (the space's level) does
  not stop the change, but it is against how the project works: say so to the person.
- **Never ask for `chorus skip`**, and never run it. It is the person's way past the guard, and it
  is recorded (`chorus skip list`). When a change is blocked, tell the person what was blocked and
  why, and offer to do it on a branch.

## Working

- **Commits carry the item**: `Dsm-Item: <id>` on every commit for an item, in every repo (the
  dsm skill has the rest). Findings go to the store as new items, not only to the conversation.
- **Never drop a commit when you sync.** Never `git reset --hard` or `git reset --keep` a clone
  onto its upstream (a source, a worktree, the docs store, runtime) while its branch has commits
  the upstream lacks (`git log @{u}..HEAD`; `anfs src ls`'s AHEAD): push them, or keep them on a
  branch (`git branch <name> <sha>`) first. When a sync would drop commits, stop and ask the
  person. `anfs src update` keeps them itself (it rebases only when that is clean) and ends with
  `<source>: N unpushed`: say those to the person.
- Run `chorus lint` after changing the store (dsm lint, and the guard's settings); fix what it
  flags.

## Reports

`chorus report [tech|summary|direction]` writes what was done over a period, from the governed
repos' commits and the store's changes; `chorus report list` shows the reports written, `chorus
report facts` the facts a report states. A report is written when the person asks, or by the
timer they set up (`chorus timer`): do not start one on your own.

## The method

[references/method.md](references/method.md) is how a plan is sized and handed over.
