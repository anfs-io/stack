# frozen_string_literal: true

require "json"
require_relative "exec"

module Bosun
  # The space's context at start, as a harness's start hook gives it: what entering the space
  # did (`wsm exec`), then agm's start hook (`agm hook run start --json --dir <root>`). Each one
  # missing, failing or answering in another shape gives nothing.
  module SpaceContext
    module_function

    # The texts, wsm's first; empty when there are none.
    def load(root, run: Exec.method(:run))
      [wsm(root, run), agm(root, run)].compact
    end

    def wsm(root, run)
      result = run.call([Exec.wsm, "exec"], chdir: root, timeout: 60)
      return nil unless result.ran? && result.ok?

      text = result.out.strip
      text.empty? ? nil : text
    end

    def agm(root, run)
      result = run.call([Exec.agm, "hook", "run", "start", "--json", "--dir", root], chdir: root, timeout: 60)
      return nil unless result.ran? && result.ok?

      data = JSON.parse(result.out.strip)
      return nil unless data.is_a?(Hash) && data["event"] == "start" && data["text"].is_a?(String)

      text = data["text"].strip
      text.empty? ? nil : text
    rescue JSON::ParserError
      nil
    end

    # The system prompt's section; empty when there is no context.
    def prompt(texts)
      return "" if texts.empty?

      "\n\n# The space's context\nWhat entering this workspace's space said, at the session's start:\n\n" \
        "#{texts.join("\n\n")}"
    end
  end
end
