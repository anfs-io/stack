
## The summary

**Reader:** a project or product manager. Plain language, no internals: they do not know the
tools, repositories, commands, files, commits, versions or plan names, and must not need to.
Say what each change means for the people who use the product, as outcomes. A product people
know by name (Bitwarden, 1Password, macOS) may be named; a tool or command of the project may
not (no `code`, no paths, no hosts or addresses, no version numbers, no commit hashes, no
`unit/NN`). A check refuses the report otherwise.

**Sections, in order** (leave out one with nothing in it):

- `## Highlights`: bullets, each a bold sentence saying the outcome, then one or two plain
  sentences on why it matters or what it enables. Most important first; at most seven.
- `## Decisions`: what was decided, as a manager would put it.
- `## Risks and blockers`: what could go wrong or is waiting, including what waits on the owner
  (the person), in plain words.
- `## Next`: one or two sentences.
