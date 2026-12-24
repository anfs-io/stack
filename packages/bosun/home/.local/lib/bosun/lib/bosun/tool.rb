# frozen_string_literal: true

module Bosun
  # A tool: its API definition, the code that runs it, how the permission gate shows a call,
  # and (for a tool that edits a file) the path agm's guard is asked about.
  Tool = Struct.new(:name, :description, :schema, :destructive, :fn, :preview_fn, :approval_fn, :guard_fn,
                    keyword_init: true) do
    def definition = {name: name, description: description, input_schema: schema}
    def call(input) = fn.call(input)
    def destructive? = destructive

    # What the permission gate shows for a call; the raw input if there's no preview or it fails.
    def preview(input)
      preview_fn ? preview_fn.call(input).to_s : input.inspect
    rescue StandardError => e
      "#{input.inspect}\n(no preview: #{e.message})"
    end

    # What an "always allow" answer covers: nil for the whole tool, or a key from the input.
    def approval_key(input) = approval_fn&.call(input)

    # The absolute real path the call would change, for agm's before-edit guard; nil for a
    # tool that edits no file. Raises when the input names no usable path (the tool then
    # fails the same way when it runs).
    def guard_path(input) = guard_fn&.call(input)
  end

  # The tool factory, for modules that define tools (extend it).
  module ToolFactory
    # +schema+ is the tool's JSON Schema input object; the block receives the input hash with
    # symbol keys and returns the result (anything that responds to #to_s). +preview+, for
    # destructive tools, turns an input into what the permission gate shows. +approval+
    # narrows an "always allow" answer to calls whose input gives the same key. +guard+ turns
    # an input into the path agm's guard is asked about before the call runs.
    def tool(name:, description:, schema:, destructive: false, preview: nil, approval: nil, guard: nil, &fn)
      Tool.new(name: name, description: description, schema: schema, destructive: destructive,
               fn: fn, preview_fn: preview, approval_fn: approval, guard_fn: guard)
    end

    # The first +max+ lines of +text+, with a count of the rest: for permission previews.
    def preview_head(text, max = 10)
      lines = text.to_s.lines
      more = lines.size > max ? "\n… #{lines.size - max} more lines" : ""
      "#{lines.first(max).join.chomp}#{more}"
    end
  end

  # Looks tools up by name and exports their API definitions.
  class Registry
    # Two tools with one name is an error, so an add-on toolset can't shadow a global tool.
    def initialize(tools)
      @tools = {}
      tools.each do |t|
        raise ArgumentError, "two tools are named #{t.name}" if @tools.key?(t.name)

        @tools[t.name] = t
      end
    end

    def definitions = @tools.values.map(&:definition)
    def names = @tools.keys

    # nil for an unknown name; the caller turns that into an error tool_result.
    def [](name) = @tools[name]
  end
end
