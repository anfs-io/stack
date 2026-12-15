# Review checklist

Run it on every screen you finish, from screenshots (references/critique.md) and the code. Fix
what fails; list what you leave, with why. If the `web-design-guidelines` skill is installed
(Vercel's rules, `file:line` findings), run it over the changed views too: it catches the
code-level details this list does not.

## First look (the two-second test)

- [ ] The screen's purpose is clear without reading: title, the main content, the primary action.
- [ ] One primary action stands out; nothing else competes with it.
- [ ] Squint (or blur the screenshot): the hierarchy you intended is what you see.
- [ ] It looks like the rest of the app: same shell, header, spacing, components.

## Structure and content

- [ ] The most frequent task takes the fewest clicks or keys.
- [ ] Related things are grouped by spacing; unrelated things are apart. Few borders.
- [ ] Labels only where the value is not self-evident; the domain's words, the same everywhere.
- [ ] Buttons say what they do; results echo the verb.
- [ ] Numbers right-aligned, `tabular-nums`; dates in one format; long text truncated with access to the whole.

## Tokens

- [ ] Spacing only from the scale; no arbitrary values.
- [ ] 4-6 type sizes in use, two weights.
- [ ] Colours by role (`text-muted-foreground`, `bg-primary`), no raw hues in views.
- [ ] Every status through the one status-to-tone mapping; colour never the only cue.

## States

- [ ] Empty (first use), empty (filtered), loading (skeleton or busy), error (page and field),
      partial, many (pagination, counts), no permission: each designed, each seen once.
- [ ] Every action gives feedback within 100 ms and confirms its result.
- [ ] Destructive actions: undo, or a confirmation naming the thing and the consequence.
- [ ] A failed submit keeps what was typed and focuses the first error.

## Keyboard and accessibility (WCAG 2.2 AA)

- [ ] Tab through the page: order follows the layout, focus always visible, nothing unreachable, no trap.
- [ ] Every control is a real element with an accessible name (labels; `aria-label` on icon buttons).
- [ ] Dialogs and menus: Escape closes, focus moves in and returns.
- [ ] Text contrast 4.5:1 (large text and UI parts 3:1); check the muted grays and the badges, in light and dark.
- [ ] Zoom to 200%: nothing overlaps or is cut off.
- [ ] Shortcuts (if any) do not fire while typing, and are discoverable (tooltip, `?`).
- [ ] `prefers-reduced-motion` respected.

## Responsive and themes

- [ ] 375px: one column, no horizontal scroll (but a table may scroll inside itself), targets 44px, primary action in reach.
- [ ] 768px and 1280px+: the layout uses the width sensibly (no 2000px-wide lines of text).
- [ ] Dark mode: every surface, border, badge and chart readable.

## Generated-UI tells (remove them)

- [ ] Identical rounded cards with soft shadows for everything; gradients as decoration.
- [ ] ALL-CAPS eyebrow labels, numbered markers on non-sequences, "→" on every button.
- [ ] Hover animations on every card; entrance animations on every section.
- [ ] Placeholder copy ("Lorem", "Item 1") or marketing tone in a work tool.

## Severity (for the report)

- **P0** blocks the task or excludes people (unreachable by keyboard, unreadable contrast, data loss).
- **P1** slows or confuses the main task (hierarchy wrong, missing state, unclear error).
- **P2** inconsistency or polish (spacing off-scale, a stray colour).
- **P3** nice to have.
