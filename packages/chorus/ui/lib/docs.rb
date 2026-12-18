# frozen_string_literal: true

require "rack/utils"
require "uri"

module ChorusUi
  # Where things are (the Roda conventions' path helpers, standards/roda-apps.md): every URL the
  # pages build comes from here, and the patterns the routes match are the constants beside them
  # (ROUTE_ID, ROUTE_UNIT, ROUTE_DOC): change a path and its pattern together.
  module Paths
    module_function

    def items_path(**query) = with_query("/items", query)
    def item_path(id) = "/items/#{id}"
    def unit_path(unit) = "/units/#{unit}"
    def docs_path(**query) = with_query("/docs", query)
    def decisions_path(**query) = with_query("/docs/decisions", query)
    def doc_path(path) = "/docs/#{path}"

    # A path in the source (chorus's relations: items/<id>-<slug>.md, units/<unit>.md#d2,
    # notes/x.md) as the page that shows it: an item's, a unit's (its anchor kept), else the document's
    def source_href(ref)
      path, anchor = ref.to_s.split("#", 2)
      href = if (id = path[ITEM_FILE, 1]) then item_path(id)
             elsif (unit = path[%r{\Aunits/([^/.]+)\.md\z}, 1]) then unit_path(unit)
             else doc_path(path)
             end
      anchor ? "#{href}##{anchor}" : href
    end

    def with_query(path, query)
      pairs = query.flat_map { |key, values| Array(values).map { [key.to_s, it] } }
      pairs.empty? ? path : "#{path}?#{URI.encode_www_form(pairs)}"
    end
  end

  # A document's path in the source, as a route's rest (several segments, .md): no .., no dot
  # files, the characters chorus's files use
  ROUTE_DOC = %r{((?:[A-Za-z0-9_][A-Za-z0-9_.-]*/)*[A-Za-z0-9_][A-Za-z0-9_.-]*\.md)}
  DOC_PATH = /\A#{ROUTE_DOC.source}\z/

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

    attr_reader :rows, :declared, :selected, :query

    def initialize(rows, query_string, declared: DOCS)
      @rows = rows
      @declared = declared
      raw = self.class.parse(query_string)
      @query = Array(raw["q"]).last.to_s.strip[0, QUERY_MAX]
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
    def pairs = selected.map { |key, value| [key, value] } + (query.empty? ? [] : [["q", query]])

    def href(path) = pairs.empty? ? path : "#{path}?#{URI.encode_www_form(pairs)}"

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
