# frozen_string_literal: true

require "date"

module ChorusUi
  # What the pages say of an item in words: its ask, how long ago, whether it closed this week,
  # its body without the ask (lib/chorus_ui.rb's reading of chorus's JSON, continued)

  module_function

  # The ask, its marker taken off: the whole needs paragraph (chorus 0.15's needs_line)
  def ask(item) = item["needs_line"].to_s.sub(NEEDS, "")

  # How long ago a date was, in words: today, 1 day, 3 days, 2 weeks, 5 months
  def age(value, today: Date.today)
    days = (today - Date.iso8601(value.to_s)).to_i
    return "today" if days < 1
    return "#{days} #{days == 1 ? "day" : "days"}" if days < 14
    return "#{days / 7} weeks" if days < 60

    "#{days / 30} months"
  rescue Date::Error
    nil
  end

  # Done (or dropped) in the last week: closed within 7 days
  def recent?(item, today: Date.today)
    (today - Date.iso8601(item["closed"].to_s)).to_i <= 7
  rescue Date::Error
    false
  end

  # Where an item's (or a catalog's) breadcrumb goes back to: the page it was opened from, as it was
  # (?back=: a list, the board, Waiting on you, a unit's catalog, with their query), only an Items
  # page of this site (Anfs::Back); else the list
  BACK_PATHS = ["/items", "/items/board", "/items/waiting", %r{\A/items/units/[A-Za-z0-9_][A-Za-z0-9_.-]*\z}].freeze

  def back(value) = Anfs::Back.path(value, allowed: BACK_PATHS, fallback: "/items")

  # The breadcrumb to here: Work (the place: no page of its own), Items (the page back goes to when
  # it is the list, else the list and then that page, named), then this page: [[label, href]]
  def trail(back, here)
    path = back.split("?").first
    middle = case path
             when "/items" then [["Items", back]]
             when "/items/board" then [["Items", "/items"], ["Board", back]]
             when "/items/waiting" then [["Items", "/items"], ["Waiting on you", back]]
             else [["Items", "/items"], ["#{path.delete_prefix("/items/units/")}: features", back]]
             end
    [["Work", nil], *middle, [here.to_s, nil]]
  end

  # An item's body without its needs paragraph (the page shows it in its own box, above)
  def without_needs(body)
    body.to_s.gsub(/^[ \t]*(?:[-*+] )?\*\*Needs the person:\*\*.*?(?:\n[ \t]*\n|\z)/m, "")
  end
end
