# frozen_string_literal: true

module Views
  module Items
    # The bar (Page), on ruby_ui's components (core/ui's Tailwind): chips (Badge) for the filters in
    # use, each removed by its ×, is / is not toggled by its word, its values found in the menu by a
    # click; Add filter (F), a Combobox of every declared filter's choices (from the items, with how
    # many each would show), searched as typed, ↑↓ and Enter; the search over id and title (/); the
    # count, Clear, and on the list Group (none, the default, state, unit, area: anfs-6vcb, a choice
    # in the URL as the filters are). A GET form: without JS the Apply button sends it; with JS
    # (filters_controller.js) a change sends it, the search after a pause, and Apply goes. The list's
    # order (its headers', the phone's Sort) and the grouping ride along as hidden fields.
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
          input(type: "hidden", name: "repo", value: @filters.repo) if @filters.repo # the project the page named
          (@filters.negated & @filters.selected.keys).each { input(type: "hidden", name: "not", value: it) }
          input(type: "hidden", name: "group", value: @filters.group) if @filters.grouped?
          @filters.sort.pairs.each { |name, value| input(type: "hidden", name:, value:) }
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

      # A segmented control (the tabs' look), Linear's Group: none, state, unit, area (when an item has one)
      def group_by
        span(class: "items-group-by ml-auto inline-flex items-center gap-2 text-sm", role: "group",
             aria_label: "Group") do
          span(class: "text-muted-foreground", aria_hidden: "true") { "Group" }
          bys = ChorusUi.areas?(@filters.items) ? ChorusUi::Filters::GROUPS : ChorusUi::Filters::GROUPS - ["area"]
          span(class: "inline-flex h-8 items-center rounded-md bg-muted p-0.5 pointer-coarse:h-11") do
            bys.each do |by|
              current = @filters.group == by ? "true" : nil
              a(href: @filters.href(@path, group: by), data: LINK, aria_current: current,
                aria_label: "Group: #{by}",
                class: "inline-flex h-7 items-center rounded px-2.5 text-muted-foreground hover:text-foreground " \
                       "hover:no-underline aria-[current=true]:bg-background aria-[current=true]:text-foreground " \
                       "aria-[current=true]:shadow-sm pointer-coarse:h-10") { by }
            end
          end
        end
      end
    end

    # The filtered items as a table (anfs-6vcb): one line each, a header per column that sorts the
    # whole filtered list on the server (Anfs::Sort over ChorusUi::SORT_COLUMNS: ?sort=, ?dir=; the
    # most urgent first by default, then the latest changed), then a page of it (Anfs::Pager). Not
    # grouped unless the bar's Group asks (?group=state|unit|area): then the groups in their order,
    # the sort within each, a group's header row counting all of it, "continued" when it began on the
    # page before. Done and dropped are history: left out (not rendered) unless a state filter asks;
    # what was closed this week is a folded table at the bottom, and all of it a link away.
    #
    # On a phone the headers are hidden and a row is two lines (its facts, then its title); a Sort
    # select (Views::SortSelect) makes the headers' choice. A row's title is its link (the whole row
    # opens it); every item link carries the list as it is (?back=), for the item's breadcrumb.
    class List < Phlex::HTML
      include Parts

      CELL = "px-3 py-0 align-middle max-sm:border-0 max-sm:p-0"
      ROW = "items-row relative border-b border-border text-sm hover:bg-accent sm:h-9 max-sm:flex max-sm:flex-wrap " \
            "max-sm:items-center max-sm:gap-x-3 max-sm:gap-y-0.5 max-sm:px-3 max-sm:py-2"
      # Each column's header and cell width, and where it hides (a narrow desk: kind and who; a phone:
      # the headers, and the row's own rules)
      WIDTHS = { "id" => "w-28", "title" => nil, "state" => "w-24", "kind" => "w-16 max-lg:hidden",
                 "priority" => "w-24", "unit" => "w-36 max-md:hidden", "waiting" => "w-28 max-lg:hidden",
                 "updated" => "w-28" }.freeze

      # params: the page's query (its page and per: Anfs::Pager; the filters, group and order are filters')
      def initialize(result:, filters:, path: "/items", column: nil, params: {})
        @result = result
        @filters = filters
        @sort = filters.sort
        @group = filters.group
        @path = path
        @column = column
        @params = params
      end

      def view_template
        return failure(@result) unless @result&.ok?

        items = @filters.shown
        if items.empty?
          nothing_matches
          return history
        end

        pager = page(items)
        @back = back(pager)
        phone_sort
        table_of(pager) unless pager.rows.empty?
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

      # The items in the order asked, in their groups' order when grouped: [[group, item]], and this
      # page of them
      def page(items)
        sorted = ChorusUi.ordered(items, @sort)
        groups = @filters.grouped? ? ChorusUi.group(sorted, @group) : [["", sorted]]
        @sizes = groups.to_h { |name, members| [name, members.size] }
        @ordered = groups.flat_map { |name, members| members.map { [name, it] } }
        Anfs::Pager.new(@ordered, path: @path, params: @params)
      end

      # This list as it is (its filters, group, order and page), for an item's way back
      def back(pager)
        href = @filters.href(@path)
        return href if pager.page == 1

        "#{href}#{href.include?("?") ? "&" : "?"}page=#{pager.page}"
      end

      # The headers' choice where they are hidden
      def phone_sort
        params = @filters.pairs.group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
        render Views::SortSelect.new(sort: @sort, path: @path, params:, link: FilterBar::LINK,
                                     class: "items-sort mb-2 block sm:hidden [&>form]:border-0 [&>form]:p-0")
      end

      def table_of(pager)
        div(class: "items-list overflow-hidden rounded-lg border border-border bg-background shadow-xs") do
          render RubyUI::Table.new(class: "items-table table-fixed max-sm:block") do
            render RubyUI::TableHeader.new(class: "bg-muted/40 max-sm:hidden") do
              render RubyUI::TableRow.new(class: "hover:bg-transparent") { headers }
            end
            if @filters.grouped?
              pager.rows.chunk_while { |a, b| a.first == b.first }.each_with_index do |rows, index|
                name = rows.first.first
                continued = index.zero? && pager.from > 1 && @ordered[pager.from - 2].first == name
                group(name, rows.map(&:last), size: @sizes[name], continued:)
              end
            else
              render(RubyUI::TableBody.new(class: "max-sm:block")) { pager.rows.each { row(it.last) } }
            end
          end
        end
      end

      def headers
        ChorusUi::SORT_COLUMNS.each do |column|
          render Views::SortHead.new(sort: @sort, key: column.key, href: @filters.sorted(@path, column.key),
                                     link: FilterBar::LINK, class: "px-3 text-xs #{WIDTHS[column.key]}")
        end
      end

      # size: the whole group's (the page may show part of it); continued: it began on the page before
      def group(name, items, size: items.size, continued: false)
        render RubyUI::TableBody.new(class: "items-group max-sm:block", data: { group: name }) do
          tr(class: "border-b border-border bg-muted max-sm:block") do
            th(colspan: ChorusUi::SORT_COLUMNS.size, scope: "rowgroup",
               class: "h-8 px-3 text-left text-xs font-semibold max-sm:block max-sm:py-1.5") do
              span(class: "inline-flex items-baseline gap-2") do
                plain label(name)
                span(class: "font-normal text-muted-foreground tabular-nums") { size.to_s }
                span(class: "items-continued font-normal text-muted-foreground") { "continued" } if continued
              end
              if @group == "unit" && !name.empty?
                a(href: paths.unit_path(name),
                  class: "items-catalog-link float-right font-normal text-primary") { "unit" }
              end
            end
          end
          items.each { row(it) }
        end
      end

      def label(name)
        return "no #{@group}" if name.empty?

        @group == "state" ? ChorusUi::GROUP_LABELS.fetch(name, name) : name
      end
    end

    # A row of the list: the cells, in SORT_COLUMNS' order; on a phone line one is the state, the id,
    # what waits on you, the priority, the unit and the age, line two the title
    class List
      private

      def row(item)
        tr(class: ROW, data: row_data(item)) do
          td(class: "#{CELL} id font-mono text-xs text-muted-foreground") { item["id"] }
          td(class: "#{CELL} max-sm:order-last max-sm:block max-sm:w-full max-sm:min-w-0") do
            a(href: item_href(item["id"]), title: item["title"],
              class: "title block truncate font-medium hover:no-underline after:absolute after:inset-0") do
              item["title"]
            end
          end
          td(class: "#{CELL} max-sm:-order-1") { state(item) }
          td(class: "#{CELL} text-xs text-muted-foreground max-lg:hidden") { item["kind"].to_s }
          td(class: "#{CELL} #{"max-sm:hidden" if item["priority"].nil?}") { priority(item) }
          td(class: "#{CELL} unit truncate text-xs text-muted-foreground max-md:hidden max-sm:ml-auto max-sm:block") do
            item["unit"].to_s
          end
          td(class: "#{CELL} max-lg:hidden #{ChorusUi.waiting_on(item) ? "max-sm:block" : "max-sm:hidden"}") do
            waiting(item)
          end
          td(class: "#{CELL} age text-xs text-muted-foreground tabular-nums") do
            time(datetime: ChorusUi.updated(item), title: "Updated #{ChorusUi.updated(item)}") do
              ChorusUi.age(ChorusUi.updated(item)).to_s
            end
          end
        end
      end

      # Its icon, and its word (on a phone for a screen reader only)
      def state(item)
        span(class: "flex items-center gap-1.5") do
          state_icon(item)
          span(class: "text-xs text-muted-foreground max-sm:sr-only", aria_hidden: "true") do
            ChorusUi::GROUP_LABELS.fetch(ChorusUi.column(item), item["state"].to_s)
          end
        end
      end

      # P0 and P1 marked (anfs-xhlj 12), the others as a word, none a dash
      def priority(item)
        value = item["priority"]
        return priority_mark(item) if [0, 1].include?(value)
        return span(class: "text-xs text-muted-foreground", aria_label: "No priority") { "–" } if value.nil?

        span(class: "text-xs text-muted-foreground", title: "Priority #{value}") { "P#{value}" }
      end

      # You (its ask in a tooltip), else the assignee
      def waiting(item)
        return needs_mark(item) if item["needs"] == "person"

        span(class: "truncate text-xs text-muted-foreground") { item["assignee"].to_s }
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
            render RubyUI::Table.new(class: "items-table table-fixed border-t border-border max-sm:block") do
              render RubyUI::TableHeader.new(class: "sr-only") { render(RubyUI::TableRow.new) { headers } }
              render(RubyUI::TableBody.new(class: "max-sm:block")) do
                ChorusUi.ordered(recent, @sort).each { row(it) }
              end
            end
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
        @back = column_href(@column) # an item's way back: this board as it is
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
            a(href: column_href(column), aria_current: ("page" if column == @column),
              class: "flex min-h-11 flex-1 items-center justify-center gap-1 rounded-md text-sm font-medium " \
                     "text-muted-foreground hover:no-underline aria-[current=page]:bg-background " \
                     "aria-[current=page]:text-foreground aria-[current=page]:shadow-sm") do
              plain ChorusUi::COLUMNS.fetch(column)
              span(class: "text-xs tabular-nums") { items.size.to_s }
            end
          end
        end
      end

      def column_href(column) = @filters.href(@path).then { "#{it}#{it.include?("?") ? "&" : "?"}column=#{column}" }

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
