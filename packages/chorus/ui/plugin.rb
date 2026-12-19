# frozen_string_literal: true

# chorus's Items pages in anfs-ui (anfs-skck, anfs-xhlj): a Linear-like front end on a chorus
# project's items, for people who don't work in chat; the ui's Work place. Read with `chorus
# list|show --repo <wsm repository id> --json`; written only by `chorus state|set` as the ui's jobs,
# through anfs rpc (chorus's package.yml meta.rpc says which verbs), and only by a viewer who may
# act (the ui's may_act?: this machine, unless ANFS_UI_REMOTE_ACTIONS=1): elsewhere the pages read
# only, and say so. The project is a setting per browser (a cookie, or ?repo=<id>, which every link
# of the page then carries), the first chorus project wsm knows the source of by default. Waiting on
# you is every project's. A unit is its own top-level resource (/units/<unit>: its objective, its
# items, its feature catalog in build order, its documents; anfs-n5llj), as the documents are
# (/docs, /docs/decisions, /docs/<path>: chorus docs, decisions and show <path>, format 2.1;
# anfs-v19zc): the plugin's branches (core/ui's
# Anfs::Plugin#branch). Ids, units and documents' paths are Roda's named matchers (:item_id, :unit,
# :doc_path) and every URL is one of Roda's paths (item_path, unit_path, ...), both defined here
# once (core/ui 0.16's matcher and path: the standard "Roda apps"). A write is the verb on the
# resource: PATCH /items/:id with state= or priority=, run as the ui's job (plugin_act: same
# origin, the CSRF token, may act).
#
# The list and the board are filtered here, over the one list read (lib/filters.rb: the declared
# filters, the URL is the view), not by passing chorus list its flags: chorus list reads the
# source's index (anfs-adru2: brought current first, 0.2 s for 588 items) whatever the filter, the
# bar's choices and counts need every item anyway, and one read, kept and served stale while it is
# read again (the ui's Anfs::Plugin#read), serves the list, the board, Home and every filter change.
# The index is chorus's, on the host: this container never opens it (SQLite over a macOS bind mount
# has no locking shared with the host's writer).
# What the list does not show by default (done and dropped) is not rendered: it is a link away.
# The list is paged here too (anfs-i1rk: the ui's Anfs::Pager over the filtered list), not by chorus:
# chorus list has no limit or offset, and paging there would save nothing: the bar's counts and the
# groups need every item whole.
require_relative "lib/chorus_ui"

