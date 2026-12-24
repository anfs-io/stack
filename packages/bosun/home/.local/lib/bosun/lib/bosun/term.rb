# frozen_string_literal: true

module Bosun
  # Terminal colors and number formatting, shared by everything that prints. Colors only when
  # stdout is a terminal and NO_COLOR is unset: a headless session's output is a log.
  module Term
    COLOR = $stdout.tty? && ENV.fetch("NO_COLOR", "").empty?
    BOLD = COLOR ? "\e[1m" : ""
    DIM = COLOR ? "\e[2m" : ""
    RED = COLOR ? "\e[31m" : ""
    GREEN = COLOR ? "\e[32m" : ""
    YELLOW = COLOR ? "\e[33m" : ""
    CYAN = COLOR ? "\e[36m" : ""
    ORANGE = COLOR ? "\e[38;5;208m" : "" # 256-color orange
    RESET = COLOR ? "\e[0m" : ""

    module_function

    # Token counts as 950 or 12.3k.
    def k(n) = n < 1000 ? n.to_s : format("%.1fk", n / 1000.0)
  end
end
