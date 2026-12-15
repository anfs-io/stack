# Principles

What to apply without asking. Each section ends with where it comes from (references/sources.md
has the links). Tailwind class names are given where they make a rule concrete.

## Hierarchy

- **One primary action per view** (a solid button); secondary actions outline or ghost; rare or
  destructive ones in a menu or at the end. Two solid buttons side by side means no decision was
  made.
- **Emphasize by de-emphasizing**: make secondary text muted (`text-muted-foreground`) and
  smaller rather than making the main text bigger and bolder.
- **Size, weight, colour, position**, in that order. Labels are often unnecessary: `jane@acme.com`
  needs no "Email:" in a contact header.
- **Group, then separate with space**, not lines: a border is the last resort; a background
  shade or spacing usually does it.
- **Scan paths**: lists and tables are scanned down the left edge; put the identifying column
  first and the status near it. Numbers right-aligned, in tabular figures (`tabular-nums`).
- *Refactoring UI; Laws of UX (Von Restorff, proximity); NN/g heuristic 8 (minimalist design).*

## Tokens: one system

If the app has tokens, use them. If not, propose these as one decision:

- **Spacing**: Tailwind's scale only (4px steps): `1 2 3 4 6 8 12 16`. Inside a control 2-3, between
  related fields 4, between groups 6-8, between sections 12-16. No arbitrary values (`mt-[13px]`).
- **Type scale**: `text-xs` (meta), `text-sm` (dense UI, tables), `text-base` (body), `text-lg`,
  `text-xl`/`2xl` (page title). Weights `font-normal` and `font-medium`/`semibold`; bold rarely.
- **Radius**: one value for controls and cards (`rounded-md`), `rounded-full` for pills/avatars.
- **Shadow**: almost none in an app; one for overlays (menus, dialogs).
- **Colour**: semantic names, not hues (`bg-background`, `text-foreground`, `text-muted-foreground`,
  `border-border`, `bg-primary`, `text-destructive`): shadcn's and ruby_ui's roles. A raw
  `text-red-500` in a view is a bug in waiting (dark mode, rebrand).

*Refactoring UI ("Establish a spacing and sizing system"); shadcn/ui theming.*

## Typography

- One family (the system stack or Inter); a monospace for ids, code and hashes.
- Body 14px (`text-sm`) for dense app UI, 16px for reading. Line height 1.4-1.6 for text, tighter
  for headings.
- Prose 50-80 characters per line (`max-w-prose`); tables and forms may be wider.
- Sentence case for labels, buttons and headings. Buttons say the verb: "Save contact", not "OK".
- Truncate with a tooltip or title only where the full value is one click away.

## Colour roles and the status language

- **Neutral** for almost everything: surface, text, muted text, borders. **Primary** for the main
  action and the selected state. **Accent** sparingly.
- **One status language, used everywhere** (badges, dots, row tints, toasts, charts):

  | Tone | Means | Colour | Use for |
  | --- | --- | --- | --- |
  | success | done, healthy, won | green | completed, active, paid |
  | warning | needs attention soon | amber | due soon, partial, degraded |
  | danger | failed, blocked, overdue, destructive | red | error, overdue, lost, delete |
  | info | in progress, neutral news | blue | running, new, scheduled |
  | neutral | inactive, unknown, draft | gray | draft, archived, none |

  Map each domain status to a tone **once** (a single function or hash), and render every status
  through it (in ruby_ui: one `Badge` variant per tone). A status that changes colour between
  pages teaches the person nothing.
- **Never colour alone** (WCAG 1.4.1): the badge has its word, the dot a label or tooltip, the
  chart a legend or direct labels.
- **Contrast**: text 4.5:1, large text and UI parts (borders of inputs, icons) 3:1 (WCAG 2.2 AA).
  Muted grays fail most often; check them.
- **Dark mode**: design with semantic tokens and it comes free; check both. Status colours need
  a lighter shade on dark backgrounds.
- *WCAG 2.2 (1.4.1, 1.4.3, 1.4.11); GitHub Primer's colour roles; GOV.UK tag component.*

## Layout

- **App shell**: a nav (top bar or sidebar), a page header (title, key metadata, primary action
  on the right), content. The same on every page; the person learns it once.
- **Width**: content has a max width for reading and forms (`max-w-3xl`), lists and dashboards
  may use the full width.
- **Alignment**: one left edge per region; labels and inputs aligned; numbers right.
- **List and detail**: a list, a record page or side sheet, and back keeps the list's filters
  and scroll (URL holds the filter state).
- **Progressive disclosure**: show what most people need; put the rest behind "Show more",
  a tab, or a details page. Advanced options collapsed.
