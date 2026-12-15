# frozen_string_literal: true

module Views
  # The Items plugin's pages (plugin.rb): Page is the frame (project, tabs, keys, the menus that
  # write), List, Board, Item and Waiting what goes in it. Rows and cards are data-keys-row (J/K,
  # Enter: the ui's keys controller); public/items_controller.js keeps the selection for S, P, ⌘K,
  # ⌘. and ⌘⇧., public/palette_controller.js is ⌘K. List and Board have the filter bar (FilterBar,
  # lib/filters.rb; public/filters_controller.js): the page is one Turbo frame, which the bar's form
  # and links reload, advancing the address bar, so the URL is always the view.
  module Items
    STATE_TONES = { "ready" => "good", "draft" => "mute", "done" => "mute", "dropped" => "mute" }.freeze
    PROGRESS_TONES = { "active" => "warn", "merged" => "good" }.freeze

    # Badges, links and the like every page uses
    module Parts
      # A status: the ui's Badge (ruby_ui's, its colour the tone's), as on every page of the ui
      def badge(text, tone = "mute", title: nil) = render(Views::Badge.new(text, tone:, title:))

      # What kind of item: a word, not a status
      def kind(item) = span(class: "items-kind text-muted-foreground") { item["kind"].to_s }

      def state_badge(item) = badge(item["state"], STATE_TONES.fetch(item["state"].to_s, "mute"))

      def progress_badge(item)
        badge(item["progress"], PROGRESS_TONES.fetch(item["progress"], "mute")) if item["progress"]
      end

      def priority(item)
        item["priority"].nil? ? span(class: "muted") { "–" } : span(class: "prio") { "P#{item["priority"]}" }
      end

      def needs_badge(item) = (badge("needs you", "warn", title: item["needs_line"]) if item["needs"] == "person")

      def item_link(id) = a(href: "/items/#{id}") { id }

      # What the keys need of a row or card: where Enter goes, its id and branch (⌘. and ⌘⇧.)
      def row_data(item)
        { keys_row: "", href: "/items/#{item["id"]}", id: item["id"], branch: ChorusUi.branch(item),
          action: "click->items--items#pick" }
      end

      def failure(result)
        render RubyUI::Alert.new(variant: :destructive, class: "failure") do
          render RubyUI::AlertTitle.new(class: "mb-1 font-semibold") { "chorus did not answer" }
          render RubyUI::AlertDescription.new do
            pre(class: "m-0 whitespace-pre-wrap") { result.error.to_s }
            if result.needs_terminal?
              pre(class: "m-0 whitespace-pre-wrap") { "Run this in a terminal: #{Array(result.command).join(" ")}" }
            end
          end
        end
      end
    end

    # The frame: which project (and the setting to change it), the tabs, the keys, the menus. A
    # write is a form posted to /items/action (the ui's action path: a job, in Activity).
    class Page < Phlex::HTML
      include Parts

      register_element :turbo_frame

      TABS = [["List", "/items"], ["Board", "/items/board"], ["Waiting on you", "/items/waiting"]].freeze
      FILTERED = ["/items", "/items/board"].freeze
      HERE = { "List" => "/items", "Board" => "/items/board", "Waiting" => "/items/waiting" }.freeze

      # bar: the filter bar (List and Board), nil elsewhere
      def initialize(project:, projects:, failed:, view:, bar: nil)
        @project = project
        @projects = projects
        @failed = failed
        @view = view
        @bar = bar
        @filters = bar&.filters
      end

      def view_template
        section(id: "items", data: { controller: "items--items", items__items_repo_value: @project&.repo }) do
          # The bar's form and links reload this frame (data-turbo-frame); everything else leaves it
          turbo_frame(id: FilterBar::FRAME, target: "_top") do
            header(class: "page-head items-head") do
              h1 { "Items" }
              project_setting
              tabs
            end
            render Views::PluginFlash.new
            next no_project unless @project

            toolbar
            render @bar if @bar
            render @view
            menus
          end
        end
      end

      private

      # List and Board keep the filters between them
      def tab(href) = @filters && FILTERED.include?(href) ? @filters.href(href) : href

      # The views as ruby_ui's tabs' look (links: each is a page), the current one raised
      def tabs
        here = HERE[@view.class.name.split("::").last]
        nav(class: "items-tabs inline-flex h-9 items-center rounded-lg bg-muted p-1 text-muted-foreground") do
          TABS.each do |label, href|
            a(href: tab(href), aria_current: ("page" if href == here),
              class: "inline-flex h-7 items-center rounded-md px-3 text-sm font-medium hover:text-foreground " \
                     "hover:no-underline aria-[current=page]:bg-background aria-[current=page]:text-foreground " \
                     "aria-[current=page]:shadow-sm") { label }
          end
        end
      end

      # Which project, said; another is a GET that sets the cookie
      def project_setting
        form(method: "get", action: "/items/project", class: "items-project") do
          label do
            span(class: "muted") { "Project" }
            render RubyUI::NativeSelect.new(name: "repo", class: "h-8 bg-background",
                                            data: { action: "change->items--items#project" }) do
              @projects.each do |project|
                option(value: project.repo, selected: project == @project) { "#{project.name} (#{project.repo})" }
              end
            end
          end
          noscript { button(type: "submit") { "Use" } }
        end
      end

      def no_project
        return failure(@failed) if @failed

        p(class: "muted") do
          plain "No chorus project whose source wsm knows. "
          code { "chorus project list" }
          plain " lists the projects; "
          code { "wsm repo list" }
          plain " the repositories (the source must be one)."
        end
      end

      # The keys, as buttons: the ui's keys controller clicks them (data-key), ? lists them
      def toolbar
        div(class: "items-toolbar") do
          span(class: "muted", data: { items__items_target: "label" }) { "Select an item (J/K)" }
          key_button("s", "Set state", "S", popovertarget: "items-state")
          key_button("p", "Set priority", "P", popovertarget: "items-priority")
          key_button("mod+k", "Commands", "⌘K", popovertarget: "items-palette",
                                                data: { action: "items--palette#open" })
          key_button("mod+.", "Copy the id", "⌘.", data: { action: "items--items#copyId" })
          key_button("mod+shift+.", "Copy the branch name", "⌘⇧.", data: { action: "items--items#copyBranch" })
        end
      end

      def key_button(key, label, kbd_text, data: {}, **)
        render RubyUI::Button.new(variant: :ghost, size: :sm, class: "key-button h-7 gap-1.5 px-2 font-normal",
                                  data: { key:, key_label: label, **data }, **) do
          render(RubyUI::ShortcutKey.new) { kbd_text }
          plain label
        end
      end

      def menus
        menu("items-state", "Set state", "state", ChorusUi::STATES) { "chorus state <id> #{it}" }
        menu("items-priority", "Set priority", "priority", ChorusUi::PRIORITIES) { "chorus set <id> priority #{it}" }
        palette
      end

      # A popover with one form: each button a value of field; the subject is the selection's
      def menu(id, title, field, values)
        div(id:, popover: true, class: "help-pop items-menu", role: "dialog", aria_label: title) do
          strong { title }
          form(id: "#{id}-form", method: "post", action: "/items/action") do
            input(type: "hidden", name: "verb", value: field)
            input(type: "hidden", name: "repo", value: @project.repo)
            input(type: "hidden", name: "subject", value: "", data: { items__items_target: "subject" })
            values.each do |value|
              render RubyUI::Button.new(type: :submit, variant: :outline, size: :sm, name: field, value:,
                                        disabled: true, title: yield(value), data: { items__items_target: "write" }) do
                value
              end
            end
          end
        end
      end

      # ⌘K: every verb for the selection, filtered as typed; Enter runs the first
      def palette
        div(id: "items-palette", popover: true, class: "help-pop items-palette", role: "dialog",
            aria_label: "Commands", data: { controller: "items--palette" }) do
          input(type: "text", placeholder: "Type a command…", autocomplete: "off",
                data: { items__palette_target: "input", action: "input->items--palette#filter " \
                                                                "keydown.enter->items--palette#run" })
          ul do
            ChorusUi::STATES.each { write("State: #{it}", "items-state-form", "state", it) }
            ChorusUi::PRIORITIES.each { write("Priority: #{it}", "items-priority-form", "priority", it) }
            command("Copy the id", type: "button", data: { action: "items--items#copyId" })
            command("Copy the branch name", type: "button", data: { action: "items--items#copyBranch" })
            command("Open", type: "button", data: { action: "items--items#open" })
            TABS.each do |label, href|
              li { a(href: tab(href), data: { items__palette_target: "command" }) { "Go to #{label}" } }
            end
          end
        end
      end

      # A write: a button of the S or P menu's form (its form attribute), enabled with a selection
      def write(label, form, name, value)
        command(label, form:, name:, value:, disabled: true, data: { items__items_target: "write" })
      end

      def command(label, type: "submit", data: {}, **)
        li do
          button(type:, data: { items__palette_target: "command", **data }, **) { label }
        end
      end
    end

    # The bar (Page), on ruby_ui's components (core/ui's Tailwind): chips (Badge) for the filters in
    # use, each removed by its ×, is / is not toggled by its word, its values found in the menu by a
    # click; Add filter (F), a Combobox of every declared filter's choices (from the items, with how
    # many each would show), searched as typed, ↑↓ and Enter; the search over id and title (/); the
    # count, Clear, and on the list Group by. A GET form: without JS the Apply button sends it; with
    # JS (filters_controller.js) a change sends it, the search after a pause, and Apply goes.
    class FilterBar < Phlex::HTML
      include Parts
      include RubyUI

      FRAME = "items-page"
      LINK = { turbo_frame: FRAME, turbo_action: "advance" }.freeze
      CHIP_PART = "px-2 py-0.5 border-l border-border text-muted-foreground hover:bg-accent hover:text-foreground " \
                  "hover:no-underline"

      attr_reader :filters

      def initialize(filters:, path:)
        @filters = filters
        @path = path
      end

      def view_template
        form(method: "get", action: @path, class: "items-filters mb-3", **form_data) do
          (@filters.negated & @filters.selected.keys).each { input(type: "hidden", name: "not", value: it) }
          input(type: "hidden", name: "group", value: @filters.group) if @filters.group != "state"
          div(class: "flex flex-wrap items-center gap-2") do
            @filters.active.each { |filter, values| chip(filter, values) }
            add_filter
            search
            span(class: "items-count text-xs text-muted-foreground") { count }
            clear if @filters.any?
            group_by if @path == "/items"
            Button(type: :submit, variant: :secondary, size: :sm, data: { items__filters_target: "apply" }) { "Apply" }
          end
        end
      end

      private

      def form_data
        { data: { turbo_frame: FRAME, turbo_action: "advance", controller: "items--filters",
                  action: "formdata->items--filters#prune change->items--filters#changed " \
                          "input->items--filters#typed" } }
      end

      def chip(filter, values)
        negated = @filters.negated?(filter.key)
        name = filter.label.downcase
        Badge(variant: :outline, size: :sm, class: "items-chip p-0 overflow-hidden font-normal",
              data: { filter: filter.key }) do
          span(class: "items-chip-key px-2 py-0.5 text-muted-foreground") { filter.label }
          a(href: @filters.toggled(@path, filter.key), class: "items-chip-op #{CHIP_PART}", data: LINK,
            title: negated ? "Show what matches" : "Show what does not match") { operator(values, negated) }
          button(type: "button", class: "items-chip-values #{CHIP_PART} font-medium text-foreground cursor-pointer",
                 title: "Change the #{name}", data: { filter: filter.label, action: "items--filters#reveal" }) do
            values.map { choice_label(filter, it) }.join(", ")
          end
          a(href: @filters.without(@path, filter.key), class: "items-chip-x #{CHIP_PART}", data: LINK,
            title: "Remove the #{name} filter", aria_label: "Remove the #{name} filter") { "×" }
        end
      end

      def operator(values, negated)
        return negated ? "is not" : "is" if values.size == 1

        negated ? "is none of" : "is any of"
      end

      def choice_label(filter, value)
        filter.key == "priority" && value != ChorusUi::Filters::NONE ? "P#{value}" : value
      end

      # F: every declared filter's choices in one Combobox, grouped by filter, searched as typed
      def add_filter
        Combobox(class: "items-add-filter") do
          Button(variant: :outline, size: :sm, class: "gap-1.5", aria_haspopup: "listbox", aria_expanded: "false",
                 data: { key: "f", key_label: "Add a filter", placeholder: "Add filter",
                         ruby_ui__combobox_target: "trigger", items__filters_target: "add",
                         action: "ruby-ui--combobox#togglePopover" }) do
            kbd { "F" }
            plain "Add filter"
            span(class: "sr-only", data: { ruby_ui__combobox_target: "triggerContent" })
          end
          ComboboxPopover(data: { items__filters_target: "menu", action: "toggle->items--filters#opened" }) do
            ComboboxSearchInput(placeholder: "Filter by state, kind, unit…", data: { items__filters_target: "find" })
            ComboboxList(class: "max-h-96") do
              ChorusUi::Filters::DECLARED.each { dimension(it) }
              ComboboxEmptyState { "No filter matches" }
            end
          end
        end
      end

      def dimension(filter)
        choices = @filters.choices(filter)
        return if choices.empty?

        counts = @filters.counts(filter)
        ComboboxListGroup(label: filter.label, data: { filter: filter.key }) do
          choices.each do |value|
            n = counts.fetch(value, 0)
            ComboboxItem(class: n.zero? ? "text-muted-foreground" : nil) do
              ComboboxCheckbox(name: filter.key, value:, checked: @filters.selected?(filter.key, value),
                               data: { text: "#{filter.label}: #{choice_label(filter, value)}" })
              span { choice_label(filter, value) }
              span(class: "items-choice-count ml-auto text-xs tabular-nums text-muted-foreground") { n.to_s }
            end
          end
        end
      end

      def search
        Input(type: :search, name: "q", value: @filters.query, autocomplete: "off", placeholder: "Search id or title",
              aria_label: "Search the id or title", maxlength: ChorusUi::Filters::QUERY_MAX, class: "h-8 w-56",
              data: { keys_filter: "" })
      end

      def clear
        Link(href: @filters.cleared(@path), variant: :ghost, size: :sm, class: "items-clear", data: LINK) { "Clear" }
      end

      def count
        shown = @filters.apply.size
        total = @filters.items.size
        shown == total ? "#{total} items" : "#{shown} of #{total} items"
      end

      def group_by
        span(class: "items-group-by ml-auto inline-flex items-center gap-2 text-sm") do
          span(class: "text-muted-foreground") { "Group by" }
          bys = ChorusUi.areas?(@filters.items) ? ChorusUi::Filters::GROUPS : %w[state unit]
          bys.each do |by|
            current = @filters.group == by ? "true" : nil
            a(href: @filters.href(@path, group: by), data: LINK, aria_current: current,
              class: "aria-[current=true]:font-semibold") { by }
          end
        end
      end
    end

    # The filtered items, grouped by state (or ?group=unit), sorted by priority
    class List < Phlex::HTML
      include Parts

      def initialize(result:, filters:, path: "/items")
        @result = result
        @filters = filters
        @group = filters.group
        @path = path
      end

      def view_template
        return failure(@result) unless @result&.ok?

        items = @filters.apply
        return nothing_matches if items.empty?

        table(class: "items-list") do
          ChorusUi.group(items, @group).each { |name, group| group(name, group) }
        end
      end

      private

      def nothing_matches
        p(class: "muted items-none") do
          plain "No item matches. "
          a(href: @filters.cleared(@path), data: FilterBar::LINK) { "Clear the filters" } if @filters.any?
        end
      end

      def group(name, items)
        tbody do
          tr(class: "group") do
            th(colspan: 7, scope: "rowgroup") do
              strong { name.empty? ? "no #{@group}" : name }
              span(class: "muted") { " #{items.size}" }
              if @group == "unit" && !name.empty?
                whitespace
                a(href: "/items/units/#{name}", class: "items-catalog-link text-xs") { "features" }
              end
            end
          end
          items.each { row(it) }
        end
      end

      def row(item)
        tr(data: row_data(item)) do
          td(class: "id") { item_link(item["id"]) }
          td { priority(item) }
          td(class: "title") do
            a(href: "/items/#{item["id"]}") { item["title"] }
            whitespace
            needs_badge(item)
          end
          td { kind(item) }
          td { @group == "state" ? plain(item["unit"].to_s) : state_badge(item) }
          td { progress_badge(item) }
          td(class: "muted") { [ChorusUi.tasks(item), item["assignee"]].compact.join(" · ") }
        end
      end
    end

    # Draft, ready, active (derived from git, read only), done, of the filtered items. S on a card sets
    # its state.
    class Board < Phlex::HTML
      include Parts

      DONE_SHOWN = 30

      def initialize(result:, filters:, path: "/items/board")
        @result = result
        @filters = filters
        @path = path
      end

      def view_template
        return failure(@result) unless @result&.ok?

        div(class: "items-board") do
          ChorusUi.board(@filters.apply).each { |column, items| column(column, items) }
        end
      end

      private

      def column(column, items)
        section(class: "items-column items-column-#{column}") do
          h2 do
            plain ChorusUi::COLUMNS.fetch(column)
            span(class: "muted") { " #{items.size}" }
          end
          p(class: "muted") { "Derived from git (a branch, or commits not merged): read only." } if column == "active"
          shown = column == "done" ? latest(items) : items
          shown.each { card(it) }
          p(class: "muted") { "and #{items.size - shown.size} more in the list" } if shown.size < items.size
        end
      end

      # Done, the latest first (closed, else created), DONE_SHOWN of them
      def latest(items) = items.sort_by { "#{it["closed"]}#{it["created"]}" }.reverse.first(DONE_SHOWN)

      def card(item)
        article(class: "items-card", data: row_data(item)) do
          div(class: "items-card-head") do
            item_link(item["id"])
            priority(item)
            kind(item)
          end
          a(href: "/items/#{item["id"]}", class: "items-card-title") { item["title"] }
          div(class: "items-card-foot") do
            plain item["unit"].to_s
            needs_badge(item)
            progress_badge(item)
            span(class: "muted") { ChorusUi.tasks(item) } if ChorusUi.tasks(item)
          end
        end
      end
    end

    # One item: its fields, what waits on the person, tasks, links, progress from git, its sections,
    # and a timeline of its commits and its Log.
    class Item < Phlex::HTML
      include Parts

      def initialize(result:)
        @result = result
      end

      def view_template
        return failure(@result) unless @result&.ok?

        @item = @result.rows
        article(class: "items-item", aria_selected: "true", data: { **row_data(@item), keys_back: "/items" }) do
          heading
          needs
          facts
          sections
          timeline
        end
      end

      private

      def heading
        header(class: "items-item-head") do
          h2 { @item["title"] }
          div(class: "items-badges") do
            code { @item["id"] }
            state_badge(@item)
            progress_badge(@item)
            kind(@item)
            priority(@item)
            if (agent = ChorusUi.agent(@item))
              badge("written by #{agent}", "mute", title: "an agent wrote it (front matter's generated)")
            end
          end
        end
      end

      def needs
        return unless @item["needs"] == "person"

        div(class: "items-needs") { render Views::Markdown.new(@item["needs_line"].to_s) }
      end

      def facts
        dl(class: "items-facts") do
          fact("Unit") { @item["unit"] ? a(href: "/items/units/#{@item["unit"]}") { @item["unit"] } : plain("") }
          fact("Created") do
            plain [@item["created"], @item["closed"] && "closed #{@item["closed"]}"].compact.join(", ")
          end
          fact("Assignee") { plain @item["assignee"].to_s } if @item["assignee"]
          fact("Tags") { plain Array(@item["tags"]).join(", ") } if Array(@item["tags"]).any?
          tasks
          links("Blocked by", @item["after"])
          links("Blocks", @item["blocks"])
          fact("Branch") { code { ChorusUi.branch(@item) } }
          fact("Branches") { plain @item["branches"].join(", ") } if Array(@item["branches"]).any?
          fact("Repos") { plain Array(@item["repos"]).join(", ") } if Array(@item["repos"]).any?
        end
      end

      def fact(term, &)
        dt { term }
        dd(&)
      end

      def tasks
        return unless (text = ChorusUi.tasks(@item))

        fact("Tasks") do
          progress(value: @item["tasks_done"].to_i, max: @item["tasks_total"].to_i)
          plain " #{text}"
        end
      end

      def links(term, ids)
        return if Array(ids).empty?

        fact(term) do
          ids.each_with_index do |id, index|
            plain ", " if index.positive?
            item_link(id)
          end
        end
      end

      def sections
        ChorusUi.sections(@item["body"]).each do |title, text|
          next if title == "Log"

          section(class: "items-section") do
            h3 { title } unless title.empty?
            render Views::Markdown.new(text)
          end
        end
      end

      # What git says (commit_log: each commit with its trailer), then the Log as written
      def timeline
        section(class: "items-section items-timeline") do
          h3 { "Timeline" }
          commits
          log = ChorusUi.sections(@item["body"]).find { |title, _| title == "Log" }
          render Views::Markdown.new(log.last) if log
          p(class: "muted") { "Nothing yet." } if !log && Array(@item["commit_log"]).empty?
        end
      end

      def commits
        return if Array(@item["commit_log"]).empty?

        ul(class: "items-commits") do
          @item["commit_log"].each do |commit|
            li do
              code { "#{commit["repo"]}@#{commit["sha"]}" }
              whitespace
              badge(commit["merged"] ? "merged" : "not merged", commit["merged"] ? "good" : "warn")
              whitespace
              plain commit["subject"].to_s
            end
          end
        end
      end
    end

    # A unit's feature catalog (FORMAT.md 2.7; chorus features <unit> --json): one compact table in
    # build order, the first row built first. A row with an item opens it (Enter, a click); a row
    # without one shows its slug, the id its commits' Chorus-Item: trailer takes. Done and deferred
    # rows are quieter; what each priority means (chorus.yml's priorities) is said under the table.
    class Catalog < Phlex::HTML
      include Parts

      FEATURE_TONES = { "ready" => "good", "deferred" => "warn" }.freeze

      def initialize(unit:, result:, project_detail: nil)
        @unit = unit
        @result = result
        @detail = project_detail
      end

      def view_template
        return failure(@result) unless @result&.ok?

        rows = Array(@result.rows)
        section(class: "items-catalog") do
          header(class: "items-catalog-head") do
            h2 do
              plain "#{@unit}: features"
            end
            summary(rows) unless rows.empty?
          end
          rows.empty? ? empty : table_of(rows)
          legend
        end
      end

      private

      def summary(rows)
        c = ChorusUi.catalog_counts(rows)
        p(class: "muted") do
          plain "#{c["features"]} features, in build order: #{c["done"]} done, #{c["scheduled"]} scheduled as items"
          plain ", #{c["deferred"]} deferred" if c["deferred"].positive?
          plain "."
        end
      end

      def empty
        p(class: "muted items-none") do
          plain "#{@unit} keeps no feature catalog. A unit keeps one as a "
          code { "## Features" }
          plain " section of its file, or as "
          code { "units/#{@unit}.features.md" }
          plain ": a table row per feature, in build order (chorus FORMAT.md 2.7)."
        end
      end

      def table_of(rows)
        table(class: "items-list items-catalog-table") do
          thead do
            tr do
              th(scope: "col", class: "num") { "#" }
              th(scope: "col") { "P" }
              th(scope: "col") { "Feature" }
              th(scope: "col") { "Area" }
              th(scope: "col") { "State" }
              th(scope: "col") { "Item" }
            end
          end
          tbody { rows.each { row(it) } }
        end
      end

      # A row with an item is selectable as the list's rows are (J/K, Enter, S and P act on its item)
      def row_keys(feature)
        return {} unless feature["item"]

        { keys_row: "", href: "/items/#{feature["item"]}", id: feature["item"], action: "click->items--items#pick" }
      end

      def row(feature)
        tr(class: ChorusUi.quiet?(feature) ? "quiet" : nil, data: row_keys(feature)) do
          td(class: "num muted") { feature["n"].to_s }
          td { priority(feature) }
          td(class: "title") { feature_cell(feature) }
          td(class: "muted") { feature["area"].to_s }
          td do
            badge(feature["state"], FEATURE_TONES.fetch(feature["state"], "mute")) if feature["state"]
            whitespace
            progress_badge(feature)
          end
          td(class: "id") { feature["item"] ? item_link(feature["item"]) : slug(feature["slug"]) }
        end
      end

      def feature_cell(feature)
        if feature["item"]
          a(href: "/items/#{feature["item"]}") { feature["feature"] }
        else
          span { feature["feature"] }
        end
        div(class: "items-what muted") { feature["what"] } if feature["what"]
      end

      # A row with no item: its slug, the trailer's value its commits carry
      def slug(slug) = code(title: "Chorus-Item: #{slug}") { slug }

      # What each priority means in this project, when chorus.yml says (project show's priorities)
      def legend
        meanings = @detail&.ok? ? (@detail.rows["priorities"] || {}) : {}
        return if meanings.empty?

        dl(class: "items-facts items-legend") do
          meanings.sort.each do |n, text|
            dt { "P#{n}" }
            dd { text }
          end
        end
      end
    end

    # What waits on the person: items with needs: person (not done or dropped), each with its
    # line; then what waits in the anfs inbox (answered there: anfs inbox)
    class Waiting < Phlex::HTML
      include Parts

      def initialize(result:, inbox:)
        @result = result
        @inbox = inbox
      end

      def view_template
        return failure(@result) unless @result&.ok?

        items = ChorusUi.waiting(Array(@result.rows))
        h2 { "Items (#{items.size})" }
        p(class: "muted") { "Nothing waits on you." } if items.empty?
        items.each { card(it) }
        inbox
      end

      private

      def card(item)
        article(class: "items-card items-waiting", data: row_data(item)) do
          div(class: "items-card-head") do
            item_link(item["id"])
            state_badge(item)
            plain item["unit"].to_s
          end
          a(href: "/items/#{item["id"]}", class: "items-card-title") { item["title"] }
          render Views::Markdown.new(item["needs_line"].to_s)
        end
      end

      def inbox
        h2 { "The inbox" }
        return p(class: "muted") { "The inbox could not be read: #{@inbox.error}" } unless @inbox&.ok?

        rows = Array(@inbox.rows)
        return p(class: "muted") { "Nothing waits in the inbox." } if rows.empty?

        p(class: "muted") do
          plain "Answered in the inbox's own way: "
          code { "anfs inbox" }
        end
        table(class: "items-inbox") do
          rows.each do |row|
            tr do
              %w[id step space what age status].each { |key| td { plain row[key].to_s } }
            end
          end
        end
      end
    end
  end
end
