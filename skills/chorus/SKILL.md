---
name: chorus
description: How to work in a project chorus manages. Use it for any change in a project chorus manages, and whenever a chorus brief (at a session's start) or a chorus block (on an edit) says so; also when asked where a project's plans, backlog or findings go, or why an edit was blocked on a default branch.
---

# chorus

Chorus manages projects from outside them: it knows each project's source (where its work is
written down), the repos it governs, and its level (block or warn). Its brief tells you which
project you are in; its check stops (or warns about) a change on a governed repo's default branch.

## Before changing anything

1. Run `chorus brief` in the directory you work in (it is what the session's start showed, if it
   started there). Nothing printed: chorus does not manage it; this skill does not apply.
2. The project's source holds the work. Find the item for what you are asked to change
   (`chorus list --unit <unit>`, `chorus show <id>`) and read it before changing code; when there
   is none, say so to the person rather than inventing one. Asked to pick work, take it from
   `chorus next` (ready, and nothing open in its `after:`), not `--state ready`: a ready item may
   still be blocked (`chorus show <id>`'s Blocked by; `chorus graph <id>`).
3. `chorus check <path>` says whether a path may be changed now, and why.
4. What the stores above it say holds here too (the brief's "Above it"): first what is in force
   from the register (`chorus notice list --in-force`: notices to the organisation, FORMAT.md
   2.12), then `chorus list --up`, `chorus search <words>` (this store and every one above),
   `chorus show <their id>`. In a space you have not seen, load the orient skill first.

## Working

- **What is owed to the register is done through chorus**: a notice naming your space Consulted is
  answered with `chorus notice respond <id>` (or the notice's page in the ui); one naming it
  Responsible is acted on through an item whose `refs:` names the notice (`{store: <register id>,
  id: <notice id>}`). What applies to everyone is published as a notice (`chorus notice publish`),
  never copied into other stores.
- **Work off the default branch**: on a branch, or in a job's worktrees where the project uses
  them. A governed repo's default branch is not changed in place, and every worktree of a governed
  clone is governed too.
- **Never ask for `chorus skip`**, and never run it. It is the person's way past the guard, and it
  is recorded. When a change is blocked, tell the person what was blocked and why, and offer to do
  it on a branch.
- **Findings go to the source**, not only to the conversation: what you learned that matters
  later (a bug in a tool, a loose end, a decision made) is a new item in the project's source
  (`chorus new item --kind bug|idea|task --unit <unit> <title>`), so the next session finds it.
- **Commits carry the item**: the trailer `Chorus-Item: <id>` on every commit for an item, in
  every repo; that is how its progress is known (never write progress by hand). Work on a row of
  a unit's feature catalog that has no item carries the row's slug, `Chorus-Item: <unit>#<slug>`
  (`chorus features <unit>`); `chorus promote <unit>#<slug>` makes it an item when it needs one.
  In the source, commit only your paths: `git commit --only -m ... -- <paths>`, never `-a`.
- **What waits on the person** is `needs: person` in the item's front matter, and the step under
  the marker `**Needs the person:**` in its body. When the step is taken, take `needs` off; when
  the work is done, `state: done`.
- **Never drop a commit when you sync.** Never `git reset --hard` or `git reset --keep` a clone
  onto its upstream (a source, a worktree, the project's source, runtime) while its branch has
  commits the upstream lacks (`git log @{u}..HEAD`; `anfs src ls`'s AHEAD): push them, or keep
  them on a branch (`git branch <name> <sha>`) first. When a sync would drop commits, stop and
  ask the person. `anfs src update` keeps them itself (it rebases only when that is clean) and
  ends with `<source>: N unpushed`: say those to the person.
- **What you write down that is not work is a document** (a source declaring `chorus-format: 2.1`;
  FORMAT.md 2.9), typed in its front matter. A review or an evaluation you did for an item is that
  item's attachment: `chorus new item --attach research|review|findings <id> "<what it
  concluded>"`, then the text under it; its `description` is the conclusion, one sentence. An ADR,
  a standard, a guide or a note: `chorus new doc --type adr|standard|guide|note [--unit u] Title`
  (an ADR numbered for you). `chorus docs` lists them, `chorus decisions` every decision, `chorus
  show <path>` one with what refers to it. An accepted ADR is not edited: a new one supersedes it.
- **A long proposal, review or evaluation is written, not told**: as an item, or a typed document
  attached to one (above), never only in the conversation. The person reads it in the anfs ui,
  on a phone too. Report it in ONE line, what it is, then its link, then the numbered decisions
  or questions the person must answer: not a summary of it. Add a one-line recommendation only
  where your view differs from the document's.
- **Questions for the person are asked, not listed in chat**: `chorus ask <id> --from q.yml` (or
  `--question TEXT --type bool|select|multi|text [--options a,b]`) writes them beside the item
  (`items/<id>.qa.yml`, FORMAT.md 2.10) and prints its link; the item's prose refers to them as
  Q1, Q2. Report the link in one line, then run `chorus wait <id>` as a background command (exit 0
  once answered) and carry on; when it ends, read the answers (`chorus questions <id>`) and act.
  A question in `discuss` is the person's wish to talk it over: take it up in the conversation.
- **Links are chorus's**: `chorus new item` and `new doc` print the record's ui link after its
  path, `chorus show <id|path> --url` prints it alone (`url` in `--json`). Give the person that
  link; never build one by hand. None printed: the machine has no `CHORUS_UI_URL` (`chorus
  config`); give the path, and say so.
- Run `chorus lint` after changing the source; fix what it flags.
- A warn (the project's level) does not stop the change, but it is against how the project works:
  say so to the person.

## The method

How the work is written down is the source's. Chorus's format is
[FORMAT.md](../../packages/chorus/FORMAT.md) (format 2.1), the one source of its rules: read it before
writing an item, a log, a decision or a document. [references/method.md](references/method.md) is how a plan
is sized and handed over.
