# frozen_string_literal: true

module Views
  module Items
    # The dependency graph of after: (anfs-rbv2c; chorus graph --json), on an item's page (its graph
    # both ways) and a unit's (its open items and what they wait on): the Mermaid flowchart
    # (core/ui's diagram), then the same as layers, each item a link (the diagram's nodes are not:
    # mermaid's strict security), with its depth and how many it unblocks. Nothing when there is no
    # graph, or chorus has no graph command (before 0.31).
    class Graph < Phlex::HTML
      include Parts

      # result: chorus graph's; id: the page's item (nil on a unit's); back: the way back its links carry
      def initialize(result:, id: nil, back: nil, title: "Dependencies")
        @result = result
        @id = id
        @back = back
        @title = title
      end

      def view_template
        return unless @result&.ok?

        @rows = Array(@result.rows)
        return unless ChorusUi::Graph.any?(@rows)

        section(class: "items-section items-graph", data: { graph: @id || "unit" }) do
          h2(class: "items-section-title") { @title }
          summary
          render Views::Markdown.new("```mermaid\n#{ChorusUi::Graph.mermaid(@rows)}\n```")
          layers
        end
      end

      private

      # The item's own place: what is in its way, its depth, what it unblocks
      def summary
        own = @rows.find { it["root"] }
        return p(class: "muted text-sm") { "#{@rows.count { it["depth"] }} open items; layer 0 can start." } unless own

        p(class: "items-graph-summary m-0 mb-2 text-sm text-muted-foreground") do
          if own["depth"].nil?
            plain "Closed."
          elsif Array(own["blocked_by"]).any?
            plain "Waits on #{own["blocked_by"].size}; depth #{own["depth"]}"
          else
            plain "Nothing open in its way: it can start"
          end
          plain "; unblocks #{own["unblocks"]}." if own["unblocks"].to_i.positive?
        end
      end

      def layers
        ol(class: "items-graph-layers m-0 mt-2 list-none space-y-2 p-0 text-sm") do
          ChorusUi::Graph.layers(@rows).each do |depth, rows|
            li(data: { layer: depth.nil? ? "closed" : depth }) do
              h3(class: "m-0 mb-1 text-xs font-semibold text-muted-foreground") do
                plain depth.nil? ? "Closed" : "Layer #{depth}"
                plain ": can start" if depth&.zero?
              end
              ul(class: "m-0 list-none space-y-1 p-0") { rows.each { node(it) } }
            end
          end
        end
      end

      def node(row)
        li(class: "flex min-w-0 items-baseline gap-2", data: { id: row["id"] }) do
          state_icon(row)
          a(href: item_href(row["id"]), class: "shrink-0 font-mono text-xs") { row["id"] }
          span(class: "min-w-0 truncate #{"font-semibold" if row["root"]}", title: row["title"]) { row["title"].to_s }
          if row["unblocks"].to_i.positive?
            span(class: "shrink-0 text-xs text-muted-foreground tabular-nums") { "unblocks #{row["unblocks"]}" }
          end
          badge("cycle", "warn", title: "In a loop of after:: chorus lint") if row["cycle"]
        end
      end
    end
  end
end
