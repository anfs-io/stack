# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "test_helper"
require_relative "support/fake_agm"

module Bosun
  # exe/bosun as the launcher runs it, against FakeAPI, with stub agm and wsm.
  class ExeTest < Test
    include FakeAgm

    EXE = File.expand_path("../exe/bosun", __dir__)

    def teardown
      @api&.stop
      super
    end

    def env
      {"ANTHROPIC_BASE_URL" => @api&.url, "ANTHROPIC_API_KEY" => "test-key", "BOSUN_INPUT_QUIET" => "0.1"}
    end

    def bosun(*, stdin: "") = Open3.capture3(env, RbConfig.ruby, EXE, *, stdin_data: stdin, chdir: tmp)

    def plain(text) = text.gsub(/\e\[[0-9;]*m/, "")
    def reply(words) = {content: [{type: "text", text: words}], stop_reason: "end_turn"}

    test "prints its help" do
      out, _err, status = bosun("--help")
      assert_predicate status, :success?
      assert_includes out, "usage: bosun"
    end

    test "runs headless: a turn fed on stdin, a reply on stdout, the session saved, the end at EOF" do
      echo = {type: "tool_use", name: "bash", input: {command: "echo $AGM_AGENT $BOSUN_SESSION_ID"}}
      @api = FakeAPI.new([{content: [echo], stop_reason: "tool_use"}, reply("All done.")]).start
      stub("wsm", "echo 'entered the space'")
      stub("agm", %(printf '%s' '{"event":"start","text":"agm says hello"}'))
      out, err, status = bosun("--headless", "--root", root, "--model", "claude-e2e-model", stdin: "what is my agent?\n")
      assert_predicate status, :success?, err
      assert_includes err, Headless::START
      assert_includes plain(out), "you> what is my agent?"
      assert_includes plain(out), "ai> All done."

      first, second = @api.messages_bodies
      assert_equal "claude-e2e-model", first["model"]
      system = first["system"].first["text"]
      ["No person reads this terminal", "entered the space", "agm says hello", "use the ask tool"].each do |s|
        assert_includes system, s
      end
      assert_includes first["tools"].map { |t| t["name"] }, "ask"
      result = second["messages"][2]["content"][0]["content"]
      assert_match(/stdout:\nbosun \h{8}-\h{4}-\h{4}-\h{4}-\h{12}\n/, result)
      assert_equal 1, Dir.glob(File.join(tmp, "state/bosun/sessions/*/*.json")).size
    end

    test "runs headless when stdin is not a terminal, and prints an API error without dying" do
      @api = FakeAPI.new([]).start # no reply: the API answers 500
      out, err, status = bosun("--root", root, stdin: "hello\n")
      assert_predicate status, :success?
      assert_includes err, Headless::START
      assert_includes err, "API error:"
      assert_includes plain(out), "you> hello"
    end

    test "refuses an edit agm's guard denies, and tells the model" do
      @api = FakeAPI.new([{content: [{type: "tool_use", name: "write_file", input: {path: "x.txt", content: "x"}}],
                           stop_reason: "tool_use"}, reply("Understood.")]).start
      stub("agm", <<~BASH)
        [ "$1 $2 $3" = "hook run before-edit" ] || exit 0
        echo "$AGM_AGENT $*" >> #{tmp}/guard.calls
        printf '%s' '{"event":"before-edit","decision":"deny","text":"main is guarded"}'
        exit 1
      BASH
      _out, err, status = bosun("--headless", "--root", root, stdin: "write x\n")
      assert_predicate status, :success?, err
      refute_path_exists File.join(root, "x.txt")
      assert_equal "bosun hook run before-edit --json -- #{root}/x.txt\n", File.read("#{tmp}/guard.calls")
      result = @api.messages_bodies[1]["messages"][2]["content"][0]
      assert result["is_error"]
      assert result["content"].start_with?("Refused by agm's guard: main is guarded")
    end

    test "as the coordinator, serves past EOF until TERM, then releases the lease and exits 0" do
      @api = FakeAPI.new([reply("Handled.")]).start
      fake_agm(listens: ["echo 'event e1'; exit 0"])
      Open3.popen3(env, RbConfig.ruby, EXE, "--headless", "--root", root, chdir: tmp) do |stdin, stdout, stderr, wait|
        stdin.close
        wait_for(20) { @api.messages_bodies.size == 1 && agm_calls.include?("listening 2") }
        body = @api.messages_bodies.first
        assert_includes body["messages"][0]["content"].first["text"], "event e1"
        assert_includes body["system"].first["text"], "coordinator's lease of the space acme (acme-id-1)"
        Process.kill("TERM", wait.pid)
        assert_predicate wait.value, :success?
        assert_includes stderr.read, "holding the lease of acme"
        assert_includes plain(stdout.read), "ai> Handled."
      end
      assert(agm_calls.any? { |c| c.match?(/\Asession claim --kind bosun --pid \d+\z/) })
      assert_includes agm_calls, "killed 2"
      assert_includes agm_calls, "session release --claim 9f1c2d3e-claim --reason session-end"
    end
  end
end
