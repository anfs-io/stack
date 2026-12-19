# frozen_string_literal: true

module ChorusUi
  # Chorus on a space's page (anfs-qen3r: core/ui's space_section, so the ui core knows nothing of
  # chorus): the docs store the space reads (chorus store show --space: its own, or the nearest up
  # the tree; anfs-hgiui, the space's stores: are not wsm's), its register and its guard, read as
  # the Items pages read it (chorus list --repo <store>), and the notices in force for the space
  # (chorus notice list --space <space> --in-force). Nil for a space with no docs store; a store
  # chorus does not list says so.
  module Space
    # What the section shows: the space, its docs store ({repository, from}: own or the space it is
    # inherited from), the store (a Project, nil when chorus does not list it), its detail (store
    # show), the open items and the notices in force (Anfs::Results, nil unread)
    Facts = Data.define(:space, :docs, :project, :detail, :list, :notices) do
      def open_items = Array(list&.rows).reject { CLOSED.include?(it["state"]) }
      def in_force = notices&.ok? ? Array(notices.rows).select { it["in_force"] } : []
    end

    module_function

    def facts(plugin, space)
      id = space["space"].to_s
      detail = plugin.read("chorus", "store", "show", "--space", id)
      return unless (docs = docs_of(detail, id))

      project = ChorusUi.projects(plugin).first.find { it.repo == docs["repository"] }
      return Facts.new(space: id, docs:, project: nil, detail:, list: nil, notices: nil) unless project

      Facts.new(space: id, docs:, project:, detail:, **reads(plugin, project.repo, id))
    end

    # The store the space reads (store show's source.id), and whose it is: own, else its space's
    def docs_of(detail, id)
      return unless detail.ok?

      row = detail.rows.to_h
      repo = row.dig("source", "id").to_s
      return if repo.empty?

      { "repository" => repo, "from" => row["space"] == id ? "own" : row["space"].to_s }
    end

    # The store's list, and the notices in force for the space
    def reads(plugin, repo, id)
      { list: plugin.read("chorus", "list", "--repo", repo),
        notices: plugin.read("chorus", "notice", "list", "--space", id, "--in-force") }
    end
  end
end
