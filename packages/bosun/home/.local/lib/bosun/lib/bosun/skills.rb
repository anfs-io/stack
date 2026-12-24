# frozen_string_literal: true

require "date"
require "fileutils"
require "yaml"
require_relative "tool"
require_relative "workspace"

module Bosun
  # Skills: folders of instructions the model loads only when a task needs them, from the
  # shared skill folders every harness reads: the project's <root>/.agents/skills/<name>/SKILL.md
  # and the person's ~/.agents/skills/<name>/SKILL.md (the project's wins a name clash). Same
  # format as Claude Code: YAML frontmatter with name and description, then the instructions.
  # Other files in the folder are optional.
  module Skills
    extend ToolFactory

    NAME = /\A[a-z0-9]+(-[a-z0-9]+)*\z/
    MAX_NAME = 64
    MAX_DESCRIPTION = 1024

    Skill = Struct.new(:name, :description, :path, :body, keyword_init: true)

    module_function

    # The project's skill folder: where create_skill writes.
    def dir = File.join(Workspace.root, ".agents", "skills")

    # The person's skill folder.
    def user_dir = File.join(Dir.home, ".agents", "skills")

    # The folders skills are read from, the project's first.
    def dirs = [dir, user_dir].uniq

    # Reads every skill folder. Returns [skills, skipped], where skipped holds [folder, reason].
    # A name in the project's folder hides the same name in the person's.
    def scan
      skills = []
      skipped = []
      dirs.each do |base|
        Dir.glob("*/SKILL.md", base: base).sort.each do |rel|
          folder = File.dirname(rel)
          next if skills.any? { |s| s.name == folder }

          skills << parse(File.join(base, rel), folder)
        rescue ArgumentError => e
          skipped << [folder, e.message]
        end
      end
      [skills.sort_by(&:name), skipped]
    end

    def parse(path, folder)
      parts = File.read(path).match(/\A---[ \t]*\n(.*?)\n---[ \t]*(?:\n|\z)(.*)\z/m)
      raise ArgumentError, "no frontmatter (a --- block with name and description)" unless parts

      meta = YAML.safe_load(parts[1], permitted_classes: [Date, Time]) # e.g. "created: 2026-11-03"
      raise ArgumentError, "frontmatter is not a list of key: value lines" unless meta.is_a?(Hash)

      check_name(meta["name"])
      raise ArgumentError, "name #{meta["name"]} doesn't match its folder" unless meta["name"] == folder

      # Multi-line YAML descriptions (as some Claude Code skills have) are folded onto one line.
      description = meta["description"].to_s.gsub(/\s+/, " ").strip
      raise ArgumentError, "no description" if description.empty?

      Skill.new(name: meta["name"], description: description, path: path, body: parts[2].strip)
    rescue Psych::Exception => e
      raise ArgumentError, "bad YAML in frontmatter: #{e.message}"
    end

    def check_name(name)
      return if name.is_a?(String) && name.length <= MAX_NAME && name.match?(NAME)

      raise ArgumentError, "name #{name.inspect} must be lowercase letters, digits and hyphens, " \
                           "at most #{MAX_NAME} characters"
    end

    # The system prompt's skill section; empty when there are no skills.
    def prompt(skills)
      return "" if skills.empty?

      "\n\nSkills hold instructions for specific tasks. When a task matches a skill's description, " \
        "call load_skill first and follow it.\n#{skills.map { |s| "- #{s.name}: #{s.description}" }.join("\n")}"
    end

    # Where create_skill writes a skill: the path agm's guard is asked about.
    def skill_path(name)
      check_name(name)
      Workspace.resolve(File.join(dir, name, "SKILL.md"))
    end

    TOOLS = [
      tool(
        name: "load_skill",
        description: "Load a skill's instructions by name. Returns its SKILL.md and the absolute " \
                     "paths of the skill's other files: read those with read_file (inside the " \
                     "workspace) or bash, and run scripts with bash.",
        schema: {type: "object", properties: {name: {type: "string"}}, required: ["name"]}
      ) do |input|
        skills, = scan
        skill = skills.find { |s| s.name == input.fetch(:name) }
        raise ArgumentError, "no skill #{input[:name]} (skills: #{skills.map(&:name).join(", ")})" unless skill

        folder = File.dirname(skill.path)
        others = Dir.glob("**/*", base: folder).sort
                    .reject { |f| f == "SKILL.md" || File.directory?(File.join(folder, f)) }
                    .map { |f| "- #{File.join(folder, f)}" }
        others.empty? ? skill.body : "#{skill.body}\n\nOther files in this skill:\n#{others.join("\n")}"
      end,

      tool(
        name: "create_skill",
        description: "Create a skill, or replace one with the same name, in the project's " \
                     ".agents/skills/<name>/SKILL.md. Use it when the user asks to turn work into a " \
                     "skill, such as what was done in this conversation. Write instructions a fresh " \
                     "session can follow with no other context: the steps that worked, commands to " \
                     "run, pitfalls, and how to check the result. Add extra files (references, " \
                     "scripts) to the folder afterwards with write_file.",
        schema: {
          type: "object",
          properties: {
            name: {type: "string", description: "Lowercase letters, digits and hyphens, at most 64 characters"},
            description: {type: "string", description: "One line: what the skill does and when to use it. " \
                                                       "Until the skill is loaded, this is all the model sees."},
            instructions: {type: "string", description: "The Markdown body of SKILL.md"}
          },
          required: %w[name description instructions]
        },
        destructive: true,
        preview: ->(i) { "#{i[:name]}: #{i[:description]}\n#{preview_head(i[:instructions])}" },
        guard: ->(i) { skill_path(i.fetch(:name)) }
      ) do |input|
        name = input.fetch(:name)
        description = input.fetch(:description).strip
        check_name(name)
        raise ArgumentError, "description must be one line" if description.empty? || description.include?("\n")
        raise ArgumentError, "description is over #{MAX_DESCRIPTION} characters" if description.length > MAX_DESCRIPTION

        path = skill_path(name)
        existed = File.exist?(path)
        FileUtils.mkdir_p(File.dirname(path))
        meta = YAML.dump("name" => name, "description" => description) # quotes whatever needs it
        File.write(path, "#{meta}---\n\n#{input.fetch(:instructions).strip}\n")
        "#{existed ? "Replaced" : "Created"} skill #{name} in #{Workspace.relative(path)}. " \
          "It is listed in the system prompt from the next turn."
      end
    ].freeze
  end
end
