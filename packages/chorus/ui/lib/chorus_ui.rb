# frozen_string_literal: true

# The Items plugin's reading of chorus's JSON (chorus list|show|store list --json, wsm repo list
# --json): which docs store (a project, as the pages still say), how items group, sort and sit on
# the board, an item's body as sections.
# No I/O here but through the plugin's read (the toolkit API).
require "date"

module ChorusUi
  STATES = %w[draft ready done dropped].freeze
  PRIORITIES = (0..4).map(&:to_s).freeze
  # An item's id, the one pattern routes (plugin.rb's matcher :item_id), actions and links use
  ID_PATTERN = "[a-z][a-z0-9]*-[a-z0-9]{4,}"
  ID = /\A#{ID_PATTERN}\z/
  # A unit's id (units/<unit>.md): matcher :unit
  UNIT_PATTERN = "[A-Za-z0-9_][A-Za-z0-9_.-]*"
  ITEM_FILE = %r{\Aitems/(#{ID_PATTERN})-[^./]+\.md\z}
  # The writes PATCH /items/:id takes, each one param (state=done, priority=2): the plugin's actions
  WRITES = %w[state priority].freeze
  # A wsm repository id: <space>/<path>, as chorus --repo takes it
  REPO = %r{\A[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+\z}
  # The board's columns, what is moving first: active is derived (a branch, or commits not merged),
  # never set; blocked too (anfs-rbv2c: ready, but an item of its after: is open; chorus list's
  # blocked), so Ready is what can start
  COLUMNS = { "active" => "Active", "ready" => "Ready", "blocked" => "Blocked", "draft" => "Draft",
              "done" => "Done" }.freeze
  # The list's groups by state: what is moving, what is next, what waits, what is thought of; then history
  GROUP_ORDER = %w[active ready blocked draft done dropped].freeze
  GROUP_LABELS = { "active" => "Active", "ready" => "Ready", "blocked" => "Blocked", "draft" => "Draft",
                   "done" => "Done", "dropped" => "Dropped" }.freeze
  # Done and dropped are history: hidden unless a state filter asks for them
  CLOSED = %w[done dropped].freeze
  NEEDS = /\A\*\*Needs the person:\*\*\s*/
  DAY = 86_400

  # A docs store (chorus store list): name its label (its prefix), space the space it is the docs of
  # (none: a project of chorus 0.25), the label people pick it by
  Project = Data.define(:name, :repo, :source, :space) do
    def initialize(name:, repo:, source:, space: nil) = super
    def label = space || name
  end

  module_function

  # The docs stores the ui can address: each store chorus found (a space's repository of role docs,
  # anfs-49apq), whose source is one of wsm's repositories (chorus --repo takes the repository's
  # id): its source_id when that is one, else matched by directory. Nil when a read failed: the
  # error is the result's.
  def projects(plugin)
    projects = plugin.read("chorus", "store", "list")
    repos = plugin.read("wsm", "repo", "list")
    failed = [projects, repos].find { !it.ok? }
    return [[], failed] if failed

    [addressable(Array(projects.rows), Array(repos.rows)), nil]
  end

  def addressable(projects, repos)
    ids = repos.to_set { it["repository"] }
    by_dir = repos.to_h { [it["dir"], it["repository"]] }
    projects.filter_map do |project|
      repo = ids.include?(project["source_id"]) ? project["source_id"] : by_dir[project["source"]]
      repo && Project.new(name: project["store"], repo:, source: project["source"], space: space_of(project))
    end
  end

  # A store's space (chorus store list's space; - or none: a project of chorus 0.25)
  def space_of(row) = [nil, "", "-"].include?(row["space"]) ? nil : row["space"]

  # Every project's list read: [[project, result]]
  def lists(plugin, projects) = projects.map { [it, plugin.read("chorus", "list", "--repo", it.repo)] }

  # What waits on the person in every project: [[project, item]], the longest waiting first
  def waiting_everywhere(plugin)
    projects, = self.projects(plugin)
    pairs = lists(plugin, projects).flat_map do |project, result|
      result.ok? ? waiting(Array(result.rows)).map { [project, it] } : []
    end
    pairs.sort_by { |_, item| [date(item["created"]), item["priority"].nil? ? 9 : item["priority"].to_i] }
  end

  # The one asked for (a repo id), else the first
  def choose(projects, repo) = projects.find { it.repo == repo } || projects.first

  # The project setting, kept per browser for every page of the plugin
  COOKIE = "anfs_items_repo"
  # Where choosing a project goes back to: the page it was chosen on
  PROJECT_BACK = [%r{\A/items(/[a-z]+)?\z}, %r{\A/docs(/decisions)?\z}, %r{\A/units/#{UNIT_PATTERN}\z},
                  %r{\A/register\z}].freeze

  # A request's projects, a failed read, and the one it is about (?repo=, else the cookie's, else
  # the first): [projects, failed, project]
  def context(plugin, request)
    projects, failed = projects(plugin)
    [projects, failed, choose(projects, request.params["repo"] || request.cookies[COOKIE])]
  end

  # Lower priority first (0 is the most urgent), none last; then the newest
  def sort(items)
    items.sort_by { [it["priority"].nil? ? 1 : 0, it["priority"].to_i, -date(it["created"])] }
  end

  def date(value) = value.to_s.delete("-").to_i

  # What an item is grouped by (when the list is: none by default): its state (active as the board
  # derives it), its unit, its area
  GROUP_KEYS = { "state" => ->(item) { column(item) }, "unit" => ->(item) { item["unit"] },
                 "area" => ->(item) { area(item) } }.freeze

  def group_key(item, by) = GROUP_KEYS.fetch(by, GROUP_KEYS["state"]).call(item).to_s

  # An item's product area: its first area/<x> tag's <x> (FORMAT.md 2.8), nil none
  def area(item) = Array(item["tags"]).find { it.to_s.start_with?("area/") }&.delete_prefix("area/")

  # Whether any item has an area (the list offers to group by it then)
  def areas?(items) = items.any? { area(it) }

  # Items in groups by state (active, ready, draft, done, dropped), by unit or by area (by name, none
  # last), each group keeping the items' order (the list's sort): [[group, items]]
  def group(items, by)
    groups = items.group_by { group_key(it, by) }
    order = if %w[unit area].include?(by)
              groups.keys.sort_by { [it.empty? ? 1 : 0, it] }
            else
              GROUP_ORDER | groups.keys
            end
    order.filter_map { |key| [key, groups[key]] if groups[key] }
  end

  # The board's column for an item: active when chorus derives it so (and it is not done), blocked
  # when it is ready but waits on an open item (chorus 0.31's derived blocked)
  def column(item)
    return "active" if item["progress"] == "active" && %w[draft ready].include?(item["state"])
    return "blocked" if item["state"] == "ready" && blocked?(item)

    item["state"]
  end

  def board(items) = COLUMNS.keys.to_h { |col| [col, sort(items.select { column(it) == col })] }

  # Waiting on the person: needs person, not done or dropped; the longest waiting first (the oldest
  # created: the item says no more of when its needs was set), then by priority
  def waiting(items)
    items.select { it["needs"] == "person" && !CLOSED.include?(it["state"]) }
         .sort_by { [date(it["created"]), it["priority"].nil? ? 9 : it["priority"].to_i] }
  end

  # The branch name chorus derives progress from: the item's file name (<id>-<slug>)
  def branch(item) = File.basename(item["path"].to_s, ".md").then { it.empty? ? item["id"].to_s : it }

  # An item's body as [heading, markdown] sections (## headings), the title line left out
  def sections(body)
    sections = body.to_s.each_line.slice_before(/\A## /).map do |lines|
      heading = lines.first[/\A## (.+)/, 1]
      heading ? [heading.strip, lines.drop(1).join] : ["", lines.grep_v(/\A# /).join]
    end
    sections.reject { |heading, text| heading.empty? && text.strip.empty? }
  end

  # Tasks: "3 of 6", nil when the item has none
  def tasks(item)
    total = item["tasks_total"].to_i
    "#{item["tasks_done"].to_i} of #{total}" if total.positive?
  end

  # A unit's feature catalog (chorus features <unit> --json): its rows in build order, and how many
  # are done (✓ or their item done), scheduled (an item) and deferred
  def catalog_counts(rows)
    { "features" => rows.size, "done" => rows.count { it["state"] == "done" },
      "scheduled" => rows.count { it["item"] }, "deferred" => rows.count { it["state"] == "deferred" } }
  end

  # A row's look: done and dropped rows are history, deferred ones put off; both are quieter
  def quiet?(row) = %w[done dropped deferred].include?(row["state"])

  # Who wrote it: front matter's generated by (an agent), nil for a person
  def agent(item) = item.dig("fields", "generated").to_s[/by:\s*([\w.-]+)/, 1]
end

require_relative "sorting"
require_relative "filters"
require_relative "texts"
require_relative "docs"
require_relative "questions"
require_relative "notices"
require_relative "search"
require_relative "space"
require_relative "graph"
