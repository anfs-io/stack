# frozen_string_literal: true

# chorus's Items pages in anfs-ui (anfs-skck, anfs-xhlj): a Linear-like front end on a chorus
# project's items, for people who don't work in chat; the ui's Work place. Read with `chorus
# list|show --repo <wsm repository id> --json`; written only by `chorus state|set` as the ui's jobs,
# through anfs rpc (chorus's package.yml meta.rpc says which verbs), and only by a viewer who may
# act (the ui's may_act?: this machine, unless ANFS_UI_REMOTE_ACTIONS=1): elsewhere the pages read
# only, and say so. The project is a setting per browser (a cookie, or ?repo=<id>), the first chorus
# project wsm knows the source of by default. Waiting on you is every project's. A unit's feature
# catalog is its own page (/items/units/<unit>: chorus features, in build order).
#
# The list and the board are filtered here, over the one list read (lib/filters.rb: the declared
# filters, the URL is the view), not by passing chorus list its flags: chorus reads every item's
# file and git's log whatever the filter (the filter costs nothing: 1.8 s either way, measured), the
# bar's choices and counts need every item anyway, and one read, kept and served stale while it is
# read again (the ui's Anfs::Plugin#read), serves the list, the board, Home and every filter change.
# What the list does not show by default (done and dropped) is not rendered: it is a link away.
# The list is paged here too (anfs-i1rk: the ui's Anfs::Pager over the filtered list), not by chorus:
# chorus list has no limit or offset, and paging there would save nothing, the cost being the read of
# every item and git's log, which the bar's counts and the groups need whole.
require_relative "lib/chorus_ui"

Anfs::Plugin.define("items", label: "Items") do
  nav "Items", "/items"
  nav "Waiting on you", "/items/waiting", count: -> { ChorusUi.waiting_everywhere(self).size }

  # Home's first section: what waits on you, across every project, the longest waiting first (each
  # item's title: its ask is markdown, and on its page)
  attention "Waiting on you", "/items/waiting" do
    ChorusUi.waiting_everywhere(self).map do |project, item|
      Anfs::Plugin::Line.new(text: "#{item["id"]} #{item["title"]}",
                             href: "/items/#{item["id"]}#{"?repo=#{project.repo}" if project}",
                             note: ChorusUi.age(item["created"]))
    end
  end

  routes do |r|
    projects, failed = ChorusUi.projects(plugin)
    asked = r.params["repo"] || r.cookies["anfs_items_repo"]
    project = ChorusUi.choose(projects, asked)
    may_act = may_act?
    page = lambda do |title, view, bar = nil|
      plugin_page(title, Views::Items::Page.new(project:, projects:, failed:, view:, bar:, may_act:))
    end
    list = -> { project && plugin.read("chorus", "list", "--repo", project.repo) }
    # The filter bar's view of the list (lib/filters.rb): the query string, over the items read
    filtered = lambda do |path, title, view|
      result = list.call
      filters = ChorusUi::Filters.parse(r.query_string, result&.ok? ? Array(result.rows) : [])
      page.call(title, view.new(result:, filters:, path:, column: r.params["column"], params: r.GET),
                Views::Items::FilterBar.new(filters:, path:))
    end

    # The setting: which project, kept per browser
    r.get "project" do
      if project
        response.set_cookie("anfs_items_repo", value: project.repo, path: "/items", same_site: :strict,
                                               expires: Time.now + (365 * 86_400))
      end
      r.redirect(r.params["back"].to_s.start_with?("/items") ? r.params["back"] : "/items")
    end

    r.is { filtered.call("/items", "Items", Views::Items::List) }
    r.get("board") { filtered.call("/items/board", "Board", Views::Items::Board) }
    r.get "waiting" do
      inbox = plugin.read("anfs", "inbox", "ls")
      page.call("Waiting on you", Views::Items::Waiting.new(results: ChorusUi.lists(plugin, projects), inbox:,
                                                            at: r.params["at"].to_i, multi: projects.size > 1))
    end
    # A unit's feature catalog, in build order (chorus features <unit>); what each priority means
    # from the project's chorus.yml (project show)
    r.get "units", ChorusUi::ROUTE_UNIT do |unit|
      rows = project && plugin.read("chorus", "features", unit, "--repo", project.repo)
      detail = project && plugin.read("chorus", "project", "show", "--repo", project.repo)
      page.call("#{unit}: features", Views::Items::Catalog.new(unit:, result: rows, project_detail: detail,
                                                               back: ChorusUi.back(r.params["back"])))
    end
    r.get ChorusUi::ROUTE_ID do |id|
      item = project && plugin.read("chorus", "show", id, "--repo", project.repo)
      page.call(id, Views::Items::Item.new(result: item, id:, back: ChorusUi.back(r.params["back"])))
    end
  end

  # chorus state <id> <state>: draft, ready, done or dropped
  action "state" do |params|
    id, repo, state = params.values_at("subject", "repo", "state")
    next unless ChorusUi::ID.match?(id.to_s) && ChorusUi::STATES.include?(state)
    next unless ChorusUi.projects(self).first.any? { it.repo == repo }

    ["chorus", "state", id, state, "--repo", repo]
  end

  # chorus set <id> priority <0-4>
  action "priority" do |params|
    id, repo, value = params.values_at("subject", "repo", "priority")
    next unless ChorusUi::ID.match?(id.to_s) && ChorusUi::PRIORITIES.include?(value)
    next unless ChorusUi.projects(self).first.any? { it.repo == repo }

    ["chorus", "set", id, "priority", value, "--repo", repo]
  end
end
