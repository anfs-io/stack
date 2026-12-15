# frozen_string_literal: true

# chorus's Items pages in anfs-ui (anfs-skck): a Linear-like front end on a chorus project's items,
# for people who don't work in chat. Read with `chorus list|show --repo <wsm repository id>
# --json`; written only by `chorus state|set` as the ui's jobs, through anfs rpc (chorus's
# package.yml meta.rpc says which verbs). The project is a setting per browser (a cookie, or
# ?repo=<id>), the first chorus project wsm knows the source of by default, and the page says which.
require_relative "lib/chorus_ui"

Anfs::Plugin.define("items", label: "Items") do
  nav "Items", "/items"
  nav "Waiting on you", "/items/waiting", count: lambda {
    projects, = ChorusUi.projects(self)
    project = projects.first or next nil
    result = read("chorus", "list", "--repo", project.repo)
    ChorusUi.waiting(Array(result.rows)).size if result.ok?
  }

  routes do |r|
    projects, failed = ChorusUi.projects(plugin)
    asked = r.params["repo"] || r.cookies["anfs_items_repo"]
    project = ChorusUi.choose(projects, asked)
    page = ->(title, view) { plugin_page(title, Views::Items::Page.new(project:, projects:, failed:, view:)) }
    list = -> { project && plugin.read("chorus", "list", "--repo", project.repo) }

    # The setting: which project, kept per browser
    r.get "project" do
      if project
        response.set_cookie("anfs_items_repo", value: project.repo, path: "/items", same_site: :strict,
                                               expires: Time.now + (365 * 86_400))
      end
      r.redirect(r.params["back"].to_s.start_with?("/items") ? r.params["back"] : "/items")
    end

    r.is do
      page.call("Items", Views::Items::List.new(result: list.call, group: r.params["group"], query: r.params["q"].to_s))
    end
    r.get("board") { page.call("Board", Views::Items::Board.new(result: list.call)) }
    r.get "waiting" do
      inbox = plugin.read("anfs", "inbox", "ls")
      page.call("Waiting on you", Views::Items::Waiting.new(result: list.call, inbox:))
    end
    r.get ChorusUi::ROUTE_ID do |id|
      item = project && plugin.read("chorus", "show", id, "--repo", project.repo)
      page.call(id, Views::Items::Item.new(result: item))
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
