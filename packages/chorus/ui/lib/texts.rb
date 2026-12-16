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

  # An item's body without its needs paragraph (the page shows it in its own box, above)
  def without_needs(body)
    body.to_s.gsub(/^[ \t]*(?:[-*+] )?\*\*Needs the person:\*\*.*?(?:\n[ \t]*\n|\z)/m, "")
  end
end
