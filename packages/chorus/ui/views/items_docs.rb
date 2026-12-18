# frozen_string_literal: true

module Views
  # The project's documents (chorus format 2.1, FORMAT.md 2.9; anfs-v19zc): Documents (/docs: chorus
  # docs, every typed document but the logs, filtered by type, status, unit, tag and month, each
  # row its title and, under it, what it concluded), Decisions (/docs/decisions: chorus decisions,
  # every ADR and every unit's decision as one log, newest first) and a document's page
  # (/docs/<path>: chorus show <path>, its relations both ways beside its text).
  module Docs
    STATUS_TONES = { "proposed" => "warn", "draft" => "warn", "superseded" => "mute", "deprecated" => "mute",
                     "rejected" => "mute" }.freeze
    FRAME = "docs-page"
    LINK = { turbo_frame: FRAME, turbo_action: "advance" }.freeze

    # What every page here uses: the status badge, a link to a path in the source
    module Parts
      include Views::Items::Parts

      def status(value) = value ? badge(value, STATUS_TONES.fetch(value, "mute")) : nil

      # A path in the source (chorus's relations: items/<id>-<slug>.md, units/<unit>.md#d2,
      # notes/x.md) as the page that shows it: an item's, a unit's (its anchor kept), else the document's
      def source_href(ref)
        path, anchor = ref.to_s.split("#", 2)
        href = if (id = path[ChorusUi::ITEM_FILE, 1]) then paths.item_path(id)
               elsif (unit = path[ChorusUi::UNIT_FILE, 1]) then paths.unit_path(unit)
               else paths.doc_path(path)
               end
        anchor ? "#{href}##{anchor}" : href
      end

      def source_link(ref, text = ref) = a(href: source_href(ref)) { text }

      def doc_link(row)
        a(href: paths.doc_path(row["path"]), class: "font-medium") { row["title"] || row["path"] }
      end
    end

    # The frame: the two views as tabs and the project; one Turbo frame, which the filter form and
    # the pager reload, so the URL is the view
    class Page < Phlex::HTML
      include Parts

      register_element :turbo_frame

      def initialize(project:, projects:, failed:, view:, here:, may_act: true)
        @project = project
        @projects = projects
        @failed = failed
        @view = view
        @here = here
        @may_act = may_act
      end

      def view_template
        section(id: "docs") do
          turbo_frame(id: FRAME, target: "_top") do
            header(class: "items-head mb-3 flex flex-wrap items-center gap-x-4 gap-y-2") do
              h1(class: "sr-only") { "Documents" }
              render Views::PageTabs.new(tabs:, current: tabs.map(&:last).find { here?(it) }, label: "Documents")
              project_setting
            end
            next no_project unless @project

            render @view
          end
        end
      end

      private

      # The two views (plugin.rb's paths: the project when the page named one)
      def tabs = [["Documents", paths.docs_path], ["Decisions", paths.decisions_path]]

      def here?(href) = href.split("?").first == @here.split("?").first
    end

    # The filters: a select per filter (its choices the rows'), the search, Apply (sent on change
    # with JS: the Items filter controller's auto-submit is not needed for a form this small)
    class FilterForm < Phlex::HTML
      def initialize(filters:, path:, noun:)
        @filters = filters
        @path = path
        @noun = noun
      end

      def view_template
        form(method: "get", action: @path, class: "docs-filters mb-3 flex flex-wrap items-end gap-2",
             data: { turbo_frame: FRAME, turbo_action: "advance" }) do
          @filters.kept.each { |name, value| input(type: "hidden", name:, value:) } # the project
          @filters.declared.each { select_for(it) }
          label(class: "flex flex-col gap-1 text-xs text-muted-foreground") do
            span { "Search" }
            render RubyUI::Input.new(type: :search, name: "q", value: @filters.query, autocomplete: "off",
                                     placeholder: "Title, description or path…", aria_label: "Search",
                                     maxlength: ChorusUi::DocFilters::QUERY_MAX, data: { keys_filter: "" },
                                     class: "h-8 w-56 max-sm:w-full pointer-coarse:h-11")
          end
          render RubyUI::Button.new(type: :submit, variant: :secondary, size: :sm) { "Apply" }
          a(href: @filters.cleared(@path), class: "self-center text-sm", data: LINK) { "Clear" } if @filters.any?
          span(class: "docs-count self-center text-xs text-muted-foreground tabular-nums") { count }
        end
      end

      private

      def select_for(filter)
        choices = @filters.choices(filter)
        return if choices.empty?

        label(class: "flex flex-col gap-1 text-xs text-muted-foreground") do
          span { filter.label }
          render RubyUI::NativeSelect.new(name: filter.key, class: "h-8 bg-background pointer-coarse:h-11") do
            option(value: "") { "Any" }
            choices.each { |value| option(value:, selected: @filters.selected[filter.key] == value) { value } }
          end
        end
      end

      def count
        shown = @filters.apply.size
        total = @filters.rows.size
        shown == total ? "#{total} #{@noun}" : "#{shown} of #{total} #{@noun}"
      end
    end

    # Documents: one row each, its title and under it its description (what it concluded); its
    # type, date, status and unit. Newest first, paged.
    class List < Phlex::HTML
      include Parts

      CELL = "px-3 py-1.5 align-top max-sm:border-0 max-sm:p-0"

      def initialize(result:, filters:, params: {})
        @result = result
        @filters = filters
        @params = params
      end

      def view_template
        return failure(@result) unless @result&.ok?

        render FilterForm.new(filters: @filters, path: "/docs", noun: "documents")
        rows = ChorusUi.docs_ordered(@filters.apply)
        return p(class: "muted items-none") { "No document matches." } if rows.empty?

        pager = Anfs::Pager.new(rows, path: "/docs", params: @params)
        div(class: "items-list overflow-hidden rounded-lg border border-border bg-background shadow-xs") do
          render RubyUI::Table.new(class: "docs-table table-fixed max-sm:block") do
            render RubyUI::TableHeader.new(class: "bg-muted/40 max-sm:hidden") do
              render RubyUI::TableRow.new(class: "hover:bg-transparent") do
                %w[Document Type Date Status Unit].zip(["", "w-24", "w-28", "w-28", "w-36 max-md:hidden"])
                                                  .each do |text, width|
                  render RubyUI::TableHead.new(class: "px-3 text-xs #{width}") { text }
                end
              end
            end
            render(RubyUI::TableBody.new(class: "max-sm:block")) { pager.rows.each { row(it) } }
          end
        end
        render Views::Pager.new(pager:, noun: "documents", label: "Documents pages", link: LINK)
      end

      private

      def row(doc)
        tr(class: "docs-row relative border-b border-border text-sm hover:bg-accent max-sm:flex max-sm:flex-wrap " \
                  "max-sm:gap-x-3 max-sm:px-3 max-sm:py-2",
           data: { keys_row: "", href: paths.doc_path(doc["path"]) }) do
          td(class: "#{CELL} max-sm:order-last max-sm:block max-sm:w-full") do
            a(href: paths.doc_path(doc["path"]), title: doc["path"],
              class: "block truncate font-medium hover:no-underline after:absolute after:inset-0") do
              doc["title"] || doc["path"]
            end
            div(class: "docs-description line-clamp-2 text-xs text-muted-foreground") do
              plain doc["description"] || attachment(doc)
            end
          end
          td(class: "#{CELL} text-xs") { doc["type"].to_s }
          td(class: "#{CELL} text-xs text-muted-foreground tabular-nums") { doc["date"].to_s }
          td(class: CELL) { status(doc["status"]) }
          td(class: "#{CELL} truncate text-xs text-muted-foreground max-md:hidden") { doc["unit"].to_s }
        end
      end

      # No description yet: what it belongs to, else its path
      def attachment(doc)
        doc["attached_to"] ? "#{doc["type"]} of #{doc["attached_to"]}" : doc["path"]
      end
    end

    # The decisions log: every ADR and every unit's decision, newest first; a decision opens where it
    # is written (an ADR's page, the unit's page at its heading)
    class Decisions < Phlex::HTML
      include Parts

      CELL = List::CELL

      def initialize(result:, filters:, params: {})
        @result = result
        @filters = filters
        @params = params
      end

      def view_template
        return failure(@result) unless @result&.ok?

        render FilterForm.new(filters: @filters, path: "/docs/decisions", noun: "decisions")
        rows = @filters.apply
        return p(class: "muted items-none") { "No decision matches." } if rows.empty?

        pager = Anfs::Pager.new(rows, path: "/docs/decisions", params: @params)
        div(class: "items-list overflow-hidden rounded-lg border border-border bg-background shadow-xs") do
          render RubyUI::Table.new(class: "decisions-table table-fixed max-sm:block") do
            render RubyUI::TableHeader.new(class: "bg-muted/40 max-sm:hidden") do
              render RubyUI::TableRow.new(class: "hover:bg-transparent") do
                [%w[Date w-28], %w[Decision w-32], %w[Status w-28], ["Unit", "w-36 max-md:hidden"], ["Title", ""]]
                  .each { |text, width| render RubyUI::TableHead.new(class: "px-3 text-xs #{width}") { text } }
              end
            end
            render(RubyUI::TableBody.new(class: "max-sm:block")) { pager.rows.each { row(it) } }
          end
        end
        render Views::Pager.new(pager:, noun: "decisions", label: "Decisions pages", link: LINK)
      end

      private

      def row(decision)
        href = source_href(decision["ref"])
        tr(class: "decision-row relative border-b border-border text-sm hover:bg-accent max-sm:flex max-sm:flex-wrap " \
                  "max-sm:gap-x-3 max-sm:px-3 max-sm:py-2",
           data: { keys_row: "", href:, kind: decision["kind"] }) do
          td(class: "#{CELL} text-xs text-muted-foreground tabular-nums") { decision["date"].to_s }
          td(class: "#{CELL} truncate font-mono text-xs") { label(decision) }
          td(class: CELL) { status(decision["status"]) }
          td(class: "#{CELL} truncate text-xs text-muted-foreground max-md:hidden") { decision["unit"].to_s }
          td(class: "#{CELL} max-sm:block max-sm:w-full") do
            a(href:, class: "block font-medium hover:no-underline after:absolute after:inset-0") { decision["title"] }
            superseded(decision)
          end
        end
      end

      def label(decision) = decision["kind"] == "unit" ? "#{decision["unit"]} #{decision["id"]}" : "ADR"

      def superseded(decision)
        by = Array(decision["superseded_by"])
        div(class: "text-xs text-muted-foreground") { "superseded by #{by.join(", ")}" } unless by.empty?
      end
    end

    # A document (chorus show <path>): its type, status and date, the title, what it concluded, then
    # its text on the left and its relations on the right, both ways (what it names and what names
    # it: the items, the decisions it records, the standards they justify, what supersedes it, what
    # links to it); on a phone the relations are folded under the title
    class Document < Phlex::HTML
      include Parts

      def initialize(result:, path:)
        @result = result
        @path = path
      end

      def view_template
        render Views::Crumbs.new(trail: [["Work", nil], ["Documents", paths.docs_path], [title, nil]])
        return failure(@result) unless @result&.ok?

        @doc = @result.rows
        article(class: "docs-document", data: { keys_back: paths.docs_path }) do
          heading
          div(class: "mt-4 grid gap-6 lg:grid-cols-[minmax(0,1fr)_19rem]") do
            div(class: "min-w-0 max-w-3xl") { render Views::Markdown.new(body) }
            aside(class: "items-properties hidden lg:block", aria_label: "Relations") { relations }
          end
        end
      end

      private

      def title = @result&.ok? ? (@result.rows["title"] || @path) : @path

      def heading
        header do
          p(class: "m-0 flex flex-wrap items-center gap-x-2 text-sm text-muted-foreground") do
            span(class: "font-medium text-foreground") { @doc["type"].to_s }
            status(@doc["status"])
            span(class: "tabular-nums") { @doc["date"] } if @doc["date"]
            code(class: "font-mono text-xs") { @doc["id"] }
          end
          h1(class: "m-0 mt-1 text-xl font-semibold leading-snug text-balance") { title }
          p(class: "docs-lead m-0 mt-1 text-muted-foreground") { @doc["description"] } if @doc["description"]
          superseded
          details(class: "items-properties-fold mt-2 lg:hidden") do
            summary(class: "inline-flex min-h-11 cursor-pointer items-center text-sm text-primary") { "Relations" }
            relations
          end
        end
      end

      def superseded
        by = Array(@doc["superseded_by"])
        return if by.empty?

        div(class: "mt-3 rounded-r-md border-l-4 border-warning bg-muted px-4 py-2 text-sm") do
          plain "Superseded by "
          list(by)
        end
      end

      # Its text, the title line left out (shown above)
      def body = @doc["body"].to_s.sub(/\A\s*# [^\n]*\n/, "")

      def relations
        dl(class: "items-facts m-0 grid grid-cols-[max-content_1fr] gap-x-4 gap-y-2 text-sm") do
          fact("Unit") { unit_link(@doc["unit"]) } if @doc["unit"]
          fact("Attached to") { a(href: attached_href) { @doc["attached_to"] } } if @doc["attached_to"]
          fact("Updated") { plain @doc["updated"].to_s } if @doc["updated"]
          fact("Decided by") { plain @doc["decision_makers"].to_s } if @doc["decision_makers"]
          fact("Written by") { plain @doc["generated"].to_s } if @doc["generated"]
          fact("Verified") { plain @doc["verified"].to_s } if @doc["verified"]
          fact("Tags") { plain Array(@doc["tags"]).join(", ") } if Array(@doc["tags"]).any?
          refs("Items", Array(@doc["items"]).map { paths.item_path(it) }, Array(@doc["items"]))
          sources("Decisions", @doc["decisions"])
          sources("Justifies", @doc["justifies"])
          sources("Supersedes", @doc["supersedes"])
          sources("Superseded by", @doc["superseded_by"])
          sources("Linked from", @doc["linked_from"])
          sources("Links to", @doc["links_to"])
        end
      end

      # The record it is attached to: an item's id, a unit's name
      def attached_href
        id = @doc["attached_to"]
        ChorusUi::ID.match?(id) ? paths.item_path(id) : paths.unit_path(id)
      end

      def fact(term, &)
        dt(class: "text-muted-foreground") { term }
        dd(class: "m-0 min-w-0 [overflow-wrap:anywhere]", &)
      end

      def sources(term, refs)
        refs = Array(refs)
        return if refs.empty?

        fact(term) { list(refs) }
      end

      def refs(term, hrefs, texts)
        return if hrefs.empty?

        fact(term) do
          hrefs.zip(texts).each_with_index do |(href, text), index|
            plain ", " if index.positive?
            a(href:) { text }
          end
        end
      end

      def list(refs)
        ul(class: "m-0 list-none space-y-0.5 p-0") { refs.each { |ref| li { source_link(ref) } } }
      end
    end

    # An item's or a unit's documents (show's documents: its typed attachments, the documents that
    # name it, a unit's items' and a unit's own), as a section of its page: type, title and what it
    # concluded, and how it relates
    class Section < Phlex::HTML
      include Parts

      def initialize(record:, of: "item")
        @docs = ChorusUi.documents(record)
        @of = of
      end

      def view_template
        return if @docs.empty?

        section(class: "items-section docs-section") do
          h2(class: "items-section-title") { "Documents" }
          ul(class: "m-0 list-none space-y-2 p-0") { @docs.each { entry(it) } }
        end
      end

      private

      def entry(doc)
        li(class: "docs-entry text-sm", data: { type: doc["type"], relation: doc["relation"] }) do
          div(class: "flex flex-wrap items-baseline gap-x-2") do
            span(class: "text-xs font-medium text-muted-foreground") { doc["type"].to_s }
            doc_link(doc)
            status(doc["status"])
            span(class: "text-xs text-muted-foreground tabular-nums") { doc["date"].to_s } if doc["date"]
            note(doc)
          end
          div(class: "text-xs text-muted-foreground") { doc["description"] } if doc["description"]
        end
      end

      # How it relates, when it is not simply this one's attachment
      def note(doc)
        return if doc["relation"] == "attached"

        text = ChorusUi::RELATIONS.fetch(doc["relation"], doc["relation"].to_s)
        text = "#{text} (#{doc["attached_to"]})" if doc["relation"] == "item" && doc["attached_to"]
        span(class: "text-xs text-muted-foreground") { text }
      end
    end
  end
end
