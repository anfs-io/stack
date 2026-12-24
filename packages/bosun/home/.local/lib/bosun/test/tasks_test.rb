# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class TasksTest < Test
    test "keeps tasks in tasks.json in the workspace" do
      assert_equal File.join(root, "tasks.json"), Tasks.file
      call_tool("add_task", title: "Buy milk")
      assert_equal [1, "Buy milk", "open"], JSON.parse(read("tasks.json")).first.values_at("id", "title", "status")
      refute_path_exists "#{Tasks.file}.tmp"
    end

    test "adds, updates and lists tasks, open first, then by due date" do
      call_tool("add_task", title: "Later", due: "2026-12-20")
      call_tool("add_task", title: "Sooner", due: "2026-12-12", notes: "Q4")
      call_tool("add_task", title: "Done one")
      assert_equal "Updated 3. [x] Done one", call_tool("update_task", id: 3, status: "done")
      assert_equal "2. [ ] Sooner (due 2026-12-12)\n     Q4\n1. [ ] Later (due 2026-12-20)", call_tool("list_tasks")
      assert_equal "3. [x] Done one", call_tool("list_tasks", status: "all").lines.last
      assert_equal "3. [x] Done one", call_tool("list_tasks", status: "done")
      assert call_tool("list_tasks", status: "all", query: "q4").start_with?("2. [ ] Sooner")
    end

    test "says so when there are no tasks" do
      assert_equal "(no open tasks)", call_tool("list_tasks")
      assert_equal "(no tasks)", call_tool("list_tasks", status: "all")
    end

    test "clears a due date with an empty one" do
      call_tool("add_task", title: "T", due: "2026-12-12")
      assert_equal "Updated 1. [ ] T", call_tool("update_task", id: 1, due: "")
    end

    test "validates due dates, statuses and ids" do
      assert_match(/like 2026-12-31/, assert_raises(ArgumentError) do
        call_tool("add_task", title: "x", due: "tomorrow")
      end.message)
      call_tool("add_task", title: "x")
      assert_match(/open or done/, assert_raises(ArgumentError) { call_tool("update_task", id: 1, status: "maybe") }.message)
      assert_match(/no task 9/, assert_raises(ArgumentError) { call_tool("update_task", id: 9, title: "y") }.message)
    end

    test "deletes a task, and previews it first" do
      call_tool("add_task", title: "Milk")
      assert_equal "1. [ ] Milk", tools["delete_task"].preview(id: 1)
      assert_equal "Deleted 1. [ ] Milk", call_tool("delete_task", id: 1)
      assert_equal [], Tasks.load
    end

    test "numbers new tasks after the highest id" do
      3.times { |n| call_tool("add_task", title: "t#{n}") }
      call_tool("delete_task", id: 2)
      assert call_tool("add_task", title: "new").start_with?("Added 4.")
    end

    test "only deletes with permission" do
      assert_equal ["delete_task"], Tasks::TOOLS.select(&:destructive?).map(&:name)
    end

    test "puts today's date in its prompt, worked out when asked" do
      assert_includes Tasks.prompt(Date.new(2026, 12, 25)), "Today is 2026-12-25 (Friday)"
      assert_includes Tasks.prompt, "Today is #{Date.today.iso8601}"
    end
  end
end
