# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class GuardrailsTest < Test
    def fake = @fake ||= FakeClient.new

    test "Tally counts steps and tokens from usage" do
      tally = Tally.new
      tally.add(fake.usage(input: 1200, output: 30, cache_read: 9800, cache_write: 2400))
      tally.add(fake.usage(input: 5, output: 5), step: false)
      assert_equal [1, 1205, 35, 9800, 2400], [tally.steps, tally.input, tally.output, tally.cache_read, tally.cache_write]
      assert_equal 1205 + 35 + 9800 + 2400, tally.tokens
      assert_equal "steps 1 · in 1.2k · out 35 · cache r 9.8k w 2.4k", tally.to_s
    end

    test "Tally treats missing cache counts as zero" do
      tally = Tally.new
      tally.add(FakeClient::Usage.new(input_tokens: 1, output_tokens: 1))
      assert_equal 2, tally.tokens
    end

    test "Tally counts a compaction call's iterations instead of its top-level usage" do
      iterations = [fake.usage(input: 1000, output: 200), fake.usage(input: 50, output: 7)]
      usage = Struct.new(:input_tokens, :output_tokens, :cache_read_input_tokens,
                         :cache_creation_input_tokens, :iterations).new(50, 7, 0, 0, iterations)
      tally = Tally.new
      tally.add(usage, step: false)
      assert_equal [0, 1050, 207], [tally.steps, tally.input, tally.output]
    end

    test "Tally keeps a phase's steps apart when merging, but adds its tokens" do
      phase = Tally.new
      2.times { phase.add(fake.usage(input: 10, output: 1)) }
      lead = Tally.new
      lead.add(fake.usage(input: 100, output: 1))
      lead.merge(phase, phase: true)
      assert_equal [1, 2, 120], [lead.steps, lead.phase_steps, lead.input]
      assert lead.to_s.start_with?("steps 1 (+2 in phases)")

      session = Tally.new.merge(lead)
      assert_equal [1, 2], [session.steps, session.phase_steps]
    end

    test "Budget is exhausted at the step limit" do
      budget = Budget.new(max_steps: 2, max_tokens: 1_000_000)
      budget.add(fake.usage)
      assert_nil budget.exhausted
      budget.add(fake.usage)
      assert_equal "step limit (2) reached", budget.exhausted
    end

    test "Budget is exhausted at the token limit" do
      budget = Budget.new(max_steps: 99, max_tokens: 1000)
      budget.add(fake.usage(input: 990, output: 10))
      assert_equal "token limit (1.0k) reached: 1.0k used", budget.exhausted
    end

    # The gate, with scripted answers.

    def bash = Coding::TOOLS.find { |t| t.name == "bash" }
    def delete = Coding::TOOLS.find { |t| t.name == "delete_file" }

    def gate(*replies, yolo: -> { false })
      @asked = 0
      Gate.new(yolo: yolo, ask: lambda { |_|
        @asked += 1
        replies.shift
      })
    end

    def allow?(gate, tool, input)
      result = nil
      @shown = capture { result = gate.allow?(tool, input) }
      result
    end

    test "Gate shows the preview and allows on y" do
      assert allow?(gate("y"), bash, command: "ls -la")
      assert_includes @shown, "bash wants to run:"
      assert_includes @shown, "$ ls -la"
    end

    test "Gate refuses on N, blank, anything else, or Ctrl-D" do
      ["n", "", "maybe", nil].each do |reply|
        refute allow?(gate(reply), delete, path: "x"), "allowed on #{reply.inspect}"
      end
    end

    test "Gate allows a tool for the rest of the session on a" do
      g = gate("a")
      assert allow?(g, delete, path: "x")
      assert allow?(g, delete, path: "y")
      assert_equal 1, @asked
    end

    test "Gate allows only the exact bash command on a" do
      g = gate("a", "n")
      assert allow?(g, bash, command: "git status")
      assert allow?(g, bash, command: "git status")
      refute allow?(g, bash, command: "rm -rf x")
      assert_equal 2, @asked
    end

    test "Gate never asks in yolo mode, checked on every call" do
      yolo = false
      g = gate("n", yolo: -> { yolo })
      refute allow?(g, bash, command: "ls")
      yolo = true
      assert allow?(g, bash, command: "ls")
      assert_equal 1, @asked
    end
  end
end
