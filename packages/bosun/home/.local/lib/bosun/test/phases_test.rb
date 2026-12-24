# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class PhasesTest < Test
    def setup
      super
      @client = FakeClient.new
      settings = FakeSettings.new(@client, BOSUN_PHASE_MAX_STEPS: 2)
      registry = tools
      @spawn = lambda do
        Agent.new(settings: settings, system: "s", tools: registry, gate: Gate.new(yolo: -> { true }),
                  steps_setting: "BOSUN_PHASE_MAX_STEPS", indent: "| ")
      end
    end

    def run_phase(notes = nil, on_done: nil)
      result = nil
      @shown = capture { result = Phases.run(@spawn.call, "do the thing", notes, on_done) }
      result
    end

    test "runs the goal and notes in a fresh agent and returns its report" do
      @client.text("Did it.", "\nFiles: a.rb")
      assert_equal "Did it.\nFiles: a.rb", run_phase("from earlier")
      assert_equal "Goal: do the thing\n\nNotes from earlier phases:\nfrom earlier",
                   @client.requests.first[:messages].first[:content].first[:text]
      ["┌ phase: do the thing", "| ai> Did it.", "└ phase done · steps 1"].each { |s| assert_includes @shown, s }
    end

    test "says when the phase ended without text" do
      @client.refusal
      assert_equal "(The phase ended without a report.)", run_phase
    end

    test "says when its budget stopped it" do
      @client.tool_calls(["list_files", {}], text: "Looking.").tool_calls(["list_files", {}])
      assert_equal "(The phase ended without a report.)\n\n[Phase stopped early: step limit (2) reached. " \
                   "Its work may be incomplete.]", run_phase
    end

    test "reports its spending, even when it fails" do
      spent = []
      @client.tool_calls(["list_files", {}]).error(RuntimeError.new("API down"))
      assert_raises(RuntimeError) { run_phase(on_done: ->(budget) { spent << budget.steps }) }
      assert_equal [1], spent
    end

    test "is a tool that the lead can call" do
      @client.text("Report.")
      phase_tool = Phases.build_tool(&@spawn)
      report = nil
      capture { report = phase_tool.call(goal: "g") }
      assert_equal "Report.", report
      refute_predicate phase_tool, :destructive?
    end
  end
end
