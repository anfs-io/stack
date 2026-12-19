# frozen_string_literal: true

module Views
  module Items
    # One item (anfs-xhlj S3 B): its id, state and unit, the title, what it needs from you (the whole
    # ask, once), then the body on the left and its properties on the right; on a phone the
    # properties are folded under the title. The commits are folded to a line ("11 commits, all
    # merged"), the Log after them. Above it the breadcrumb, Work › Items › its id (anfs-6vcb), Items
    # going back to the page it was opened from as it was (back: ChorusUi.back's, else the list);
    # its links to other items carry the same way back.
    class Item < Phlex::HTML
      include Parts

      # questions: chorus questions <id>'s result (the answer panel: Answers), nil none read
      # graph: chorus graph <id>'s result (its Dependencies section), nil none read
      def initialize(result:, id: nil, back: "/items", questions: nil, repo: nil, may_act: true, graph: nil)
        @result = result
        @graph = graph
        @repo = repo
        @id = id
        @back = back
        @questions = questions
        @may_act = may_act
      end

      def view_template
        render Views::Crumbs.new(trail: ChorusUi.trail(@back, @id || @result&.rows&.dig("id"), paths.items_path))
        return failure(@result) unless @result&.ok?

        @item = @result.rows
        # The item is the selection (S, P, ⌘. act on it); not drawn as a selected row
        article(class: "items-item", data: { **row_data(@item), item_page: "", keys_back: @back }) do
          heading
          needs
          side = questions? ? "lg:grid-cols-[minmax(0,1fr)_22rem]" : "lg:grid-cols-[minmax(0,1fr)_17rem]"
          div(class: "mt-4 grid gap-6 #{side}") do
            div(class: "min-w-0 max-w-3xl") do
              sections
              render Graph.new(result: @graph, id: @item["id"], back: @back) if @graph
              render Views::Docs::Section.new(record: @item)
              render Refs.new(record: @item, repo: @repo, back: @back)
              timeline
            end
            # Beside the document: its questions (on a phone above it), then its properties
            # (it stays in view as the body scrolls, unless questions make it long)
            div(class: "items-side flex min-w-0 flex-col gap-4 max-lg:order-first lg:self-start " \
                       "#{"lg:sticky lg:top-16" unless questions?}") do
              render Answers.new(result: @questions, id: @item["id"], repo: @repo, may_act: @may_act) if @questions
              aside(class: "items-properties hidden lg:block", aria_label: "Properties") { properties }
            end
          end
        end
      end

      private

      def questions? = @questions&.ok? && Array(@questions.rows).any?

      def heading
        header(class: "items-item-head") do
          p(class: "m-0 flex flex-wrap items-center gap-x-2 text-sm text-muted-foreground") do
            state_icon(@item)
            code(class: "font-mono text-xs") { @item["id"] }
            span { "·" }
            span { ChorusUi::GROUP_LABELS.fetch(ChorusUi.column(@item), @item["state"].to_s) }
            if @item["unit"]
              span { "·" }
              unit_link(@item["unit"])
            end
          end
          h1(class: "m-0 mt-1 text-xl font-semibold leading-snug text-balance") { @item["title"] }
          # the phone's properties: folded under the title
          details(class: "items-properties-fold mt-2 lg:hidden") do
            summary(class: "inline-flex min-h-11 cursor-pointer items-center text-sm text-primary") { "Properties" }
            properties
          end
        end
      end

      def needs
        return unless @item["needs"] == "person"

        div(class: "items-needs mt-4 rounded-r-md border-l-4 border-warning bg-muted px-4 py-3") do
          p(class: "m-0 mb-1 text-sm font-semibold text-warning") { "Needs you" }
          render Views::Markdown.new(ChorusUi.ask(@item))
        end
      end

      def properties
        dl(class: "items-facts m-0 grid grid-cols-[max-content_1fr] gap-x-4 gap-y-2 text-sm") do
          fact("State") { plain @item["state"].to_s }
          fact("Progress") { progress_badge(@item) } if @item["progress"]
          fact("Kind") { plain @item["kind"].to_s }
          fact("Priority") { plain "P#{@item["priority"]}" } unless @item["priority"].nil?
          fact("Unit") { unit_link(@item["unit"]) } if @item["unit"]
          fact("Created") do
            plain [@item["created"], @item["closed"] && "closed #{@item["closed"]}"].compact.join(", ")
          end
          fact("Assignee") { plain @item["assignee"].to_s } if @item["assignee"]
          if (agent = ChorusUi.agent(@item))
            fact("Written by") { plain agent }
          end
          fact("Tags") { plain Array(@item["tags"]).join(", ") } if Array(@item["tags"]).any?
          tasks
          links("After", @item["after"])
          links("Blocked by", @item["blocked_by"])
          links("Blocks", @item["blocks"])
          graph_facts
          fact("Branch") { code(class: "text-xs [overflow-wrap:anywhere]") { ChorusUi.branch(@item) } }
          fact("Branches") { plain @item["branches"].join(", ") } if Array(@item["branches"]).any?
          fact("Repos") { plain Array(@item["repos"]).join(", ") } if Array(@item["repos"]).any?
        end
      end

      def fact(term, &)
        dt(class: "text-muted-foreground") { term }
        dd(class: "m-0 min-w-0", &)
      end

      def tasks
        return unless (text = ChorusUi.tasks(@item))

        fact("Tasks") do
          progress(value: @item["tasks_done"].to_i, max: @item["tasks_total"].to_i, class: "mr-1 w-16 align-middle")
          plain text
        end
      end

      # Ids, each its page; one of another store written <store id>:<id> is its id's (chorus show
      # finds an id of any store by its prefix)
      def links(term, ids)
        return if Array(ids).empty?

        fact(term) do
          ids.each_with_index do |id, index|
            plain ", " if index.positive?
            id.to_s.include?(":") ? a(href: item_href(id.split(":").last)) { id } : item_link(id)
          end
        end
      end

      # What chorus derives from after: (anfs-rbv2c), an open item's
      def graph_facts
        return if @item["depth"].nil?

        start = @item["depth"].zero? && !ChorusUi.blocked?(@item)
        fact("Depth") { plain(start ? "0, can start" : @item["depth"].to_s) }
        fact("Unblocks") { plain @item["unblocks"].to_s } if @item["unblocks"].to_i.positive?
      end

      # The body's sections, its needs paragraph left out (shown above, once)
      def sections
        ChorusUi.sections(ChorusUi.without_needs(@item["body"])).each do |title, text|
          next if title == "Log"

          section(class: "items-section") do
            h2(class: "items-section-title") { title } unless title.empty?
            render Views::Markdown.new(text)
          end
        end
      end

      # What git says (commit_log: each commit with its trailer), folded, then the Log as written
      def timeline
        section(class: "items-section items-timeline") do
          h2(class: "items-section-title") { "Timeline" }
          commits
          log = ChorusUi.sections(@item["body"]).find { |title, _| title == "Log" }
          render Views::Markdown.new(log.last) if log
          p(class: "muted") { "Nothing yet." } if !log && Array(@item["commit_log"]).empty?
        end
      end

      def commits
        log = Array(@item["commit_log"])
        return if log.empty?

        open = log.reject { it["merged"] }
        details(class: "items-commits mb-3", open: !open.empty?) do
          summary(class: "inline-flex min-h-9 cursor-pointer items-center text-sm") do
            plain "#{log.size} #{log.size == 1 ? "commit" : "commits"}, "
            plain open.empty? ? "all merged" : "#{open.size} not merged"
          end
          ul(class: "m-0 list-none space-y-1 p-0 text-sm") do
            log.each do |commit|
              li(class: "flex flex-wrap items-baseline gap-x-2") do
                code(class: "text-xs text-muted-foreground") { "#{commit["repo"]}@#{commit["sha"]}" }
                badge("not merged", "warn") unless commit["merged"]
                span(class: "min-w-0") { commit["subject"].to_s }
              end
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

      # back: the page it was opened from (ChorusUi.back's), its breadcrumb's Items; crumbs: false
      # inside the unit's page (a section of it)
      def initialize(unit:, result:, project_detail: nil, back: "/items", crumbs: true)
        @unit = unit
        @result = result
        @detail = project_detail
        @crumb = back
        @crumbs = crumbs
      end

      def view_template
        @back = paths.unit_path(@unit) # an item's way back: the unit's page
        render Views::Crumbs.new(trail: ChorusUi.trail(@crumb, "#{@unit}: features", paths.items_path)) if @crumbs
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
        div(class: "scroll") { catalog_table(rows) }
      end

      def catalog_table(rows)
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

        { keys_row: "", href: item_href(feature["item"]), id: feature["item"], write: paths.item_path(feature["item"]),
          action: "click->items--items#pick" }
      end

      def priority(feature)
        feature["priority"].nil? ? "" : span(class: "prio font-semibold") { "P#{feature["priority"]}" }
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
          a(href: item_href(feature["item"])) { feature["feature"] }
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
  end
end
