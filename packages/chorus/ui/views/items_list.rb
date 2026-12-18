# frozen_string_literal: true

module Views
  module Items
    # The page's frame: the sidebar's form and links, the headers, the pager reload it and advance
    # the address bar, so the URL is the view
    FRAME = "items-page"
    LINK = { turbo_frame: FRAME, turbo_action: "advance" }.freeze

    # The filters beside the list (List and Board; anfs-oyg9s): core/ui's Views::FilterSidebar, the
    # one Activity has (its form, its fold, its phone sheet, its script: facets and filter-sidebar).
    # The search over id and title (/); every declared filter's choices as checkboxes, each with how
    # many items it would show given the others (a long list searchable in the page), its ticked
    # left out or shown only by the link beside its title; on the List, Group (none, the default,
    # state, unit, area: anfs-6vcb). The project the page named (?repo=, anfs-mvlf2), the order, the
    # grouping and the page size ride along as hidden fields; every link is the filters' (href), so
    # they carry them too.
    class Sidebar < Views::FilterSidebar
      ID = "item-filters"
      # A list longer than this has a search of its own
      FIND = 8

      attr_reader :filters

      def initialize(filters:, path:)
        @filters = filters
        super(id: ID, path:, frame: FRAME)
      end

      private

      def list? = path == "/items"

      def hidden_fields
        hidden("repo", @filters.repo) if @filters.repo
        (@filters.negated & @filters.selected.keys).each { hidden("not", it) }
        hidden("group", @filters.group) if @filters.grouped?
        @filters.sort.pairs.each { |name, value| hidden(name, value) }
        hidden(Anfs::Pager::PER_KEY, @filters.per) if @filters.per && @filters.per != Anfs::Pager::PER.to_s
      end

      def sections
        search(value: @filters.query, placeholder: "Search id or title…", label: "Search the id or title",
               max: ChorusUi::Filters::QUERY_MAX)
        ChorusUi::Filters::DECLARED.each { facet(it) }
        group_by if list?
      end

      def facet(filter)
        choices = @filters.choices(filter)
        return if choices.empty?

        counts = @filters.counts(filter)
        rows = choices.map do |value|
          [value, choice_label(filter, value), counts.fetch(value, 0), @filters.selected?(filter.key, value)]
        end
        checklist(filter.key, filter.label, rows, find: ("Find a #{filter.label.downcase}…" if rows.size > FIND),
                                                  negation: [@filters.negated?(filter.key),
                                                             @filters.toggled(path, filter.key)])
      end

      def choice_label(filter, value)
        filter.key == "priority" && value != ChorusUi::Filters::NONE ? "P#{value}" : value
      end

      # Linear's Group: none, state, unit, area (when an item has one)
      def group_by
        bys = ChorusUi.areas?(@filters.items) ? ChorusUi::Filters::GROUPS : ChorusUi::Filters::GROUPS - ["area"]
        section("Group", role: "group", aria_label: "Group") do
          segmented(bys.map { [it, @filters.href(path, group: it), @filters.group == it, "Group: #{it}"] })
        end
      end
    end

    # In the page's header (anfs-kygen): the Filters button (a phone's: it opens the sidebar as a
    # sheet), the count, Clear
    class Toolbar < Phlex::HTML
      def initialize(filters:, path:)
        @filters = filters
        @path = path
      end

      def view_template
        div(class: "items-filter-toolbar flex flex-wrap items-center gap-2") do
          render Views::FilterOpen.new(target: Sidebar::ID,
                                       count: @filters.active.size + (@filters.query.empty? ? 0 : 1))
          span(class: "items-count text-xs text-muted-foreground tabular-nums") { count }
          clear if @filters.any?
        end
      end

      private

      def clear = a(href: @filters.cleared(@path), data: LINK, class: "items-clear text-xs") { "Clear the filters" }

      def count
        shown = (@path == "/items" ? @filters.shown : @filters.apply).size
        total = @filters.items.size
        shown == total ? "#{total} items" : "#{shown} of #{total} items"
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

      # params: the page's query (its page and per: Anfs::Pager; the filters, group and order are filters');
      # fold: the arrow that folds the sidebar, at the table's corner (the List's page: a unit's has none)
      def initialize(result:, filters:, path: "/items", column: nil, params: {}, fold: false)
        @fold = fold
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
        render Views::Pager.new(pager:, noun: "items", label: "Items pages", link: LINK)
        history if pager.page >= pager.pages
      end

      private

      def nothing_matches
        folding do
          p(class: "muted items-none") do
            plain @filters.closed.empty? ? "No item matches. " : "Nothing open matches. "
            a(href: @filters.cleared(@path), data: LINK) { "Clear the filters" } if @filters.any?
          end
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
        render Views::SortSelect.new(sort: @sort, path: @path, params:, link: LINK,
                                     class: "items-sort mb-2 block sm:hidden [&>form]:border-0 [&>form]:p-0")
      end

      def table_of(pager)
        folding { table_box(pager) }
      end

      def table_box(pager)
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
                                     link: LINK, class: "px-3 text-xs #{WIDTHS[column.key]}")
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

    # The sidebar's arrow (core/ui's Views::FilterFold) at the top-left corner of what the block draws
    module Folding
      private

      def folding(&)
        return yield unless @fold

        div(class: "relative") do
          render Views::FilterFold.new(target: Sidebar::ID)
          yield
        end
      end
    end

    class List
      include Folding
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
            class: "text-primary", data: LINK) { "All done and dropped (#{closed.size}) ›" }
        end
      end
    end

    # Active (derived from git, read only), Ready, Draft, Done, of the filtered items: what is
    # moving first. S on a card sets its state. On a phone one column at a time (?column=, Ready by
    # default), chosen by a segmented control.
    class Board < Phlex::HTML
      include Parts

      DONE_SHOWN = 30

      include Folding

      # params: not used: the board is not paged (its columns, Done the latest DONE_SHOWN); fold: List's
      def initialize(result:, filters:, path: "/items/board", column: nil, params: {}, fold: false) # rubocop:disable Lint/UnusedMethodArgument
        @fold = fold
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
        folding do
          div(class: "items-board grid items-start gap-3 sm:grid-cols-2 xl:grid-cols-4") do
            board.each { |column, items| column(column, items) }
          end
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
