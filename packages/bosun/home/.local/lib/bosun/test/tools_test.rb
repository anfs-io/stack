# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class ToolsTest < Test
    def echo = tool(name: "echo", description: "d", schema: {type: "object"}) { |input| input[:text] }

    test "builds a tool with its API definition" do
      assert_equal({name: "echo", description: "d", input_schema: {type: "object"}}, echo.definition)
      assert_equal "hi", echo.call(text: "hi")
      refute_predicate echo, :destructive?
    end

    test "previews with the tool's lambda, or the raw input" do
      shown = tool(name: "x", description: "", schema: {}, preview: ->(i) { "show #{i[:a]}" }) { nil }
      assert_equal "show 1", shown.preview(a: 1)
      assert_equal({text: "hi"}.inspect, echo.preview(text: "hi"))
    end

    test "falls back to the raw input when the preview fails" do
      broken = tool(name: "x", description: "", schema: {}, preview: ->(_) { raise "nope" }) { nil }
      shown = broken.preview(a: 1)
      assert_includes shown, {a: 1}.inspect
      assert_includes shown, "no preview: nope"
    end

    test "gives an approval key only when the tool defines one" do
      keyed = tool(name: "x", description: "", schema: {}, approval: ->(i) { i[:cmd] }) { nil }
      assert_equal "ls", keyed.approval_key(cmd: "ls")
      assert_nil echo.approval_key(text: "x")
    end

    test "gives a guard path only when the tool defines one" do
      guarded = tool(name: "x", description: "", schema: {}, guard: ->(i) { "/abs/#{i[:p]}" }) { nil }
      assert_equal "/abs/f", guarded.guard_path(p: "f")
      assert_nil echo.guard_path(text: "x")
    end

    test "Registry looks tools up by name and lists their definitions" do
      tool = echo
      registry = Registry.new([tool])
      assert_equal tool, registry["echo"]
      assert_nil registry["missing"]
      assert_equal(["echo"], registry.definitions.map { |d| d[:name] })
    end

    test "Registry refuses two tools with the same name" do
      error = assert_raises(ArgumentError) { Registry.new([echo, echo]) }
      assert_match(/two tools are named echo/, error.message)
    end

    test "Registry accepts the global tools together with the tasks add-on" do
      assert_includes tools.names, "list_tasks"
    end

    test "preview_head keeps the first lines and counts the rest" do
      text = (1..12).map { |n| "line #{n}\n" }.join
      assert_equal "#{(1..10).map { |n| "line #{n}" }.join("\n")}\n… 2 more lines", preview_head(text)
      assert_equal "one\ntwo", preview_head("one\ntwo\n")
      assert_equal "", preview_head(nil)
    end
  end
end
