# frozen_string_literal: true

require "rack/utils"
require "uri"

module ChorusUi
  # The filter bar's model (List and Board): each filter declared once, its choices taken from the
  # items chorus listed, and only declared params read. A value must be one of its filter's choices
  # (matched case-insensitively, kept as the choice, in the choices' order); anything else is dropped, so nothing raw
  # reaches a match or a link. The URL is the view: every filter is in the GET query string, so a
  # filtered page is shared or bookmarked as it is.
  #
  #   ?state=ready&state=draft&unit=chorus&not=unit&q=rpc&group=unit&sort=updated&dir=desc&per=100
  #
  # A filter's values are any of (repeated, or a comma list: state=ready,draft); not=<key> negates
  # that filter (none of them), as does a leading ^ (state=^done,dropped: chorus list's own form);
  # filters AND. q is words, each in an item's id or title. none is the choice of an item with no
  # value (no unit, no priority, no tags). group (none, the default, state, unit, area), sort and dir
  # (the list's order: Anfs::Sort over ChorusUi::SORT_COLUMNS) and per (the list's page size,
  # Anfs::Pager's bounds) are kept with them; page is not: a changed filter starts at page 1.
  class Filters
    Filter = Data.define(:key, :label, :field, :fixed)

    DECLARED = [
      Filter.new(key: "state", label: "State", field: "state", fixed: STATES),
      Filter.new(key: "kind", label: "Kind", field: "kind", fixed: nil),
      Filter.new(key: "unit", label: "Unit", field: "unit", fixed: nil),
      Filter.new(key: "priority", label: "Priority", field: "priority", fixed: PRIORITIES),
      Filter.new(key: "needs", label: "Needs", field: "needs", fixed: nil),
      Filter.new(key: "assignee", label: "Assignee", field: "assignee", fixed: nil),
      Filter.new(key: "tags", label: "Tags", field: "tags", fixed: nil)
    ].freeze
    BY_KEY = DECLARED.to_h { [it.key, it] }.freeze
    NONE = "none"
    # The list's groupings (anfs-6vcb: a choice, none by default): none, by state, by unit, by product
    # area (area/ tags)
    GROUPS = %w[none state unit area].freeze
    NO_GROUP = "none"
    QUERY_MAX = 200

    attr_reader :items, :selected, :negated, :query, :group, :per, :sort, :repo

    # The view a query string asks for, over items (chorus list --json's rows)
    def self.parse(query_string, items)
      raw = begin
        Rack::Utils.parse_query(query_string.to_s)
      rescue StandardError
        {}
      end
      new(items, raw)
    end

    def initialize(items, raw = {})
      @items = items
      @choices = {}
      @selected = {}
      @negated = []
      not_keys = words(raw, "not")
      DECLARED.each { pick(it, words(raw, it.key), not_keys) }
      read_view(raw)
    end

    # The list's page size asked for (?per=), within Anfs::Pager's bounds; nil: the default
    def self.per(raw)
      Array(raw[Anfs::Pager::PER_KEY]).last.to_s[/\A\d{1,3}\z/]&.then { it.to_i.clamp(1, Anfs::Pager::PER_MAX).to_s }
    end

    # An item's values for a filter: its field's, or none
    def self.values(item, filter)
      values = Array(item[filter.field]).map(&:to_s).reject(&:empty?)
      values.empty? ? [NONE] : values
    end

    # A filter's choices: the declared ones (state, priority) then what the items have, none last
    def choices(filter)
      @choices[filter.key] ||= begin
        seen = items.flat_map { self.class.values(it, filter) }.uniq
        order = filter.fixed ? filter.fixed | seen : seen.sort
        (order - [NONE]) + (order.include?(NONE) ? [NONE] : [])
      end
    end

    # The filters in use, in their declared order: [[filter, values]]
    def active = DECLARED.filter_map { [it, @selected[it.key]] if @selected.key?(it.key) }

    def any? = !@selected.empty? || !query.empty?
    def negated?(key) = @negated.include?(key)
    def selected?(key, value) = Array(@selected[key]).include?(value)

    # The items the filters match
    def apply = items.select { matches?(it) }

    # Done and dropped are history: the list leaves them out unless a state filter is set
    def hides_closed? = !@selected.key?("state")

    # The items the list shows: what the filters match, history left out unless asked for
    def shown = hides_closed? ? apply.reject { CLOSED.include?(it["state"]) } : apply

    # What the list left out: the closed items the filters match
    def closed = hides_closed? ? apply.select { CLOSED.include?(it["state"]) } : []

    # How many items each choice of a filter would show, the other filters (and q) held: {value => n}
    def counts(filter)
      items.select { matches?(it, except: filter.key) }.flat_map { self.class.values(it, filter) }.tally
    end

    def matches?(item, except: nil)
      @selected.all? do |key, values|
        next true if key == except

        hit = self.class.values(item, BY_KEY.fetch(key)).intersect?(values)
        negated?(key) ? !hit : hit
      end && searched?(item)
    end

    # Links: this view's path with the query string changed (order: [key, dir])
    def href(path, **)
      ChorusUi.with_query(path, pairs(**))
    end

    def without(path, key) = href(path, selected: @selected.except(key))

    def toggled(path, key) = href(path, negated: negated?(key) ? @negated - [key] : @negated + [key])

    # Every filter and the search cleared; the grouping and the order kept
    def cleared(path) = href(path, selected: {}, query: "")

    private

    # A param's values: repeated, or comma lists
    def words(raw, key) = Array(raw[key]).flat_map { it.to_s.split(",") }.map(&:strip).reject(&:empty?)

    # What of a filter's choices was asked for (a leading ^, or not=<key>: none of them)
    def pick(filter, asked, not_keys)
      caret = asked.first&.start_with?("^")
      asked = asked.map { it.delete_prefix("^").downcase }
      picked = choices(filter).select { asked.include?(it.downcase) } # in the choices' order
      return if picked.empty?

      @selected[filter.key] = picked
      @negated << filter.key if caret || not_keys.include?(filter.key)
    end

    def searched?(item)
      return true if query.empty?

      text = "#{item["id"]} #{item["title"]}".downcase
      query.downcase.split.all? { text.include?(it) }
    end
  end

  # The view besides the filters (anfs-6vcb): the search, the grouping, the order, the page size
  class Filters
    # This view's query as [name, value] pairs, any of it changed
    def pairs(selected: @selected, negated: @negated, query: @query, group: @group, order: [sort.key, sort.dir])
      pairs = repo ? [["repo", repo]] : []
      pairs += DECLARED.flat_map { |filter| Array(selected[filter.key]).map { [filter.key, it] } }
      pairs += (negated & selected.keys).map { ["not", it] }
      pairs + view(query, group, order)
    end

    # A header's link: the order by key, its next direction (the sorted one's other way)
    def sorted(path, key) = href(path, order: [key, sort.next_dir(key)])

    def grouped? = group != NO_GROUP

    private

    # The search, the grouping, the order and the page size
    def read_view(raw)
      @query = Array(raw["q"]).last.to_s.strip[0, QUERY_MAX]
      @group = GROUPS.find { it == Array(raw["group"]).last } || NO_GROUP
      @sort = Anfs::Sort.new(SORT_COLUMNS, params: raw, default: SORT_DEFAULT)
      @per = self.class.per(raw)
      @repo = ChorusUi.named(raw["repo"]) # the project the page named (anfs-mvlf2), kept with the view
    end

    # What a link keeps besides the filters: the project the page named (first), the search, the
    # grouping and the order when not the defaults, and per when not the default
    def view(query, group, order)
      pairs = []
      pairs << ["q", query] unless query.empty?
      pairs << ["group", group] if group != NO_GROUP
      pairs += sort.pairs(*order)
      pairs << [Anfs::Pager::PER_KEY, per] if per && per != Anfs::Pager::PER.to_s
      pairs
    end
  end
end
