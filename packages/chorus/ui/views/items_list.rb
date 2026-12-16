# frozen_string_literal: true

module Views
  module Items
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
          if @filters.per && @filters.per != Anfs::Pager::PER.to_s
            input(type: "hidden", name: Anfs::Pager::PER_KEY, value: @filters.per)
          end
          div(class: "flex flex-wrap items-center gap-2") do
            @filters.active.each { |filter, values| chip(filter, values) }
            add_filter
            search
            span(class: "items-count text-xs text-muted-foreground tabular-nums") { count }
            clear if @filters.any?
            group_by if list?
            Button(type: :submit, variant: :secondary, size: :sm, data: { items__filters_target: "apply" }) { "Apply" }
          end
        end
      end

      private

      def list? = @path == "/items"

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
        Input(type: :search, name: "q", value: @filters.query, autocomplete: "off", placeholder: "Search id or title…",
              aria_label: "Search the id or title", maxlength: ChorusUi::Filters::QUERY_MAX,
              class: "h-8 w-56 max-sm:w-full max-sm:flex-1 pointer-coarse:h-11", data: { keys_filter: "" })
      end

      def clear
        Link(href: @filters.cleared(@path), variant: :ghost, size: :sm, class: "items-clear", data: LINK) { "Clear" }
      end

      def count
        shown = (list? ? @filters.shown : @filters.apply).size
        total = @filters.items.size
        shown == total ? "#{total} items" : "#{shown} of #{total} items"
      end

      # A segmented control (the tabs' look): state, unit, area
      def group_by
        span(class: "items-group-by ml-auto inline-flex items-center gap-2 text-sm") do
          span(class: "text-muted-foreground") { "Group by" }
          bys = ChorusUi.areas?(@filters.items) ? ChorusUi::Filters::GROUPS : %w[state unit]
          span(class: "inline-flex h-8 items-center rounded-md bg-muted p-0.5") do
            bys.each do |by|
              current = @filters.group == by ? "true" : nil
              a(href: @filters.href(@path, group: by), data: LINK, aria_current: current,
                class: "inline-flex h-7 items-center rounded px-2.5 text-muted-foreground hover:text-foreground " \
                       "hover:no-underline aria-[current=true]:bg-background aria-[current=true]:text-foreground " \
                       "aria-[current=true]:shadow-sm") { by }
            end
          end
        end
      end
    end

    # The filtered items, one line each (Linear's list: anfs-xhlj S3 B), grouped by state (Active,
    # Ready, Draft; or ?group=unit|area), sorted by priority. Done and dropped are history: left out
    # (not rendered) unless a state filter asks; what was closed this week is a folded group at the
    # bottom, and all of it a link away. On a phone a row is two lines: its facts, then its title.
    #
    # A page at a time (anfs-i1rk: the ui's Anfs::Pager and Views::Pager, 50 a page, ?page= and ?per=
    # beside the filters): what is paged is the filtered list in its grouped order, and the groups are
    # within the page. A group's header counts all of it; one that began on the page before says
    # "continued". The history (done this week, the link to all of it) is after the last page.
    class List < Phlex::HTML
      include Parts

      ROW = "items-row relative flex flex-wrap items-center gap-x-3 gap-y-0.5 border-b border-border px-3 py-2 " \
            "text-sm last:border-b-0 hover:bg-accent sm:h-9 sm:flex-nowrap sm:py-0"

      # params: the page's query (its page and per: Anfs::Pager; the filters are filters')
      def initialize(result:, filters:, path: "/items", column: nil, params: {})
        @result = result
        @filters = filters
        @group = filters.group
        @path = path
        @column = column
        @params = params
      end

      def view_template
        return failure(@result) unless @result&.ok?

        items = @filters.shown
        @priorities = ChorusUi.priorities?(items)
        if items.empty?
          nothing_matches
          return history
        end

        pager = page(items)
        unless pager.rows.empty?
          div(class: "items-list overflow-hidden rounded-lg border border-border bg-background shadow-xs") do
            pager.rows.chunk_while { |a, b| a.first == b.first }.each_with_index do |rows, index|
              name = rows.first.first
              continued = index.zero? && pager.from > 1 && @ordered[pager.from - 2].first == name
              group(name, rows.map(&:last), size: @sizes[name], continued:)
            end
          end
        end
        render Views::Pager.new(pager:, noun: "items", label: "Items pages", link: FilterBar::LINK)
        history if pager.page >= pager.pages
      end

      private

      def nothing_matches
        p(class: "muted items-none") do
          plain @filters.closed.empty? ? "No item matches. " : "Nothing open matches. "
          a(href: @filters.cleared(@path), data: FilterBar::LINK) { "Clear the filters" } if @filters.any?
        end
      end

      # The items in their groups' order, [[group, item]], and this page of them
      def page(items)
        groups = ChorusUi.group(items, @group)
        @sizes = groups.to_h { |name, members| [name, members.size] }
        @ordered = groups.flat_map { |name, members| members.map { [name, it] } }
        Anfs::Pager.new(@ordered, path: @path, params: @params)
      end

      # size: the whole group's (the page may show part of it); continued: it began on the page before
      def group(name, items, size: items.size, continued: false)
        section(class: "items-group", aria_label: label(name)) do
          h2(class: "m-0 flex items-baseline gap-2 border-b border-border bg-muted px-3 py-1.5 text-xs " \
                    "font-semibold") do
            plain label(name)
            span(class: "font-normal text-muted-foreground tabular-nums") { size.to_s }
            span(class: "items-continued font-normal text-muted-foreground") { "continued" } if continued
            if @group == "unit" && !name.empty?
              a(href: "/items/units/#{name}", class: "items-catalog-link ml-auto font-normal text-primary") do
                "features"
              end
            end
          end
          div(role: "list") { items.each { row(it) } }
        end
      end

      def label(name)
        return "no #{@group}" if name.empty?

        @group == "state" ? ChorusUi::GROUP_LABELS.fetch(name, name) : name
      end

      # One line: the state, the id, the title (the whole row opens it), waits on you, the priority
      # mark, the unit, the age
      def row(item)
        div(role: "listitem", class: ROW, data: row_data(item)) do
          state_icon(item)
          span(class: "id w-20 shrink-0 font-mono text-xs text-muted-foreground") { item["id"] }
          a(href: item_href(item["id"]), class: "title min-w-0 basis-full truncate font-medium hover:no-underline " \
                                                "after:absolute after:inset-0 max-sm:order-last sm:flex-1 " \
                                                "sm:basis-auto") { item["title"] }
          needs_mark(item)
          priority_mark(item) if @priorities
          span(class: "unit ml-auto shrink-0 truncate text-xs text-muted-foreground sm:ml-0 sm:w-32 sm:text-right") do
            @group == "unit" ? ChorusUi::GROUP_LABELS.fetch(ChorusUi.column(item), "") : item["unit"].to_s
          end
          span(class: "age w-16 shrink-0 text-right text-xs text-muted-foreground tabular-nums") do
            ChorusUi.age(item["created"]).to_s
          end
        end
      end

      # Done this week, folded; then a link to all of the history
      def history
        closed = @filters.closed
        return if closed.empty?

        recent = closed.select { ChorusUi.recent?(it) }
        unless recent.empty?
          details(class: "items-recent mt-3 overflow-hidden rounded-lg border border-border bg-background") do
            summary(class: "flex min-h-9 cursor-pointer items-center gap-2 px-3 text-xs font-semibold") do
              plain "Done this week"
              span(class: "font-normal text-muted-foreground tabular-nums") { recent.size.to_s }
            end
            div(role: "list", class: "border-t border-border") { ChorusUi.sort(recent).each { row(it) } }
          end
        end
        p(class: "mt-3 text-sm") do
          a(href: @filters.href(@path, selected: @filters.selected.merge("state" => ChorusUi::CLOSED)),
            class: "text-primary", data: FilterBar::LINK) { "All done and dropped (#{closed.size}) ›" }
        end
      end
    end

    # Active (derived from git, read only), Ready, Draft, Done, of the filtered items: what is
    # moving first. S on a card sets its state. On a phone one column at a time (?column=, Ready by
    # default), chosen by a segmented control.
    class Board < Phlex::HTML
      include Parts

      DONE_SHOWN = 30

      # params: not used: the board is not paged (its columns, Done the latest DONE_SHOWN)
      def initialize(result:, filters:, path: "/items/board", column: nil, params: {}) # rubocop:disable Lint/UnusedMethodArgument
        @result = result
        @filters = filters
        @path = path
        @column = ChorusUi::COLUMNS.key?(column.to_s) ? column.to_s : "ready"
      end

      def view_template
        return failure(@result) unless @result&.ok?

        board = ChorusUi.board(@filters.apply)
        phone_columns(board)
        div(class: "items-board grid items-start gap-3 sm:grid-cols-2 xl:grid-cols-4") do
          board.each { |column, items| column(column, items) }
        end
      end

      private

      # The phone's choice of column, with each one's count
      def phone_columns(board)
        nav(aria_label: "Columns", class: "mb-3 flex rounded-lg bg-muted p-1 sm:hidden") do
          board.each do |column, items|
            href = @filters.href(@path).then { "#{it}#{it.include?("?") ? "&" : "?"}column=#{column}" }
            a(href:, aria_current: ("page" if column == @column),
              class: "flex min-h-11 flex-1 items-center justify-center gap-1 rounded-md text-sm font-medium " \
                     "text-muted-foreground hover:no-underline aria-[current=page]:bg-background " \
                     "aria-[current=page]:text-foreground aria-[current=page]:shadow-sm") do
              plain ChorusUi::COLUMNS.fetch(column)
              span(class: "text-xs tabular-nums") { items.size.to_s }
            end
          end
        end
      end

      def column(column, items)
        section(class: "items-column items-column-#{column} rounded-lg bg-muted p-2 " \
                       "#{"max-sm:hidden" unless column == @column}") do
          h2(class: "m-0 mb-2 flex items-center gap-2 px-1 text-sm font-semibold") do
            state_icon({}, column)
            plain ChorusUi::COLUMNS.fetch(column)
            span(class: "font-normal text-muted-foreground tabular-nums") { items.size.to_s }
          end
          if column == "active"
            p(class: "m-0 mb-2 px-1 text-xs text-muted-foreground") { "Derived from git: read only." }
          end
          shown = column == "done" ? latest(items) : items
          shown.each { card(it, column) }
          if shown.size < items.size
            p(class: "m-0 px-1 text-xs text-muted-foreground") do
              "and #{items.size - shown.size} more in the list"
            end
          end
        end
      end

      # Done, the latest first (closed, else created), DONE_SHOWN of them
      def latest(items) = items.sort_by { "#{it["closed"]}#{it["created"]}" }.reverse.first(DONE_SHOWN)

      def card(item, column)
        article(class: "items-card relative mb-2 flex flex-col gap-1 rounded-md border border-border bg-background " \
                       "px-3 py-2 shadow-xs hover:border-ring", data: row_data(item)) do
          div(class: "flex items-center gap-2 text-xs text-muted-foreground") do
            span(class: "font-mono") { item["id"] }
            priority_mark(item)
            needs_mark(item)
          end
          a(href: item_href(item["id"]), class: "items-card-title text-sm font-medium hover:no-underline " \
                                                "after:absolute after:inset-0") { item["title"] }
          div(class: "flex flex-wrap items-center gap-x-2 text-xs text-muted-foreground") do
            plain item["unit"].to_s
            span(class: "tabular-nums") { ChorusUi.tasks(item) } if ChorusUi.tasks(item)
            progress_badge(item) unless column == "done"
          end
        end
      end
    end
  end
end
