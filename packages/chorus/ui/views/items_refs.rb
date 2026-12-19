# frozen_string_literal: true

module Views
  module Items
    # An item's (or unit's) references across stores (anfs-ivt4w; chorus FORMAT.md 2.11): what it
    # names (chorus show's refs: its front matter's refs:, the ids in its text, its links to items)
    # and what names it (backlinks, from every store on the machine), each a link to its page in its
    # own store (?repo=). A reference that resolves nowhere, and a bare id whose prefix is several
    # stores', are said so.
    class Refs < Phlex::HTML
      include Parts

      TYPES = { "item" => "item", "unit" => "unit", "doc" => "doc", "notice" => "notice" }.freeze
      VIA = { "refs" => "front matter", "prose" => "text", "link" => "link" }.freeze

      # record: chorus show --json's; repo: the page's store; back: the way back the links carry
      def initialize(record:, repo: nil, back: nil)
        @out = Array(record["refs"])
        @in = Array(record["backlinks"])
        @repo = repo
        @back = back
      end

      def view_template
        return if @out.empty? && @in.empty?

        section(class: "items-section items-refs") do
          h2(class: "items-section-title") { "References" }
          list("Names", "names", @out) unless @out.empty?
          list("Named by", "named-by", @in) unless @in.empty?
        end
      end

      private

      def list(title, key, refs)
        h3(class: "mt-3 mb-1 text-sm font-medium text-muted-foreground") { title }
        ul(class: "m-0 list-none space-y-1 p-0", data: { refs: key }) { refs.each { entry(it) } }
      end

      # The kind on the left; the link (its id, then its title, two lines at most), then a line of
      # what is known of it: its store (another's), not found, ambiguous, how it is named
      def entry(ref)
        li(class: "items-ref grid grid-cols-[2.5rem_minmax(0,1fr)] gap-x-2 text-sm",
           data: { store: ref["store"], type: ref["type"], via: ref["via"] }) do
          span(class: "pt-0.5 text-xs font-medium text-muted-foreground") { TYPES.fetch(ref["type"], ref["type"].to_s) }
          div(class: "min-w-0") do
            target(ref)
            div(class: "flex flex-wrap items-center gap-x-2 text-xs text-muted-foreground") do
              store(ref)
              badge("not found", "warn") if ref["resolved"] == false
              badge("ambiguous prefix", "warn", title: "Its prefix is several stores': qualify it") if ref["ambiguous"]
              span { VIA.fetch(ref["via"].to_s.split(",").first, ref["via"].to_s) }
            end
          end
        end
      end

      def target(ref)
        href = href_of(ref)
        label = ref["id"].to_s
        title = ref["title"] if ref["title"] && ref["title"] != label
        if href
          a(href:, class: "line-clamp-2 [overflow-wrap:anywhere]") do
            code(class: "font-mono text-xs") { label }
            plain " #{title}" if title
          end
        else
          code(class: "font-mono text-xs [overflow-wrap:anywhere]") { label }
        end
      end

      # Its store, when it is not the page's
      def store(ref)
        return if ref["repo"].nil? || ref["repo"] == @repo

        span(title: ref["store_id"].to_s) { ref["store"].to_s }
      end

      def href_of(ref)
        return unless ref["resolved"] != false && ref["repo"]

        repo = ref["repo"].include?("/") ? ref["repo"] : false
        case ref["type"]
        when "item" then Anfs::Back.link(paths.item_path(ref["id"], repo:), @back, plain: paths.items_path)
        when "unit" then paths.unit_path(ref["id"], repo:)
        when "notice" then paths.notice_path(ref["id"], repo:)
        else paths.doc_path(ref["id"], repo:)
        end
      end
    end
  end
end
