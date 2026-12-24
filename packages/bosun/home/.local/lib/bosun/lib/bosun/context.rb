# frozen_string_literal: true

module Bosun
  # Context primitives: prompt-cache breakpoints, tool-result truncation, compaction helpers.
  module Context
    EPHEMERAL = {type: "ephemeral"}.freeze

    # Compaction on demand (https://platform.claude.com/docs/en/build-with-claude/compaction-on-demand).
    # Every request after a compaction carries the signed block, so every request sends this beta.
    BETAS = ["compact-2026-09-04"].freeze
    SUMMARY_INSTRUCTIONS = "Summarize this coding session so the work can continue from the summary alone. " \
                           "Keep: the user's goals and requests, decisions made, files read or changed (with " \
                           "paths), important findings and errors, the names of skills loaded with load_skill " \
                           "(so they can be loaded again), and the task in progress with its next steps. " \
                           "Do not call tools; respond with the summary text only."
    CONTINUE = "Continue the task from where you left off."

    module_function

    # Breakpoint 1: the last tool definition caches all tools.
    def cache_tools(definitions)
      return definitions if definitions.empty?

      definitions[0...-1] + [definitions.last.merge(cache_control: EPHEMERAL)]
    end

    # Breakpoint 2: the system prompt.
    def cache_system(text) = [{type: "text", text: text, cache_control: EPHEMERAL}]

    # Breakpoint 3: the last content block of the latest message, so each request reads the
    # previous one's prefix from cache. Returns a copy; the stored history is left as it is.
    def cache_last(messages)
      return messages if messages.empty?

      last = messages.last
      blocks = last[:content].is_a?(String) ? [{type: "text", text: last[:content]}] : last[:content].dup
      tail = blocks.last
      tail = tail.to_h unless tail.is_a?(Hash) # an SDK block from a response
      blocks[-1] = tail.merge(cache_control: EPHEMERAL)
      messages[0...-1] + [last.merge(content: blocks)]
    end

    # Keeps head and tail of a long tool result, with a marker in between.
    def fit(text, max)
      return text if text.length <= max

      half = max / 2
      cut = text.length - (2 * half)
      tail = half.zero? ? "" : text[-half..] # text[-0..] would be the whole text
      "#{text[0, half]}\n[... #{cut} chars truncated. Request a smaller slice, e.g. read_file with " \
        "offset/limit ...]\n#{tail}"
    end

    # Tokens the last request's context held: everything the next request resends, plus the reply.
    def context_tokens(usage)
      usage.input_tokens.to_i + usage.cache_read_input_tokens.to_i + usage.cache_creation_input_tokens.to_i +
        usage.output_tokens.to_i
    end

    # How to split +messages+ for compaction: [to_summarize, to_keep].
    # A new user prompt (plain text) is kept word for word after the block. Mid-turn, the last
    # message holds tool results, which can't be split from their tool_use, so everything is
    # summarized and a short user message asks the model to carry on. A manual compaction
    # (between turns) summarizes everything; the user's next message follows the block.
    def split_for_compaction(messages, manual: false)
      if messages.last[:role] == "user" && messages.last[:content].is_a?(String)
        [messages[0...-1], [messages.last]]
      elsif manual
        [messages, []]
      else
        [messages, [{role: "user", content: CONTINUE}]]
      end
    end
  end
end
