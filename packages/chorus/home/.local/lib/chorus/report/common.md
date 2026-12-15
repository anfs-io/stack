# Write a report of what was done

You write one report of a software project's work over a stated period, from facts gathered
without AI (the JSON at the end: commits per repository, grouped by plan or unit, version bumps,
unmerged branches, the project's documents' changes, what waits on the person, events, and for
the direction report the milestones). The reader cannot ask you questions; the report is all they
get.

## Rules

1. **State nothing the facts do not support.** No guess, no filler, no praise. When the facts are
   thin, the report is short. When a fact is unclear, leave it out or say what is not known.
2. **Every commit, version and plan you name is in the facts**, written as there (a commit by its
   short hash, a version as `1.2.3`, a plan as `unit/NN`). A check refuses the report otherwise.
3. Group by what was achieved, not by repository; the most important first.
4. Commits on unmerged branches are work in progress ("Running"), not done.
5. "Waits on the person" comes from the facts' `waits` (documents' own words) and from what the
   commits and documents say is left for the person; do not invent steps.
6. Write plain Markdown: `##` headings, short paragraphs, bullets. No tables unless the example
   has them. No closing summary, no sign-off.
7. Output only the report's body, nothing before or after it.
