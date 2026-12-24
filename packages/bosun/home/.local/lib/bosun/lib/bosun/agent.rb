# frozen_string_literal: true

require_relative "tool"
require_relative "guardrails"
require_relative "context"
require_relative "term"
require_relative "workspace"

module Bosun
  # Inner loop: call the model, run any tools it asks for, repeat until it stops asking.
  class Agent
    include Term

    REFUSED = "The user refused permission for this call. Don't retry it as-is: " \
              "suggest an alternative, or ask the user how to proceed."
    NOT_RUN = "Not run: the turn's budget was exhausted before this call could run."
    CUT_OFF = "Not run: your reply hit the max_tokens limit, so this call may be cut short. " \
              "Retry with a smaller input."
    INTERRUPTED = "Interrupted: the user pressed Ctrl-C, so this call may not have run or finished."
    GUARD_REFUSED = "Refused by agm's guard: %s\nDon't retry this edit as-is: the guard refuses it again."

    # +settings+ is the shared Settings: limits, model and client are read from it each turn.
    # +system+ is a string, or a lambda that builds the system prompt at the start of each turn.
    # +steps_setting+ names the step limit that applies (the lead's or a phase's).
    # +on_request+, if given, is called with each model call's parameters and reply (the log).
    # +guard+, if given, is asked (#check) before a tool that edits a file runs (agm's guard).
    def initialize(settings:, system:, tools:, gate:, steps_setting: "BOSUN_MAX_STEPS", indent: "",
                   on_request: nil, guard: nil)
      @settings = settings
      @system = system
      @tools = tools # a Registry
      @gate = gate   # shared across agents, so an "a" answer sticks for the session
      @steps_setting = steps_setting
      @context_tokens = 0 # size of the last request's context, for the compaction check
      @indent = indent    # a subagent's output is indented, so the nesting is visible
      @on_request = on_request
      @guard = guard
    end

    # Runs one user turn. Appends assistant replies and tool results to +messages+ in place.
    # Returns the turn's Budget, for the usage line.
    def run(messages)
      budget = @budget = Budget.new(max_steps: @settings[@steps_setting], max_tokens: @settings["BOSUN_MAX_TOKENS"])
      @turn_start = messages.size - 1 # the user message that started this turn
      refresh_system!
      loop do
        compact!(messages, budget) if @context_tokens > @settings["BOSUN_COMPACT_AT"]
        response = stream_reply(messages)
        budget.add(response.usage)
        @context_tokens = Context.context_tokens(response.usage)
        messages << {role: "assistant", content: response.content}
        cut_off = response.stop_reason == :max_tokens
        refused(response) if response.stop_reason == :refusal
        say "#{RED}The reply hit the output limit (max_tokens) and was cut off.#{RESET}" if cut_off
        calls = response.content.select { |b| b.type == :tool_use }
        return budget if calls.empty?

        # From here on every tool_use needs a tool_result, or the next request is rejected.
        if (reason = budget.exhausted)
          messages << {role: "user", content: calls.map { |c| result(c, NOT_RUN) }}
          say "#{RED}Stopped: #{reason}. Send a message to continue.#{RESET}"
          return budget
        end
        # A cut-off reply may end inside a call's input, so none of its calls run.
        messages << {role: "user", content: calls.map { |c| cut_off ? result(c, CUT_OFF, error: true) : execute(c) }}
      end
    end

    # The current (or last) turn's budget, so a phase can add its spending to it.
    attr_reader :budget

    # Compacts now, between turns (/compact). Returns the call's Tally, or nil if there was
    # nothing to compact.
    def compact_now(messages)
      return nil if messages.empty?

      refresh_system!
      tally = Tally.new
      compact!(messages, tally, manual: true)
      tally
    end

    # After Ctrl-C mid-turn: answer any unanswered tool calls and close the turn, so the
    # history stays valid and the model knows the user stopped it.
    def interrupted!(messages)
      last = messages.last
      return unless last

      if last[:role] == "assistant"
        calls = last[:content].is_a?(Array) ? last[:content].select { |b| b.type == :tool_use } : []
        return if calls.empty?

        messages << {role: "user", content: calls.map { |c| result(c, INTERRUPTED) }}
      end
      messages << {role: "assistant", content: "(Stopped: the user pressed Ctrl-C.)"}
    end

    # After an API error: drop what the failed turn added, so the history stays valid. If a
    # compaction ran during the turn, the turn's start was folded into the summary; then only
    # what came after the summary is dropped.
    def drop_turn!(messages)
      messages.slice!(@turn_start..) if @turn_start
    end

    # Forget the conversation's size, after the history is cleared (/clear).
    def reset!
      @context_tokens = 0
    end

    private

    # One model call, streamed: the SDK refuses large max_tokens without streaming. Yields each
    # stream event, then returns the whole message. Cache breakpoints go on the tools, the
    # system prompt and the newest block.
    def request(messages, **extra)
      params = {
        model: @settings["BOSUN_MODEL"], max_tokens: @settings["BOSUN_MAX_OUTPUT"], betas: Context::BETAS,
        system_: Context.cache_system(@system_text),
        tools: Context.cache_tools(@tools.definitions),
        messages: Context.cache_last(messages),
        **extra
      }
      stream = @settings.client.beta.messages.stream(**params)
      stream.each { |event| yield event if block_given? }
      message = stream.accumulated_message # the stream is used up by now, so this returns at once
      @on_request&.call(params, message)
      message
    rescue Interrupt
      stream&.close # ends the HTTP request
      raise
    end

    # A model turn, with its text printed as it arrives. On Ctrl-C, the text shown so far is
    # kept as the assistant's reply, so the model knows what it said; tool calls still being
    # streamed are dropped.
    def stream_reply(messages)
      shown = +""
      request(messages) do |event|
        case event.type
        when :content_block_start
          print "#{@indent}#{ORANGE}ai>#{RESET} " if event.content_block.type == :text
        when :text
          shown << event.text
          print event.text.gsub("\n", "\n#{@indent}")
          $stdout.flush
        when :content_block_stop
          puts if event.content_block.type == :text
        end
      end
    rescue Interrupt
      puts
      messages << {role: "assistant", content: "#{shown}\n\n(Interrupted by the user.)"} unless shown.strip.empty?
      raise
    end

    # Replaces older history with a server-written summary (a compaction block), in place.
    def compact!(messages, budget, manual: false)
      older, kept = Context.split_for_compaction(messages, manual: manual)
      return if older.empty?

      before = @context_tokens
      response = request(older, compaction: {type: "summarize", instructions: Context::SUMMARY_INSTRUCTIONS})
      budget.add(response.usage, step: false)
      unless response.stop_reason == :compaction
        say "#{RED}Compaction returned no summary (#{response.stop_reason}); continuing without it.#{RESET}"
        return
      end

      messages.replace([{role: "assistant", content: response.content}] + kept)
      @turn_start = 1 if @turn_start # just after the summary: the kept prompt, or what follows
      @context_tokens = count_tokens(messages)
      say "#{DIM}· compacted context: #{k(before)} → #{k(@context_tokens)} tokens#{RESET}"
    end

    def count_tokens(messages)
      @settings.client.beta.messages.count_tokens(
        model: @settings["BOSUN_MODEL"], betas: Context::BETAS, system_: @system_text,
        tools: @tools.definitions, messages: messages
      ).input_tokens
    end

    # Fixed for the whole turn, so a skill created mid-turn doesn't break the prompt cache.
    def refresh_system! = @system_text = @system.respond_to?(:call) ? @system.call : @system

    # The model declined: say so, since the reply may have no text at all.
    def refused(response)
      details = response.respond_to?(:stop_details) ? response.stop_details : nil
      why = [details&.category, details&.explanation].compact.join(": ")
      say "#{RED}The model declined to continue (refusal)#{" - #{why}" unless why.empty?}.#{RESET}"
    end

    def say(text) = puts(text.gsub(/^/, @indent))

    def execute(call)
      input = call.input.to_h.transform_keys(&:to_sym)
      summary = input.values.first.to_s.gsub(/\s+/, " ")
      say "#{DIM}· #{call.name} #{summary.length > 80 ? "#{summary[0, 77]}..." : summary}#{RESET}"
      tool = @tools[call.name] or raise ArgumentError, "unknown tool #{call.name}"
      verdict = guard(tool, input)
      if verdict&.deny?
        say "#{RED}  refused by agm's guard#{RESET}"
        return result(call, format(GUARD_REFUSED, verdict.text), error: true)
      end
      return result(call, REFUSED) if tool.destructive? && !@gate.allow?(tool, input, indent: @indent) # a decision

      text = Context.fit(Workspace.utf8(tool.call(input)), @settings["BOSUN_MAX_RESULT"])
      text = "#{text}\n\nagm: #{verdict.text}" if verdict&.note?
      result(call, text)
    rescue StandardError => e # any tool failure goes back to the model, never up the stack
      result(call, "Error: #{e.message}", error: true)
    end

    # agm's verdict on a call that edits a file, or nil (no guard, no file, or no usable path:
    # the tool then fails on its own).
    def guard(tool, input)
      return nil unless @guard

      path = begin
        tool.guard_path(input)
      rescue StandardError
        nil
      end
      path && @guard.check(path)
    end

    def result(call, content, error: false)
      {type: "tool_result", tool_use_id: call.id, content: content, **(error ? {is_error: true} : {})}
    end
  end
end
