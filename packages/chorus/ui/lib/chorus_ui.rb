# frozen_string_literal: true

module ChorusUi
  # The guard on a space's page (anfs-qen3r, anfs-hgiui): chorus store show --space <space>, the
  # docs store the space reads (its own, or the nearest up the tree) with the guard chorus applies
  # to it. Nil for a space with no docs store, or one chorus says no level for.
  module Guard
    # space: the page's; repository: the store's; from: own, or the space it is inherited from;
    # level, level_from (file: the space's guard; else this machine's CHORUS_LEVEL); repos: the ids
    # of the repos it covers
    Facts = Data.define(:space, :repository, :from, :level, :level_from, :repos)

    module_function

    # space: wsm show's object for the page's space (the ui's typed result: space.space)
    def facts(plugin, space)
      id = space.space.to_s
      result = plugin.read("chorus.store.show", space: id)
      of(result.rows.to_h, id) if result.ok?
    end

    # The facts of store show's row for space id, nil when it names no store or no level
    def of(row, id)
      repository = row.dig("source", "id").to_s
      return if repository.empty? || row["level"].to_s.empty?

      Facts.new(space: id, repository:, from: row["space"] == id ? "own" : row["space"].to_s,
                level: row["level"].to_s, level_from: row["level_from"].to_s, repos: repos(row))
    end

    def repos(row) = Array(row["repos"]).map { it["id"].to_s }.reject(&:empty?)
  end
end
