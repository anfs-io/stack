# frozen_string_literal: true

require "fileutils"
require "find"
require_relative "tool"
require_relative "workspace"

module Bosun
  # File and shell tools, part of the global toolset. Every path is resolved against the
  # workspace root and must stay inside it. (bash is the exception: it starts in the root but
  # can reach anything the user can.) The tools that change a file ask agm's guard first.
  module Coding
    extend ToolFactory

    SKIP_DIRS = %w[.git node_modules tmp].freeze # by name, at any depth
    SKIP_PATHS = %w[vendor/bundle].freeze        # by path suffix

    module_function

    # The start of every system prompt.
    def prompt
      "You are bosun, a coding agent running in a terminal. You work inside a workspace directory: " \
        "you can list, read, write and delete its files and run shell commands there with tools. " \
        "The workspace root is #{Workspace.root}; tool paths are relative to it and bash runs there. " \
        "Be concise."
    end

    def skip_dir?(real)
      SKIP_DIRS.include?(File.basename(real)) || SKIP_PATHS.any? { |s| real.end_with?("/#{s}") }
    end

    def path_schema(desc = "Path relative to the workspace root") = {type: "string", description: desc}

    # The path agm's guard is asked about: the input's path, resolved.
    def guard_path(input) = Workspace.resolve(input.fetch(:path))

    # Line number (1-based) where +needle+ first occurs in +text+, or nil.
    def line_of(text, needle)
      at = text.index(needle)
      at && (text[0, at].count("\n") + 1)
    end

    # The permission prompt for edit_file: where the edit lands, then the old and new lines.
    def edit_preview(input)
      path = Workspace.resolve(input[:path])
      line = File.file?(path) ? line_of(File.read(path), input[:old_text].to_s) : nil
      where = line ? ":#{line}" : " (old_text not found)"
      every = input[:replace_all] ? ", every occurrence" : ""
      minus = preview_head(input[:old_text]).gsub(/^/, "\e[31m- ").gsub("\n", "\e[0m\n")
      plus = preview_head(input[:new_text]).gsub(/^/, "\e[32m+ ").gsub("\n", "\e[0m\n")
      "#{input[:path]}#{where}#{every}\n#{minus}\e[0m\n#{plus}\e[0m"
    end

    TOOLS = [
      tool(
        name: "read_file",
        description: "Read a text file in the workspace. For large files, read a range of lines " \
                     "with offset (1-based first line) and limit (number of lines).",
        schema: {
          type: "object",
          properties: {
            path: path_schema,
            offset: {type: "integer", description: "First line to read, starting at 1"},
            limit: {type: "integer", description: "Maximum number of lines to read"}
          },
          required: ["path"]
        }
      ) do |input|
        path = Workspace.resolve(input.fetch(:path))
        raise ArgumentError, "#{input[:path]} is a directory" if File.directory?(path)
        next File.read(path) unless input[:offset] || input[:limit]

        lines = File.readlines(path)
        first = [input[:offset].to_i, 1].max
        count = input[:limit]&.to_i || lines.size
        slice = lines[first - 1, count] || []
        next "[line #{first} is past the end: the file has #{lines.size} lines]" if slice.empty?

        last = first + slice.size - 1
        "[lines #{first}-#{last} of #{lines.size}]\n#{slice.join}"
      end,

      tool(
        name: "write_file",
        description: "Create a file, or replace a file's whole content. Missing parent folders " \
                     "are created. To change part of an existing file, use edit_file instead.",
        schema: {
          type: "object",
          properties: {path: path_schema, content: {type: "string", description: "Full file content"}},
          required: %w[path content]
        },
        destructive: true,
        preview: ->(i) { "#{i[:path]} (#{i[:content].to_s.lines.size} lines)\n#{preview_head(i[:content])}" },
        guard: ->(i) { guard_path(i) }
      ) do |input|
        path = Workspace.resolve(input.fetch(:path))
        FileUtils.mkdir_p(File.dirname(path))
        bytes = File.write(path, input.fetch(:content))
        "Wrote #{bytes} bytes to #{Workspace.relative(path)}"
      end,

      tool(
        name: "edit_file",
        description: "Change part of an existing file: replace old_text with new_text. old_text must " \
                     "match the file exactly, whitespace included, and occur once: include enough " \
                     "surrounding lines to make it unique, or set replace_all to change every " \
                     "occurrence. Prefer this to write_file for changes to existing files.",
        schema: {
          type: "object",
          properties: {
            path: path_schema,
            old_text: {type: "string", description: "The exact text to replace"},
            new_text: {type: "string", description: "The text to put in its place (empty deletes old_text)"},
            replace_all: {type: "boolean", description: "Replace every occurrence (default: false)"}
          },
          required: %w[path old_text new_text]
        },
        destructive: true,
        preview: ->(i) { edit_preview(i) },
        guard: ->(i) { guard_path(i) }
      ) do |input|
        path = Workspace.resolve(input.fetch(:path))
        name = Workspace.relative(path)
        raise ArgumentError, "#{name} is not a file (create files with write_file)" unless File.file?(path)

        old_text = input.fetch(:old_text)
        new_text = input.fetch(:new_text)
        raise ArgumentError, "old_text is empty" if old_text.empty?
        raise ArgumentError, "old_text and new_text are the same" if old_text == new_text

        text = File.read(path)
        count = text.scan(old_text).size
        if count.zero?
          raise ArgumentError, "old_text not found in #{name}. It must match exactly, whitespace " \
                               "included: read the file again and copy the text"
        end
        if count > 1 && !input[:replace_all]
          raise ArgumentError, "old_text occurs #{count} times in #{name}. Include more surrounding " \
                               "lines to make it unique, or set replace_all"
        end

        line = line_of(text, old_text)
        # The block form keeps backslashes in new_text literal (no \1 substitutions).
        File.write(path, input[:replace_all] ? text.gsub(old_text) { new_text } : text.sub(old_text) { new_text })
        "Edited #{name} at line #{line}#{" (#{count} replacements)" if count > 1}"
      end,

      tool(
        name: "list_files",
        description: "List files under a folder in the workspace, recursively. Skips .git, " \
                     "node_modules, vendor/bundle and tmp. Symlinked folders are listed but not " \
                     "followed. Optional glob filters paths relative to the folder, e.g. **/*.rb",
        schema: {
          type: "object",
          properties: {
            path: path_schema("Folder relative to the workspace root (default: the root)"),
            glob: {type: "string", description: "Glob relative to path, e.g. **/*.rb (default: all files)"}
          }
        }
      ) do |input|
        dir = Workspace.resolve(input[:path] || ".")
        raise ArgumentError, "#{input[:path]} is not a folder" unless File.directory?(dir)

        glob = input[:glob] || "**/*"
        flags = File::FNM_PATHNAME | File::FNM_EXTGLOB | File::FNM_DOTMATCH
        found = []
        Find.find(dir) do |p|
          next if p == dir

          if File.symlink?(p) && File.directory?(p) # Find doesn't follow these; say so
            found << "#{Workspace.relative(p)}/ (symlinked folder, not followed)"
            next
          end
          if File.directory?(p)
            Find.prune if skip_dir?(p)
            next
          end
          found << Workspace.relative(p) if File.fnmatch(glob, p.delete_prefix("#{dir}/"), flags)
        end
        found.empty? ? "(no files)" : found.sort.join("\n")
      end,

      tool(
        name: "delete_file",
        description: "Delete a single file in the workspace (not a folder).",
        schema: {type: "object", properties: {path: path_schema}, required: ["path"]},
        destructive: true,
        preview: ->(i) { i[:path].to_s },
        guard: ->(i) { guard_path(i) }
      ) do |input|
        path = Workspace.resolve(input.fetch(:path))
        raise ArgumentError, "#{input[:path]} is a directory" if File.directory?(path)

        File.delete(path)
        "Deleted #{Workspace.relative(path)}"
      end,

      tool(
        name: "bash",
        description: "Run a shell command with bash in the workspace root. Returns exit status, " \
                     "stdout and stderr. stdin is closed. Killed after timeout seconds (default 60).",
        schema: {
          type: "object",
          properties: {
            command: {type: "string", description: "The command to run"},
            timeout: {type: "integer", description: "Seconds before the command is killed (default 60)"}
          },
          required: ["command"]
        },
        destructive: true,
        preview: ->(i) { "$ #{i[:command]}" },
        approval: ->(i) { i[:command].to_s.strip } # "always" covers this exact command only
      ) do |input|
        out, err, status = Workspace.shell(input.fetch(:command), timeout: (input[:timeout] || 60).to_i)
        "#{status}\nstdout:\n#{out}\nstderr:\n#{err}"
      end
    ].freeze
  end
end
