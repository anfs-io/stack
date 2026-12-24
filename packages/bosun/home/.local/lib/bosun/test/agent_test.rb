# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class AgentTest < Test
    def setup
      super
      @client = FakeClient.new
      @settings = FakeSettings.new(@client)
      @gate = Gate.new(yolo: -> { true })
      @messages = [{role: "user", content: "hi"}]
    end

    attr_reader :client, :settings, :messages

    def agent(**)
      @agent ||= Agent.new(settings: settings, system: "system prompt", tools: tools, gate: @gate, **)
    end

    def run_agent(agent = self.agent)
      budget = nil
      @shown = capture { budget = agent.run(messages) }
      budget
    end

    def roles = messages.map { |m| m[:role] }
    def results = messages.last[:content]
    def content(message) = message[:content].is_a?(String) ? message[:content] : message[:content].map(&:type)

    test "streams a plain reply and records it" do
      client.text("Hello ", "there.")
      budget = run_agent
      assert_equal "ai> Hello there.\n", @shown
      assert_equal %w[user assistant], roles
      assert_equal "steps 1 · in 100 · out 10 · cache r 0 w 0", budget.to_s
    end

    test "indents every line of a phase's reply" do
      phase = Agent.new(settings: settings, system: "s", tools: tools, gate: @gate, indent: "| ")
      client.text("one\n", "two")
      assert_equal("| ai> one\n| two\n", capture { phase.run(messages) })
    end

    test "runs every tool call, answers them in one message, and goes on" do
      write("a.txt", "A")
      client.tool_calls(["read_file", {path: "a.txt"}], ["list_files", {}]).text("Done.")
      run_agent
      assert_equal %w[user assistant user assistant], roles
      tool_results = messages[2][:content]
      assert_equal(["A", "a.txt"], tool_results.map { |r| r[:content] })
      assert_equal(%w[toolu_1 toolu_2], tool_results.map { |r| r[:tool_use_id] })
      ["· read_file a.txt", "· list_files", "ai> Done."].each { |s| assert_includes @shown, s }
    end

    test "returns tool failures and unknown tools to the model as errors" do
      client.tool_calls(["read_file", {path: "missing.txt"}], ["no_such_tool", {}]).text("ok")
      run_agent
      errors = messages[2][:content]
      assert_equal([true, true], errors.map { |r| r[:is_error] })
      assert_match(/Error: No such file/, errors[0][:content])
      assert_equal "Error: unknown tool no_such_tool", errors[1][:content]
    end

    test "truncates long tool results" do
      settings["BOSUN_MAX_RESULT"] = 100
      write("big.txt", "x" * 1000)
      client.tool_calls(["read_file", {path: "big.txt"}]).text("ok")
      run_agent
      assert_includes messages[2][:content].first[:content], "900 chars truncated"
    end

    test "sends a refusal back as a decision, not an error" do
      @gate = Gate.new(ask: ->(_) { "n" })
      client.tool_calls(["delete_file", {path: "a.txt"}]).text("ok")
      write("a.txt", "")
      run_agent
      assert_equal({type: "tool_result", tool_use_id: "toolu_1", content: Agent::REFUSED}, messages[2][:content].first)
      assert_path_exists File.join(root, "a.txt")
    end

    test "stops at the step limit and still answers the pending calls" do
      settings["BOSUN_MAX_STEPS"] = 2
      client.tool_calls(["list_files", {}]).tool_calls(["list_files", {}])
      run_agent
      assert_equal %w[user assistant user assistant user], roles
      assert_equal Agent::NOT_RUN, results.first[:content]
      assert_includes @shown, "Stopped: step limit (2) reached"
    end

    test "stops at the token limit" do
      settings["BOSUN_MAX_TOKENS"] = 50
      client.tool_calls(["list_files", {}])
      run_agent
      assert_includes @shown, "Stopped: token limit"
    end

    test "doesn't run tool calls from a reply cut off by max_tokens" do
      client.tool_calls(["write_file", {path: "half.txt", content: "par"}], stop: :max_tokens).text("Retried.")
      run_agent
      assert_equal Agent::CUT_OFF, messages[2][:content].first[:content]
      assert messages[2][:content].first[:is_error]
      refute_path_exists File.join(root, "half.txt")
      assert_includes @shown, "hit the output limit (max_tokens)"
    end

    test "says so when the model refuses" do
      client.refusal(category: :cyber, explanation: "not this")
      run_agent
      assert_includes @shown, "The model declined to continue (refusal) - cyber: not this."
    end

    test "sends the model, output limit and cache breakpoints" do
      client.text("ok")
      run_agent
      request = client.requests.first
      assert_equal ["claude-haiku-5-5", 32_000, Context::BETAS], request.values_at(:model, :max_tokens, :betas)
      assert_equal({type: "ephemeral"}, request[:system_].last[:cache_control])
      assert_equal({type: "ephemeral"}, request[:tools].last[:cache_control])
      assert_equal({type: "ephemeral"}, request[:messages].last[:content].last[:cache_control])
      assert_equal "hi", messages.first[:content] # the stored history is unchanged
    end

    test "rebuilds the system prompt each turn, but not within a turn" do
      client.text("ok")
      calls = 0
      counting = Agent.new(settings: settings, system: -> { "turn #{calls += 1}" }, tools: tools, gate: @gate)
      capture { counting.run(messages) } # one request
      messages << {role: "user", content: "again"}
      client.tool_calls(["list_files", {}]).text("ok")
      capture { counting.run(messages) } # two requests in one turn
      assert_equal(["turn 1", "turn 2", "turn 2"], client.requests.map { |r| r[:system_].first[:text] })
    end

    test "hands each model call to on_request, for the log" do
      logged = []
      logging = Agent.new(settings: settings, system: "s", tools: tools, gate: @gate,
                          on_request: ->(params, message) { logged << [params[:model], message.stop_reason] })
      client.tool_calls(["list_files", {}]).text("ok")
      capture { logging.run(messages) }
      assert_equal [["claude-haiku-5-5", :tool_use], ["claude-haiku-5-5", :end_turn]], logged
    end

    test "Ctrl-C keeps the text shown so far, closes the stream, and re-raises" do
      client.error(Interrupt.new, chunks: ["Partial ", "answer ", "unseen"], after: 2)
      assert_raises(Interrupt) { run_agent }
      assert client.streams.last.closed
      assert_equal({role: "assistant", content: "Partial answer \n\n(Interrupted by the user.)"}, messages.last)
      agent.interrupted!(messages)
      assert_equal %w[user assistant], roles # nothing more to close
    end

    test "Ctrl-C closes the turn when nothing was shown" do
      client.error(Interrupt.new)
      assert_raises(Interrupt) { run_agent }
      agent.interrupted!(messages)
      assert_equal({role: "assistant", content: "(Stopped: the user pressed Ctrl-C.)"}, messages.last)
    end

    test "Ctrl-C answers tool calls that were never run" do
      messages << {role: "assistant", content: [FakeClient.block(type: "tool_use", id: "x1", name: "bash", input: {})]}
      agent.interrupted!(messages)
      assert_equal %w[user assistant user assistant], roles
      assert_equal ["x1", Agent::INTERRUPTED], messages[2][:content].first.values_at(:tool_use_id, :content)
    end

    test "compacts mid-turn when the context passes the threshold" do
      settings["BOSUN_COMPACT_AT"] = 1000
      client.tool_calls(["list_files", {}], usage: {input: 5000}).compaction.text("Carried on.")
      run_agent
      assert_equal "summarize", client.requests[1][:compaction][:type]
      assert_equal([[:compaction], Context::CONTINUE, [:text]], messages.map { |m| content(m) })
      assert_includes @shown, "compacted context: 5.0k → 50 tokens"
    end

    test "keeps a new prompt word for word when compacting at the start of a turn" do
      settings["BOSUN_COMPACT_AT"] = 1000
      client.text("first", usage: {input: 5000})
      run_agent
      messages << {role: "user", content: "second"}
      client.compaction.text("ok")
      run_agent
      assert_equal :compaction, messages[0][:content].first.type
      assert_equal({role: "user", content: "second"}, messages[1])
    end

    test "carries on without a summary if compaction returns none" do
      settings["BOSUN_COMPACT_AT"] = 1000
      client.tool_calls(["list_files", {}], usage: {input: 5000}).text("not a summary").text("ok")
      run_agent
      assert_includes @shown, "Compaction returned no summary (end_turn)"
      assert_equal 4, messages.size
    end

    test "counts the compaction call's tokens but not as a step" do
      settings["BOSUN_COMPACT_AT"] = 1000
      client.tool_calls(["list_files", {}], usage: {input: 5000}).compaction.text("ok")
      budget = run_agent
      assert_equal 2, budget.steps
      assert_equal 5000 + 100 + 100, budget.input
    end

    test "compacts everything on demand" do
      messages << {role: "assistant", content: [FakeClient.block(type: "text", text: "yo")]}
      client.compaction
      tally = nil
      capture { tally = agent.compact_now(messages) }
      assert_equal([:compaction], messages.map { |m| m[:content].first.type })
      assert_equal 0, tally.steps
      assert_nil agent.compact_now([])
    end

    def old_history
      [{role: "user", content: "old"}, {role: "assistant", content: [FakeClient.block(type: "text", text: "x")]},
       {role: "user", content: "new"}]
    end

    test "drop_turn! drops the failed turn after an API error" do
      api_error = Class.new(StandardError)
      @messages = old_history
      client.tool_calls(["list_files", {}]).error(api_error.new)
      assert_raises(api_error) { run_agent }
      agent.drop_turn!(messages)
      assert_equal(["old", :blocks], messages.map { |m| m[:content].is_a?(String) ? m[:content] : :blocks })
    end

    test "drop_turn! keeps the summary when a compaction ran during the turn" do
      api_error = Class.new(StandardError)
      @messages = old_history
      settings["BOSUN_COMPACT_AT"] = 1000
      client.tool_calls(["list_files", {}], usage: {input: 5000}).compaction.error(api_error.new)
      assert_raises(api_error) { run_agent }
      agent.drop_turn!(messages)
      assert_equal([:compaction], messages.map { |m| m[:content].first.type })
    end

    # agm's guard

    class FakeGuard
      attr_reader :paths

      def initialize(verdict)
        @verdict = verdict
        @paths = []
      end

      def check(path)
        @paths << path
        @verdict
      end
    end

    test "asks agm's guard about the real path before an edit, and refuses it on deny" do
      guard = FakeGuard.new(Guard::Verdict.new(:deny, "main is guarded: work on a branch"))
      asked = []
      @gate = Gate.new(ask: ->(prompt) { asked << prompt and "y" })
      client.tool_calls(["write_file", {path: "a.txt", content: "x"}]).text("ok")
      run_agent(agent(guard: guard))
      assert_equal [File.join(root, "a.txt")], guard.paths
      refused = messages[2][:content].first
      assert refused[:is_error]
      assert refused[:content].start_with?("Refused by agm's guard: main is guarded: work on a branch")
      assert_includes refused[:content], "Don't retry"
      assert_empty asked # never reached the permission gate
      refute_path_exists File.join(root, "a.txt")
    end

    test "runs the edit with agm's note appended" do
      guard = FakeGuard.new(Guard::Verdict.new(:note, "remember the changelog"))
      write("a.txt", "one")
      client.tool_calls(["edit_file", {path: "a.txt", old_text: "one", new_text: "two"}]).text("ok")
      run_agent(agent(guard: guard))
      assert_equal "Edited a.txt at line 1\n\nagm: remember the changelog", messages[2][:content].first[:content]
      assert_equal "two", read("a.txt")
    end

    test "asks the guard only about file edits, never bash or reads" do
      guard = FakeGuard.new(Guard::NONE)
      write("a.txt", "A")
      client.tool_calls(["read_file", {path: "a.txt"}], ["bash", {command: "true"}], ["delete_file", {path: "a.txt"}],
                        ["create_skill", {name: "x", description: "d", instructions: "i"}]).text("ok")
      run_agent(agent(guard: guard))
      assert_equal [File.join(root, "a.txt"), File.join(root, ".agents/skills/x/SKILL.md")], guard.paths
      refute_path_exists File.join(root, "a.txt")
    end

    test "lets a call with no usable path fail on its own, without asking the guard" do
      guard = FakeGuard.new(Guard::NONE)
      client.tool_calls(["write_file", {path: "../outside", content: "x"}]).text("ok")
      run_agent(agent(guard: guard))
      assert_empty guard.paths
      assert_match(/outside the workspace/, messages[2][:content].first[:content])
    end
  end
end
