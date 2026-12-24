# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class SettingsTest < Test
    def config(name, text)
      path = File.join(tmp, "config/bosun", name)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, text)
    end

    def load(flags = {})
      settings = nil
      @warnings = capture_err { settings = Settings.load(flags) }
      settings
    end

    def sources(settings) = settings.rows.to_h { |name, _, source, _| [name, source] }

    test "uses the defaults when nothing is set" do
      settings = load
      assert_equal "claude-haiku-5-5", settings["BOSUN_MODEL"]
      assert_equal 25, settings["BOSUN_MAX_STEPS"]
      assert_equal 12, settings["BOSUN_PHASE_MAX_STEPS"]
      assert_equal 300_000, settings["BOSUN_MAX_TOKENS"]
      assert_equal 90_000, settings["BOSUN_COMPACT_AT"]
      assert_equal 20_000, settings["BOSUN_MAX_RESULT"]
      assert_equal 32_000, settings["BOSUN_MAX_OUTPUT"]
      refute settings["yolo"]
      refute settings["BOSUN_LOG"]
      assert_nil settings["ANTHROPIC_BASE_URL"]
      assert_nil settings["toolset"]
      assert_equal "default", sources(settings)["BOSUN_MODEL"]
    end

    test "takes the command line over the environment, the environment over the files, the local file over bosun.env" do
      config("bosun.local.env", "BOSUN_MAX_STEPS=7\n")
      config("bosun.env", "BOSUN_MAX_STEPS=9\nBOSUN_COMPACT_AT=5000\nBOSUN_MODEL=from-file\nBOSUN_MAX_RESULT=4\n")
      ENV["BOSUN_MODEL"] = "from-environment"
      ENV["BOSUN_MAX_RESULT"] = "5"
      settings = load("yolo" => true, "BOSUN_MAX_RESULT" => "6")

      assert_equal([7, 5000, "from-environment", 6],
                   %w[BOSUN_MAX_STEPS BOSUN_COMPACT_AT BOSUN_MODEL BOSUN_MAX_RESULT].map { |n| settings[n] })
      assert_equal({"BOSUN_MAX_STEPS" => "bosun.local.env", "BOSUN_COMPACT_AT" => "bosun.env",
                    "BOSUN_MODEL" => "environment", "BOSUN_MAX_RESULT" => "command line", "yolo" => "command line"},
                   sources(settings).slice("BOSUN_MAX_STEPS", "BOSUN_COMPACT_AT", "BOSUN_MODEL", "BOSUN_MAX_RESULT", "yolo"))
    end

    test "reads quoted values, comments and blank lines, and expands ~, evaluating nothing" do
      config("bosun.env", "# a comment\n\n#BOSUN_MAX_STEPS=3\nBOSUN_MODEL=\"quoted model\"\n" \
                          "ANTHROPIC_BASE_URL='~/socket'\nBOSUN_LOG=on\nBOSUN_COMPACT_AT=$(echo 1)\n")
      error = assert_raises(ArgumentError) { load }
      assert_match(/BOSUN_COMPACT_AT must be a positive whole number/, error.message)
      config("bosun.env", "BOSUN_MODEL=\"quoted model\"\nANTHROPIC_BASE_URL=~/socket\nBOSUN_LOG=on\n")
      settings = load
      assert_equal "quoted model", settings["BOSUN_MODEL"]
      assert_equal File.join(Dir.home, "socket"), settings["ANTHROPIC_BASE_URL"]
      assert settings["BOSUN_LOG"]
      assert_equal 25, settings["BOSUN_MAX_STEPS"]
    end

    test "reads the files from XDG_CONFIG_HOME, or ~/.config" do
      ENV.delete("XDG_CONFIG_HOME")
      path = File.join(Dir.home, ".config/bosun/bosun.env")
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "BOSUN_MAX_STEPS=4\n")
      assert_equal 4, load["BOSUN_MAX_STEPS"]
    end

    test "warns about a key in a file and ignores it, and about unknown names and bad lines" do
      config("bosun.local.env", "ANTHROPIC_API_KEY=sk-ant-oops\nAGENT_MODEL=x\nnot a setting\n")
      settings = load
      assert_includes @warnings, "bosun.local.env holds ANTHROPIC_API_KEY, ignored"
      assert_includes @warnings, "unknown setting AGENT_MODEL"
      assert_includes @warnings, "bosun.local.env:3: not NAME=value"
      refute_includes @warnings, "sk-ant-oops"
      assert_equal "(unset)", settings.show("ANTHROPIC_API_KEY")
    end

    test "takes the key from the environment only" do
      ENV["ANTHROPIC_API_KEY"] = "sk-ant-api03-abcdefghijkl-WXYZ"
      settings = load
      assert_equal "environment", sources(settings)["ANTHROPIC_API_KEY"]
      assert_equal "sk-ant-…WXYZ", settings.show("ANTHROPIC_API_KEY")
    end

    test "rejects values of the wrong kind at load" do
      ENV["BOSUN_MAX_STEPS"] = "lots"
      error = assert_raises(ArgumentError) { load }
      assert_match(/positive whole number/, error.message)
    end

    test "set casts and records a session change" do
      settings = load
      assert_equal 1000, settings.set("BOSUN_MAX_STEPS", "1_000")
      assert settings.set("yolo", "on")
      assert_equal "session", sources(settings)["BOSUN_MAX_STEPS"]
    end

    test "set restores a default" do
      settings = load
      settings.set("BOSUN_MAX_STEPS", "3")
      assert_equal 25, settings.set("BOSUN_MAX_STEPS", "default")
    end

    test "set rejects bad values, unknown names and read-only settings" do
      settings = load
      {%w[BOSUN_MAX_STEPS 0] => /positive/, %w[yolo maybe] => /on or off/, %w[NOPE 1] => /unknown setting/,
       ["root", "/"] => /can't be changed/, %w[ANTHROPIC_API_KEY x] => /can't be changed/,
       ["BOSUN_MODEL", " "] => /give a value/}.each do |(name, value), message|
        assert_match message, assert_raises(ArgumentError) { settings.set(name, value) }.message
      end
    end

    test "rebuilds the client when the base URL changes" do
      ENV["ANTHROPIC_API_KEY"] = "test-key"
      settings = load
      first = settings.client
      assert_same first, settings.client
      settings.set("ANTHROPIC_BASE_URL", "http://localhost:9999")
      refute_same first, settings.client
      assert_equal "http://localhost:9999", settings.client.base_url.to_s.chomp("/")
    end

    test "has no credential problem with a key or a token in the environment" do
      ENV["ANTHROPIC_API_KEY"] = "test-key"
      assert_nil load.credential_problem
      ENV.delete("ANTHROPIC_API_KEY")
      ENV["ANTHROPIC_AUTH_TOKEN"] = "test-token"
      assert_nil load.credential_problem
    end

    test "says in one line when there is no credential at all" do
      problem = load.credential_problem
      assert_match(/\Ano Anthropic credential: set ANTHROPIC_API_KEY/, problem)
      refute_includes problem, "\n"
    end

    test "show masks the key and shows booleans and empty values plainly" do
      ENV["ANTHROPIC_API_KEY"] = "sk-ant-api03-abcdefghijkl-WXYZ"
      settings = load
      assert_equal "sk-ant-…WXYZ", settings.show("ANTHROPIC_API_KEY")
      assert_equal "off", settings.show("yolo")
      assert_equal "(unset)", settings.show("ANTHROPIC_BASE_URL")
      assert_equal "(none)", settings.show("toolset")
    end

    SHIPPED = File.expand_path("../../../../.config/bosun/bosun.env", __dir__)

    test "the shipped bosun.env says every setting, commented out at its default" do
      text = File.read(SHIPPED)
      Settings::FILE_SETTINGS.reject { |n| Settings::SPEC[n][0] == :secret }.each do |name|
        default = Settings::SPEC[name][1]
        shown = {true => "on", false => "off", nil => ""}.fetch(default, default.to_s)
        assert_includes text, "\n##{name}=#{shown}\n", "#{name} in bosun.env"
      end
      FileUtils.mkdir_p(File.join(tmp, "config/bosun"))
      FileUtils.cp(SHIPPED, File.join(tmp, "config/bosun/bosun.env"))
      load
      assert_equal "", @warnings
    end

    test "the shipped bosun.env accounts for every BOSUN_ variable the code reads" do
      text = File.read(SHIPPED)
      code = Dir[File.expand_path("../{lib,exe}/**/*", __dir__)].select { |f| File.file?(f) }.map { |f| File.read(f) }.join
      code.scan(/\b(BOSUN_[A-Z_]+)\b/).flatten.uniq.each do |name|
        assert_match(/^#(?: )?#{name}[=:]/, text, "#{name} is not in bosun.env")
      end
    end
  end
end
