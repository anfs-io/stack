# frozen_string_literal: true

module Views
  module Items
    # The search page's filters (core/ui's Views::FilterSidebar over ChorusUi::SearchFilters): the
    # words (what chorus searches for: a new search when they change), then each facet of what it
    # found (Type, Store when there are two, Kind, State, Unit), the words and the project riding
    # along
    class SearchSidebar < Views::FilterSidebar
      ID = "search-filters"
      PATH = "/items/search"

      def initialize(filters:) = super(filters:, id: ID, path: PATH, frame: FRAME)

      private

      def hidden_fields
        hidden("repo", @filters.repo) if @filters.repo
        not_fields
      end

      def sections
        search(value: @filters.query, placeholder: "Search items, documents, commits…",
               label: "Search the stores you see", max: Anfs::Facets::QUERY_MAX)
        ChorusUi::SearchFilters.facets.each do |facet|
          known = @filters.known(facet)
          next if known.empty? || (facet.key == "store" && known.size < 2)

          facet_list(facet, find: "Find a #{facet.label.downcase}…", find_over: Sidebar::FIND)
        end
      end
    end

    # What chorus search found (anfs-yntw1, anfs-hw0r8), in its order (the work first, the best
    # matches first, nearest store first): each row its ref, what it is (its title, and under it
    # the snippet, what matched marked), its type and its store. A row with a page links to it, in
    # its own store. No words yet: what to type; none found: the shared "nothing matches".
    class Search < Views::ListTable
      include Parts

      CELL = "px-3 py-1.5 align-top max-sm:border-0 max-sm:p-0"
      ROW = "search-row relative border-b border-border text-sm hover:bg-accent max-sm:flex max-sm:flex-col " \
            "max-sm:gap-0.5 max-sm:px-3 max-sm:py-2"
      COLUMNS = [
        Column.new(key: "ref", label: "Ref", sort: false, width: "w-36"),
        Column.new(key: "title", label: "Found", sort: false),
        Column.new(key: "type", label: "Type", sort: false, width: "w-20 max-sm:hidden"),
        Column.new(key: "store", label: "Store", sort: false, width: "w-24 max-md:hidden")
      ].freeze

      def initialize(result:, filters:, query:, params: {})
        @result = result
        @query = query
        super(filters:, columns: COLUMNS, path: SearchSidebar::PATH, link: LINK, params:, fold: SearchSidebar::ID,
              name: "search", noun: "results")
      end

      def view_template
        return hint if @query.empty?
        return failure(@result) if @result && !@result.ok?

        super
      end

      private

      def hint
        p(class: "search-hint text-sm text-muted-foreground") do
          plain "Type words to look for in this store's items, units, documents, questions, commits and "
          plain "events, and in the stores above it. A word ending in * is a prefix; OR and NOT, in capitals, "
          plain "are operators."
        end
      end

      def row(found)
        href = ChorusUi.result_href(paths, found)
        tr(class: ROW, data: (href ? { keys_row: "", href: } : {})) do
          td(class: "#{CELL} ref font-mono text-xs text-muted-foreground") { found["ref"].to_s }
          td(class: "#{CELL} min-w-0") do
            if href
              a(href:, class: "title block truncate font-medium hover:no-underline after:absolute after:inset-0") do
                found["title"].to_s
              end
            else
              span(class: "title block truncate font-medium") { found["title"].to_s }
            end
            snippet(found["snippet"])
          end
          td(class: "#{CELL} type text-xs text-muted-foreground max-sm:hidden") { found["type"].to_s }
          td(class: "#{CELL} store text-xs text-muted-foreground max-md:hidden") { found["store"].to_s }
        end
      end

      def snippet(text)
        parts = ChorusUi.snippet_parts(text)
        return if parts.empty?

        p(class: "snippet m-0 line-clamp-2 text-xs text-muted-foreground") do
          parts.each do |part, marked|
            marked ? mark(class: "rounded-sm bg-warning/30 px-0.5 text-foreground") { part } : plain(part)
          end
        end
      end
    end
  end
end
