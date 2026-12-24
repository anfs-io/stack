# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/fake_agm"

module Bosun
  class HeadlessTest < Test
    include FakeAgm

    def setup
      super
      @client = FakeClient.new
      @settings = FakeSettings.new(@client)
      @agent = Agent.new(settings: @settings, system: "s", tools: tools, gate: Gate.new(yolo: -> { true }))
      @messages = []
      @commands = Commands.new(agent: @agent, messages: @messages, settings: Settings.new({}))
      @read, @write = IO.pipe
      @err = StringIO.new
    end

    def teardown
      [@read, @write].each { |io| io.close unless io.closed? }
      super
    end

    attr_reader :client, :messages

    def headless(coordinator: nil)
      @headless = Headless.new(agent: @agent, commands: @commands, messages: messages, input: @read,
                               coordinator: coordinator, quiet: 0.1, err: @err, traps: false)
    end

    # Runs headless on a thread; returns [thread, output]. Stdout is captured for the run.
    def start(coordinator: nil)
      h = headless(coordinator: coordinator)
      @out = StringIO.new
      old = $stdout
      $stdout = @out
      @thread = Thread.new { h.run }
      [@thread, -> { @out.string.gsub(/\e\[[0-9;]*m/, "") }]
    ensure
      @restore = old
    end

    def finish(seconds = 10)
      status = @thread.join(seconds)&.value
      $stdout = @restore
      status
    end

    def user_texts = messages.select { |m| m[:role] == "user" && m[:content].is_a?(String) }.map { |m| m[:content] }

    test "runs a turn for each input, prints the reply, saves the session, and ends at EOF" do
      client.text("Hello from bosun.")
      _, out = start
      @write.write("hi there\n")
      @write.close
      assert_equal 0, finish
      assert_includes out.call, "you> hi there"
      assert_includes out.call, "ai> Hello from bosun."
      assert_includes out.call, "steps 1"
      assert_equal ["hi there"], user_texts
      assert_equal 1, Session.list.size
      assert_equal Headless::START, @err.string.lines.first.chomp
    end

    test "takes a message delivered in pieces as one input" do
      client.text("ok")
      start
      @write.write("[agm message from acme/web]\n")
      sleep 0.03
      @write.write("first line\nsecond line\n")
      sleep 0.3
      @write.close
      finish
      assert_equal ["[agm message from acme/web]\nfirst line\nsecond line"], user_texts
    end

    test "runs every tool without asking" do
      client.tool_calls(["write_file", {path: "made.txt", content: "x"}]).text("done")
      @agent = Agent.new(settings: @settings, system: "s", tools: tools,
                         gate: Gate.new(yolo: -> { true }, ask: ->(_) { raise "asked" }))
      start
      @write.write("make it\n")
      @write.close
      finish
      assert_equal "x", read("made.txt")
    end

    test "sends slash commands and ! lines to the model as text" do
      client.text("one").text("two")
      start
      @write.write("/usage\n")
      sleep 0.3
      @write.write("! rm -rf x\n")
      @write.close
      finish
      assert_equal ["/usage", "! rm -rf x"], user_texts
    end

    test "prints an API error, drops the turn, and goes on" do
      client.error(Anthropic::Errors::APIConnectionError.new(url: URI("http://x"), message: "down")).text("back")
      _, out = start
      @write.write("first\n")
      sleep 0.3
      @write.write("second\n")
      @write.close
      assert_equal 0, finish
      assert_includes @err.string, "API error: down"
      assert_equal ["second"], user_texts
      assert_includes out.call, "ai> back"
    end

    test "prints any other error, drops the turn, and goes on" do
      client.error(RuntimeError.new("boom")).text("back")
      start
      @write.write("first\n")
      sleep 0.3
      @write.write("second\n")
      @write.close
      finish
      assert_includes @err.string, "error: RuntimeError: boom"
      assert_equal ["second"], user_texts
    end

    test "ends on stop!, closing nothing it didn't open" do
      thread, = start
      @headless.stop!
      assert_equal 0, finish
      refute_predicate thread, :alive?
    end

    test "outside a space's root, never asks agm for the lease" do
      fake_agm
      File.delete(File.join(root, "space.yml"))
      start(coordinator: Coordinator.new(root: root))
      @write.close
      finish
      assert_empty agm_calls
    end

    test "as the coordinator, takes the lease, runs each batch of events as a turn, and releases at the end" do
      fake_agm(listens: ["echo 'message m-7 from rws'; exit 0", "exit 3", "echo 'lease gone' >&2; exit 1"])
      client.text("handled the batch")
      _, out = start(coordinator: Coordinator.new(root: root))
      @write.close # stdin ends, but the coordinator serves on until the lease is lost
      assert_equal 0, finish
      assert_equal ["#{Coordinator::BATCH}\nmessage m-7 from rws"], user_texts
      assert_includes out.call, "ai> handled the batch"
      assert_includes @err.string, "coordinator: holding the lease of acme (claim 9f1c2d3e-claim)"
      assert_includes @err.string, "the lease of acme is lost (agm __listen exit 1: lease gone)"
      assert_equal(3, agm_calls.count { |c| c.start_with?("__listen --claim 9f1c2d3e-claim") })
      assert_includes agm_calls, "session release --claim 9f1c2d3e-claim --reason session-end"
    end

    test "as the coordinator, stops listening during a turn and listens again after it" do
      fake_agm(listens: ["", "echo 'event after the turn'; exit 0"])
      client.text("answered").text("saw the event")
      start(coordinator: Coordinator.new(root: root))
      wait_for { agm_calls.include?("listening 1") }
      @write.write("a message\n")
      wait_for { user_texts.size == 2 }
      assert_equal ["a message", "#{Coordinator::BATCH}\nevent after the turn"], user_texts
      assert_includes agm_calls, "killed 1"
      @headless.stop!
      finish
      assert_includes agm_calls, "session release --claim 9f1c2d3e-claim --reason session-end"
    end

    test "when another session holds the lease, says so, doesn't listen, and ends at EOF" do
      fake_agm(take: ["", 75])
      start(coordinator: Coordinator.new(root: root))
      @write.close
      assert_equal 0, finish
      assert_includes @err.string, "another session holds the lease of acme; not listening"
      refute(agm_calls.any? { |c| c.start_with?("__listen") || c.start_with?("session release") })
    end

    test "when the space's coordinator's harness isn't bosun, doesn't take the lease" do
      fake_agm(harness: "claude")
      start(coordinator: Coordinator.new(root: root))
      @write.close
      finish
      assert_equal ["--json session show"], agm_calls
    end

    test "closes a turn cut short by a signal, saves it, and releases the lease" do
      fake_agm
      coordinator = Coordinator.new(root: root)
      client.tool_calls(["bash", {command: "sleep 20"}])
      start(coordinator: coordinator)
      @write.write("long job\n")
      wait_for { client.requests.size == 1 }
      sleep 0.2
      @thread.raise(Stop, "SIGTERM")
      assert_equal 0, finish
      assert_equal "assistant", messages.last[:role]
      assert_equal Agent::INTERRUPTED, messages[-2][:content].first[:content]
      assert_equal 1, Session.list.size
      assert_includes agm_calls, "session release --claim 9f1c2d3e-claim --reason session-end"
    end
  end
end
