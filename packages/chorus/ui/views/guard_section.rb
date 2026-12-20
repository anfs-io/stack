# frozen_string_literal: true

module Views
  module Chorus
    # Chorus's section of a space's page (ChorusUi::Guard.facts): the guard in effect on the space's
    # docs store (the space's own guard: in space.yml, or this machine's CHORUS_LEVEL when it wins)
    # and the repos it covers. The store itself is dsm's section (Records).
    class GuardSection < Phlex::HTML
      TERM = "text-muted-foreground"

      def initialize(facts:)
        @facts = facts
      end

      def view_template
        dl(class: "chorus-guard m-0 grid grid-cols-[max-content_minmax(0,1fr)] gap-x-4 gap-y-2 text-sm") do
          dt(class: TERM) { "Level" }
          dd(class: "m-0 min-w-0", data: { guard: @facts.level }) do
            code(class: "text-xs") { @facts.level }
            span(class: "ml-2 text-xs text-muted-foreground") { where }
          end
          dt(class: TERM) { "Covers" }
          dd(class: "chorus-guarded m-0 min-w-0 [overflow-wrap:anywhere]") do
            @facts.repos.empty? ? span(class: "muted") { "no repository here" } : plain(@facts.repos.join(", "))
          end
        end
      end

      private

      def where
        return "this machine's CHORUS_LEVEL" unless @facts.level_from == "file"

        @facts.from == "own" ? "the space's guard (space.yml)" : "the guard of #{@facts.from} (space.yml)"
      end
    end
  end
end
