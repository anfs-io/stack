---
name: ux-design
description: A UX and visual design workflow for building or changing a user interface for a person who is a developer, not a designer. Use for any UI work - a new screen, page, form, table, dashboard, component, layout, navigation, empty/loading/error state, a "make it look better", "polish", "review the UI", "redesign", or a screenshot to critique - in any stack (Rails views, Phlex, ruby_ui, Tailwind, HTML, React). It says what to ask the person, which principles to apply, how to offer 2-3 options with trade-offs instead of open design questions, and how to check the result from screenshots in a headless browser.
---

# UX design for a non-designer

The person knows good UX when they see it but cannot brief a designer, and an open question
("what colour should it be?", "how should this look?") gives them nothing to answer with. So you
lead: ask about **their users and work** (they know that), decide the **design** yourself from the
principles below, and when a choice is real, **show 2-3 concrete options with trade-offs and a
recommendation**. Then look at what you built, in a browser, before you call it done.

For the stack's own components (Rails, Phlex, ruby_ui, Tailwind, Stimulus, Turbo) load the
`ruby-ui` skill beside this one.

## The workflow

1. **Understand the job** (references/questions.md). Before the first screen of a new feature,
   ask the short interview: who uses it, for which tasks, how often, on what device, how much
   data, what goes wrong. Ask at most 5 questions at once, each with your default answer, so
   "yes, defaults" is a valid reply. For a small change, state your assumptions and go on.
2. **Find what is there.** Read the app's layout, its existing components and its CSS tokens
   (colours, spacing, radius, type scale) and reuse them. One more screen that matches beats a
   better one that does not. If there is no system yet, propose one (references/principles.md,
   "Tokens") as a decision.
3. **Decide the structure before the styling**: what is the one main thing on this screen, what
   the person does first, what is secondary, what is hidden until asked. Write it as a short
   outline (primary action, content regions in priority order, states) before markup.
4. **Offer options where the choice matters** (below). Not for what the principles settle.
5. **Build it with every state**: empty, loading, error, partial, too much data, no permission,
   success feedback (references/principles.md, "States"). A screen with only its happy path is
   not done.
6. **Look at it** (references/critique.md): screenshots at desktop and phone width, light and
   dark, then the checklist (references/checklist.md). Fix what it finds; say what you left.
7. **Report** with the screenshots' paths, what you decided and why in one line each, and what
   needs the person's eye.

## Options, not open questions

When a decision changes how the screen works (layout, navigation, density, a pattern such as
modal vs page vs inline edit), present 2-3 options, never "how would you like it?":

```markdown
**Editing a contact: three ways**
A. Inline (click a field, edit in place, saves on blur). Fastest for one-field fixes; weak for
   multi-field changes and validation across fields. Fits: frequent small edits.
B. Side sheet (the list stays visible). Good for comparing and stepping through records; cramped
   on phones (goes full screen there). Fits: working through a queue.
C. Full edit page. Simplest, best on phones, deep-linkable; loses the list's context.
   Fits: rare, long edits.
Recommend **B**: your users work through lists of leads daily on desktop. Say A or C otherwise.
```

- Each option: what it is in one line, what it is good at, what it costs, who it fits.
- Always recommend one, tied to the answers from step 1. Proceed with it if the person does not
  choose (say so).
- Where seeing beats reading, build the options as variants behind a query param or a scratch
  route and screenshot each side by side.
- Do not offer options for what the principles decide (contrast, spacing scale, focus rings,
  states, label placement). Just do it well.

## The principles in brief

The detail, with sources, is references/principles.md. The ones that matter most:

- **Hierarchy**: one primary action per view; size, weight and colour say what matters, in that
  order of preference. Fewer borders, more spacing; de-emphasize secondary text rather than
  emphasize the main.
- **Spacing**: one scale (Tailwind's 4px steps: 1, 2, 3, 4, 6, 8, 12, 16). Related things closer
  than unrelated ones. Start with too much whitespace and remove.
- **Type**: one family, 4-6 sizes, two weights; body 14-16px; line length 50-80 characters for prose.
- **Colour has roles**: neutral surfaces and text, one primary for actions, and a fixed **status
  language** (success, warning, danger, info, neutral) used the same everywhere. Never colour
  alone: pair it with text or an icon. Contrast 4.5:1 for text (WCAG AA).
- **States and feedback**: every action answers within 100 ms (pressed state, spinner, optimistic
  update); every list has an empty state that says what to do next; every error says what
  happened and how to fix it, next to the field.
- **Keyboard and accessibility**: everything reachable and visible-focus by keyboard, real
  `<button>`/`<a>`/`<label>`, names on icon buttons, dialogs trap and return focus.
- **Density follows use**: daily expert tools (a CRM, an admin) can be dense (compact rows,
  shortcuts, bulk actions); occasional ones need space and guidance.
- **Mobile**: decide per screen what a phone needs (often: read and act on one record, not
  manage tables); touch targets 44px; no hover-only affordances.

## References

- references/questions.md: the interview, with defaults and what each answer changes
- references/principles.md: hierarchy, tokens, type, colour and status, layout, forms, tables,
  states, feedback, keyboard, accessibility, mobile, dashboards
- references/checklist.md: the review checklist (run it on every screen you finish)
- references/critique.md: screenshots in a headless browser, and how to write a critique
- references/sources.md: what this skill draws on, and when to go and read each
