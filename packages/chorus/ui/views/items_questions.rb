# frozen_string_literal: true

module Views
  module Items
    # An item's questions (anfs-nvjor; chorus FORMAT.md 2.10: items/<id>.qa.yml, chorus questions
    # <id> --json): the answer panel, beside the document on its page, never in it. Each question a
    # form of its own (a partial save: what is answered is saved, the rest stays open), POST
    # /items/<id>/answers, which runs chorus answer as a job (the plugin's action "answer": the one
    # write path, an agent's too); the page is drawn again when it ends. bool a checkbox, select a
    # select, multi checkboxes, text a textarea; every one a note, and Discuss (back to a
    # conversation). What is answered says by whom and when, and can be changed. A viewer who may
    # not act reads the answers only.
    class Answers < Phlex::HTML
      include Parts

      FIELD = "w-full rounded-md border border-input bg-background px-2 py-1.5 text-sm"

      # repo: the project's (the form names it, as the S and P menus' do); action: where a form
      # posts (an item's answers; a notice's responses: Views::Register::Notice), title: the heading
      def initialize(result:, id:, repo: nil, may_act: true, action: nil, title: "Questions")
        @result = result
        @id = id
        @repo = repo
        @may_act = may_act
        @action = action
        @title = title
      end

      def view_template
        # quietly: every item's page reads its questions, and an older chorus has no such verb
        unless @result.nil? || @result.ok?
          return p(class: "items-qa-failed muted text-xs", title: @result.error.to_s) do
            "Its questions could not be read (chorus questions)."
          end
        end

        rows = Array(@result&.rows)
        return if rows.empty?

        open = rows.count { ChorusUi::Questions::OPEN.include?(it["state"]) }
        section(id: "qa", class: "items-qa", aria_label: @title) do
          header(class: "items-qa-head flex items-baseline gap-2") do
            h2(class: "m-0 text-[15px] font-semibold") { @title }
            span(class: "items-qa-count text-xs text-muted-foreground tabular-nums") do
              open.zero? ? "all answered" : "#{open} of #{rows.size} open"
            end
          end
          p(class: "items-qa-readonly muted text-xs") { "Read-only here." } unless @may_act
          rows.each { question(it) }
        end
      end

      private

      def question(row)
        article(id: ChorusUi::Questions.anchor(row), class: "items-qa-q", data: { state: row["state"] }) do
          p(class: "m-0 flex flex-wrap items-center gap-x-2 text-xs text-muted-foreground") do
            span(class: "font-mono font-medium text-foreground") { row["id"] }
            span { row["type"] }
            badge(row["state"], ChorusUi::Questions::STATE_TONES.fetch(row["state"], "mute"))
          end
          div(class: "items-qa-prompt mt-1 text-sm") { render Views::Markdown.new(row["prompt"].to_s) }
          editable?(row) ? form_of(row) : answered(row)
          said(row)
        end
      end

      def editable?(row) = @may_act && row["state"] != "withdrawn"

      # Read only: the answer and the note
      def answered(row)
        text = ChorusUi::Questions.answer_text(row)
        p(class: "items-qa-answer m-0 mt-1 text-sm font-medium") { text } if text
        p(class: "items-qa-note m-0 mt-1 text-sm text-muted-foreground") { row["note"] } if row["note"]
      end

      # Who answered, and when; who asked
      def said(row)
        p(class: "items-qa-said m-0 mt-1 text-xs text-muted-foreground") do
          if row["answered_by"]
            plain "#{row["state"] == "answered" ? "Answered" : row["state"].capitalize} by #{row["answered_by"]}, "
            time(datetime: row["answered_at"]) { row["answered_at"].to_s.sub("T", " ")[0, 16] }
            plain ". "
          end
          plain "Asked by #{row["asked_by"]}" if row["asked_by"]
          plain ", round #{row["round"]}" if row["round"]
        end
      end

      def form_of(row)
        form(method: "post", action: @action || paths.answers_path(@id),
             class: "items-qa-form mt-2 flex flex-col gap-2") do
          input(type: "hidden", name: "repo", value: @repo) if @repo
          input(type: "hidden", name: "q", value: row["id"])
          field(row)
          label(class: "flex flex-col gap-1 text-xs text-muted-foreground") do
            span { "Note" }
            textarea(name: "note", rows: 2, maxlength: ChorusUi::Questions::NOTE_MAX, class: FIELD,
                     aria_label: "#{row["id"]}: a note") { row["note"].to_s }
          end
          div(class: "flex flex-wrap gap-2") do
            render RubyUI::Button.new(type: :submit, size: :sm, name: "act", value: "answer",
                                      title: "chorus answer #{@id} #{row["id"]} ...") { "Save" }
            render RubyUI::Button.new(type: :submit, variant: :outline, size: :sm, name: "act", value: "discuss",
                                      title: "chorus answer #{@id} #{row["id"]} --discuss") { "Discuss" }
          end
        end
      end

      def field(row)
        case row["type"]
        when "bool" then bool(row)
        when "select" then select_of(row)
        when "multi" then multi(row)
        else
          textarea(name: "value", rows: 3, maxlength: ChorusUi::Questions::TEXT_MAX, class: FIELD,
                   aria_label: "#{row["id"]}: your answer") { row["value"].to_s }
        end
      end

      # Unticked is No: the hidden false goes when the box does not
      def bool(row)
        input(type: "hidden", name: "value", value: "false")
        label(class: "flex min-h-9 items-center gap-2 text-sm") do
          input(type: "checkbox", name: "value", value: "true", checked: row["value"] == true,
                class: "size-4 accent-[var(--accent)]")
          span { "Yes" }
        end
      end

      def select_of(row)
        render RubyUI::NativeSelect.new(name: "value", class: "h-9 bg-background",
                                        aria_label: "#{row["id"]}: choose") do
          option(value: "", selected: row["value"].nil?) { "Choose…" }
          Array(row["options"]).each { |choice| option(value: choice, selected: row["value"] == choice) { choice } }
        end
      end

      def multi(row)
        chosen = Array(row["value"])
        fieldset(class: "m-0 flex flex-col gap-1 border-0 p-0") do
          legend(class: "sr-only") { "#{row["id"]}: choose any" }
          Array(row["options"]).each do |option|
            label(class: "flex min-h-8 items-center gap-2 text-sm") do
              input(type: "checkbox", name: "value[]", value: option, checked: chosen.include?(option),
                    class: "size-4 accent-[var(--accent)]")
              span { option }
            end
          end
        end
      end
    end

    # The inbox (/items/questions): every open question of every project, the oldest asked first, a
    # list page of core/ui's parts (ChorusUi::QuestionFilters, a FilterSidebar, a ListTable in a
    # ListPage). A row's question opens it on its item's page, at its form. Reads the files through
    # chorus questions now; the index once anfs-adru2 lands.
    module Questions
      FRAME = "questions-page"
      LINK = { turbo_frame: FRAME, turbo_action: "advance" }.freeze
      PATH = "/items/questions"

      class Sidebar < Views::FilterSidebar
        ID = "question-filters"

        def initialize(filters:) = super(filters:, id: ID, path: PATH, frame: FRAME)

        private

        def hidden_fields
          hidden("repo", @filters.repo) if @filters.repo
          not_fields
          order_fields
        end

        def sections
          search(value: @filters.query, placeholder: "Search questions…", label: "Search the questions",
                 max: ChorusUi::QuestionFilters::QUERY_MAX)
          ChorusUi::QuestionFilters.facets.each do |facet|
            next if @filters.known(facet).empty?

            facet_list(facet, find: "Find a #{facet.label.downcase}…", find_over: 8)
          end
        end
      end

      class Table < Views::ListTable
        include Parts

        COLUMNS = [
          Column.new(key: "prompt", label: "Question"),
          Column.new(key: "item", label: "Item", width: "w-56 max-md:hidden"),
          Column.new(key: "type", label: "Type", width: "w-20 max-lg:hidden"),
          Column.new(key: "asked_by", label: "Asked by", width: "w-32 max-lg:hidden"),
          Column.new(key: "asked", label: "Asked", width: "w-24")
        ].freeze
        CELL = "px-3 py-1.5 align-top max-sm:border-0 max-sm:p-0"

        def initialize(filters:, sidebar:, params: {})
          super(filters:, sidebar:, columns: COLUMNS, params:, name: "questions", noun: "questions")
        end

        private

        def records = @filters.sort.apply(@filters.shown)

        def none_text = @filters.any? ? "No question matches. " : "No question waits on you. "

        def row(question)
          href = "#{paths.item_path(question["item"], repo: question["repo"])}##{ChorusUi::Questions.anchor(question)}"
          tr(class: "questions-row border-b border-border text-sm hover:bg-accent max-sm:flex max-sm:flex-col " \
                    "max-sm:gap-0.5 max-sm:px-3 max-sm:py-2") do
            td(class: CELL) do
              a(href:, class: "font-medium") do
                span(class: "mr-1 font-mono text-xs text-muted-foreground") { question["id"] }
                plain question["prompt"].to_s
              end
              span(class: "ml-2") { badge(question["state"]) } unless question["state"] == "open"
            end
            td(class: "#{CELL} max-md:hidden") do
              a(href: paths.item_path(question["item"], repo: question["repo"]), class: "font-mono text-xs") do
                question["item"]
              end
              div(class: "truncate text-xs text-muted-foreground") { question["title"].to_s }
            end
            td(class: "#{CELL} text-muted-foreground max-lg:hidden") { question["type"] }
            td(class: "#{CELL} text-muted-foreground max-lg:hidden") { question["asked_by"].to_s }
            td(class: "#{CELL} text-muted-foreground tabular-nums") do
              age = ChorusUi.age(ChorusUi::Questions.asked_on(question))
              age.nil? || age == "today" ? plain(age.to_s) : plain("#{age} ago")
            end
          end
        end
      end

      # The page: its frame (the sidebar's form and links reload it), the list beside its filters, and
      # a project whose questions could not be read said above it
      class Page < Phlex::HTML
        include Parts

        register_element :turbo_frame

        def initialize(filters:, failures: [], params: {})
          @filters = filters
          @failures = failures
          @params = params
        end

        def view_template
          sidebar = Sidebar.new(filters: @filters)
          section(id: "questions") do
            turbo_frame(id: FRAME, target: "_top") do
              @failures.each { failure(it) }
              render(Views::ListPage.new(filters: @filters, sidebar:, noun: "questions", name: "questions",
                                         heading: -> { tabs })) do
                render Table.new(filters: @filters, sidebar:, params: @params)
              end
            end
          end
        end

        private

        # The Items pages' tabs, Questions the current
        def tabs
          h1(class: "sr-only") { "Questions" }
          render Views::PageTabs.new(tabs: Views::Items::Page::TABS.map { |label, href| [label, tab(href)] },
                                     current: PATH, label: "Items")
        end

        def tab(href)
          { "/items" => paths.items_path, "/items/board" => paths.board_path }.fetch(href, href)
        end
      end
    end
  end
end
