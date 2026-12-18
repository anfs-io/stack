# frozen_string_literal: true

require "rack/utils"
require "uri"

module ChorusUi
  # The project a request named (?repo=<id>), nil when it named none (anfs-mvlf2). Every link the
  # plugin builds carries it (carry, in plugin.rb's path declarations; Filters and DocFilters keep it
  # with the view): only a request that named its project has a next request that would choose
  # another, the cookie and the first project being the same for a page and the links it opens.
  def self.named(value)
    value = Array(value).last.to_s
    value if REPO.match?(value)
  end

  # path with the project: repo, else the one the request named when scope is the app answering a
  # request (a view's paths, a route's); repo false, or outside a request (the plugin's paths), none
  def self.carry(scope, path, repo = nil)
    repo = named(repo.nil? ? requested(scope) : repo)
    return path if repo.nil? || path.match?(/[?&]repo=/)

    base, query = path.split("?", 2)
    query ? "#{base}?repo=#{repo}&#{query}" : "#{base}?repo=#{repo}"
  end

  def self.requested(scope) = scope.respond_to?(:request) && scope.request&.params&.[]("repo")

  # A path with its query (a filter's params): items_path(unit: "ui") is /items?unit=ui; the
  # project (repo, a REPO) first and as it is written, so a link reads ?repo=rws/docs
  def self.with_query(path, query)
    pairs = query.flat_map { |key, values| Array(values).map { [key.to_s, it] } }
    repo, pairs = pairs.partition { |key, value| key == "repo" && named(value) }
    path = carry(nil, path, repo.first.last) if repo.any?
    return path if pairs.empty?

    "#{path}#{path.include?("?") ? "&" : "?"}#{URI.encode_www_form(pairs)}"
  end

  # A document's path in the source, as a route's rest (several segments, .md): no .., no dot
  # files, the characters chorus's files use (matcher :doc_path)
  DOC_PATTERN = "(?:[A-Za-z0-9_][A-Za-z0-9_.-]*/)*[A-Za-z0-9_][A-Za-z0-9_.-]*\\.md"
  UNIT_FILE = %r{\Aunits/([^/.]+)\.md\z}

  # The Documents pages' filters (chorus docs --json, chorus decisions --json): each a field whose
  # values are offered as a choice (from the rows), one value each (a select), and q, words in the
  # title, the description or the path. month is the date's YYYY-MM. Only declared params are read,
  # and a value must be one of its choices; anything else is dropped. The URL is the view.
  class DocFilters
    Filter = Data.define(:key, :label, :field)

    DOCS = [Filter.new("type", "Type", "type"), Filter.new("status", "Status", "status"),
            Filter.new("unit", "Unit", "unit"), Filter.new("tags", "Tag", "tags"),
            Filter.new("month", "Date", "date")].freeze
    DECISIONS = [Filter.new("kind", "Kind", "kind"), Filter.new("status", "Status", "status"),
                 Filter.new("unit", "Unit", "unit"), Filter.new("month", "Date", "date")].freeze
    QUERY_MAX = 200

    attr_reader :rows, :declared, :selected, :query, :repo

    def initialize(rows, query_string, declared: DOCS)
      @rows = rows
      @declared = declared
      raw = self.class.parse(query_string)
      @query = Array(raw["q"]).last.to_s.strip[0, QUERY_MAX]
      @repo = ChorusUi.named(raw["repo"]) # the project the page named, kept with the view
      @selected = pick(raw)
    end

    def self.parse(query_string)
      Rack::Utils.parse_query(query_string.to_s)
    rescue StandardError
      {}
    end

    # A row's values for a filter (month: the date's first seven characters)
    def self.values(row, filter)
      values = Array(row[filter.field]).map(&:to_s).reject(&:empty?)
      filter.key == "month" ? values.map { it[0, 7] } : values
    end

    # What a filter offers: the rows' values (months newest first, the rest by name)
    def choices(filter)
      (@choices ||= {})[filter.key] ||= begin
        seen = rows.flat_map { self.class.values(it, filter) }.uniq
        filter.key == "month" ? seen.sort.reverse : seen.sort
      end
    end

    def any? = !selected.empty? || !query.empty?

    # The rows the filters match, in the order given
    def apply = rows.select { matches?(it) }

    def matches?(row)
      selected.all? { |key, value| self.class.values(row, by_key(key)).include?(value) } && searched?(row)
    end

    # The query of this view as pairs, for a link (a pager's, a header's)
    def pairs = kept + selected.map { |key, value| [key, value] } + (query.empty? ? [] : [["q", query]])

    def href(path) = ChorusUi.with_query(path, pairs)

    # Every filter and the search cleared; the project kept
    def cleared(path) = ChorusUi.with_query(path, kept)

    # What a link keeps whatever the filters: the project the page named
    def kept = repo ? [["repo", repo]] : []

    private

    # What of each filter's choices was asked for (one value each)
    def pick(raw)
      declared.each_with_object({}) do |filter, picked|
        value = Array(raw[filter.key]).last.to_s
        picked[filter.key] = value if choices(filter).include?(value)
      end
    end

    def by_key(key) = declared.find { it.key == key }

    def searched?(row)
      return true if query.empty?

      text = "#{row["title"]} #{row["description"]} #{row["path"]} #{row["id"]}".downcase
      query.downcase.split.all? { text.include?(it) }
    end
  end

  module_function

  # Documents newest first (by date, then the last change), undated after, then by title
  def docs_ordered(rows)
    rows.sort_by { [-date(it["date"] || it["updated"]), it["title"].to_s.downcase] }
  end

  # An item's or a unit's documents (show's documents), the attached first, then by date
  def documents(record)
    Array(record["documents"]).sort_by { [it["relation"] == "attached" ? 0 : 1, -date(it["date"])] }
  end

  # How a document relates to the record it is listed on, in words
  RELATIONS = { "attached" => "attached", "names" => "names it", "unit" => "of the unit",
                "item" => "of an item" }.freeze
end
