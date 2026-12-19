# frozen_string_literal: true

module Views
  # A unit's page (/units/<unit>; the Roda conventions: a resource with a page of its own is a
  # top-level path; anfs-n5llj): what it is (its objective, its file's text), its items (the list's
  # own component, filtered to the unit: the open ones, sorted as asked), its feature catalog and
  # its documents, as sections; a link to the whole filterable list. One Turbo frame, which the
  # list's headers and pager reload.
  module Units
    class Show < Phlex::HTML
      include Views::Items::Parts

      register_element :turbo_frame

      # unit: the record (chorus show <unit>); list: the items read and filtered to it (ChorusUi::Filters);
      # features: chorus features <unit>; detail: store show (what each priority means)
      # graph: chorus graph --unit <unit>'s result (the unit's open items and what they wait on)
      def initialize(unit:, record:, list:, filters:, features:, detail: nil, params: {}, graph: nil)
        @graph = graph
        @unit = unit
        @record = record
        @list = list
        @filters = filters
        @features = features
        @detail = detail
        @params = params
      end

      def view_template
        render Views::Crumbs.new(trail: [["Work", nil], ["Items", paths.items_path], [@unit, nil]])
        return failure(@record) unless @record&.ok?

        @rows = @record.rows
        turbo_frame(id: Views::Items::FRAME, target: "_top") do
          article(class: "units-unit", data: { keys_back: paths.items_path }) do
            heading
            div(class: "mt-4 grid gap-6 lg:grid-cols-[minmax(0,1fr)_17rem]") do
              div(class: "min-w-0") do
                items
                graph
                catalog
                render Views::Docs::Section.new(record: @rows, of: "unit")
                about
              end
              aside(class: "items-properties hidden lg:block", aria_label: "Properties") { properties }
            end
          end
        end
      end

      private

      def heading
        header do
          p(class: "m-0 flex flex-wrap items-center gap-x-2 text-sm text-muted-foreground") do
            span { "Unit" }
            code(class: "font-mono text-xs") { @unit }
            span { "·" }
            span { @rows["state"].to_s }
          end
          h1(class: "m-0 mt-1 text-xl font-semibold leading-snug text-balance") { @unit }
          p(class: "units-objective m-0 mt-1 max-w-3xl text-muted-foreground") { objective } if objective
        end
      end

      def objective = @rows.dig("fields", "objective") || @rows["title"]

      def items
        section(class: "items-section units-items") do
          h2(class: "items-section-title flex items-baseline gap-3") do
            plain "Items"
            a(href: paths.items_path(unit: @unit), class: "text-sm font-normal text-primary",
              data: { turbo_frame: "_top" }) { "All of them, filtered ›" }
          end
          render Views::Items::List.new(result: @list, filters: @filters, path: paths.unit_path(@unit, repo: false),
                                        params: @params)
        end
      end

      def graph
        @back = paths.unit_path(@unit) # its links' way back: the unit's page
        render Views::Items::Graph.new(result: @graph, back: @back, title: "Dependencies of its open items") if @graph
      end

      def catalog
        return unless @features&.ok? && Array(@features.rows).any?

        section(class: "items-section units-catalog") do
          render Views::Items::Catalog.new(unit: @unit, result: @features, project_detail: @detail, crumbs: false)
        end
      end

      # Its file's text: the sections chorus does not show otherwise (its generated item list left out)
      def about
        sections = ChorusUi.sections(@rows["body"]).reject { %w[Items Features].include?(it.first) }
        return if sections.empty?

        section(class: "items-section units-about") do
          h2(class: "items-section-title") { "About" }
          sections.each do |title, text|
            h3(class: "mt-4 text-base font-semibold") { title } unless title.empty?
            render Views::Markdown.new(text)
          end
        end
      end

      def properties
        dl(class: "items-facts m-0 grid grid-cols-[max-content_1fr] gap-x-4 gap-y-2 text-sm") do
          dt(class: "text-muted-foreground") { "State" }
          dd(class: "m-0") { @rows["state"].to_s }
          (@rows["fields"] || {}).except("objective").each do |key, value|
            dt(class: "text-muted-foreground") { key.tr("_", " ").capitalize }
            dd(class: "m-0 min-w-0 [overflow-wrap:anywhere]") { value.to_s }
          end
          dt(class: "text-muted-foreground") { "Decisions" }
          dd(class: "m-0") { a(href: paths.decisions_path(unit: @unit)) { "This unit's ›" } }
        end
      end
    end
  end
end
