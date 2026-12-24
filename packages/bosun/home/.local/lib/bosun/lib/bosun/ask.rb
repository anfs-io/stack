# frozen_string_literal: true

require_relative "exec"
require_relative "tool"

module Bosun
  # How a headless session asks a question: the one way out to the person, so the model never
  # shells out to ask. Today it sends a plain agm message to a space (the space above, whose
  # coordinator reaches the person, or the one that asked) and never blocks; the answer comes
  # back later as an input message. agm's question and answer kinds and the waiting state
  # (anfs-1yo3j) slot in behind #ask. There is no default space: a coordinator's note to its
  # own space would land in its own log and wake it again, a loop.
  class Ask
    extend ToolFactory

    def initialize(root:, run: Exec.method(:run), agm: -> { Exec.agm })
      @root = root
      @run = run
      @agm = agm
    end

    # Sends +question+ to the space +to+ (a space's path) with `agm message send`. Returns agm's
    # exit and output, for the model; raises ArgumentError (an error result) when the input is
    # unusable or agm fails.
    def ask(question, to:)
      question = question.to_s.strip
      to = to.to_s.strip
      raise ArgumentError, "the question is empty" if question.empty?
      raise ArgumentError, "give to: the space to ask (the space above you, or the one that asked you)" if to.empty?

      result = @run.call([@agm.call, "message", "send", "--to", to, question], chdir: @root, timeout: 60)
      raise ArgumentError, "agm is not installed (#{result.err.strip})" unless result.ran?

      report = report(result)
      raise ArgumentError, report unless result.ok?

      "#{report}\nThe answer arrives later as a message ([agm message from ...]); don't wait for it: " \
        "carry on with what doesn't depend on it."
    end

    # The ask tool, for the model.
    def tool
      ask = self
      self.class.tool(
        name: "ask",
        description: "Ask the person a question. No person reads this terminal: this sends the question " \
                     "with agm message to a space, the space above you (its coordinator reaches the " \
                     "person) or the one that asked you, and returns at once. The answer arrives later " \
                     "as an input message. Never wait for it.",
        schema: {
          type: "object",
          properties: {
            question: {type: "string", description: "The question, self-contained: what you need and why"},
            to: {type: "string", description: "The space to ask (a space's path): the space above you, " \
                                              "or the one that asked you"}
          },
          required: %w[question to]
        }
      ) { |input| ask.ask(input.fetch(:question), to: input.fetch(:to)) }
    end

    private

    def report(result)
      lines = ["agm message send: exit #{result.status}"]
      lines << result.out.strip unless result.out.strip.empty?
      lines << "stderr: #{result.err.strip}" unless result.err.strip.empty?
      lines.join("\n")
    end
  end
end
