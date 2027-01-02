---
name: domain-modeling
description: "anfs's domain-modeling (a drop-in for Matt Pocock's, which grill-with-docs and wayfinder call by this name) - settle the words of a project as you design, one per concept, and write each to its audience's glossary through dsm - the consumers' (the user docs' docs/concepts/glossary.md) or the developers' (the document store's GLOSSARY.md) - with the decision that settled it. Use when discussing a project's terminology or naming a concept, when a word is used two ways or a vague one needs a precise term, when writing or editing a GLOSSARY.md or a glossary page, when dsm validate reports glossary or vocabulary findings, or when seeding an organisation's glossaries at onboarding. Reading a glossary for its words is not this skill: any skill does that."
---

# domain-modeling: the words, settled as you go

Build and sharpen a project's language while you design: challenge words, invent scenarios
that force boundaries, and write each term down the moment it is settled. This is anfs's take on
Matt Pocock's `domain-modeling` ([mattpocock/skills](https://github.com/mattpocock/skills), MIT,
© 2026 Matt Pocock): the moves and the glossary's shape are his; the two audiences, dsm and the
decisions are ours. It keeps his name, so upstream `grill-with-docs`, `wayfinder` and `triage`,
which call `domain-modeling`, use this one.

Load the `dsm` skill first: the developers' glossary is a document of the space's document store, a
term is settled by the person through dsm's questions, and every write is a commit with the
trailer of the item that settled it. The format is dsm's FORMAT.md 2.13 (`dsm help documents`).

## The two glossaries

Every term lives in **one** glossary, its audience's; the other links it, never defines it twice.

| Glossary | Who reads it | Where | A term has |
|---|---|---|---|
| **consumers'** | the people who use what the project makes (anfs's users; an organisation's product users or tenants) | the user docs of the product's repo: `docs/concepts/glossary.md` (or the store's `glossary.consumers`); listed in `docs/README.md` so the ui's Help shows it | its definition, `- Avoid:`, `- See:` the page that explains it. No history, no item ids |
| **developers'** | the people who build or extend it, and agents working on it | `GLOSSARY.md` at the document store's root (`dsm doc create --kind glossary` makes it) | its definition, `- Avoid:`, `- Old names:`, `- Decided:` (an item id, `units/<unit>.md#d<n>`, an ADR), `- See:` |

Agents read both. For each new term, **ask which audience it is for** (a question, below) unless
it is plain: a word a person meets in the docs, a command's help or the ui is a consumers'; a
word of the internals, the format or the workflow is a developers'. A store with no user docs yet
keeps one glossary, `GLOSSARY.md`, and its consumers' terms move out when there are user docs. A
child space's store holds only the terms that differ from its organisation's (read up the tree).

Find them: `dsm store show` names the store (its root has `GLOSSARY.md`); the consumers' is in
a repository of the space's tree (`wsm repo list`, `anfs source ls`). Read both before you start.

## The shape

```md
### <term>

<What it is, in one or two sentences: never what it does in detail, never how it is built.>

- Avoid: <the words not to use for it>
- Old names: <what it was called>              (developers' only)
- Decided: anfs-l2q6l, units/catalog.md#d2     (developers' only)
- See: [Sources and the catalog](sources-and-the-catalog.md)
```

- **One word per concept**, opinionated; the others go under `Avoid`. A word avoided in one
  glossary is never a term in either.
- **Only the project's own words**, never general programming ones (a list, an HTTP request).
- **A glossary and nothing else**: no spec, no implementation, no scratch. The why stays in the
  decision `Decided` names. The known failure of glossaries is bloat: two sentences a term.
- A consumers' term is written in the consumers' voice: for a person with a goal, the tools
  introduced in plain words.
- Group terms under `## ` headings (a cluster), the order a reader learns them in.

## During the session

1. **Challenge against the glossaries.** A word used against its definition is called out at
   once: "The glossary defines *source* as one repository of an organisation; you seem to mean the
   catalog. Which is it?"
2. **Sharpen fuzzy language.** A vague or overloaded word gets one canonical term proposed: "You
   say *job*: the `agm job` workspace, or the dashboard's streaming call? Those are different."
3. **Discuss concrete scenarios.** Invent edge cases that force the boundary between two
   concepts: a source that two organisations share; a space inside another with its own store.
4. **Cross-reference with the code.** When the person says how something works, check the code
   and the docs; say where they disagree.
5. **Check the store before reopening a word** (ours, upstream lacks it): `dsm search <word>`,
   the decisions (`dsm document list --kind decision`, the units' D<n>; `dsm decision list`, the ADRs),
   `notes/old-names.md`. A term settled in an item or a unit's `D<n>` is cited, not argued again;
   name the item if the person wants to revisit it.
6. **Propose, the person settles.** An unreviewed, agent-written glossary is worse than none. Put
   each term to the person as a question beside the item that is settling it (`dsm ask <id>
   --from q.yml`: the term, its audience, its definition, what it avoids; a recommendation each,
   worded so "yes" takes it), or in the conversation when they are there. A round of many terms is
   the `grilling` skill's: use it for the interview (numbered questions, a recommended answer each,
   the frontier first), this skill for what each answer writes.
7. **Write it inline**, the moment it is settled, never batched: the term in its audience's
   glossary, and the commit of that file alone with the item's trailer:
   - developers': `git commit --only -m "glossary: <term>" --trailer "Dsm-Item: <id>" -- GLOSSARY.md`
     in the document store (`git add` it first when new);
   - consumers': in the product repo's branch (a guarded default branch: the `agm` skill), with
     the docs change that uses the word, in the same commit (kernel AGENTS.md's rule).
   A rename carries through: every open item, unit, standard, guide and docs page that uses the old
   word (`dsm validate`'s `vocabulary` rows list them), the old word into `Avoid` (and `Old names`
   for developers).
8. **Validate.** `dsm validate` after each write: `glossary` rows are the shape (a term twice, in
   both glossaries, more than two sentences, an avoided word that is a term, a `Decided` or `See`
   that does not resolve); `vocabulary` rows an avoided word in use (a store may make it `info`:
   an `ok` row, `dsm validate -a` lists them).

## Decisions

Most words need no decision record: `Decided` names the item where the person answered. A
decision that is hard to reverse, surprising without context and the result of a real
trade-off (all three) is a unit's `### D<n>.` or an ADR (`dsm doc create --kind adr`), and the
term's `Decided` names it. Fewer than all three: the item's log line is enough.

## Seeding an organisation's glossaries

At onboarding, or for a project with none: a `grilling` session over the words its docs, code
and items use most, the collisions (one word, two meanings) and the drift (two spellings), its
frontier a few terms a round; each settled term written as above. Start with the consumers' words
of its product, then the developers'. Do not rename files, keys or commands in the session: a
rename of code is an item of its own.
