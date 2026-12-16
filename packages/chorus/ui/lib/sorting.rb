# frozen_string_literal: true

module ChorusUi
  # The list's order (anfs-6vcb): its columns as the ui's Anfs::Sort reads them, the default, and
  # what a column's value is (lib/chorus_ui.rb's reading of chorus's JSON, continued)

  module_function

  # When an item last changed, as far as chorus list says: closed, else created (an ISO date)
  def updated(item) = [item["closed"], item["created"]].compact.map(&:to_s).max

  # The list's columns, each sortable by its header on the server (Anfs::Sort, anfs-6vcb): the state
  # by the board's order (active, ready, draft, done, dropped), the priority as a number (none last
  # either way), who it waits on (you, else its assignee), updated by date
  STATE_RANK = GROUP_ORDER.each_with_index.to_h
  SORT_COLUMNS = [
    Anfs::Sort::Column.new(key: "id", label: "ID", value: ->(item) { item["id"] }),
    Anfs::Sort::Column.new(key: "title", label: "Title", value: ->(item) { item["title"] }),
    Anfs::Sort::Column.new(key: "state", label: "State", type: "number",
                           value: ->(item) { STATE_RANK.fetch(column(item), GROUP_ORDER.size).to_s }),
    Anfs::Sort::Column.new(key: "kind", label: "Kind", value: ->(item) { item["kind"] }),
    Anfs::Sort::Column.new(key: "priority", label: "Priority", type: "number",
                           value: ->(item) { item["priority"]&.to_s }),
    Anfs::Sort::Column.new(key: "unit", label: "Unit", value: ->(item) { item["unit"] }),
    Anfs::Sort::Column.new(key: "waiting", label: "Waiting on", value: ->(item) { waiting_on(item) }),
    Anfs::Sort::Column.new(key: "updated", label: "Updated", type: "time", value: ->(item) { updated(item) })
  ].freeze
  # The default: the most urgent first, then (the list's tie-break) the latest changed
  SORT_DEFAULT = %w[priority asc].freeze

  # Who an item waits on: you (needs person), else its assignee; nil, nobody said
  def waiting_on(item) = item["needs"] == "person" ? "you" : item["assignee"]

  # The list in the order its header asks (sort: an Anfs::Sort over SORT_COLUMNS), ties the latest
  # changed first, then by id
  def ordered(items, sort)
    sort.apply(items.sort_by { [-date(updated(it)), it["id"].to_s] })
  end
end
