# frozen_string_literal: true

module ChorusUi
  # What chorus search finds (anfs-yntw1, anfs-hw0r8): the words in the stores a reader sees, the
  # page's store and each above it, nearest first, read by chorus from their indexes (FTS5) through
  # the toolkit API; the ui never opens them. The types it finds, in the order the facet lists them
  SEARCH_TYPES = %w[item unit doc qa commit event].freeze
  # How many chorus returns for a page: the facets' counts are over these
  SEARCH_LIMIT = 200

  # The rows of a read up the tree (chorus list|search --up: each row's store, its label), each of a
  # store other than the page's given that store's repo (its own pages, and its writes, are there);
  # a store the ui cannot address keeps the page's
  def self.with_repos(rows, project, projects)
    repos = projects.to_h { [it.name, it.repo] }
    rows.map do |row|
      repo = repos[row["store"]]
      repo && project && repo != project.repo ? row.merge("repo" => repo) : row
    end
  end

  # The words of a search as chorus takes them: what was typed, split; none that starts with -
  # (an option's form: every word goes to chorus as an argument, never a flag)
  def self.search_words(query) = query.to_s.split.reject { it.start_with?("-") }.first(20)

  # A result's page in the ui, nil when it has none (a commit, an event): an item's, a unit's, a
  # document's, a question's (its item's, at the question), in the row's store (ChorusUi.with_repos)
  def self.result_href(paths, row)
    repo = row["repo"]
    ref = row["ref"].to_s
    case row["type"]
    when "item" then paths.item_path(ref, repo:) if ID.match?(ref)
    when "unit" then paths.unit_path(ref, repo:)
    when "doc" then doc_href(paths, ref, repo)
    when "qa"
      item, qid = ref.split("#", 2)
      "#{paths.item_path(item, repo:)}#qa-#{qid}" if ID.match?(item.to_s)
    end
  end

  # A document's page: an item's own file is the item's
  def self.doc_href(paths, path, repo)
    return paths.item_path(Regexp.last_match(1), repo:) if path =~ ITEM_FILE

    paths.doc_path(path, repo:)
  end

  # A snippet as [text, marked?] parts: chorus marks what matched with « and »
  def self.snippet_parts(snippet)
    parts = []
    snippet.to_s.split(/(«[^«»]*»)/).each do |part|
      next if part.empty?

      parts << (part.start_with?("«") && part.end_with?("»") ? [part[1..-2], true] : [part, false])
    end
    parts
  end

  # The search page's model: core/ui's Anfs::Facets over what chorus found. q is the words chorus
  # looked for, not a filter here (every row matched them); the facets narrow what it found: type,
  # store (when there are two), kind, state, unit. Clear keeps the words.
  class SearchFilters < Anfs::Facets
    facet "type", "Type", fixed: SEARCH_TYPES
    facet "store", "Store"
    facet "kind", "Kind"
    facet "state", "State"
    facet "unit", "Unit"

    def self.link_order = %i[project query facets per]

    attr_reader :repo

    def initialize(rows, raw = {})
      super
      @repo = ChorusUi.named(@params["repo"])
    end

    # The facets in use (the words are the search, not a filter)
    def in_use = active.size

    # Every facet cleared; the words kept
    def cleared(path, **) = href(path, selected: {}, **)

    # A type's choice only when a row has it
    def known(facet)
      values = super
      facet.key == "type" ? values.select { |type| records.any? { it["type"] == type } } : values
    end

    private

    # chorus matched the words: every row is admitted by them
    def admitted?(_row) = true

    def project_pairs(_changes) = repo ? [["repo", repo]] : []
  end
end
