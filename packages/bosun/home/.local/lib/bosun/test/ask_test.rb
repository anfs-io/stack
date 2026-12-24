# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class AskTest < Test
    def ask(answer = result("sent m-1\n"))
      @run = FakeRun.new { answer }
      Ask.new(root: root, run: @run)
    end

    test "sends the question to the space with agm message send, and doesn't wait" do
      said = ask.ask("  Which branch should I use?  ", to: "acme/web")
      argv, opts = @run.calls.first
      assert_equal [ENV.fetch("BOSUN_AGM"), "message", "send", "--to", "acme/web", "Which branch should I use?"], argv
      assert_equal root, opts[:chdir]
      assert said.start_with?("agm message send: exit 0\nsent m-1\n")
      assert_includes said, "don't wait for it"
    end

    test "needs a question and a space: there is no default" do
      asker = ask
      assert_match(/question is empty/, assert_raises(ArgumentError) { asker.ask(" ", to: "acme") }.message)
      assert_match(/give to/, assert_raises(ArgumentError) { asker.ask("q", to: "") }.message)
      assert_empty @run.calls
    end

    test "returns agm's failure as an error" do
      error = assert_raises(ArgumentError) { ask(result("", 2, "no space acme")).ask("q", to: "acme") }
      assert_equal "agm message send: exit 2\nstderr: no space acme", error.message
      assert_match(/not installed/, assert_raises(ArgumentError) do
        ask(Exec::Result.new("", "x", nil)).ask("q", to: "a")
      end.message)
    end

    test "is a tool that needs question and to, and isn't gated" do
      tool = ask.tool
      assert_equal "ask", tool.name
      assert_equal %w[question to], tool.schema[:required]
      refute_predicate tool, :destructive?
      assert tool.call(question: "q?", to: "acme").start_with?("agm message send: exit 0")
    end
  end
end
