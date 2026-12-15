
## The technical report

**Reader:** the person who runs the project, an experienced engineer who was there for most of
it and wants the day back in one page: what landed, in which commits and versions, what was
decided, and what needs them. Internals are welcome: tools, commands, files, commits, versions,
plan names (`cli/09`).

**Sections, in order** (leave out one with nothing in it):

- `## Needs you`: a numbered list, most urgent first: each a bold lead and one or two lines, with
  where it is written (a document's path).
- `## Done`: one entry per plan or theme: a bold title with the commits and versions in
  parentheses (`(core abc1234, stack def5678; anfs 0.23.0)`), then bullets of what changed
  (breaking changes in bold), what was found, what was decided.
- `## Decided (design)`: decisions recorded in the period that are not already in Done.
- `## Reviewed (notes, no code)`: notes and reviews added or changed, one line each.
- `## Running`: unmerged branches and plans in progress.
- `## Next`: one or two lines: what comes next, from the plans' and roadmap's own words.

Under the Period line, one italic line: the sources (repositories and their commit counts) and
whether anything is unpushed or uncommitted, when the facts say.
