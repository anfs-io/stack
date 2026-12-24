# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class SessionTest < Test
    def history
      [
        {role: "user", content: "read a.txt please"},
        {role: "assistant", content: FakeClient.blocks({type: "text", text: "Reading."},
                                                       {type: "tool_use", id: "toolu_1", name: "read_file",
                                                        input: {path: "a.txt"}})},
        {role: "user", content: [{type: "tool_result", tool_use_id: "toolu_1", content: "A"}]},
        {role: "assistant", content: FakeClient.blocks({type: "compaction", content: "summary"})},
        {role: "assistant", content: "Partial\n\n(Interrupted by the user.)"}
      ]
    end

    def save(session = Session.new(toolset: "tasks"), messages = history)
      session.turn!("read a.txt please")
      session.save(messages, model: "claude-haiku-5-5")
      session
    end

    def sessions_dir = File.join(tmp, "state/bosun/sessions", State.key(root))

    test "writes nothing until it is saved, then a timestamped file in the state folder" do
      session = Session.new(toolset: nil, started_at: Time.new(2026, 12, 11, 14, 3, 9))
      assert_nil session.path
      save(session)
      assert_equal File.join(sessions_dir, "20261211-140309.json"), session.path
      assert_equal ["20261211-140309.json"], Dir.children(sessions_dir) # no .tmp left
      refute Dir.exist?(File.join(root, ".agent")), "nothing in the workspace"
    end

    test "keeps each workspace's sessions apart" do
      save
      first = Session.dir
      other = File.join(tmp, "other")
      FileUtils.mkdir_p(other)
      Workspace.root = other
      assert_empty Session.list
      refute_equal first, Session.dir
    end

    test "doesn't overwrite a session that started in the same second" do
      started = Time.new(2026, 12, 11, 14, 3, 9)
      first = save(Session.new(toolset: nil, started_at: started))
      second = save(Session.new(toolset: nil, started_at: started))
      assert_equal "20261211-140309-2.json", File.basename(second.path)
      assert_path_exists first.path
    end

    test "counts turns and takes its title from the first prompt" do
      session = Session.new(toolset: nil)
      session.turn!("  First line of a prompt\nsecond line")
      session.turn!("another prompt")
      assert_equal [2, "First line of a prompt"], [session.turns, session.title]
      long = Session.new(toolset: nil)
      long.turn!("x" * 100)
      assert_equal 60, long.title.length
      assert long.title.end_with?("…")
    end

    test "loads back exactly what it saved, with SDK blocks rebuilt" do
      loaded = Session.load(save.path)
      assert_equal ["read a.txt please", 1, "tasks", "claude-haiku-5-5"],
                   [loaded.title, loaded.turns, loaded.toolset, loaded.model]
      assert_equal JSON.generate(history), JSON.generate(loaded.messages)

      blocks = loaded.messages[1][:content]
      assert_equal %i[text tool_use], blocks.map(&:type)
      assert_equal({path: "a.txt"}, blocks.last.input.to_h)
      assert_equal :compaction, loaded.messages[3][:content].first.type
      assert_kind_of String, loaded.messages[4][:content]
    end

    test "resumes into a working agent" do
      loaded = Session.load(save(Session.new(toolset: nil), history.first(2)).path).messages # ends with a call never run
      client = FakeClient.new
      agent = Agent.new(settings: FakeSettings.new(client), system: "s", tools: tools, gate: Gate.new)
      agent.interrupted!(loaded)
      assert_equal "toolu_1", loaded[2][:content].first[:tool_use_id]

      loaded << {role: "user", content: "go on"}
      client.text("ok")
      capture { agent.run(loaded) }
      assert_equal 5, client.requests.first[:messages].size
    end

    test "lists sessions newest first, leaving out unreadable files" do
      old = save(Session.new(toolset: nil, started_at: Time.new(2026, 1, 1)))
      new = save(Session.new(toolset: nil, started_at: Time.new(2026, 6, 1)))
      File.write(File.join(sessions_dir, "20270101-000000.json"), "{not json")
      assert_equal [new.path, old.path], Session.list.map(&:path)
    end

    test "appends each model call to the session's log in the state folder" do
      session = Session.new(toolset: nil, started_at: Time.new(2026, 12, 11, 14, 3, 9))
      message = Anthropic::Models::Beta::BetaMessage.new(stop_reason: "end_turn", content: [{type: "text", text: "hi"}])
      2.times { session.log({model: "m", messages: [{role: "user", content: "q"}]}, message) }
      log = File.join(tmp, "state/bosun/logs", State.key(root), "20261211-140309.jsonl")
      lines = File.readlines(log).map { |l| JSON.parse(l) }
      assert_equal 2, lines.size
      assert_equal({"model" => "m", "messages" => [{"role" => "user", "content" => "q"}]}, lines.first["request"])
      assert_equal "end_turn", lines.first["response"]["stop_reason"]
      assert_equal [{"text" => "hi", "type" => "text"}], lines.first["response"]["content"]
    end
  end
end
