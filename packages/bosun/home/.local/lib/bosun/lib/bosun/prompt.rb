# frozen_string_literal: true

require_relative "coding"
require_relative "skills"
require_relative "space_context"
require_relative "state"
require_relative "workspace"

module Bosun
  # The system prompt, rebuilt at the start of each turn: bosun's own text, the add-on's (it may
  # hold the date) and the agent's role, the person's and the project's instructions, the
  # space's context, and the skill list, read from disk, so a skill created mid-session shows up
  # next turn.
  module Prompt
    module_function

    # The person's instructions for bosun: agm apply links the person's file here.
    def user_instructions = File.join(State.config_dir, "AGENTS.md")

    # The project's instructions.
    def project_instructions = File.join(Workspace.root, "AGENTS.md")

    # The instructions' section: each file that is there and not empty, the person's first.
    def instructions
      [[user_instructions, "The person's instructions"],
       [project_instructions, "The project's instructions (AGENTS.md in the workspace root)"]].map do |path, title|
        text = File.file?(path) ? Workspace.utf8(File.read(path)).strip : ""
        text.empty? ? "" : "\n\n# #{title}\n#{text}"
      end.join
    end

    # A lambda that builds the prompt. +role+ is the lead's or a phase's text; +extra+ a lambda
    # whose text follows it (headless mode's); +context+ the space's context texts.
    def builder(role:, addon: nil, extra: -> { "" }, context: [])
      lambda do
        [Coding.prompt, addon&.prompt, role].compact.join(" ") + extra.call + instructions +
          SpaceContext.prompt(context) + Skills.prompt(Skills.scan.first)
      end
    end
  end
end
