# frozen_string_literal: true

module ChorusUi
  # The register (anfs-zil8n; chorus FORMAT.md 2.12): chorus notice list|show --json's rows, read for
  # the space of the page's store (--repo: its space asks), the Register page's filters, and the
  # answer panel's write for a notice (chorus notice respond, the plugin's action "respond"). Every
  # status is chorus's, computed from the responses and the items naming the notice; the ui keeps none.
  module Notices
    STATES = %w[proposed final withdrawn superseded expired].freeze
    ROLES = %w[responsible consulted informed accountable].freeze
    STATUSES = %w[pending acknowledged commented acting done].freeze
    STATE_TONES = { "proposed" => "warn", "final" => "good" }.freeze
    STATUS_TONES = { "pending" => "warn", "done" => "good" }.freeze
    ROLE_LABELS = { "responsible" => "Responsible", "consulted" => "Consulted", "informed" => "Informed",
                    "accountable" => "Accountable" }.freeze

    module_function

    def results(plugin, projects) = projects.map { [it, plugin.read("chorus", "notice", "list", "--repo", it.repo)] }

    # What is owed by the space of each store: [[project, row]], the oldest first; a store whose read
    # failed (an older chorus) gives none
    def owed_everywhere(plugin)
      projects, = ChorusUi.projects(plugin)
      pairs = results(plugin, projects).flat_map do |project, result|
        result&.ok? ? Array(result.rows).select { it["owed"] }.map { [project, it] } : []
      end
      pairs.uniq { |_, row| [row["asker"], row["id"]] }.sort_by { |_, row| row["published_at"].to_s }
    end

    def role_label(role) = ROLE_LABELS.fetch(role.to_s, "-")

    # chorus notice respond's argv for the panel's form (params: subject, repo, q, act, value, note),
    # nil when it is not one: the question names the space, chorus checks the rest
    def argv(params)
      return unless respond?(params)

      ack = Array(params["value"]).include?("true") ? "yes" : "no"
      argv = ["chorus", "notice", "respond", params["subject"], "--repo", params["repo"], "--question", params["q"],
              "--ack", ack, *comment_args(params)]
      params["act"] == "discuss" ? argv + ["--discuss"] : argv
    end

    def respond?(params)
      ChorusUi::ID.match?(params["subject"].to_s) && Questions::ID.match?(params["q"].to_s) &&
        ChorusUi::REPO.match?(params["repo"].to_s) && Questions::ACTS.include?(params["act"] || "answer") &&
        params["note"].to_s.size <= Questions::NOTE_MAX
    end

    def comment_args(params) = Questions.note_args(params).then { it.empty? ? [] : ["--comment", it.last] }
  end

  # The Register page's filters (/register): core/ui's Anfs::Facets over the register's rows. Every
  # notice, the newest first; the facets: its state, who published it, the store's space's role on it.
  class NoticeFilters < Anfs::Facets
    COLUMNS = [
      Anfs::Sort::Column.new(key: "title", label: "Notice", value: ->(row) { row["title"] }),
      Anfs::Sort::Column.new(key: "publisher", label: "Published by", value: ->(row) { row["publisher"] }),
      Anfs::Sort::Column.new(key: "role", label: "My role", value: ->(row) { row["role"] }),
      Anfs::Sort::Column.new(key: "status", label: "Status", value: ->(row) { row["status"] }),
      Anfs::Sort::Column.new(key: "published", label: "Published", type: "time", value: ->(row) { row["published_at"] })
    ].freeze

    facet "state", "State", fixed: Notices::STATES
    facet "publisher", "Published by"
    facet "role", "My role", fixed: Notices::ROLES
    sorts COLUMNS, default: %w[published desc]

    def self.link_order = %i[project facets query order per]

    attr_reader :repo

    def initialize(rows, raw = {})
      super
      @repo = ChorusUi.named(@params["repo"])
    end

    def href(path, **) = ChorusUi.with_query(path, pairs(**))

    private

    def text(row) = "#{row["id"]} #{row["title"]} #{row["summary"]} #{row["publisher"]}".downcase

    def project_pairs(_changes) = repo ? [["repo", repo]] : []
  end
end
