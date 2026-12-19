# frozen_string_literal: true

module ChorusUi
  # Questions beside an item (anfs-nvjor; chorus FORMAT.md 2.10): chorus questions --json's rows,
  # the answer panel's write (chorus answer, the plugin's action "answer") and the inbox's filters.
  # The rows are read from each project's items/<id>.qa.yml by chorus (files now; the index once
  # anfs-adru2 lands), never by the ui.
  module Questions
    TYPES = %w[bool select multi text].freeze
    STATES = %w[open answered discuss withdrawn].freeze
    # What waits on the person: asked, not answered
    OPEN = %w[open].freeze
    # A question's id, as chorus numbers them
    ID = /\AQ[1-9][0-9]{0,3}\z/
    # What the panel's buttons do: answer (state answered), discuss (back to a conversation)
    ACTS = %w[answer discuss].freeze
    STATE_TONES = { "open" => "warn", "discuss" => "warn" }.freeze
    NOTE_MAX = 4000
    TEXT_MAX = 20_000

    module_function

    # Every project's questions: [[project, row]], the oldest asked first; a project whose read
    # failed gives none (the page says so: results)
    def everywhere(results)
      pairs = results.flat_map { |project, result| result&.ok? ? Array(result.rows).map { [project, it] } : [] }
      pairs.sort_by { |_, row| [row["asked_at"].to_s, row["item"].to_s, number(row)] }
    end

    def results(plugin, projects) = projects.map { [it, plugin.read("chorus", "questions", "--repo", it.repo)] }

    # The open ones across every project, for the rail's count and Home
    def open_everywhere(plugin)
      projects, = ChorusUi.projects(plugin)
      everywhere(results(plugin, projects)).select { |_, row| OPEN.include?(row["state"]) }
    end

    def number(row) = row["id"].to_s.delete_prefix("Q").to_i

    # A row with its project, for the inbox's facets and links
    def with_project(project, row) = row.merge("project" => project.name, "repo" => project.repo)

    # An answer as text: true/false as Yes/No, a list joined, nil none
    def answer_text(row)
      value = row["value"]
      case value
      when true then "Yes"
      when false then "No"
      when Array then value.empty? ? "None" : value.join(", ")
      when nil then nil
      else value.to_s
      end
    end

    # The anchor of a question on its item's page
    def anchor(row) = "qa-#{row["id"]}"

    # The day it was asked (asked_at's date), for ChorusUi.age
    def asked_on(row) = row["asked_at"].to_s[0, 10]

    # chorus answer's argv for the panel's form (params: subject, repo, q, act, value, note), nil
    # when it is not one: chorus checks the value against the question's type and options
    def argv(params)
      return unless valid?(params)

      argv = ["chorus", "answer", params["subject"], params["q"], "--repo", params["repo"], *note_args(params)]
      return argv + ["--discuss"] if params["act"] == "discuss"

      value = value_of(params["value"])
      return if value.nil? || value.size > TEXT_MAX
      return (argv if params.key?("note")) if value.empty?

      argv + ["--", value]
    end

    def valid?(params)
      ChorusUi::ID.match?(params["subject"].to_s) && ID.match?(params["q"].to_s) &&
        ACTS.include?(params["act"] || "answer") && ChorusUi::REPO.match?(params["repo"].to_s) &&
        params["note"].to_s.size <= NOTE_MAX
    end

    # The form's note: its text, - when it was emptied (chorus takes the note out)
    def note_args(params)
      return [] unless params.key?("note")

      note = params["note"].to_s.strip
      ["--note", note.empty? ? "-" : note]
    end

    # The form's value: a multi's checkboxes (a list, - for none), else the field's text
    def value_of(value)
      case value
      when Array then value.map(&:to_s).reject(&:empty?).then { it.empty? ? "-" : it.join(",") }
      when nil then "-"
      when String then value.strip
      end
    end
  end

  # The inbox's filters (/items/questions): core/ui's Anfs::Facets over every project's rows. Open
  # questions only unless a state filter asks for more.
  class QuestionFilters < Anfs::Facets
    COLUMNS = [
      Anfs::Sort::Column.new(key: "prompt", label: "Question", value: ->(row) { row["prompt"] }),
      Anfs::Sort::Column.new(key: "item", label: "Item", value: ->(row) { row["item"] }),
      Anfs::Sort::Column.new(key: "type", label: "Type", value: ->(row) { row["type"] }),
      Anfs::Sort::Column.new(key: "asked_by", label: "Asked by", value: ->(row) { row["asked_by"] }),
      Anfs::Sort::Column.new(key: "asked", label: "Asked", type: "time", value: ->(row) { row["asked_at"] })
    ].freeze

    facet "state", "State", fixed: Questions::STATES
    facet "project", "Project"
    facet "unit", "Unit"
    facet "item", "Item"
    facet "type", "Type", fixed: Questions::TYPES
    facet "asked_by", "Asked by"
    sorts COLUMNS, default: %w[asked asc]

    def self.link_order = %i[project facets query order per]

    attr_reader :repo

    def initialize(rows, raw = {})
      super
      @repo = ChorusUi.named(@params["repo"])
    end

    def href(path, **) = ChorusUi.with_query(path, pairs(**))

    # Open only, unless a state filter is set
    def shown = @selected.key?("state") ? apply : apply.select { Questions::OPEN.include?(it["state"]) }

    private

    def text(row) = "#{row["item"]} #{row["id"]} #{row["prompt"]} #{row["title"]}".downcase

    def project_pairs(_changes) = repo ? [["repo", repo]] : []
  end
end