# Its entries in the ui's rail (core/ui 0.25, anfs-nqwgb): Items and Documents in Work, each with its
# pages as its tree; the count (what waits on you) is the ui's Work count and the phone's Work.
Anfs::Plugin.define("items", label: "Items") do
  nav "Items", "/items", section: :work, icon: :work do
    nav "Board", "/items/board"
    nav "Waiting on you", "/items/waiting", count: -> { ChorusUi.waiting_everywhere(self).size }
    # Every project's open questions (anfs-nvjor: chorus questions; the inbox)
    nav "Questions", "/items/questions", count: -> { ChorusUi::Questions.open_everywhere(self).size }
    # chorus search over the store and those above it (anfs-yntw1, anfs-hw0r8)
    nav "Search", "/items/search"
  end
  # The top bar's search box (core/ui 0.31's search; an older ui has none): its words to the page
  search "/items/search", label: "Search items and documents" if respond_to?(:search)
  nav "Documents", "/docs", section: :work, icon: :docs do
    nav "Decisions", "/docs/decisions"
  end
  # The register (anfs-zil8n: chorus notice): what the organisation is expected to know; the count,
  # what the stores' spaces owe a response or an action (a megaphone, Lucide's)
  nav "Register", "/register", section: :work, icon: ["m3 11 18-5v12L3 14v-3z", "M11.6 16.8a3 3 0 1 1-5.8-1.6"],
                               count: -> { ChorusUi::Notices.owed_everywhere(self).size }

  # Chorus on a space's page (core/ui 0.33's space_section, anfs-qen3r; an older ui has none): the
  # docs store the space reads (chorus store show --space), its register, the guard in effect and
  # what it covers, its open items, the notices in force, links to Items, Register and Search on it.
  # None for a space with no docs store, here or above.
  if respond_to?(:space_section)
    space_section("Chorus") do |space|
      facts = ChorusUi::Space.facts(self, space)
      Views::Items::SpaceSection.new(facts:) if facts
    end
  end

  matcher :item_id, /(#{ChorusUi::ID_PATTERN})/
  matcher :unit, /(#{ChorusUi::UNIT_PATTERN})/
  matcher :doc_path, /(#{ChorusUi::DOC_PATTERN})/
  # Every link carries the project the request named (?repo=; ChorusUi.carry, anfs-mvlf2): repo:
  # names another, repo: false none (a list's own base path, to which its view adds the query)
  path(:items) { |repo: nil, **query| ChorusUi.carry(self, ChorusUi.with_query("/items", query), repo) }
  path(:board) { |repo: nil, **query| ChorusUi.carry(self, ChorusUi.with_query("/items/board", query), repo) }
  path(:search) { |repo: nil, **query| ChorusUi.carry(self, ChorusUi.with_query("/items/search", query), repo) }
  path(:item) { |id, repo: nil| ChorusUi.carry(self, "/items/#{id}", repo) }
  path(:answers) { |id, repo: nil| ChorusUi.carry(self, "/items/#{id}/answers", repo) }
  path(:unit) { |unit, repo: nil| ChorusUi.carry(self, "/units/#{unit}", repo) }
  path(:docs) { |repo: nil, **query| ChorusUi.carry(self, ChorusUi.with_query("/docs", query), repo) }
  path(:decisions) { |repo: nil, **query| ChorusUi.carry(self, ChorusUi.with_query("/docs/decisions", query), repo) }
  path(:doc) { |path, repo: nil| ChorusUi.carry(self, "/docs/#{path}", repo) }
  path(:register) { |repo: nil, **query| ChorusUi.carry(self, ChorusUi.with_query("/register", query), repo) }
  path(:notice) { |id, repo: nil| ChorusUi.carry(self, "/register/#{id}", repo) }
  path(:responses) { |id, repo: nil| ChorusUi.carry(self, "/register/#{id}/responses", repo) }

  # Home's first section: what waits on you, across every project, the longest waiting first (each
  # item's title: its ask is markdown, and on its page)
  attention "Waiting on you", "/items/waiting" do
    ChorusUi.waiting_everywhere(self).map do |project, item|
      Anfs::Plugin::Line.new(text: "#{item["id"]} #{item["title"]}",
                             href: paths.item_path(item["id"], repo: project&.repo),
                             note: ChorusUi.age(item["created"]))
    end
  end

  # Home's: the questions asked of you, the longest waiting first (anfs-nvjor), each at its form
  attention "Questions for you", "/items/questions" do
    ChorusUi::Questions.open_everywhere(self).map do |project, row|
      Anfs::Plugin::Line.new(text: "#{row["item"]} #{row["id"]}: #{row["prompt"]}",
                             href: "#{paths.item_path(row["item"], repo: project&.repo)}##{ChorusUi::Questions.anchor(row)}",
                             note: ChorusUi.age(ChorusUi::Questions.asked_on(row)))
    end
  end

  # Home's: the notices the stores' spaces owe a response or an action, the oldest first
  attention "Notices for you", "/register" do
    ChorusUi::Notices.owed_everywhere(self).map do |project, row|
      Anfs::Plugin::Line.new(text: "#{row["id"]} #{row["title"]} (#{row["asker"]}: #{row["role"]})",
                             href: paths.notice_path(row["id"], repo: project&.repo),
                             note: ChorusUi.age(row["date"]))
    end
  end

  routes do |r|
    projects, failed, project = ChorusUi.context(plugin, r)
    may_act = may_act?
    page = lambda do |title, view, bar = nil|
      plugin_page(title, Views::Items::Page.new(project:, projects:, failed:, view:, bar:, may_act:))
    end
    # The store's items and those of each store above it (its parent spaces' docs: anfs-hw0r8), each
    # row its store's (a facet when there are two)
    list = -> { project && plugin.read("chorus", "list", "--repo", project.repo, "--up") }
    # The filter sidebar's view of the list (lib/filters.rb): the query string, over the items read
    filtered = lambda do |path, title, view|
      result = list.call
      rows = result&.ok? ? ChorusUi.with_repos(Array(result.rows), project, projects) : []
      filters = ChorusUi::Filters.parse(r.query_string, rows)
      page.call(title, view.new(result:, filters:, path:, column: r.params["column"], params: r.GET, fold: true),
                Views::Items::Sidebar.new(filters:, path:))
    end

    # The setting: which project, kept per browser
    r.get "project" do
      if project
        response.set_cookie(ChorusUi::COOKIE, value: project.repo, path: "/", same_site: :strict,
                                              expires: Time.now + (365 * 86_400))
      end
      r.redirect(Anfs::Back.path(r.params["back"], allowed: ChorusUi::PROJECT_BACK, fallback: "/items"))
    end

    r.is { filtered.call("/items", "Items", Views::Items::List) }
    # chorus search: the words in the store's index and its ancestors' (chorus reads them; the ui
    # never opens an index), each row in its own store; the facets narrow what it found
    r.get "search" do
      query = r.params["q"].to_s.strip[0, Anfs::Facets::QUERY_MAX]
      words = ChorusUi.search_words(query)
      result = if project && !words.empty?
                 plugin.read("chorus", "search", "--repo", project.repo, "--limit", ChorusUi::SEARCH_LIMIT.to_s, *words)
               end
      rows = result&.ok? ? ChorusUi.with_repos(Array(result.rows), project, projects) : []
      filters = ChorusUi::SearchFilters.parse(r.query_string, rows)
      page.call("Search", Views::Items::Search.new(result:, filters:, query: words.join(" "), params: r.GET),
                Views::Items::SearchSidebar.new(filters:))
    end
    r.get("board") { filtered.call("/items/board", "Board", Views::Items::Board) }
    r.get "waiting" do
      inbox = plugin.read("anfs", "inbox", "ls")
      page.call("Waiting on you", Views::Items::Waiting.new(results: ChorusUi.lists(plugin, projects), inbox:,
                                                            at: r.params["at"].to_i, multi: projects.size > 1))
    end
    # The inbox: every project's questions, open ones unless a state filter asks (lib/questions.rb)
    r.get "questions" do
      results = ChorusUi::Questions.results(plugin, projects)
      rows = results.flat_map do |proj, result|
        result&.ok? ? Array(result.rows).map { ChorusUi::Questions.with_project(proj, it) } : []
      end
      filters = ChorusUi::QuestionFilters.parse(r.query_string, rows)
      plugin_page("Questions", Views::Items::Questions::Page.new(filters:, params: r.GET,
                                                                 failures: results.map(&:last).reject { it&.ok? }))
    end
    # An answer from the item's panel: chorus answer, as a job (the one write path)
    r.post(:item_id, "answers") { |id| plugin_act("answer", id) }
    # A unit's catalog was its own page: the unit's page has it now
    r.get("units", :unit) do |unit|
      query = r.query_string.to_s
      r.redirect(query.empty? ? unit_path(unit, repo: false) : "#{unit_path(unit, repo: false)}?#{query}", 301)
    end
    r.is :item_id do |id|
      r.get do
        item = project && plugin.read("chorus", "show", id, "--repo", project.repo)
        questions = project && plugin.read("chorus", "questions", id, "--repo", project.repo)
        # its dependency graph both ways (anfs-rbv2c; chorus 0.31's graph)
        graph = project && plugin.read("chorus", "graph", id, "--repo", project.repo)
        page.call(id, Views::Items::Item.new(result: item, id:, back: ChorusUi.back(r.params["back"], items_path),
                                             questions:, repo: project&.repo, may_act:, graph:))
      end
      # A change to it: the one write its params name (state=done, priority=2), as a job
      r.patch { plugin_act(ChorusUi::WRITES.find { typecast_params.nonempty_str(it) }, id) }
    end
  end

  # A unit's page: its objective and text (chorus show <unit>), its items (the list read, filtered to
  # it, as the list filters), its feature catalog (chorus features <unit>; what each priority means:
  # store show) and its documents
  branch "units" do |r|
    projects, failed, project = ChorusUi.context(plugin, r)
    r.get :unit do |unit|
      next plugin_page(unit, Views::Items::Page.new(project:, projects:, failed:, view: nil)) unless project

      read = ->(*argv) { plugin.read("chorus", *argv, "--repo", project.repo) }
      list = read.call("list")
      filters = ChorusUi::Filters.parse(r.query_string, list.ok? ? Array(list.rows).select { it["unit"] == unit } : [])
      plugin_page(unit, Views::Units::Show.new(unit:, record: read.call("show", unit), list:, filters:,
                                               features: read.call("features", unit),
                                               detail: read.call("store", "show"), params: r.GET,
                                               graph: read.call("graph", "--unit", unit)))
    end
  end

  # The register: its notices as published (chorus notice list, read for the store's space), one
  # notice (chorus notice show) with its RACI statuses and the answer panel, whose form posts a
  # response (chorus notice respond, as a job)
  branch "register" do |r|
    projects, failed, project = ChorusUi.context(plugin, r)
    read = ->(*argv) { plugin.read("chorus", "notice", *argv, "--repo", project.repo) }
    r.is do
      result = project && read.call("list")
      filters = ChorusUi::NoticeFilters.parse(r.query_string, result&.ok? ? Array(result.rows) : [])
      plugin_page("Register", Views::Register::Page.new(project:, projects:, failed:, result:, filters:, params: r.GET,
                                                        may_act: may_act?))
    end
    r.post(:item_id, "responses") { |id| plugin_act("respond", id) }
    r.get :item_id do |id|
      result = project && read.call("show", id)
      plugin_page(id, Views::Register::Notice.new(result:, id:, repo: project&.repo, may_act: may_act?))
    end
  end

  # The documents: the list (chorus docs), the decisions log (chorus decisions), a document (chorus
  # show <path>), filtered here over the one read as the items are
  branch "docs" do |r|
    projects, failed, project = ChorusUi.context(plugin, r)
    page = lambda do |title, here, view|
      plugin_page(title, Views::Docs::Page.new(project:, projects:, failed:, view:, here:, may_act: may_act?))
    end
    read = ->(*argv) { plugin.read("chorus", *argv, "--repo", project.repo) }
    r.is do
      result = project && read.call("docs")
      filters = ChorusUi::DocFilters.new(result&.ok? ? Array(result.rows) : [], r.query_string)
      page.call("Documents", "/docs", Views::Docs::List.new(result:, filters:, params: r.GET))
    end
    r.get "decisions" do
      result = project && read.call("decisions")
      filters = ChorusUi::DocFilters.new(result&.ok? ? Array(result.rows) : [], r.query_string,
                                         declared: ChorusUi::DocFilters::DECISIONS)
      page.call("Decisions", "/docs/decisions", Views::Docs::Decisions.new(result:, filters:, params: r.GET))
    end
    r.get :doc_path do |path|
      next if path.split("/").include?("..")

      result = project && read.call("show", path)
      title = result&.ok? ? result.rows["title"] || path : path
      plugin_page(title, Views::Docs::Document.new(result:, path:))
    end
  end

  # What a write runs (PATCH /items/:id: subject is the id): chorus state <id> <state>, draft, ready,
  # done or dropped
  action "state" do |params|
    id, repo, state = params.values_at("subject", "repo", "state")
    next unless ChorusUi::ID.match?(id.to_s) && ChorusUi::STATES.include?(state)
    next unless ChorusUi.projects(self).first.any? { it.repo == repo }

    ["chorus", "state", id, state, "--repo", repo]
  end

  # chorus answer <id> <q> [--note] [--discuss] [-- value]: the answer panel's form (POST
  # /items/:id/answers); chorus checks the value against the question
  action "answer" do |params|
    next unless ChorusUi.projects(self).first.any? { it.repo == params["repo"] }

    ChorusUi::Questions.argv(params)
  end

  # chorus notice respond <id> --question Q --ack yes|no [--comment] [--discuss]: the answer panel's
  # form on a notice's page (POST /register/:id/responses)
  action "respond" do |params|
    next unless ChorusUi.projects(self).first.any? { it.repo == params["repo"] }

    ChorusUi::Notices.argv(params)
  end

  # chorus set <id> priority <0-4>
  action "priority" do |params|
    id, repo, value = params.values_at("subject", "repo", "priority")
    next unless ChorusUi::ID.match?(id.to_s) && ChorusUi::PRIORITIES.include?(value)
    next unless ChorusUi.projects(self).first.any? { it.repo == repo }

    ["chorus", "set", id, "priority", value, "--repo", repo]
  end
end
