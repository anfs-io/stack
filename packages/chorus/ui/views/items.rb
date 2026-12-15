# frozen_string_literal: true

module Views
  # The Items plugin's pages (plugin.rb): Page is the frame (project, tabs, keys, the menus that
  # write), List, Board, Item and Waiting what goes in it. Rows and cards are data-keys-row (J/K,
  # Enter: the ui's keys controller); public/items_controller.js keeps the selection for S, P, ⌘K,
  # ⌘. and ⌘⇧., public/palette_controller.js is ⌘K.
  module Items
    STATE_TONES = { "ready" => "good", "draft" => "mute", "done" => "mute", "dropped" => "mute" }.freeze
    PROGRESS_TONES = { "active" => "warn", "merged" => "good" }.freeze

    # Badges, links and the like every page uses
    module Parts
      def badge(text, tone = "mute", title: nil) = span(class: "badge tone-#{tone}", title:) { text.to_s }

      def state_badge(item) = badge(item["state"], STATE_TONES.fetch(item["state"].to_s, "mute"))

      def progress_badge(item)
        badge(item["progress"], PROGRESS_TONES.fetch(item["progress"], "mute")) if item["progress"]
      end

      def priority(item)
        item["priority"].nil? ? span(class: "muted") { "–" } : span(class: "prio") { "P#{item["priority"]}" }
      end

      def needs_badge(item) = (badge("needs you", "warn", title: item["needs_line"]) if item["needs"] == "person")

      def item_link(id) = a(href: "/items/#{id}") { id }

      # What the keys need of a row or card: where Enter goes, its id and branch (⌘. and ⌘⇧.)
      def row_data(item)
        { keys_row: "", href: "/items/#{item["id"]}", id: item["id"], branch: ChorusUi.branch(item),
          action: "click->items--items#pick" }
      end

      def failure(result)
        div(class: "failure") do
          strong { "chorus did not answer" }
          pre { result.error.to_s }
          pre { "Run this in a terminal: #{Array(result.command).join(" ")}" } if result.needs_terminal?
        end
      end
    end

    # The frame: which project (and the setting to change it), the tabs, the keys, the menus. A
    # write is a form posted to /items/action (the ui's action path: a job, in Activity).
    class Page < Phlex::HTML
      include Parts

      TABS = [["List", "/items"], ["Board", "/items/board"], ["Waiting on you", "/items/waiting"]].freeze

      def initialize(project:, projects:, failed:, view:)
        @project = project
        @projects = projects
        @failed = failed
        @view = view
      end

      def view_template
        section(id: "items", data: { controller: "items--items", items__items_repo_value: @project&.repo }) do
          header(class: "page-head items-head") do
            h1 { "Items" }
            project_setting
            nav(class: "items-tabs") { TABS.each { |label, href| a(href:) { label } } }
          end
          render Views::PluginFlash.new
          next no_project unless @project

          toolbar
          render @view
          menus
        end
      end

      private

      # Which project, said; another is a GET that sets the cookie
      def project_setting
        form(method: "get", action: "/items/project", class: "items-project") do
          label do
            span(class: "muted") { "Project" }
            select(name: "repo", data: { action: "change->items--items#project" }) do
              @projects.each do |project|
                option(value: project.repo, selected: project == @project) { "#{project.name} (#{project.repo})" }
              end
            end
          end
          noscript { button(type: "submit") { "Use" } }
        end
      end

      def no_project
        return failure(@failed) if @failed

        p(class: "muted") do
          plain "No chorus project whose source wsm knows. "
          code { "chorus project list" }
          plain " lists the projects; "
          code { "wsm repo list" }
          plain " the repositories (the source must be one)."
        end
      end

      # The keys, as buttons: the ui's keys controller clicks them (data-key), ? lists them
      def toolbar
        div(class: "items-toolbar") do
          span(class: "muted", data: { items__items_target: "label" }) { "Select an item (J/K)" }
          key_button("s", "Set state", "S", popovertarget: "items-state")
          key_button("p", "Set priority", "P", popovertarget: "items-priority")
          key_button("mod+k", "Commands", "⌘K", popovertarget: "items-palette",
                                                data: { action: "items--palette#open" })
          key_button("mod+.", "Copy the id", "⌘.", data: { action: "items--items#copyId" })
          key_button("mod+shift+.", "Copy the branch name", "⌘⇧.", data: { action: "items--items#copyBranch" })
        end
      end

      def key_button(key, label, kbd_text, data: {}, **)
        button(type: "button", class: "key-button", data: { key:, key_label: label, **data }, **) do
          kbd { kbd_text }
          plain " #{label}"
        end
      end

      def menus
        menu("items-state", "Set state", "state", ChorusUi::STATES) { "chorus state <id> #{it}" }
        menu("items-priority", "Set priority", "priority", ChorusUi::PRIORITIES) { "chorus set <id> priority #{it}" }
        palette
      end

      # A popover with one form: each button a value of field; the subject is the selection's
      def menu(id, title, field, values)
        div(id:, popover: true, class: "help-pop items-menu", role: "dialog", aria_label: title) do
          strong { title }
          form(id: "#{id}-form", method: "post", action: "/items/action") do
            input(type: "hidden", name: "verb", value: field)
            input(type: "hidden", name: "repo", value: @project.repo)
            input(type: "hidden", name: "subject", value: "", data: { items__items_target: "subject" })
            values.each do |value|
              button(type: "submit", name: field, value:, disabled: true, title: yield(value),
                     data: { items__items_target: "write" }) { value }
            end
          end
        end
      end

      # ⌘K: every verb for the selection, filtered as typed; Enter runs the first
      def palette
        div(id: "items-palette", popover: true, class: "help-pop items-palette", role: "dialog",
            aria_label: "Commands", data: { controller: "items--palette" }) do
          input(type: "text", placeholder: "Type a command…", autocomplete: "off",
                data: { items__palette_target: "input", action: "input->items--palette#filter " \
                                                                "keydown.enter->items--palette#run" })
          ul do
            ChorusUi::STATES.each { write("State: #{it}", "items-state-form", "state", it) }
            ChorusUi::PRIORITIES.each { write("Priority: #{it}", "items-priority-form", "priority", it) }
            command("Copy the id", type: "button", data: { action: "items--items#copyId" })
            command("Copy the branch name", type: "button", data: { action: "items--items#copyBranch" })
            command("Open", type: "button", data: { action: "items--items#open" })
            TABS.each { |label, href| li { a(href:, data: { items__palette_target: "command" }) { "Go to #{label}" } } }
          end
        end
      end

      # A write: a button of the S or P menu's form (its form attribute), enabled with a selection
      def write(label, form, name, value)
        command(label, form:, name:, value:, disabled: true, data: { items__items_target: "write" })
      end

      def command(label, type: "submit", data: {}, **)
        li do
          button(type:, data: { items__palette_target: "command", **data }, **) { label }
        end
      end
    end

    # Every item, grouped by state (or ?group=unit), sorted by priority; the ui's filter
    # (key:value words: state:ready kind:bug needs:person unit:chorus tag:x)
    class List < Phlex::HTML
      include Parts

      def initialize(result:, group: nil, query: "")
        @result = result
        @group = group == "unit" ? "unit" : "state"
        @query = query
      end

      def view_template
        return failure(@result) unless @result&.ok?

        div(data: { controller: "filter" }) do
          div(class: "items-filter") do
            input(type: "search", name: "q", value: @query, autocomplete: "off",
                  placeholder: "Filter, e.g. state:ready needs:person kind:bug",
                  data: { filter_target: "input", action: "input->filter#apply" })
            span(class: "muted", data: { filter_target: "count" })
            span(class: "muted") { "Group by" }
            a(href: "/items", aria_current: (@group == "state" ? "true" : nil)) { "state" }
            a(href: "/items?group=unit", aria_current: (@group == "unit" ? "true" : nil)) { "unit" }
          end
          table(class: "items-list") do
            ChorusUi.group(Array(@result.rows), @group).each { |name, items| group(name, items) }
          end
        end
      end

      private

      def group(name, items)
        tbody(data: { filter_target: "group" }) do
          tr(class: "group") do
            th(colspan: 7, scope: "rowgroup") do
              strong { name.empty? ? "no #{@group}" : name }
              span(class: "muted") { " #{items.size}" }
            end
          end
          items.each { row(it) }
        end
      end

      def row(item)
        tr(data: { filter_target: "row", tokens: ChorusUi.tokens(item), **row_data(item) }) do
          td(class: "id") { item_link(item["id"]) }
          td { priority(item) }
          td(class: "title") do
            a(href: "/items/#{item["id"]}") { item["title"] }
            whitespace
            needs_badge(item)
          end
          td { badge(item["kind"]) }
          td { @group == "state" ? plain(item["unit"].to_s) : state_badge(item) }
          td { progress_badge(item) }
          td(class: "muted") { [ChorusUi.tasks(item), item["assignee"]].compact.join(" · ") }
        end
      end
    end

    # Draft, ready, active (derived from git, read only), done. S on a card sets its state.
    class Board < Phlex::HTML
      include Parts

      DONE_SHOWN = 30

      def initialize(result:)
        @result = result
      end

      def view_template
        return failure(@result) unless @result&.ok?

        div(class: "items-board") do
          ChorusUi.board(Array(@result.rows)).each { |column, items| column(column, items) }
        end
      end

      private

      def column(column, items)
        section(class: "items-column items-column-#{column}") do
          h2 do
            plain ChorusUi::COLUMNS.fetch(column)
            span(class: "muted") { " #{items.size}" }
          end
          p(class: "muted") { "Derived from git (a branch, or commits not merged): read only." } if column == "active"
          shown = column == "done" ? latest(items) : items
          shown.each { card(it) }
          p(class: "muted") { "and #{items.size - shown.size} more in the list" } if shown.size < items.size
        end
      end

      # Done, the latest first (closed, else created), DONE_SHOWN of them
      def latest(items) = items.sort_by { "#{it["closed"]}#{it["created"]}" }.reverse.first(DONE_SHOWN)

      def card(item)
        article(class: "items-card", data: row_data(item)) do
          div(class: "items-card-head") do
            item_link(item["id"])
            priority(item)
            badge(item["kind"])
          end
          a(href: "/items/#{item["id"]}", class: "items-card-title") { item["title"] }
          div(class: "items-card-foot") do
            plain item["unit"].to_s
            needs_badge(item)
            progress_badge(item)
            span(class: "muted") { ChorusUi.tasks(item) } if ChorusUi.tasks(item)
          end
        end
      end
    end

    # One item: its fields, what waits on the person, tasks, links, progress from git, its sections,
    # and a timeline of its commits and its Log.
    class Item < Phlex::HTML
      include Parts

      def initialize(result:)
        @result = result
      end

      def view_template
        return failure(@result) unless @result&.ok?

        @item = @result.rows
        article(class: "items-item", aria_selected: "true", data: { **row_data(@item), keys_back: "/items" }) do
          heading
          needs
          facts
          sections
          timeline
        end
      end

      private

      def heading
        header(class: "items-item-head") do
          h2 { @item["title"] }
          div(class: "items-badges") do
            code { @item["id"] }
            state_badge(@item)
            progress_badge(@item)
            badge(@item["kind"])
            priority(@item)
            if (agent = ChorusUi.agent(@item))
              badge("written by #{agent}", "mute", title: "an agent wrote it (front matter's generated)")
            end
          end
        end
      end

      def needs
        return unless @item["needs"] == "person"

        div(class: "items-needs") { render Views::Markdown.new(@item["needs_line"].to_s) }
      end

      def facts
        dl(class: "items-facts") do
          fact("Unit") { plain @item["unit"].to_s }
          fact("Created") do
            plain [@item["created"], @item["closed"] && "closed #{@item["closed"]}"].compact.join(", ")
          end
          fact("Assignee") { plain @item["assignee"].to_s } if @item["assignee"]
          fact("Tags") { plain Array(@item["tags"]).join(", ") } if Array(@item["tags"]).any?
          tasks
          links("Blocked by", @item["after"])
          links("Blocks", @item["blocks"])
          fact("Branch") { code { ChorusUi.branch(@item) } }
          fact("Branches") { plain @item["branches"].join(", ") } if Array(@item["branches"]).any?
          fact("Repos") { plain Array(@item["repos"]).join(", ") } if Array(@item["repos"]).any?
        end
      end

      def fact(term, &)
        dt { term }
        dd(&)
      end

      def tasks
        return unless (text = ChorusUi.tasks(@item))

        fact("Tasks") do
          progress(value: @item["tasks_done"].to_i, max: @item["tasks_total"].to_i)
          plain " #{text}"
        end
      end

      def links(term, ids)
        return if Array(ids).empty?

        fact(term) do
          ids.each_with_index do |id, index|
            plain ", " if index.positive?
            item_link(id)
          end
        end
      end

      def sections
        ChorusUi.sections(@item["body"]).each do |title, text|
          next if title == "Log"

          section(class: "items-section") do
            h3 { title } unless title.empty?
            render Views::Markdown.new(text)
          end
        end
      end

      # What git says (commit_log: each commit with its trailer), then the Log as written
      def timeline
        section(class: "items-section items-timeline") do
          h3 { "Timeline" }
          commits
          log = ChorusUi.sections(@item["body"]).find { |title, _| title == "Log" }
          render Views::Markdown.new(log.last) if log
          p(class: "muted") { "Nothing yet." } if !log && Array(@item["commit_log"]).empty?
        end
      end

      def commits
        return if Array(@item["commit_log"]).empty?

        ul(class: "items-commits") do
          @item["commit_log"].each do |commit|
            li do
              code { "#{commit["repo"]}@#{commit["sha"]}" }
              whitespace
              badge(commit["merged"] ? "merged" : "not merged", commit["merged"] ? "good" : "warn")
              whitespace
              plain commit["subject"].to_s
            end
          end
        end
      end
    end

    # What waits on the person: items with needs: person (not done or dropped), each with its
    # line; then what waits in the anfs inbox (answered there: anfs inbox)
    class Waiting < Phlex::HTML
      include Parts

      def initialize(result:, inbox:)
        @result = result
        @inbox = inbox
      end

      def view_template
        return failure(@result) unless @result&.ok?

        items = ChorusUi.waiting(Array(@result.rows))
        h2 { "Items (#{items.size})" }
        p(class: "muted") { "Nothing waits on you." } if items.empty?
        items.each { card(it) }
        inbox
      end

      private

      def card(item)
        article(class: "items-card items-waiting", data: row_data(item)) do
          div(class: "items-card-head") do
            item_link(item["id"])
            state_badge(item)
            plain item["unit"].to_s
          end
          a(href: "/items/#{item["id"]}", class: "items-card-title") { item["title"] }
          render Views::Markdown.new(item["needs_line"].to_s)
        end
      end

      def inbox
        h2 { "The inbox" }
        return p(class: "muted") { "The inbox could not be read: #{@inbox.error}" } unless @inbox&.ok?

        rows = Array(@inbox.rows)
        return p(class: "muted") { "Nothing waits in the inbox." } if rows.empty?

        p(class: "muted") do
          plain "Answered in the inbox's own way: "
          code { "anfs inbox" }
        end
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
