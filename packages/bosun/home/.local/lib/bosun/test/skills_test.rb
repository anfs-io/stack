# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class SkillsTest < Test
    def skill(folder, frontmatter, body = "Do the thing.", base: root)
      write(File.join(base, ".agents/skills/#{folder}/SKILL.md"), "---\n#{frontmatter}\n---\n\n#{body}\n")
    end

    test "finds skills in the project's .agents/skills and the person's ~/.agents/skills" do
      assert_equal File.join(root, ".agents/skills"), Skills.dir
      assert_equal File.join(Dir.home, ".agents/skills"), Skills.user_dir
      assert_equal [[], []], Skills.scan
    end

    test "parses name, description and body" do
      skill("hello", "name: hello\ndescription: Says hello")
      found, skipped = Skills.scan
      assert_equal [], skipped
      assert_equal([["hello", "Says hello", "Do the thing."]], found.map { |s| [s.name, s.description, s.body] })
    end

    test "reads the person's skills, and the project's wins a name clash" do
      skill("shared", "name: shared\ndescription: the person's", base: Dir.home)
      skill("mine", "name: mine\ndescription: only the person's", base: Dir.home)
      skill("shared", "name: shared\ndescription: the project's")
      found, = Skills.scan
      assert_equal([["mine", "only the person's"], ["shared", "the project's"]], found.map { |s| [s.name, s.description] })
    end

    test "folds a multi-line description and ignores other keys" do
      skill("multi", "name: multi\ndescription: >\n  Folded over\n  two lines\nallowed-tools: Bash")
      assert_equal "Folded over two lines", Skills.scan.first.first.description
    end

    test "accepts dates in the frontmatter" do
      skill("dated", "name: dated\ndescription: x\ncreated: 2026-11-03")
      assert_equal ["dated"], Skills.scan.first.map(&:name)
    end

    test "skips malformed skills, saying why" do
      skill("Upper", "name: Upper\ndescription: x")
      skill("mismatch", "name: other\ndescription: x")
      skill("nodesc", "name: nodesc")
      skill("badyaml", "name: [unclosed")
      write(".agents/skills/plain/SKILL.md", "no frontmatter\n")
      found, skipped = Skills.scan
      assert_equal [], found
      reasons = skipped.to_h
      {"Upper" => /lowercase/, "mismatch" => /doesn't match its folder/, "nodesc" => /no description/,
       "badyaml" => /bad YAML/, "plain" => /no frontmatter/}.each { |folder, why| assert_match why, reasons[folder] }
    end

    test "lists skills for the system prompt, or nothing" do
      assert_equal "", Skills.prompt([])
      skill("hello", "name: hello\ndescription: Says hello")
      assert Skills.prompt(Skills.scan.first).end_with?("call load_skill first and follow it.\n- hello: Says hello")
    end

    test "load_skill returns the body and the absolute paths of the skill's other files" do
      skill("hello", "name: hello\ndescription: x", "# Hello")
      write(".agents/skills/hello/ref.md", "")
      write(".agents/skills/hello/scripts/run.sh", "")
      folder = File.join(root, ".agents/skills/hello")
      assert_equal "# Hello\n\nOther files in this skill:\n- #{folder}/ref.md\n- #{folder}/scripts/run.sh",
                   call_tool("load_skill", name: "hello")
    end

    test "load_skill loads a skill of the person's, outside the workspace" do
      skill("theirs", "name: theirs\ndescription: x", "# Theirs", base: Dir.home)
      write(File.join(Dir.home, ".agents/skills/theirs/notes.md"), "")
      assert_equal "# Theirs\n\nOther files in this skill:\n- #{Dir.home}/.agents/skills/theirs/notes.md",
                   call_tool("load_skill", name: "theirs")
    end

    test "load_skill names the skills there are when asked for a missing one" do
      skill("hello", "name: hello\ndescription: x")
      error = assert_raises(ArgumentError) { call_tool("load_skill", name: "nope") }
      assert_equal "no skill nope (skills: hello)", error.message
    end

    test "create_skill writes a SKILL.md in the project's .agents/skills that parses back" do
      result = call_tool("create_skill", name: "deploy-app", description: "Deploys: the app #1", instructions: "1. Do x\n")
      assert result.start_with?("Created skill deploy-app in .agents/skills/deploy-app/SKILL.md.")
      found = Skills.scan.first.first
      assert_equal ["deploy-app", "Deploys: the app #1", "1. Do x"], [found.name, found.description, found.body]
    end

    test "create_skill replaces an existing skill" do
      call_tool("create_skill", name: "x", description: "v1", instructions: "a")
      assert call_tool("create_skill", name: "x", description: "v2", instructions: "b").start_with?("Replaced")
      assert_equal "v2", Skills.scan.first.first.description
    end

    test "create_skill validates the name and description" do
      {{name: "Bad_Name", description: "d"} => /lowercase/, {name: "a" * 65, description: "d"} => /64/,
       {name: "x", description: "two\nlines"} => /one line/, {name: "x", description: "d" * 1025} => /1024/}
        .each do |input, message|
          assert_match message, assert_raises(ArgumentError) {
            call_tool("create_skill", **input, instructions: "i")
          }.message
        end
    end

    test "create_skill previews the name, description and instructions" do
      assert_equal "n: d\nstep 1", tools["create_skill"].preview(name: "n", description: "d", instructions: "step 1")
    end

    test "create_skill asks the guard about the SKILL.md it would write" do
      assert_equal File.join(root, ".agents/skills/x/SKILL.md"), tools["create_skill"].guard_path(name: "x")
      assert_raises(ArgumentError) { tools["create_skill"].guard_path(name: "../x") }
    end
  end
end
