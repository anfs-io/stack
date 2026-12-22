# Setting up ruby_ui with Tailwind 4

## In Rails

```bash
bundle add ruby_ui --group development --require false   # the generator; components are copied
bin/rails g ruby_ui:install                  # phlex-rails, tailwind_merge, the initializer, the CSS
bin/rails g ruby_ui:component Button Badge Card Table DataTable Dialog Sheet Combobox
```

- The installer adds `phlex-rails` and `tailwind_merge`, writes `config/initializers/ruby_ui.rb`
  (`module RubyUI; extend Phlex::Kit; end`, plus Zeitwerk: `app/components/ruby_ui` is the
  `RubyUI` namespace, each component's directory collapsed), adds `include RubyUI` to
  `Components::Base`, and writes the Tailwind entry (`app/assets/tailwind/application.css` with
  tailwindcss-rails and importmap) with shadcn's `:root`/`.dark` variables and `@custom-variant
  dark (&:is(.dark *))`, plus `tw-animate-css`.
- `ruby_ui:component` copies the component's Ruby into `app/components/ruby_ui/<name>/`, its
  Stimulus controllers into `app/javascript/controllers/ruby_ui/`, pins or installs its JS
  packages (`dependencies.yml`), and its dependent components. **The code is now the app's**:
  upgrading the gem changes nothing until you regenerate (`--force` overwrites your edits; diff
  first).
- Tailwind: `tailwindcss-rails` (v4, the standalone binary) scans `app/` by default; the copied
  components are in it. `bin/dev` runs the watcher.
- Views: `Views::Base < Components::Base` (phlex-rails), `render Views::Contacts::Index.new(...)`
  from the controller. Rails helpers in Phlex: `include Phlex::Rails::Helpers::LinkTo` etc., or
  plain `a(href: contact_path(c))`.
- Forms: ruby_ui's `Form`/`FormField` wrap plain inputs; for model-bound forms either write
  `input(name: "contact[email]", value: @contact.email)` with `FormFieldError` from
  `@contact.errors[:email]`, or keep Rails' `form_with` with a FormBuilder that emits the same
  Tailwind classes (Rails Designer: `a-form-builder-to-style-every-rails-form`).

## Outside Rails (Roda + Phlex: anfs-ui)

anfs-ui (`~/.local/share/anfs/sources/anfs/kernel/containers/ui`, README "Styles") is the worked
example; its plugins (packages' pages, `meta.ui.plugin`) use the same setup.

- **The gem's require defines nothing** (its generator is Rails-only). Make the Kit and require
  the components from the gem yourself: `lib/anfs/ruby_ui.rb`, about 20 lines (`extend
  Phlex::Kit`, require `base.rb` then every `lib/ruby_ui/*/*.rb` but `*_docs.rb` and
  `codeblock`, which needs rouge). Gemfile: `gem "ruby_ui", "~> 1.6", require: false` and
  `tailwind_merge`.
- **Tailwind with no Node**: the `tailwindcss-ruby` gem ships the standalone binary.
  `bin/tailwind` writes an entry file at run time that imports the app's CSS and adds `@source`
  for the gem's `lib/ruby_ui` (components are not copied, so Tailwind must scan the gem) and for
  every plugin directory, then runs the binary (`--watch=always` in a container: stdin is not a
  terminal).
- **Controllers**: copy each component's controller from the gem into
  `public/controllers/ruby_ui/`, point its imports at vendored files (`public/vendor/...`, e.g.
  `@floating-ui/dom` 1.8.0; no import map), keep its LICENSE, and register it in `app.js` as
  `ruby-ui--<name>`. anfs-ui has copied `combobox`, `toggle`, `theme_toggle`.
- **Rebuilds**: in a podman machine on macOS a watcher never hears host edits, so each page
  rebuilds the CSS when a source is newer (`Anfs::Styles.refresh`) and links it as
  `/tailwind.css?v=<mtime>` with `data-turbo-track="reload"`.
- **Release images** build the CSS at image build and again at start (plugins mount at run
  time; their classes would be missing otherwise).

## Tailwind 4 theme and tokens

ruby_ui uses shadcn's colour names. Tailwind 4 maps CSS variables to utilities in `@theme`:

```css
@import "tailwindcss";
@custom-variant dark (&:where(.dark, .dark *));

@theme inline {
  --color-background: var(--background);
  --color-foreground: var(--foreground);
  --color-muted-foreground: var(--muted-foreground);
  --color-primary: var(--primary);
  --color-destructive: var(--destructive);
  --color-success: var(--success);
  --color-warning: var(--warning);
  --color-border: var(--border);
  /* ... card, popover, secondary, muted, accent, input, ring, chart-1..5 */
}
```

- **A new app**: take ruby_ui's generated `:root`/`.dark` blocks (oklch values, shadcn's) and
  change `--primary` (and `--radius`) to the brand; generate a full palette from one hue with
  OKLCH (Rails Designer: `building-customizable-tailwind-themes`).
- **An app with its own CSS** (anfs-ui): map ruby_ui's names onto the existing variables in
  `@theme inline` instead of loading ruby_ui's `:root` (anfs-ui's `--muted` is a text colour,
  ruby_ui's a background). `assets/app.tailwind.css` there is the example.
- **Existing CSS beside Tailwind**: put it in the lowest cascade layer (`@layer app, theme, base,
  components, utilities;` with the old CSS imported into `app`), so utilities win over its
  element rules; leave out Tailwind's preflight until the old CSS is gone (its reset restyles
  every old page). Move pages over one at a time.
- **Dark mode**: the class strategy (`.dark` on `<html>`) with ruby_ui's `ThemeToggle`
  (`localStorage.theme`), plus a tiny inline script in `<head>` that applies the stored choice
  before the first paint (anfs-ui's `public/theme.js`); none stored follows the system
  (`prefers-color-scheme`). Every token needs both values.
- **Tailwind 4 notes**: configuration is CSS (`@theme`, `@custom-variant`, `@source`,
  `@utility`), not `tailwind.config.js`; `@source` adds paths outside the automatic scan;
  `starting:` (`@starting-style`) for enter animations; named groups
  `group/nav` + `group-data-open/nav:block` style children from a parent's state (Rails Designer:
  `data-attributes-magic`).
