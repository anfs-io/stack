# frozen_string_literal: true

module ChorusUi
  # Chorus on a space's page (anfs-qen3r: core/ui's space_section, so the ui core knows nothing of
  # chorus): the docs store the space resolves to (wsm show's roles: its own, or an ancestor's), read
  # as the Items pages read it (chorus store show, chorus list --repo <store>), and the notices in
  # force for the space (chorus notice list --space <space> --in-force). Nil for a space with no docs
  # store; a store chorus does not list says so.
  module Space
    # What the section shows: the space, its docs role (wsm show's: repository, from), the store
    # (a Project, nil when chorus does not list it), its detail (store show), the open items and the
    # notices in force (Anfs::Results, nil unread)
    Facts = Data.define(:space, :docs, :project, :detail, :list, :notices) do
      def open_items = Array(list&.rows).reject { CLOSED.include?(it["state"]) }
      def in_force = notices&.ok? ? Array(notices.rows).select { it["in_force"] } : []
    end

    module_function

    def facts(plugin, space)
      return unless (docs = docs_of(space))

      project = ChorusUi.projects(plugin).first.find { it.repo == docs["repository"] }
      id = space["space"]
      return Facts.new(space: id, docs:, project: nil, detail: nil, list: nil, notices: nil) unless project

      Facts.new(space: id, docs:, project:, **reads(plugin, project.repo, id))
    end

    # wsm show's docs role, when it names a repository
    def docs_of(space)
      docs = Array(space["roles"]).find { it["role"] == "docs" }
      docs unless docs.nil? || docs["repository"].to_s.empty?
    end

    # The store's detail and list, and the notices in force for the space
    def reads(plugin, repo, id)
      { detail: plugin.read("chorus", "store", "show", "--repo", repo),
        list: plugin.read("chorus", "list", "--repo", repo),
        notices: plugin.read("chorus", "notice", "list", "--space", id, "--in-force") }
    end
  end
end
