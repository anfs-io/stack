# frozen_string_literal: true

module Views
  module Items
    # What waits on the person (anfs-xhlj S3 C, 15): every project's items with needs: person (not
    # done or dropped), the longest waiting first, each with its whole ask; then what waits in the
    # anfs inbox (answered there: anfs inbox). On a desktop they are a list (J/K, Enter); on a phone
    # one at a time (?at=), with Previous and Next, as a queue is worked through.
    class Waiting < Phlex::HTML
      include Parts

      # results: [[project, chorus list's result]]; at: the phone's card (from 0); multi: several
      # projects (each card names its own)
      def initialize(results:, inbox:, at: 0, multi: false)
        @results = results
        @inbox = inbox
        @at = at
        @multi = multi
      end

      def view_template
        @results.map(&:last).each { failure(it) unless it&.ok? }
        waiting = @results.flat_map do |project, result|
          result&.ok? ? ChorusUi.waiting(Array(result.rows)).map { [project, it] } : []
        end
        @waiting = waiting.sort_by { |_, item| ChorusUi.date(item["created"]) }
        @at = @at.clamp(0, [@waiting.size - 1, 0].max)
        @back = @at.zero? ? "/items/waiting" : "/items/waiting?at=#{@at}" # an item's way back here
        section(class: "items-waiting-list max-w-3xl", aria_label: "Items waiting on you") do
          next p(class: "text-sm text-muted-foreground") { "Nothing waits on you." } if @waiting.empty?

          stepper
          @waiting.each_with_index { |(project, item), index| card(project, item, index) }
        end
        inbox
      end

      private

      # The phone's: which of how many, Previous and Next
      def stepper
        div(class: "mb-3 flex items-center gap-2 sm:hidden") do
          step("Previous", @at - 1) if @at.positive?
          span(class: "flex-1 text-center text-sm text-muted-foreground tabular-nums") do
            "#{@at + 1} of #{@waiting.size}"
          end
          step("Next", @at + 1) if @at < @waiting.size - 1
        end
      end

      def step(label, at)
        render RubyUI::Link.new(href: "/items/waiting?at=#{at}", variant: :outline, class: "min-h-11 px-4") { label }
      end

      def card(project, item, index)
        repo = (project.repo if @multi)
        render RubyUI::Card.new(class: "items-waiting mb-3 rounded-lg p-4 shadow-xs " \
                                       "#{"max-sm:hidden" unless index == @at}",
                                data: row_data(item, repo:)) do
          p(class: "m-0 flex flex-wrap items-center gap-x-2 text-xs text-muted-foreground") do
            span(class: "font-mono") { item["id"] }
            span { "·" }
            span { item["unit"].to_s }
            if @multi
              span { "·" }
              span { project.label }
            end
            span(class: "ml-auto tabular-nums", title: "created #{item["created"]}") do
              ChorusUi.age(item["created"]).then { it == "today" ? "today" : "#{it} ago" }
            end
          end
          a(href: item_href(item["id"], repo), class: "mt-1 block text-base font-semibold leading-snug") do
            item["title"]
          end
          div(class: "mt-2 rounded-r-md border-l-4 border-warning bg-muted px-3 py-2") do
            render Views::Markdown.new(ChorusUi.ask(item))
          end
        end
      end

      def inbox
        unless @inbox&.ok?
          return p(class: "mt-6 text-sm text-muted-foreground") do
            "The inbox could not be read: #{@inbox.error}"
          end
        end

        rows = Array(@inbox.rows)
        return p(class: "mt-6 text-sm text-muted-foreground") { "Nothing waits in the inbox." } if rows.empty?

        h2(class: "mt-6 text-base font-semibold") { "The inbox" }
        p(class: "muted") do
          plain "Answered in the inbox's own way: "
          code { "anfs inbox" }
        end
        div(class: "scroll") do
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
end
