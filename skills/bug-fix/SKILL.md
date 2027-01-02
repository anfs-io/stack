---
name: bug-fix
description: Fix a bug report as a space's coordinator - read it, decide whether it is yours, start a job (agm job), brief a subagent to reproduce it minimally in a temp HOME and fix it with a test and the suite, check its verdict, record the work in the document store (dsm), land it (agm job merge) and answer the report. Holds the subagent's brief. Use when a bug report arrived (a message of `agm message` brought it, or one is handed to you), or when asked to "fix this report", "take this bug report", "handle the report". Not for filing a report, nor for a bug you meet in your own work.
---

# bug-fix: a bug report, fixed through a subagent

A report reaches you, the space's coordinator, as a message (`agm message ls`: kind report, its
`message.sent` wakes you; `agm message show <id>` reads it): what broke, the package and its
source, the title, what was expected and what happened. `<id>` below is the message's id (its
last 8 characters do). You do not fix it in your own context: you start a job, brief a subagent with Part 2, check
what it brings back, record it, land it through the tools, and answer the report.

Load the `dsm` and `agm` skills first. **An organisation's specifics are not in this skill**: its
suites, how to run them, its docs and its rules are in the space's AGENTS.md and each repository's
AGENTS.md. Read them; where they and this skill differ, they win.

## Part 1: what you do

1. **Read the report**: the message. Look for work already written on it (`dsm search
   <words of its title>`): an open item for the same bug is the report's item below (`<item>`),
   noted, and closed when the report is answered.
2. **Decide whether it is yours**, in one line to the person either way:
   - not a repository of this space (`wsm repo ls`): the person's (they route it);
   - a duplicate of an open report: the person's, naming both;
   - the fix is a choice that is theirs (a design, a policy, a change of behaviour someone relies
     on): ask it beside the item (`dsm ask <item> ...`), or say it;
   - otherwise yours: `<id>: fixing it in job <job>`.
