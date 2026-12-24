# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class PromptTest < Test
    def build(**) = Prompt.builder(role: "ROLE", **).call

    test "starts with bosun's text and the role" do
      assert build.start_with?("#{Coding.prompt} ROLE")
    end

    test "includes the person's and the project's instructions, when there" do
      refute_includes build, "instructions"
      FileUtils.mkdir_p(File.join(tmp, "config/bosun"))
      File.write(File.join(tmp, "config/bosun/AGENTS.md"), "Use British spelling.\n")
      write("AGENTS.md", "Run the tests with rake.\n")
      prompt = build
      person = prompt.index("# The person's instructions\nUse British spelling.")
      project = prompt.index("# The project's instructions (AGENTS.md in the workspace root)\nRun the tests with rake.")
      assert person && project && person < project
    end

    test "follows a linked instructions file and skips an empty one" do
      FileUtils.mkdir_p(File.join(tmp, "config/bosun"))
      File.write(File.join(tmp, "home/AGENTS.md"), "Linked in.")
      File.symlink(File.join(tmp, "home/AGENTS.md"), File.join(tmp, "config/bosun/AGENTS.md"))
      write("AGENTS.md", "  \n")
      assert_includes build, "Linked in."
      refute_includes build, "project's instructions"
    end

    test "adds the add-on's text, the extra text, the space's context and the skills, rebuilt each call" do
      calls = 0
      prompt = Prompt.builder(role: "ROLE", addon: Tasks, extra: -> { " EXTRA#{calls += 1}" }, context: ["wsm said"])
      first = prompt.call
      assert_includes first, "#{Tasks.prompt} ROLE EXTRA1"
      assert_includes first, "# The space's context"
      assert_includes first, "wsm said"
      write(".agents/skills/hello/SKILL.md", "---\nname: hello\ndescription: Says hello\n---\nHi\n")
      second = prompt.call
      assert_includes second, "EXTRA2"
      assert second.end_with?("- hello: Says hello")
    end
  end
end
