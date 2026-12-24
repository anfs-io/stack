# frozen_string_literal: true

require "json"
require_relative "exec"

module Bosun
  # agm's before-edit guard, asked before a tool changes a file (write_file, edit_file,
  # delete_file, create_skill), as anfs/claude's hook asks it for Claude Code's edits. Bash
  # commands are not inspected. It fails open: no agm, a crash or an answer of another shape
  # lets the edit run.
  class Guard
    PREFIX = '{"event":"before-edit"'

    # +decision+ is :deny, :note or :none; +text+ is what agm says.
    Verdict = Struct.new(:decision, :text) do
      def deny? = decision == :deny
      def note? = decision == :note
    end
    NONE = Verdict.new(:none, "").freeze

    # +run+ runs a command (Exec.run's signature); +agm+ names agm (BOSUN_AGM, or agm on PATH).
    def initialize(run: Exec.method(:run), agm: -> { Exec.agm })
      @run = run
      @agm = agm
    end

    # agm's verdict on changing +path+ (absolute, real).
    def check(path)
      result = @run.call([@agm.call, "hook", "run", "before-edit", "--json", "--", path],
                         env: {"AGM_AGENT" => "bosun"}, timeout: 60)
      return NONE unless result.ran?

      answer = parse(result.out)
      return NONE unless answer

      text = answer["text"].to_s.strip
      case answer["decision"]
      when "deny" then result.status == 1 ? Verdict.new(:deny, text) : NONE
      when "note" then result.status.zero? && !text.empty? ? Verdict.new(:note, text) : NONE
      else NONE
      end
    end

    private

    # agm's answer: one JSON object that starts with {"event":"before-edit"; nil otherwise.
    def parse(out)
      out = out.to_s.strip
      return nil unless out.start_with?(PREFIX)

      data = JSON.parse(out)
      data.is_a?(Hash) ? data : nil
    rescue JSON::ParserError
      nil
    end
  end
end
