# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class ContextTest < Test
    EPHEMERAL = {type: "ephemeral"}.freeze

    test "fit leaves short text alone" do
      assert_equal "short", Context.fit("short", 10)
    end

    test "fit keeps the head and tail of long text, with a marker" do
      fitted = Context.fit("abcdefghij", 4)
      assert fitted.start_with?("ab\n[... 6 chars truncated.")
      assert fitted.end_with?("...]\nij")
    end

    test "fit doesn't return the whole text when the limit is tiny" do
      fitted = Context.fit("abcdefghij", 1)
      refute_includes fitted, "abcdefghij"
      assert_includes fitted, "10 chars truncated"
    end

    test "cache_system marks the system prompt as a cache breakpoint" do
      assert_equal [{type: "text", text: "sys", cache_control: EPHEMERAL}], Context.cache_system("sys")
    end

    test "cache_tools marks only the last tool definition" do
      assert_equal [{name: "a"}, {name: "b", cache_control: EPHEMERAL}], Context.cache_tools([{name: "a"}, {name: "b"}])
      assert_equal [], Context.cache_tools([])
    end

    test "cache_last turns string content into a marked text block" do
      assert_equal [{type: "text", text: "hi", cache_control: EPHEMERAL}],
                   Context.cache_last([{role: "user", content: "hi"}]).last[:content]
    end

    test "cache_last marks the last block of SDK content, as a hash" do
      block = FakeClient.block(type: "text", text: "x")
      marked = Context.cache_last([{role: "assistant", content: [block]}]).last[:content].last
      assert_equal [:text, "x", EPHEMERAL], marked.values_at(:type, :text, :cache_control)
    end

    test "cache_last leaves the stored history unchanged" do
      results = [{type: "tool_result", tool_use_id: "a", content: "1"},
                 {type: "tool_result", tool_use_id: "b", content: "2"}]
      messages = [{role: "user", content: "q"}, {role: "user", content: results}]
      copy = Context.cache_last(messages)
      assert_equal EPHEMERAL, copy.last[:content].last[:cache_control]
      refute messages.last[:content].last.key?(:cache_control)
      assert_equal [], Context.cache_last([])
    end

    def history = [{role: "user", content: "a"}, {role: "assistant", content: [:reply]}]

    test "split_for_compaction keeps a new plain-text prompt word for word" do
      older, kept = Context.split_for_compaction(history + [{role: "user", content: "new prompt"}])
      assert_equal history, older
      assert_equal [{role: "user", content: "new prompt"}], kept
    end

    test "split_for_compaction summarizes everything mid-turn and asks the model to continue" do
      messages = history + [{role: "user", content: [{type: "tool_result"}]}]
      older, kept = Context.split_for_compaction(messages)
      assert_equal messages, older
      assert_equal [{role: "user", content: Context::CONTINUE}], kept
    end

    test "split_for_compaction summarizes everything, keeping nothing, when compacting by hand" do
      older, kept = Context.split_for_compaction(history, manual: true)
      assert_equal history, older
      assert_equal [], kept
    end

    test "context_tokens adds everything the last request held, plus the reply" do
      usage = FakeClient.new.usage(input: 10, output: 5, cache_read: 100, cache_write: 20)
      assert_equal 135, Context.context_tokens(usage)
    end
  end
end
