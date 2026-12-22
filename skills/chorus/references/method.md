# Development Methodology

## Maturity Units

Most (not all) projects follow a three-tier maturity model, where each tier is represented as a **unit** in the Chorus workflow system:

| Tier | Objective | Question It Answers |
|------|-----------|-------------------|
| Foundation | It works | Does the core functionality work correctly? |
| Production | You can trust it | Does it fail gracefully, validate inputs, handle edge cases? |
| Platform | You can build on it | Can others extend it, integrate it, build on top of it? |

Tiers are always sequential: foundation → production → platform.

## Plans

The fields, files, ids and markers are dsm's FORMAT.md (`~/.local/share/anfs/sources/anfs/kernel/packages/dsm/FORMAT.md`)'s, the one
source of the rules; this is how a plan is written and sized. A plan is an item, `kind: plan`
(`dsm new item --kind plan --unit <unit> <title>`), `items/<id>-<slug>.md`. Plans of a unit
are ordered by `after:`, not by numbers. Each is self-contained, in FORMAT.md's optional
sections:

- **`## Spec`**: what and why; acceptance criteria as checkable lines
- **`## Plan`**: the files to read first, the implementation, the test spec
- **`## Tasks`**: a checkbox list (`- [ ] T001 [P] text`)
- **`## Log`** (or `<id>-<slug>.log.md`): what happened, under dated headings

`state` is the intent (draft, ready, done, dropped); progress (active, merged) comes from git,
from the trailer `Dsm-Item: <id>` on every commit for it. A step only the person can take is
`needs: person` and a `**Needs the person:**` line in the body (FORMAT.md 4).

## Workflow: Claude Desktop → Claude Code

1. **Design** (Claude Desktop): Discuss the unit, work through features, make architectural decisions
2. **Document** (Claude Desktop): Write the unit's `units/<unit>.md` and its plans, items under `items/`
3. **Build** (Claude Code): Read plans, implement, test, write the log; `state: done` on completion
4. **Feedback** (manual): Test in console, discuss issues in next session
5. **Iterate** (Claude Code): Pick up next plan, or revise current one based on feedback

## Output Conventions

When designing a unit with Claude Desktop:

- Write the unit's file first (objective, state, completion criteria)
- Then write each plan item with its full spec
- Plans should reference existing code by file path so Claude Code can read them
- Include test specs in every plan — tests are deliverables, not optional
- Each plan should be independently executable by Claude Code in a single session

## Context Window Management

Plans are natural compaction boundaries. After completing each plan, the full state is captured on disk (code, specs, log.md). Nothing in the conversation history is needed that isn't already in files.

**After completing each plan, Claude Code should:**

1. Write the plan's log (`## Log` or `<id>-<slug>.log.md`) and set `state: done`
2. Run all specs to confirm green
3. Print this exact message for the user to copy-paste:

```
/compact Summarize: which plan was just completed, what files were created or modified, any deviations from the plan or decisions made during implementation, and what the next plan is. Drop all source code contents, test output, and intermediate debugging steps.
```

Note: Built-in commands like `/compact` cannot be invoked programmatically from skills or custom commands. The user must run it manually.

**Why this matters:**
- The context window charges for all accumulated tokens on every turn
- As the window fills, the model's attention degrades ("lost in the middle" problem)
- Compaction between plans loses nothing because plans are self-contained — the next plan's Context section lists exactly which files to read
- `/compact` keeps a summary of what happened; `/clear` wipes everything (prefer `/compact`)

**Plan sizing guideline:** If a plan requires reading so many source files that the context window fills up during execution (before implementation is complete), the plan is too large. Split it. A good plan should leave room for: CLAUDE.md + methodology + plan file + source files listed in Context + implementation + test output.

## Handoff Checklist

Before handing off to Claude Code, verify:

- [ ] `CLAUDE.md` exists at the project root with project context
- [ ] `units/<unit>.md` exists with unit overview and completion criteria
- [ ] Every plan is an item (`kind: plan`, `state: ready`)
- [ ] Plan dependencies are in `after:`
- [ ] `dsm lint` is clean
- [ ] Fixture/test data is defined
