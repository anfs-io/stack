# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class SpaceContextTest < Test
    def start(text) = JSON.generate({event: "start", text: text})

    def load(answers)
      run = FakeRun.new { |argv, _| answers[File.basename(argv.first)] }
      texts = SpaceContext.load(root, run: run)
      @calls = run.calls
      texts
    end

    test "takes wsm exec's stdout, then agm's start hook's text" do
      assert_equal ["entered the space acme", "agm: guard on"],
                   load("wsm" => result("entered the space acme\n"), "agm" => result(start("agm: guard on")))
      hook = [ENV.fetch("BOSUN_AGM"), "hook", "run", "start", "--json", "--dir", root]
      assert_equal [[ENV.fetch("BOSUN_WSM"), "exec"], hook], @calls.map(&:first)
      assert(@calls.all? { |_, opts| opts[:chdir] == root })
    end

    test "gives nothing for a missing command, a failure, or output of another shape" do
      assert_equal [], load({})
      assert_equal [], load("wsm" => result("x", 1), "agm" => result(start("y"), 1))
      assert_equal [], load("wsm" => result("  \n"), "agm" => result("not json"))
      assert_equal [], load("agm" => result(JSON.generate({event: "stop", text: "x"})))
      assert_equal [], load("agm" => result(JSON.generate([1])))
      assert_equal ["only agm"], load("agm" => result(start("only agm")))
    end

    test "runs the real commands, found where BOSUN_WSM and BOSUN_AGM say" do
      stub("wsm", "echo \"wsm $* in $PWD\"")
      stub("agm", "printf '%s' '#{start("from agm")}'")
      assert_equal ["wsm exec in #{root}", "from agm"], SpaceContext.load(root)
    end

    test "puts the texts in the system prompt, or nothing" do
      assert_equal "", SpaceContext.prompt([])
      prompt = SpaceContext.prompt(%w[one two])
      assert prompt.start_with?("\n\n# The space's context\n")
      assert prompt.end_with?("one\n\ntwo")
    end
  end
end