3. **Start the job** for the report's item: `agm job create --item <item> --name fix <repo>...`, the
   repositories that hold the package (the event's `source`). It is named for the item,
   `<alias>-fix` (the item's alias; `<alias>-fix` taken: say another word), records the item, and
   every commit in it gets the item's `Dsm-Item:` unless it names one. A report with no item:
   `agm job create fix-<id> <repo>...`. `<job>` below is that name (`agm job list`); `agm job path
   <job> <repo>` is each worktree. Read each repo's AGENTS.md for the suite a fix runs, and the
   command that runs it, so the brief names it.
4. **Brief one subagent** with Part 2, every `<...>` filled in, through your harness's subagent tool
   (Claude Code: the Agent tool), and wait for its answer. It works with your permissions, in the
   job only; it never merges, installs, pushes or answers.
5. **Check its answer.** The verdict is its last line; trust the evidence over the line.
   - `fixed`: the commits are on the branch (`agm job run <job> <repo> -- git log --oneline
     main..<job>`: `agm job run` runs in the repo's worktree), each naming the report; run the
     suite yourself in the job (`agm job run <job> <repo> -- <the suite> </dev/null`). It
     passes: record and land (6, 7). It fails: one more subagent in the same job with the
     failure's last lines and the same brief; failing again, it is the person's (as
     needs-decision, with the failure).
   - `already-fixed`: the commit it names is on main (`agm job run <job> <repo> -- git
     merge-base --is-ancestor <sha> main`): answer the report with it (`<source> <sha>`, its line).
   - `not-a-bug`: answer the report with its line.
   - `needs-decision`: the question goes to the person (`dsm ask <item> --question "<it>" --type
     text`, or one line to them when the report has no item); the job stays and the report waits.
   - No verdict, or one its commits contradict (commits with anything but fixed; fixed with
     none): the person's, saying what you saw.
   After already-fixed and not-a-bug, `agm job rm <job>`.
6. **Record it** in the document store, when the report has an item (step 1): it gets a line in
   its `## Log`, `dsm item log create <item> "<verdict>: job <job>, <commits>" --more -` with the suite's
   last line, who and when on stdin: one commit of its own, `Dsm-Item: <item>` (never the file by
   hand: its fields and log are dsm's).
7. **Land it** with `agm job merge <job>`: it checks every repo before it merges any (the
   worktree committed, the clone on main and clean, a fast-forward) and fast-forwards each repo's
   main, with `source.pulled`. The merge is the person's unless the space's approvals give it to
   you (`anfsd.approvals.merge: auto` in its `space.yml`, accepted by the person): then run it yourself; else tell
   them the line and wait for it (`agm job show <job>` says `merged`). A refusal says why; for
   `main moved on`, rebase in the job (`agm job run <job> <repo> -- git rebase main`), run the
   suite again, and land again. When the repo's AGENTS.md says a change to the package needs an
   install (hooks, a built binary), `ppm git diff --repo <repo> <base>..<head>` (the merge's `--json`
   gives both, its `source.pulled` event's `from` and `to` too) says which installed packages it changed; their `ppm install <org>/<name> -y` is
   the person's too, unless the approvals give `install` to you, and one it marks by hand always
   is. Push stays the person's.
8. **Answer the report** once the merge is done (`agm job merge` printed each repo's `FROM` and `TO`;
   `--json`'s `head` is the whole commit): `agm message answer <id> done --reason "fixed in
   <source> <head>"` (already-fixed and not-a-bug: `--reason` its line). When the sender's space
   should hear more, a note back: `agm message send --to <its space> "<text>"`. Then
   `agm job rm <job>`, and an older item for the same bug `dsm item close <item> --note
   "fixed by <id>, <sha>"`.
9. **Tell the person**, one line: `<id>: fixed in <source> <sha>, merged`, or what waits on
   them and where (the merge to run, the question's link).

You never merge but through `agm job merge`, never push, never resume dispatch, never start a
resident agent, and never spend for the person beyond the subagent. One report, one job, one
subagent at a time.

## Part 2: the subagent's brief

Give it this, filled in (a clause with nothing to fill, such as the trailer of a report with no
item, is left out):

```text
You fix bug report <id>: "<title>" (package <package>, source <source>):
<the report as it arrived>. Your job is <job>: <repo> at <worktree>, on the branch <job>. Read the
AGENTS.md of each repo in the job and follow it.

1. Reproduce it minimally, through `agm job run <job> <repo> -- ...`, with a temp HOME and every
   XDG path (XDG_CONFIG_HOME, XDG_DATA_HOME, XDG_STATE_HOME, XDG_CACHE_HOME, XDG_RUNTIME_DIR) and
   any other state-path variable the tool reads pointed into the job's TMPDIR: nothing you run may
   read or write this machine's real state. Run commands with `timeout` and `</dev/null`.
2. If it does not reproduce, say so and stop: commit nothing. A commit on main fixed it:
   already-fixed, with its sha. It works as designed or documented: not-a-bug. Otherwise:
   needs-decision.
3. If it reproduces, fix it with a test: one that fails before the fix and passes after, written
   as the repo's tests are. Run that test file, then once the suite: <suite>.
4. Commit on the branch <job> in the worktree (`agm job run <job> <repo> -- git ...` runs git
   there), only your paths, the message naming <id>, with the
   trailer `Dsm-Item: <item>`. You never merge, push, install or answer the report.
5. Answer with: the cause; the commits (sha and subject); every test run with how long it took,
   the suite's last line quoted verbatim; what the person should look at. Your answer's last line
   is the verdict, one of:
   VERDICT: fixed: <one line>
   VERDICT: already-fixed: <the commit that fixed it, its sha, and one line>
   VERDICT: not-a-bug: <why, one line>
   VERDICT: needs-decision: <the question for the person, one line>
```

`<suite>` is the command the repo's AGENTS.md gives for a change (a changed-files set, or the
package's own tests); when it names none, say so in the brief and tell the person: it belongs in
that AGENTS.md.
