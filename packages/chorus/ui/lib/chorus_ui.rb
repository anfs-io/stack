# frozen_string_literal: true

# The Items plugin's reading of chorus's JSON (chorus list|show|project list --json, wsm repo list
# --json): which project, how items group, sort and sit on the board, an item's body as sections.
# No I/O here but through the plugin's read (the toolkit API).
module ChorusUi
  STATES = %w[draft ready done dropped].freeze
  PRIORITIES = (0..4).map(&:to_s).freeze
  ID = /\A[a-z][a-z0-9]*-[a-z0-9]{4}\z/
  ROUTE_ID = /([a-z][a-z0-9]*-[a-z0-9]{4})/ # a path segment (Roda anchors it)
  # A unit's id (units/<unit>.md), as a path segment
  ROUTE_UNIT = /([A-Za-z0-9_][A-Za-z0-9_.-]*)/
  # A wsm repository id: <space>/<path>, as chorus --repo takes it
  REPO = %r{\A[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+\z}
  # The board's columns: active is derived (a branch, or commits not merged), never set
  COLUMNS = { "draft" => "Draft", "ready" => "Ready", "active" => "Active", "done" => "Done" }.freeze
  GROUP_ORDER = %w[ready draft done dropped].freeze

  Project = Data.define(:name, :repo, :source)

  module_function

  # The chorus projects the ui can address: each project chorus found (its docs repo's chorus.yml),
  # whose source is one of wsm's repositories (chorus --repo takes the repository's id): its
  # source_id when that is one, else matched by directory. Nil when a read failed: the error is the
  # result's.
  def projects(plugin)
    projects = plugin.read("chorus", "project", "list")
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
      repo && Project.new(name: project["project"], repo:, source: project["source"])
    end
  end

  # The one asked for (a repo id), else the first
  def choose(projects, repo) = projects.find { it.repo == repo } || projects.first

  # Lower priority first (0 is the most urgent), none last; then the newest
  def sort(items)
    items.sort_by { [it["priority"].nil? ? 1 : 0, it["priority"].to_i, -date(it["created"])] }
  end

  def date(value) = value.to_s.delete("-").to_i

  # What an item is grouped by: its state (the default), its unit, its area
  GROUP_KEYS = { "state" => ->(item) { item["state"] }, "unit" => ->(item) { item["unit"] },
                 "area" => ->(item) { area(item) } }.freeze

  def group_key(item, by) = GROUP_KEYS.fetch(by, GROUP_KEYS["state"]).call(item).to_s

  # An item's product area: its first area/<x> tag's <x> (FORMAT.md 2.8), nil none
  def area(item) = Array(item["tags"]).find { it.to_s.start_with?("area/") }&.delete_prefix("area/")

  # Whether any item has an area (the list offers to group by it then)
  def areas?(items) = items.any? { area(it) }

  # Items by state (ready, draft, done, dropped), by unit or by area (by name, none last), each group
  # sorted
  def group(items, by)
    groups = sort(items).group_by { group_key(it, by) }
    order = if %w[unit area].include?(by)
              groups.keys.sort_by { [it.empty? ? 1 : 0, it] }
            else
              GROUP_ORDER | groups.keys
            end
    order.filter_map { |key| [key, groups[key]] if groups[key] }
  end

  # The board's column for an item: active when chorus derives it so (and it is not done)
  def column(item)
    return "active" if item["progress"] == "active" && %w[draft ready].include?(item["state"])

    item["state"]
  end

  def board(items) = COLUMNS.keys.to_h { |col| [col, sort(items.select { column(it) == col })] }

  # Waiting on the person: needs person, not done or dropped
  def waiting(items) = sort(items.select { it["needs"] == "person" && !%w[done dropped].include?(it["state"]) })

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

require_relative "filters"
