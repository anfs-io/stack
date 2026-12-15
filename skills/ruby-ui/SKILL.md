---
name: ruby-ui
description: Build UI in Ruby with Phlex and ruby_ui (rubyui.com, shadcn-style Phlex components) on Tailwind CSS 4, with Stimulus and Turbo - in a Rails app (a CRM, an admin) or outside Rails (Roda + Phlex, as anfs-ui and its plugins). Use when writing or changing Phlex views or components, using a ruby_ui component (Button, Badge, Card, Table, DataTable, Dialog, Sheet, Tabs, Combobox, Form, Chart, ThemeToggle...), setting up or theming Tailwind 4 for ruby_ui, wiring a Stimulus controller or Turbo frame/stream, or adding charts, modals, dropdowns, inline editing, bulk selection, keyboard shortcuts or optimistic UI in a Hotwire app.
---

# ruby_ui with Phlex, Tailwind 4 and Hotwire

ruby_ui (1.6) is shadcn/ui for Phlex: components whose code you own, styled by Tailwind with
shadcn's semantic colour tokens, made interactive by small Stimulus controllers. For *what* to
build (questions, layout, states, review) load the `ux-design` skill beside this one; this skill
is *how* in this stack.

## Read first

- **What the app already has.** Its `Components::Base` or `Views::Base`, the components it
  wraps (a status badge, a page header), its Tailwind entry CSS and tokens, its Stimulus
  controllers. Reuse before adding; a second way to render a status is a bug.
- **The component's source**, in the app (`app/components/ruby_ui/<name>/`, Rails) or the gem
  (`gem contents ruby_ui | grep <name>`; `$(bundle show ruby_ui)/lib/ruby_ui/<name>/`): the
  docs site runs ahead of the gem (it lists components 1.6 does not have), and the `*_docs.rb`
  beside each component is the usage example for the installed version.
- **rubyui.com** for the API and examples: <https://rubyui.com/llms.txt> (a link map for agents),
  `llms-full.txt`, and an MCP server (`claude mcp add --transport http ruby-ui
  https://www.rubyui.com/mcp`) when installed.
- **Rails Designer's articles** (<https://railsdesigner.com/articles/>) before building any
  interactive piece by hand: dropdowns, modals and slide-overs, confirms, inline editing,
  optimistic UI, bulk selection, drag-sort, hotkeys, custom stream actions. references/hotwire.md
  says which article for which job; read the article, then write it in this app's style.
- **Rails UI charts** (<https://railsui.com/charts>) before a dashboard or chart: references/charts.md.

## The rules

1. **Call components through the Kit.** `include RubyUI` in the base view; then
   `Button(variant: :outline) { "Edit" }`, `Badge(variant: :success, size: :sm) { "won" }`.
   `render RubyUI::Badge.new(...)` works anywhere.
2. **Classes merge, yours win** (`tailwind_merge`): `Badge(class: "px-0")` replaces the padding,
   not the rest. Pass `class:` to adjust; do not copy the component to change one class.
3. **Colours by role** (`bg-background`, `text-foreground`, `text-muted-foreground`,
   `border-border`, `bg-primary`, `text-destructive`, `text-success`, `text-warning`), never raw
   hues in a view: the theme (and dark mode) is the CSS variables'.
4. **One status language**: a single method maps each domain status to a tone and the tone to a
   Badge variant (`success`, `warning`, `destructive`, `outline`/`secondary` for neutral), and
   every page calls it. anfs-ui's `Views::Components::Status` is the model.
5. **A component's JS works only when its Stimulus controller is registered** as
   `ruby-ui--<name>`. Rails' generator does that; outside Rails copy it (references/setup.md).
   A component without its controller renders, and its `data-action`s silently do nothing.
6. **Tailwind must see every class**: its `@source` lines cover your views, the components
   (the gem's directory when they are not copied into the app) and anything else that writes
   classes (plugins, helpers). A class built by string interpolation (`"text-#{tone}-600"`) is
   never generated: write the full names in a hash.
7. **Server first (Hotwire).** A link or form, then a Turbo Frame, then a Turbo Stream, then
   Stimulus for what only the browser can do; the URL carries the state (filters, sort, tab).
   Native HTML before JS: `<dialog>`, `popover`, `<details>`, `datalist`.

## Choosing a component

| Need | Use | Note |
| --- | --- | --- |
| Status, tag, count | `Badge` | One variant per tone (rule 4) |
| Primary / secondary / danger action | `Button` (`:primary`, `:outline`/`:secondary`/`:ghost`, `:destructive`) | One primary per view; `Link` for navigation styled as text |
| Group of content, stat tile | `Card` (`CardHeader`, `CardTitle`, `CardDescription`, `CardContent`, `CardFooter`) | Not for every block: spacing groups too |
| Empty state | `Empty` (`EmptyMedia`, `EmptyTitle`, `EmptyDescription`, `EmptyContent`) | Say what to do next, with the action |
| Loading placeholder | `Skeleton` | In the content's shape |
| Inline message, failure | `Alert` (`:destructive`, `:warning`, `:success`) | Toast for transient success only |
| List of records | `Table` (plain) or `DataTable` (search, sort, pagination, selection, server-driven) | DataTable's gaps: references/components.md |
| Record editing aside the list | `Sheet` | Full screen on phones |
| Confirm the irreversible | `AlertDialog` | Name the thing and the consequence |
| Modal form | `Dialog` | Or a Turbo-frame `<dialog>` (references/hotwire.md) |
| Menu of actions | `DropdownMenu`, `ContextMenu` | |
| Pick one of many, searchable | `Combobox` | `NativeSelect` for a short list, `Select` styled |
| Sections of one record | `Tabs` | Put the tab in the URL when it is shareable |
| Form fields | `Form`, `FormField`, `FormFieldLabel`, `FormFieldHint`, `FormFieldError`, `Input`, `Textarea`, `Checkbox`, `RadioButton`, `Switch`, `DatePicker`, `MaskedInput` | Labels above, error under |
| Keyboard hint | `ShortcutKey` | |
| Command palette | `Command` | Needs fuse.js |
| Charts | `Chart` (Chart.js) | references/charts.md |
| Dark/light switch | `ThemeToggle` | `.dark` on `<html>`, set before paint |
| App navigation | `Sidebar`, `Breadcrumb`, `Pagination` | |

references/components.md has the full list with each one's Stimulus controller and JS
dependency, and the known gaps of 1.6.

## References

- references/setup.md: Rails install; outside Rails (Roda + Phlex, anfs-ui); Tailwind 4 theme and
  tokens, dark mode, the cascade with existing CSS; copying controllers; what anfs-ui learned
- references/components.md: every component, its controller and JS package, usage notes, the
  1.6 gaps and workarounds
- references/hotwire.md: Stimulus and Turbo patterns, and the Rails Designer articles to read for
  each job
- references/charts.md: ruby_ui's Chart, Rails UI's charts gem, chart design rules
