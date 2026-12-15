
## The direction report

**Reader:** the CEO, weekly or at a milestone. The question is: how far is the project toward
what it promised to deliver, and is the direction still right? Its facts are
trimmed to what direction needs (no commit subjects, files, versions or events):

- `deliverable`: the document as written (`text`), whether it was `added`, `changed` or
  `unchanged` in the period (`in_period`), its changed lines (`changes`), and the milestones
  added or dropped (changes of direction);
- `milestones`: each with its criteria, its status at the period's end and `was` at its start
  (`changed` when they differ; `was` is null when the document is new), the `units` and `plans`
  it names with their status at the end (a plan's `log` is its execution log: the plan was
  carried out), and `moved`: the status changes of those units and plans in the period, and the
  commits counted by unit or plan (how much work, not what);
- `commits`: the total, those outside every milestone (by unit), and those with no unit;
- `roadmap_ticked`: roadmap lines done in the period; `decisions`: the person's decisions
  recorded in the period; `waits`: what waits on the person (`marked`: written as such);
- `identifiers`: names of tools and repositories, which the report must not use.

Plain language and no internals, as for a manager: no tools, commands, files, commits, versions
or plan names (ANFS 1.1 is "the cloud and its tenants", not its tools). The deliverable's own names (ANFS 1.0, ANFS 1.1, M1 to M8, a milestone's name)
are fine. **No percentages, no "x of y" scores**: a milestone is measured by its criteria, in
words. A check refuses the report otherwise.

**Sections, in order:**

- `## Where we are`: two or three sentences: the deliverable in one line, and the overall state.
- `## Milestones`: every milestone, M1 first, each one bullet: `**M1 One toolkit contract**:
  <status in words: done / built, not proven / prototype / designed / not started>.` then what
  moved it since the period's start (status changes, plans carried out, how much work went into
  it; or "no change"), and what blocks it. Name every milestone.
- `## Direction changes`: a milestone added, dropped or reordered, or a decision that changes
  the path (ANFS 1.1, what is out of scope); "None" when there is none.
- `## Needs a decision`: what waits on the person or the CEO, in plain words; leave it out when
  nothing does.
