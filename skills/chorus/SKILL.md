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
2. The project's source holds the work. Find the plan for what you are asked to change and read it
   before changing code; when there is none, say so to the person rather than inventing one.
3. `chorus check <path>` says whether a path may be changed now, and why.

## Working

- **Work off the default branch**: on a branch, or in a job's worktrees where the project uses
  them. A governed repo's default branch is not changed in place, and every worktree of a governed
  clone is governed too.
- **Never ask for `chorus skip`**, and never run it. It is the person's way past the guard, and it
  is recorded. When a change is blocked, tell the person what was blocked and why, and offer to do
  it on a branch.
- **Findings go to the source**, not only to the conversation: what you learned that matters
  later (a bug in a tool, a loose end, a decision made) goes into the project's backlog in its
  source, in the source's format, so the next session finds it.
- **What waits on the person** is marked: a step only the person can take (a tag, a login, a
  purchase, a live test, a decision) is written in the backlog or the plan with the label
  `**Needs the person:**` and the step, on the entry's line or a line under it. Reports read the
  marker exactly (the words "waits for the person" and the like only as a fallback). When the
  step is taken, the entry is marked done (`**Done**`, or struck through), as any other.
- A warn (the project's level) does not stop the change, but it is against how the project works:
  say so to the person.

## The method

How the work is written down is the source's. For chorus's default format (units, their plans
and logs, a roadmap, a backlog), read [references/method.md](references/method.md) before
writing a plan or a log.
