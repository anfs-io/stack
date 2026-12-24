# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class GuardTest < Test
    def answer(decision, text) = JSON.generate({event: "before-edit", decision: decision, text: text})

    def check(out, status, path = "/abs/file")
      run = FakeRun.new { result(out, status) }
      verdict = Guard.new(run: run).check(path)
      @call = run.calls.first
      verdict
    end

    test "asks agm's before-edit hook about the path, as the agent bosun" do
      check(answer("none", ""), 0, "/abs/a b.txt")
      argv, opts = @call
      assert_equal [ENV.fetch("BOSUN_AGM"), "hook", "run", "before-edit", "--json", "--", "/abs/a b.txt"], argv
      assert_equal({"AGM_AGENT" => "bosun"}, opts[:env])
    end

    test "denies on decision deny with exit 1" do
      verdict = check(answer("deny", "main is guarded"), 1)
      assert_predicate verdict, :deny?
      assert_equal "main is guarded", verdict.text
    end

    test "notes on decision note with exit 0" do
      verdict = check(answer("note", "  a branch is better  "), 0)
      assert_predicate verdict, :note?
      assert_equal "a branch is better", verdict.text
    end

    test "fails open on a mismatched exit, another decision, another shape, a crash or no agm" do
      [[answer("deny", "x"), 0], [answer("note", "x"), 1], [answer("none", "x"), 0], [answer("block", "x"), 1],
       ['{"event":"start","decision":"deny"}', 1], ["not json", 1], ["#{answer("deny", "x")} trailing", 1],
       ["", 2]].each do |out, status|
        verdict = check(out, status)
        refute verdict.deny? || verdict.note?, "#{out} (exit #{status}) gave #{verdict.decision}"
      end
      verdict = Guard.new(run: FakeRun.new).check("/x")
      assert_equal :none, verdict.decision
    end

    test "runs the real command, with stdin closed" do
      stub("agm", "read -r x && exit 9; echo \"$AGM_AGENT $*\" > #{tmp}/agm.args\n" \
                  "printf '%s' '{\"event\":\"before-edit\",\"decision\":\"deny\",\"text\":\"no\"}'; exit 1")
      verdict = Guard.new.check("/abs/f")
      assert_predicate verdict, :deny?
      assert_equal "bosun hook run before-edit --json -- /abs/f\n", File.read("#{tmp}/agm.args")
    end
  end
end
