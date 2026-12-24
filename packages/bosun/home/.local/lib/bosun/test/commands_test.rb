# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class CommandsTest < Test
    def setup
      super
      @client = FakeClient.new
      @settings = Settings.new({}, Hash.new("default"))
      @agent = Agent.new(settings: FakeSettings.new(@client), system: "s", tools: tools, gate: Gate.new)
      @messages = []
      @commands = Commands.new(agent: @agent, messages: @messages, settings: @settings)
    end

    attr_reader :commands, :messages, :settings, :client

    test "command? matches /word, but not a path" do
      assert Commands.command?("/usage")
      assert Commands.command?("/settings yolo on")
      refute Commands.command?("/etc/hosts: what is this?")
      refute Commands.command?("hello")
    end

    test "completes commands, setting names and yolo values" do
      assert_equal ["/usage"], commands.complete("/us", "", root)
      assert_equal ["BOSUN_MAX_STEPS"], commands.complete("bosun_max_s", "/settings ", root)
      assert_equal %w[on off], commands.complete("o", "/settings yolo ", root)
    end

    test "completes workspace paths, with / after folders" do
      write("lib/agent.rb", "")
      write("lib/x/y.rb", "")
      assert_equal ["lib/"], commands.complete("li", "read ", root)
      assert_equal ["lib/agent.rb", "lib/x/"], commands.complete("lib/", "read ", root).sort
    end

    test "treats glob characters in what was typed literally" do
      write("a{b}.txt", "")
      write("a1.txt", "")
      assert_equal ["a{b}.txt"], commands.complete("a{", "", root)
    end

    test "/usage adds up every turn and prices them at the model they ran on" do
      2.times do
        tally = Tally.new
        tally.add(client.usage(input: 1_000_000, output: 0))
        commands.turn_done(tally)
      end
      shown = capture { commands.call("/usage") }
      assert_includes shown, "session · 2 turns · steps 2 · in 2000.0k"
      assert_includes shown, "estimated cost ≈ $0.2000" # Haiku 5.5: $0.10 per million input tokens
    end

    test "/usage shows tokens only for a model without a price" do
      settings.set("BOSUN_MODEL", "some-new-model")
      tally = Tally.new
      tally.add(client.usage)
      commands.turn_done(tally)
      assert_includes capture { commands.call("/usage") }, "not counting turns on some-new-model"
    end

    test "/clear empties the conversation and starts a new session, keeping the old file" do
      messages << {role: "user", content: "hi"}
      commands.session.turn!("hi")
      commands.save_session
      old = commands.session
      assert_includes capture { commands.call("/clear") }, "Conversation cleared; this is a new session."
      assert_equal [], messages
      refute_same old, commands.session
      assert_path_exists old.path
    end

    test "saving writes nothing while the conversation is empty" do
      commands.save_session
      refute Dir.exist?(Session.dir)
    end

    def saved(title, toolset: nil, started_at: Time.now)
      session = Session.new(toolset: toolset, started_at: started_at)
      session.turn!(title)
      session.save([{role: "user", content: title},
                    {role: "assistant", content: FakeClient.blocks({type: "text", text: "ok"})}], model: "m")
      session
    end

    test "/resume says when there are no sessions" do
      assert_includes capture { commands.call("/resume") }, "No saved sessions yet."
    end

    test "/resume lists sessions, newest first, marking the current one" do
      saved("older one", started_at: Time.new(2026, 1, 2, 3, 4))
      messages << {role: "user", content: "now"}
      commands.session.turn!("current one")
      commands.save_session
      shown = capture { commands.call("/resume") }
      assert_match(/ 1  \d{4}-\d\d-\d\d \d\d:\d\d  1 turn\s+current one \(current\)/, shown)
      assert_includes shown, " 2  2026-01-02 03:04  1 turn     older one"
      assert_includes shown, "/resume N picks one up again."
    end

    test "/resume loads a session in place of the conversation, and keeps saving to it" do
      session = saved("earlier work")
      messages << {role: "user", content: "something else"}
      assert_includes capture { commands.call("/resume 1") }, 'Resumed "earlier work" (1 turn).'
      assert_equal(%w[user assistant], messages.map { |m| m[:role] })
      assert_equal :text, messages.last[:content].first.type
      assert_equal session.path, commands.session.path
    end

    test "/resume warns when the session used another toolset" do
      saved("tasks work", toolset: "tasks")
      assert_includes capture { commands.call("/resume 1") }, "saved with toolset tasks, this run has (none)"
    end

    test "/resume explains a number that isn't there" do
      saved("only one")
      assert_includes capture { commands.call("/resume 5") }, "No session 5. 1 saved"
      assert_includes capture { commands.call("/resume x") }, "No session x."
    end

    test "/compact says when there is nothing to compact" do
      assert_includes capture { commands.call("/compact") }, "Nothing to compact yet."
    end

    test "/compact compacts now and counts the call" do
      messages.push({role: "user", content: "hi"},
                    {role: "assistant", content: [FakeClient.block(type: "text", text: "yo")]})
      client.compaction
      assert_includes capture { commands.call("/compact") }, "compacted context"
      assert_equal([:compaction], messages.map { |m| m[:content].first.type })
      assert_includes capture { commands.call("/usage") }, "steps 0 · in 100"
      assert_equal 1, Session.list.size # saved after compacting
    end

    test "/settings lists every setting with its source" do
      shown = capture { commands.call("/settings") }
      assert_match(/BOSUN_MAX_STEPS\s+25\s+\(default\)/, shown)
      assert_match(/root\s+.*read-only/, shown)
    end

    test "/settings changes a setting for the session, matching the name in any case" do
      assert_includes capture { commands.call("/settings bosun_max_steps 3") }, "BOSUN_MAX_STEPS = 3 (this session only"
      assert_equal 3, settings["BOSUN_MAX_STEPS"]
    end

    test "/settings warns when turning yolo on or changing the model" do
      assert_includes capture { commands.call("/settings yolo on") }, "WITHOUT asking"
      shown = capture { commands.call("/settings BOSUN_MODEL other") }
      assert_includes shown, "prompt cache is per model"
      assert_includes shown, "No price table for other"
    end

    test "/settings explains a rejected change" do
      shown = capture { commands.call("/settings root /") }
      assert_includes shown, "can't be changed"
      assert_includes shown, "Changeable:"
    end

    test "/skills says how to add one when there are none" do
      assert_includes capture { commands.call("/skills") }, "No skills yet."
    end

    test "/skills lists skills and skipped folders" do
      write(".agents/skills/hello/SKILL.md", "---\nname: hello\ndescription: Says hello\n---\nHi\n")
      write(".agents/skills/Bad/SKILL.md", "---\nname: Bad\ndescription: x\n---\n")
      shown = capture { commands.call("/skills") }
      assert_includes shown, "hello  Says hello"
      assert_includes shown, "Bad: skipped, name \"Bad\" must be lowercase"
    end

    test "lists the commands for /help and for an unknown command" do
      help = capture { commands.call("/help") }
      ["/usage", "/skills", "! cmd"].each { |s| assert_includes help, s }
      unknown = capture { commands.call("/nope") }
      assert_includes unknown, "Unknown command /nope."
      assert_includes unknown, "/compact"
    end

    test "! cmd runs the command now and sends it with the next message" do
      assert_equal("hi\n", capture { commands.shell("! echo hi") })
      message = commands.user_message("what did it print?")
      ['<shell command="echo hi" status="exit 0">', "hi\n</shell>", "what did it print?"].each do |s|
        assert_includes message, s
      end
      commands.shell_sent!
      assert_equal "next", commands.user_message("next")
    end

    test "! cmd shows a failing status and stderr" do
      assert_equal("bad\nexit 2\n", capture { commands.shell("! echo bad >&2; exit 2") })
    end

    test "! cmd shows usage for an empty command" do
      assert_includes capture { commands.shell("!") }, "usage: ! <command>"
    end
  end
end
