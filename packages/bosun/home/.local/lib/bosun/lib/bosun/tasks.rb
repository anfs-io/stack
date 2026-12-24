# frozen_string_literal: true

require "date"
require "json"
require_relative "tool"
require_relative "workspace"

module Bosun
  # Task-tracking tools: a to-do list kept in tasks.json in the workspace. An add-on toolset
  # on top of the global tools (bosun --toolset tasks).
  module Tasks
    extend ToolFactory

    STATUSES = %w[open done].freeze

    module_function

    def file = File.join(Workspace.root, "tasks.json")

    # Added to the system prompt, which is rebuilt each turn, so the date stays right past midnight.
    def prompt(today = Date.today)
      "You also keep the user's to-do list, with the list, add, update and delete task tools; " \
        "don't edit tasks.json directly. Today is #{today.iso8601} (#{today.strftime("%A")}); give " \
        "due dates as YYYY-MM-DD. Look tasks up by id with list_tasks before changing them."
    end

    def load = File.exist?(file) ? JSON.parse(File.read(file)) : []

    # Write to a temporary file and rename it, so a crash never leaves half a list.
    def save(tasks)
      File.write("#{file}.tmp", "#{JSON.pretty_generate(tasks)}\n")
      File.rename("#{file}.tmp", file)
    end

    def find(tasks, id) = tasks.find { |t| t["id"] == id.to_i } || raise(ArgumentError, "no task #{id}")

    def due(value)
      return nil if value.to_s.empty?

      Date.iso8601(value).iso8601
    rescue Date::Error
      raise ArgumentError, "due must be a date like 2026-12-31, got #{value.inspect}"
    end

    def line(task)
      box = task["status"] == "done" ? "[x]" : "[ ]"
      due = task["due"] ? " (due #{task["due"]})" : ""
      notes = task["notes"].to_s.empty? ? "" : "\n     #{task["notes"]}"
      "#{task["id"]}. #{box} #{task["title"]}#{due}#{notes}"
    end

    TOOLS = [
      tool(
        name: "list_tasks",
        description: "List tasks, open first, then by due date. Optionally filter by status or text.",
        schema: {
          type: "object",
          properties: {
            status: {type: "string", enum: %w[open done all], description: "Which tasks (default: open)"},
            query: {type: "string", description: "Only tasks whose title or notes contain this text"}
          }
        }
      ) do |input|
        status = input[:status] || "open"
        tasks = load.select { |t| status == "all" || t["status"] == status }
        tasks = tasks.select { |t| "#{t["title"]} #{t["notes"]}".downcase.include?(input[:query].downcase) } if input[:query]
        tasks = tasks.sort_by { |t| [t["status"] == "done" ? 1 : 0, t["due"] || "9999", t["id"]] }
        tasks.empty? ? "(no #{"#{status} " unless status == "all"}tasks)" : tasks.map { |t| line(t) }.join("\n")
      end,

      tool(
        name: "add_task",
        description: "Add an open task. Returns it with its id.",
        schema: {
          type: "object",
          properties: {
            title: {type: "string", description: "Short title"},
            notes: {type: "string", description: "Optional details"},
            due: {type: "string", description: "Optional due date, YYYY-MM-DD"}
          },
          required: ["title"]
        }
      ) do |input|
        tasks = load
        task = {"id" => (tasks.map { |t| t["id"] }.max || 0) + 1, "title" => input.fetch(:title),
                "notes" => input[:notes].to_s, "due" => due(input[:due]), "status" => "open"}
        save(tasks << task)
        "Added #{line(task)}"
      end,

      tool(
        name: "update_task",
        description: "Change a task's title, notes, due date or status (open or done). " \
                     "Only the fields given change; an empty due clears it.",
        schema: {
          type: "object",
          properties: {
            id: {type: "integer"},
            title: {type: "string"},
            notes: {type: "string"},
            due: {type: "string", description: "YYYY-MM-DD, or empty to clear"},
            status: {type: "string", enum: STATUSES}
          },
          required: ["id"]
        }
      ) do |input|
        tasks = load
        task = find(tasks, input.fetch(:id))
        task["title"] = input[:title] if input[:title]
        task["notes"] = input[:notes] if input[:notes]
        task["due"] = due(input[:due]) if input.key?(:due)
        if input[:status]
          raise ArgumentError, "status must be open or done" unless STATUSES.include?(input[:status])

          task["status"] = input[:status]
        end
        save(tasks)
        "Updated #{line(task)}"
      end,

      tool(
        name: "delete_task",
        description: "Delete a task for good. To finish a task, set its status to done instead.",
        schema: {type: "object", properties: {id: {type: "integer"}}, required: ["id"]},
        destructive: true,
        preview: ->(i) { line(find(load, i[:id])) }
      ) do |input|
        tasks = load
        task = find(tasks, input.fetch(:id))
        save(tasks - [task])
        "Deleted #{line(task)}"
      end
    ].freeze
  end
end
