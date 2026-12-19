# frozen_string_literal: true

module Views
  module Items
    # Chorus's section of a space's page (anfs-qen3r; ChorusUi::Space.facts): the space's stores
    # (the docs store: its prefix and id, whose it is, this space's or inherited; the register), the
    # guard in effect (this machine's CHORUS_LEVEL when it wins) and the repos it covers, the open
    # items, the notices in force for the space, and links to Items, Register and Search on that
    # store.
    class SpaceSection < Phlex::HTML
      include Parts

      TERM = "text-muted-foreground"
      NOTICES_SHOWN = 5

      def initialize(facts:)
        @facts = facts
      end

      def view_template
        div(class: "chorus-space flex min-w-0 flex-col gap-3 text-sm") do
          next unlisted unless @facts.project

          dl(class: "m-0 grid grid-cols-[max-content_minmax(0,1fr)] gap-x-4 gap-y-2") do
            store
            register
            guard
            items
            notices
          end
          links
        end
      end

      private

      def repo = @facts.project.repo
      def detail = @facts.detail&.ok? ? @facts.detail.rows.to_h : {}

      def unlisted
        p(class: "muted m-0") do
          plain "Its docs store "
          code(class: "text-xs") { @facts.docs["repository"] }
          plain " is not one chorus lists (chorus store list)."
        end
      end

      def term(text) = dt(class: TERM) { text }

      def store
        term "Docs store"
        dd(class: "m-0 min-w-0 [overflow-wrap:anywhere]", data: { store: repo }) do
          strong(class: "font-medium") { detail["prefix"] || @facts.project.name }
          code(class: "ml-2 text-xs text-muted-foreground") { detail["id"] } if detail["id"]
          span(class: "block text-xs text-muted-foreground") do
            plain "#{repo}, "
            whose
          end
        end
      end

      def register
        reg = detail["register"].to_s
        return if reg.empty?

        term "Register"
        dd(class: "m-0 min-w-0 [overflow-wrap:anywhere]", data: { register: reg }) { code(class: "text-xs") { reg } }
      end

      def whose
        from = @facts.docs["from"].to_s
        return plain("this space's") if from == "own"

        plain "inherited from "
        a(href: paths.space_path(from)) { from }
      end

      def guard
        level = detail["level"]
        return unless level

        term "Guard"
        dd(class: "m-0 min-w-0", data: { guard: level }) do
          code(class: "text-xs") { level }
          span(class: "ml-2 text-xs text-muted-foreground") do
            detail["level_from"] == "file" ? "the store's space's guard (space.yml)" : "this machine's CHORUS_LEVEL"
          end
          covered
        end
      end

      # The repos the guard covers (store show's repos), by id
      def covered
        ids = Array(detail["repos"]).map { it["id"].to_s }.reject(&:empty?)
        span(class: "chorus-guarded block text-xs text-muted-foreground [overflow-wrap:anywhere]") do
          ids.empty? ? plain("no repository here") : plain("on #{ids.join(", ")}")
        end
      end

      def items
        term "Open items"
        dd(class: "m-0") do
          next span(class: "muted") { "could not be read" } unless @facts.list&.ok?

          open = @facts.open_items
          a(href: paths.items_path(repo:), class: "chorus-open font-medium") { open.size.to_s }
          waiting = ChorusUi.waiting(open).size
          span(class: "ml-2 text-xs text-muted-foreground") { "#{waiting} waiting on you" } if waiting.positive?
        end
      end

      def notices
        term "In force"
        dd(class: "m-0 min-w-0") do
          next span(class: "muted") { "could not be read" } unless @facts.notices&.ok?

          list = @facts.in_force
          next span(class: "muted") { "no notices in force" } if list.empty?

          ul(class: "chorus-in-force m-0 flex list-none flex-col gap-1 p-0") do
            list.first(NOTICES_SHOWN).each do |row|
              li(class: "min-w-0 truncate") do
                a(href: paths.notice_path(row["id"], repo:), title: row["summary"]) { row["title"].to_s }
              end
            end
            li(class: "text-xs text-muted-foreground") { "and #{list.size - NOTICES_SHOWN} more" } if
              list.size > NOTICES_SHOWN
          end
        end
      end

      def links
        nav(class: "chorus-links flex flex-wrap gap-2", aria_label: "Chorus on this store") do
          [["Items", paths.items_path(repo:)], ["Register", paths.register_path(repo:)],
           ["Search", paths.search_path(repo:)]].each do |label, href|
            a(href:, class: "inline-flex h-8 items-center rounded-md border border-border px-3 hover:bg-muted " \
                            "hover:no-underline pointer-coarse:h-11") { label }
          end
        end
      end
    end
  end
end
