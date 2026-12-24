# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class REPLTest < Test
    def setup
      super
      @client = FakeClient.new
      @agent = Agent.new(settings: FakeSettings.new(@client), system: "s", tools: tools, gate: Gate.new(yolo: -> { true }))
      @messages = []
      @commands = Commands.new(agent: @agent, messages: @messages, settings: Settings.new({}))
      @saved_history = Reline::HISTORY.to_a
      Reline::HISTORY.clear
    end

    def teardown
      Reline::HISTORY.clear
      @saved_history.each { |l| Reline::HISTORY << l }
      super
    end

    def repl(*lines)
      REPL.new(agent: @agent, commands: @commands, messages: @messages, readline: ->(_) { lines.shift })
    end

    test "runs turns, slash commands and ! lines, and keeps the input history in the state folder" do
      @client.text("Hi.").text("It printed from-shell.")
      shown = capture { repl("hello", "/usage", "! echo from-shell", "  ", "what ran?", nil).run }
      assert_includes shown, "ai> Hi."
      assert_includes shown, "session · 1 turn"
      assert_includes shown, "from-shell"
      assert_equal ["hello", "/usage", "! echo from-shell", "what ran?"],
                   File.readlines(State.history_file, chomp: true)
    end

    test "sends the ! output with the next message, and stops at exit" do
      @client.text("one").text("two")
      capture { repl("! echo hi", "what did it print?", "exit", "never read").run }
      assert_includes @messages[0][:content], '<shell command="echo hi" status="exit 0">'
      assert_equal 2, @messages.size
    end

    test "drops a turn that hits an API error, and goes on" do
      @client.error(Anthropic::Errors::APIConnectionError.new(url: URI("http://x"), message: "down")).text("ok")
      err = capture_err { capture { repl("first", "second", nil).run } }
      assert_includes err, "API error: down"
      assert_equal(["second"], @messages.select { |m| m[:role] == "user" }.map { |m| m[:content] })
    end
  end
end
