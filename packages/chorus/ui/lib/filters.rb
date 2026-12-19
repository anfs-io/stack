# frozen_string_literal: true

module ChorusUi
  # The filter sidebar's model (List and Board): core/ui's Anfs::Facets (core/ui 0.23, anfs-8fdma:
  # the base Events' filters share), each filter declared once, its choices taken from the items
  # chorus listed, and only declared params read. A value must be one of its filter's choices
  # (matched case-insensitively, kept as the choice, in the choices' order); anything else is
  # dropped, so nothing raw reaches a match or a link. The URL is the view: every filter is in the
  # GET query string, so a filtered page is shared or bookmarked as it is.
  #
  #   ?state=ready&state=draft&unit=chorus&not=unit&q=rpc&group=unit&sort=updated&dir=desc&per=100
  #
  # A filter's values are any of (repeated, or a comma list: state=ready,draft); not=<key> negates
  # that filter (none of them), as does a leading ^ (state=^done,dropped: chorus list's own form);
  # filters AND. q is words, each in an item's id or title. none is the choice of an item with no
  # value (no unit, no priority, no tags). Its own, beside the facets': group (none, the default,
  # state, unit, area), the project the page named (?repo=, first in every link), and done and
  # dropped left out of the list unless a state filter is set (shown, closed). sort and dir (the
  # list's order: Anfs::Sort over ChorusUi::SORT_COLUMNS) and per ride along; page does not.
  class Filters < Anfs::Facets
    facet "state", "State", fixed: STATES
    facet "kind", "Kind"
    facet "unit", "Unit"
    facet "priority", "Priority", fixed: PRIORITIES
    facet "needs", "Needs"
    # What chorus derives from after: (anfs-rbv2c): an open item waiting on an open one, or not
    facet "blocked", "Blocked", value: ->(item) { ChorusUi.blocked_value(item) }
    facet "assignee", "Assignee"
    facet "tags", "Tags"
    # Which docs store: the page's own and each above it (chorus list --up, anfs-hw0r8)
    facet "store", "Store"
    sorts SORT_COLUMNS, default: SORT_DEFAULT

    # The list's groupings (anfs-6vcb: a choice, none by default): none, by state, by unit, by product
    # area (area/ tags)
    GROUPS = %w[none state unit area].freeze
    NO_GROUP = "none"

    def self.link_order = %i[project facets query view order per]

    attr_reader :group, :repo

    def initialize(items, raw = {})
      super
      @group = GROUPS.find { it == last("group") } || NO_GROUP
      @repo = ChorusUi.named(@params["repo"]) # the project the page named (anfs-mvlf2), kept with the view
    end

    def items = records

    # The project first, as it is written (?repo=rws/docs)
    def href(path, **) = ChorusUi.with_query(path, pairs(**))

    # Done and dropped are history: the list leaves them out unless a state filter is set
    def hides_closed? = !@selected.key?("state")

    # The items the list shows: what the filters match, history left out unless asked for
    def shown = hides_closed? ? apply.reject { CLOSED.include?(it["state"]) } : apply

    # What the list left out: the closed items the filters match
    def closed = hides_closed? ? apply.select { CLOSED.include?(it["state"]) } : []

    def grouped? = group != NO_GROUP

    private

    def text(item) = "#{item["id"]} #{item["title"]}".downcase

    def project_pairs(_changes) = repo ? [["repo", repo]] : []

    # The grouping, when not the default
    def view_pairs(changes)
      group = changes.fetch(:group, @group)
      group == NO_GROUP ? [] : [["group", group]]
    end
  end
end
