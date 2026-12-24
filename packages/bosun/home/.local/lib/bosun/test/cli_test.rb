# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class CLITest < Test
    test "parses the flags into settings names" do
      flags = CLI.parse(%w[--root /x --model claude-opus-5-5 --toolset tasks --yolo --headless])
      assert_equal({"root" => "/x", "BOSUN_MODEL" => "claude-opus-5-5", "toolset" => "tasks", "yolo" => true,
                    "headless" => true}, flags)
    end

    test "prints the help and returns 0, or the help and 2 for a bad flag or argument" do
      out = capture { assert_equal 0, CLI.parse(["--help"]) }
      assert_includes out, CLI::USAGE
      assert_includes out, "--headless"
      err = capture_err { assert_equal 2, CLI.parse(["--nope"]) }
      assert_includes err, "invalid option: --nope"
      capture_err { assert_equal 2, CLI.parse(%w[--toolset other]) }
      assert_includes capture_err { assert_equal 2, CLI.parse(["extra"]) }, "unexpected arguments: extra"
    end

    test "--model is the run's model, from the command line" do
      settings = Settings.load({"BOSUN_MODEL" => "claude-opus-5-5"})
      assert_equal "claude-opus-5-5", settings["BOSUN_MODEL"]
      assert_equal "command line", settings.rows.find { |r| r[0] == "BOSUN_MODEL" }[2]
    end

    test "refuses a root that isn't a folder, and a run with no credential" do
      assert_includes capture_err { assert_equal 1, CLI.main(["--root", File.join(tmp, "nope")]) }, "is not a directory"
      err = capture_err { assert_equal 1, CLI.main(["--root", root, "--headless"]) }
      assert_match(/\Abosun: no Anthropic credential/, err)
    end

    test "refuses a setting of the wrong kind" do
      ENV["BOSUN_MAX_STEPS"] = "lots"
      ENV["ANTHROPIC_API_KEY"] = "test-key"
      assert_includes capture_err { assert_equal 1, CLI.main(["--root", root, "--headless"]) }, "positive whole number"
    end

    test "marks the environment every tool's command inherits" do
      env = {}
      CLI.mark_environment!(env)
      assert_equal %w[bosun bosun 1], env.values_at("AGM_AGENT", "DSM_AGENT", "BOSUN")
      assert_match(/\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/, env["BOSUN_SESSION_ID"])
    end
  end
end
