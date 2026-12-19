# frozen_string_literal: true

module Views
  # The Items plugin's pages (plugin.rb), Linear's model (anfs-xhlj S3 B): Page is the frame (the
  # views as tabs, the project, the selection bar and the menus that write), List (one line per item,
  # grouped Active, Ready, Draft; done folded), Board, Item (the body left, its properties right) and
  # Waiting (every project's asks; on a phone one at a time) what goes in it (items_*.rb). Rows and
  # cards are data-keys-row (J/K, Enter: the ui's keys controller); public/items_controller.js keeps
  # the selection for S, P, ⌘K, ⌘. and ⌘⇧., public/palette_controller.js is ⌘K. List and Board have
  # the filter sidebar (Sidebar, core/ui's Views::FilterSidebar over lib/filters.rb): the page is one
  # Turbo frame, which its form and links reload, advancing the address bar, so the URL is the view.
  module Items
    PROGRESS_TONES = { "active" => "warn" }.freeze

    # The mark of an item that waits on an open one (anfs-rbv2c), unless its state says so (ready:
    # Blocked); a part of Parts
    module BlockedMark
      def blocked_mark(item)
        return unless ChorusUi.blocked?(item) && ChorusUi.column(item) != "blocked"

        span(class: "items-blocked text-xs font-medium text-destructive", title: ChorusUi.waits_on(item)) { "blocked" }
      end
    end

    # Marks, links and the like every page uses
    module Parts
      include BlockedMark

      # An item's state as Linear draws it (draft an outline, ready a ring, active half, blocked barred,
      # done a tick, dropped a cross), its name for a screen reader and a tooltip
      STATE_ICONS = {
        "draft" => [%(<circle cx="8" cy="8" r="6" stroke-dasharray="2.2 2.2"/>), "text-muted-foreground"],
        "ready" => [%(<circle cx="8" cy="8" r="6"/>), "text-foreground"],
        "active" => [%(<circle cx="8" cy="8" r="6"/><path d="M8 2a6 6 0 0 1 0 12z" fill="currentColor"/>),
                     "text-warning"],
        "blocked" => [%(<circle cx="8" cy="8" r="6"/><path d="M4.8 8h6.4" stroke-width="2"/>), "text-destructive"],
        "done" => ['<circle cx="8" cy="8" r="6.5" fill="currentColor" stroke="none"/>' \
                   '<path d="m5.2 8.2 1.9 1.9 3.8-3.9" stroke="var(--surface)" stroke-width="1.6"/>', "text-primary"],
        "dropped" => [%(<circle cx="8" cy="8" r="6"/><path d="m5.8 5.8 4.4 4.4m0-4.4-4.4 4.4"/>),
                      "text-muted-foreground"]
      }.freeze

      SVG = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" ' \
            'stroke-linecap="round" aria-hidden="true" class="size-4">'

      def state_icon(item, state = ChorusUi.column(item))
        shape, tone = STATE_ICONS.fetch(state.to_s, STATE_ICONS["draft"])
        span(class: "inline-flex size-4 shrink-0 #{tone}", title: state.to_s) do
          raw(safe("#{SVG}#{shape}</svg>"))
          span(class: "sr-only") { state.to_s }
        end
      end

      # A status: the ui's Badge (quiet text unless it needs attention)
      def badge(text, tone = "mute", title: nil) = render(Views::Badge.new(text, tone:, title:))

      def progress_badge(item)
        badge(item["progress"], PROGRESS_TONES.fetch(item["progress"], "mute")) if item["progress"]
      end

      # P0 and P1 as a mark; lower priorities say nothing on a row (anfs-xhlj 12)
      def priority_mark(item)
        case item["priority"]
        when 0 then span(class: "prio shrink-0 text-xs font-semibold text-destructive", title: "Priority 0") { "P0" }
        when 1 then span(class: "prio shrink-0 text-xs font-semibold text-warning", title: "Priority 1") { "P1" }
        end
      end

      # Waits on you: an amber dot and the word, the ask in its tooltip
      def needs_mark(item)
        return unless item["needs"] == "person"

        span(class: "needs-you inline-flex shrink-0 items-center gap-1 text-xs font-medium text-warning",
             title: ChorusUi.ask(item)) do
          span(class: "size-1.5 rounded-full bg-warning", aria_hidden: "true")
          plain "you"
        end
      end

      # The plugin's paths (plugin.rb's path: Roda's path plugin), on the app the view is rendered in
      # (its context): item_path, unit_path, items_path(**query), docs_path, decisions_path, doc_path
      def paths = context.fetch(:app)

      def item_link(id, repo: nil) = a(href: item_href(id, repo)) { id }

      # An item's page, carrying the page it was opened from (@back: a list as it is, for the item's
      # breadcrumb; Anfs::Back), none when that is the plain list; repo: its project when not the
      # page's (Waiting on you: every project's)
      def item_href(id, repo = nil)
        Anfs::Back.link(paths.item_path(id, repo:), @back, plain: paths.items_path)
      end

      def unit_link(unit) = a(href: paths.unit_path(unit)) { unit }

      # What the keys need of a row or card: where Enter goes, its id and branch (⌘. and ⌘⇧.), and
      # where a write to it goes (PATCH, the S and P menus' forms: items_controller.js)
      # repo: its store's, when not the page's (an item of a store above: ChorusUi.with_repos)
      def row_data(item, repo: item["repo"])
        { keys_row: "", href: item_href(item["id"], repo), id: item["id"], branch: ChorusUi.branch(item),
          write: paths.item_path(item["id"], repo:) }
      end

      # Which project: a choice when there are several (a GET that sets the cookie), else its name;
      # and that this device only reads, when it may not act
      def project_setting
        div(class: "ml-auto flex items-center gap-3 text-sm text-muted-foreground") do
          span(class: "items-readonly", title: "Writes are for the machine running the ui " \
                                               "(or ANFS_UI_REMOTE_ACTIONS=1)") { "Read-only here" } unless @may_act
          @projects.size > 1 ? project_select : (span(class: "items-project") { @project.label } if @project)
        end
      end

      def project_select
        form(method: "get", action: "/items/project", class: "items-project") do
          input(type: "hidden", name: "back", value: @here) if @here
          label(class: "flex items-center gap-2") do
            span(class: "sr-only") { "Space" }
            render RubyUI::NativeSelect.new(name: "repo", class: "h-8 bg-background pointer-coarse:h-11",
                                            data: { action: "change->items--items#project" }) do
              @projects.each do |project|
                option(value: project.repo, selected: project == @project) { "#{project.label} (#{project.repo})" }
              end
            end
          end
          noscript { button(type: "submit") { "Use" } }
        end
      end

      def no_project
        head
        return failure(@failed) if @failed

        p(class: "muted") do
          plain "No docs store whose repository wsm knows. "
          code { "chorus store list" }
          plain " lists the stores (a space's repository of role docs); "
          code { "wsm repo list" }
          plain " the repositories (the source must be one)."
        end
      end

      def failure(result)
        render RubyUI::Alert.new(variant: :destructive, class: "failure") do
          render RubyUI::AlertTitle.new(class: "mb-1 font-semibold") { failure_title(result) }
          render RubyUI::AlertDescription.new do
            pre(class: "m-0 whitespace-pre-wrap") { result.error.to_s }
            if result.needs_terminal?
              pre(class: "m-0 whitespace-pre-wrap") { "Run this in a terminal: #{Array(result.command).join(" ")}" }
            end
          end
        end
      end

      # A verb the installed chorus does not offer the ui yet (its package.yml's meta.rpc is older):
      # what to do, not the refusal in the tool's words
      def failure_title(result)
        return "chorus did not answer" unless result.error.to_s.include?("not in its package's meta.rpc")

        "The installed chorus is older than this page: ppm upgrade stack/chorus, then reload"
      end
    end

    # The frame: the views as tabs, the project, the selection bar and the menus. A write is a PATCH
    # of the selected item (PATCH /items/:id, state= or priority=: a job, in Activity), offered only
    # to a viewer who may act; elsewhere the page says it only reads.
    class Page < Phlex::HTML
      include Parts

      register_element :turbo_frame

      HEAD = "items-head mb-3 flex flex-wrap items-center gap-x-4 gap-y-2"
      TABS = [["List", "/items"], ["Board", "/items/board"], ["Waiting on you", "/items/waiting"],
              ["Questions", "/items/questions"], ["Search", "/items/search"]].freeze
      FILTERED = ["/items", "/items/board"].freeze
      # What a filtered view counts (its header's "12 of 40 ..."): items, but what a search found
      NOUNS = { "/items/search" => "results" }.freeze
      # The tabs' paths (plugin.rb's), with the project when the page named one
      TAB_PATHS = { "/items" => :items_path, "/items/board" => :board_path, "/items/search" => :search_path }.freeze
      HERE = { "List" => "/items", "Board" => "/items/board", "Waiting" => "/items/waiting",
               "Search" => "/items/search" }.freeze

      # bar: the filter sidebar (List and Board: Sidebar), nil elsewhere; may_act: the viewer may write
      def initialize(project:, projects:, failed:, view:, bar: nil, may_act: true)
        @project = project
        @projects = projects
        @failed = failed
        @view = view
        @bar = bar
        @filters = bar&.filters
        @may_act = may_act
      end

      def view_template
        section(id: "items", data: { controller: "items--items", items__items_repo_value: @project&.repo }) do
          # The sidebar's form and links reload this frame (data-turbo-frame); everything else leaves it
          turbo_frame(id: FRAME, target: "_top") do
            next no_project unless @project

            filtered
            menus if @may_act
          end
        end
      end

      private

      # The page's header (Waiting's; List's and Board's is Views::ListPage's): the tabs, the
      # project; the flash and the selection bar under it
      def head
        header(class: HEAD) do
          tabs
          project_setting
        end
        below_head
      end

      def tabs
        h1(class: "sr-only") { "Items" }
        render Views::PageTabs.new(tabs: TABS.map { |label, href| [label, tab(href)] }, current: here, label: "Items")
      end

      def below_head
        render Views::PluginFlash.new
        selection_bar if @project
      end

      # The view beside its filters (core/ui's Views::ListPage: the header, with the count and Clear
      # after the tabs, fixed above the panes on a desktop as they scroll; the sidebar; the view)
      def filtered
        unless @bar
          head
          return render(@view)
        end

        noun = NOUNS.fetch(@bar.path, "items")
        render(Views::ListPage.new(filters: @filters, sidebar: @bar, noun:, name: "items", head_class: HEAD,
                                   heading: -> { tabs }, summary: -> { project_setting }, below: -> { below_head },
                                   shown: (@filters.apply.size unless @bar.path == "/items"))) { render @view }
      end

      def here = tab(HERE[@view.class.name.split("::").last])

      # List and Board keep the filters between them
      def tab(href)
        return href unless href
        return @filters.href(href) if @filters && FILTERED.include?(href)

        TAB_PATHS[href] ? paths.public_send(TAB_PATHS[href]) : href
      end

      # Linear's: what can be done to the selection, shown once there is one (items_controller.js),
      # never on a touch screen (no keys there; a phone reads). The keys work while it is hidden.
      def selection_bar
        div(class: "items-toolbar mb-3 hidden flex-wrap items-center gap-x-2 gap-y-1 rounded-lg border border-border " \
                   "bg-background px-2 py-1 shadow-xs pointer-coarse:hidden!",
            data: { items__items_target: "bar" }) do
          span(class: "px-1 font-mono text-xs font-medium", data: { items__items_target: "label" })
          if @may_act
            key_button("s", "Set state", "S", popovertarget: "items-state")
            key_button("p", "Set priority", "P", popovertarget: "items-priority")
            key_button("mod+k", "Commands", "⌘K", popovertarget: "items-palette",
                                                  data: { action: "items--palette#open" })
          end
          key_button("mod+.", "Copy the id", "⌘.", data: { action: "items--items#copyId" })
          key_button("mod+shift+.", "Copy the branch name", "⌘⇧.", data: { action: "items--items#copyBranch" })
        end
      end

      def key_button(key, label, kbd_text, data: {}, **)
        render RubyUI::Button.new(variant: :ghost, size: :sm, class: "key-button h-7 gap-1.5 px-2 font-normal",
                                  data: { key:, key_label: label, **data }, **) do
          render(RubyUI::ShortcutKey.new) { kbd_text }
          plain label
        end
      end

      def menus
        menu("items-state", "Set state", "state", ChorusUi::STATES) { "chorus state <id> #{it}" }
        menu("items-priority", "Set priority", "priority", ChorusUi::PRIORITIES) { "chorus set <id> priority #{it}" }
        palette
      end

      # A popover with one form: each button a value of field; the item it writes is the selection
      def menu(id, title, field, values)
        div(id:, popover: true, class: "help-pop items-menu", role: "dialog", aria_label: title) do
          strong { title }
          # PATCH /items/<the selection> (its row's data-write, set by items_controller.js), sent by
          # Turbo with the page's CSRF token (core/ui: route_csrf)
          form(id: "#{id}-form", method: "patch", action: paths.items_path, data: { items__items_target: "form" }) do
            input(type: "hidden", name: "repo", value: @project.repo)
            values.each do |value|
              render RubyUI::Button.new(type: :submit, variant: :outline, size: :sm, name: field, value:,
                                        disabled: true, title: yield(value), data: { items__items_target: "write" }) do
                value
              end
            end
          end
        end
      end

      # ⌘K: every verb for the selection, filtered as typed; Enter runs the first
      def palette
        div(id: "items-palette", popover: true, class: "help-pop items-palette", role: "dialog",
            aria_label: "Commands", data: { controller: "items--palette" }) do
          input(type: "text", placeholder: "Type a command…", autocomplete: "off", aria_label: "Command",
                data: { items__palette_target: "input", action: "input->items--palette#filter " \
                                                                "keydown.enter->items--palette#run" })
          ul do
            ChorusUi::STATES.each { write("State: #{it}", "items-state-form", "state", it) }
            ChorusUi::PRIORITIES.each { write("Priority: #{it}", "items-priority-form", "priority", it) }
            command("Copy the id", type: "button", data: { action: "items--items#copyId" })
            command("Copy the branch name", type: "button", data: { action: "items--items#copyBranch" })
            command("Open", type: "button", data: { action: "items--items#open" })
            TABS.each do |label, href|
              li { a(href: tab(href), data: { items__palette_target: "command" }) { "Go to #{label}" } }
            end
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
  end
end