- *NN/g (progressive disclosure, F-pattern); Laws of UX (Hick's law).*

## Forms

- Labels above inputs, always visible (no placeholder-as-label). Help text under the label;
  error text under the input, in danger colour with an icon, saying how to fix it.
- One column; group related fields under headings; mark the optional ones, not the required ones,
  when most are required.
- Sensible defaults, the right input type (`email`, `tel`, `date`, `inputmode="numeric"`),
  autocomplete attributes.
- Validate on submit and on blur, not on every keystroke; keep what the person typed on error.
- The submit button names the action and shows it is working (disabled plus spinner) and the
  result (redirect with a flash, or inline "Saved").
- *GOV.UK Design System (question pages, error messages); NN/g form guidelines.*

## Tables and lists

- The identifying column first, a status badge near it, then the columns used to decide; less
  than ~7 visible columns, the rest in a column picker or the detail.
- Sort on the columns people sort by; the active sort shown. Filters above the table, and the
  URL carries them (shareable, back button works).
- Row click opens the record; row actions on the right (a menu for more than two).
- Bulk actions appear when rows are selected, with the count.
- Density: `py-2` rows for daily tools, more for occasional ones. Sticky header for long tables.
- Empty: "No contacts yet" plus the action to add one; filtered empty: "No contacts match" plus
  "Clear filters".
- On a phone, a table becomes a list of cards with the 2-3 fields that matter.

## States (every screen has them)

| State | Show |
| --- | --- |
| **Empty, first use** | What this is for, one sentence, and the primary action. An illustration is optional |
| **Empty, filtered** | That the filter hides everything, and how to clear it |
| **Loading** | Skeletons in the shape of the content for > 300 ms; a spinner inside a button for an action. Never a blank page |
| **Error, page** | What failed in plain words, what to do (retry, go back), and nothing technical up front (details collapsed) |
| **Error, field** | Next to the field, saying how to fix it |
| **Partial** | What loaded, and a marked part that did not, with retry |
| **Too much** | Pagination or "load more", search, and counts ("1-50 of 3,204") |
| **No permission** | Why, and who to ask; do not just hide what they expect to see |
| **Offline / stale** | When the data is old (a timestamp), and that it is refreshing |

*NN/g heuristics 1 (visibility of system status) and 9 (help users recover from errors).*

## Feedback and timing

- Under 100 ms feels instant: a pressed state, an optimistic update. 1 s keeps the flow: a
  spinner. Over 10 s needs progress and a way to leave.
- Every action confirms its result where the person is looking: the row updates, a toast for
  what happened elsewhere ("Contact archived. Undo").
- **Undo over confirm** for recoverable actions; a confirmation dialog only for the irreversible,
  naming the thing ("Delete Acme Ltd and its 12 deals?") with a danger button that says the verb.
- Toasts for success, not for errors that need action (those stay on the page).
- *Doherty threshold (Laws of UX); NN/g response times.*

## Keyboard and accessibility

- Every interactive thing is a real `<button>`, `<a href>`, `<input>` with a `<label>`, reachable
  by Tab in visual order, with a visible focus ring (`focus-visible:ring-2`).
- Icon-only buttons have `aria-label` (and a tooltip). Images have `alt`.
- Dialogs: focus moves in, is trapped, Escape closes, focus returns to what opened it. Prefer the
  native `<dialog>` and `popover`.
- Shortcuts for daily tools: `/` search, `j`/`k` move, `Enter` open, `Esc` close, `?` lists them,
  `⌘K` command palette. Show them in tooltips and menus (`<kbd>`). Never steal typing in inputs.
- Headings in order (`h1` once), landmarks (`header`, `nav`, `main`), `lang` on `<html>`.
- Motion: respect `prefers-reduced-motion`; nothing essential is only animated.
- Target size 24px minimum (WCAG 2.2 2.5.8), 44px on touch.
- *WCAG 2.2 AA quick reference; WAI-ARIA Authoring Practices (dialog, menu, combobox, tabs).*

## Words

Copy is design. Adapted from Anthropic's `frontend-design` skill (Apache-2.0) and the GOV.UK
style guide:

- Name things by what the person knows, not how the system is built: "notifications", not
  "webhook config"; the domain's words (lead, deal, contact), the same word everywhere.
- A button says what happens ("Save contact", "Send invoice"), and the result echoes it: the
  "Archive" button's toast says "Archived". Sentence case, no filler, no "→" on every button.
- Errors say what happened and how to fix it, plainly, without apologizing or blaming
  ("Enter a date after the start date", not "Invalid input"). An empty screen is an invitation
  to act.
- No labels for what is self-evident, no ALL-CAPS eyebrows over every heading, no numbered
  markers unless the content is a sequence: generated UI's usual tells.

## Mobile

- Decide what the phone is for (often: look up, read, one quick action) and design that, rather
  than squeezing the desktop screen.
- One column; primary action reachable by thumb (bottom or sticky); tables become card lists;
  side sheets become full-screen.
- Touch targets 44px, no hover-only reveals (row actions visible or in a menu), inputs at 16px so
  iOS does not zoom.
- Test at 375px wide.

## Dashboards

- Answer "what needs my attention?" first: counts that are actionable (overdue: 4, linked to the
  filtered list), not vanity totals.
- A stat card: the number, its label, the change and over what period, and a link.
- Charts: the simplest form that answers the question (a bar over a pie, a line for time);
  direct labels over legends; the status colours mean status only. (The `dataviz` skill, if
  installed, has the detail.)
- Every number is a door: click through to the rows behind it.
