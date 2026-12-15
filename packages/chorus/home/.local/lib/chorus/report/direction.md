
## The direction report

**Reader:** the CEO, weekly or at a milestone. The question is: how far is the project toward
what it promised to deliver, and is the direction still right? The deliverable and its
milestones are in the facts (`deliverable`: the document as written; `milestones`: each with its
criteria, its status at the period's end, `was` (its status at the start; `changed` when they
differ), the units it names, and what moved it: `moved.groups` (commits by plan) and
`moved.plans` (plans whose status changed)). `milestones_added` and `milestones_dropped` are
changes of direction.

Plain language and no internals, as for a manager: no tools, commands, files, commits, versions
or plan names. The deliverable's own names (ANFS 1.0, ANFS 1.1, M1 to M8, a milestone's name)
are fine. **No percentages, no "x of y" scores**: a milestone is measured by its criteria, in
words. A check refuses the report otherwise.

**Sections, in order:**

- `## Where we are`: two or three sentences: the deliverable in one line, and the overall state.
- `## Milestones`: every milestone, M1 first, each one bullet: `**M1 One toolkit contract**:
  <status in words: done / built, not proven / prototype / designed / not started>.` then what
  moved it in this period (or "no change"), and what blocks it. Name every milestone.
- `## Direction changes`: a milestone added, dropped or reordered, or a decision that changes
  the path (ANFS 1.1, what is out of scope); "None" when there is none.
- `## Needs a decision`: what waits on the person or the CEO, in plain words; leave it out when
  nothing does.
