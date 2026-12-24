# frozen_string_literal: true

# The tests load lib/ as exe/bosun does. They never call the API: the agent loop runs against
# FakeClient (test/support/fake_client.rb), or the real anthropic gem against FakeAPI, a local
# HTTP server (test/support/fake_api.rb). agm and wsm are never the real ones: BOSUN_AGM and
# BOSUN_WSM point at stubs a test writes, or at nothing.
$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

require "fileutils"
require "json"
require "stringio"
require "tmpdir"
require "minitest/autorun"
require "bosun"
require_relative "support/fake_client"
require_relative "support/fake_api"

module Bosun
  # Every test gets its own empty workspace, HOME and XDG folders, and its own copy of the
  # environment, so a developer's BOSUN_*, ANTHROPIC_* or AGM_* variables can't change results.
  class Test < Minitest::Test
    include ToolFactory

    CLEARED = /\A(AGENT_|BOSUN|ANTHROPIC_|AGM_|DSM_|XDG_)/

    # test "does a thing" do ... end, as the spike's specs read.
    def self.test(name, &)
      method = "test_#{name.gsub(/[^A-Za-z0-9]+/, "_")}"
      raise ArgumentError, "#{self}: two tests named #{name}" if method_defined?(method)

      define_method(method, &)
    end

    def setup
      @saved_env = ENV.to_h
      @saved_root = Workspace.root
      ENV.each_key.grep(CLEARED).each { |k| ENV.delete(k) }
      @tmp = File.realpath(Dir.mktmpdir("bosun-test"))
      %w[root home config state bin].each { |d| FileUtils.mkdir_p(File.join(@tmp, d)) }
      ENV["HOME"] = File.join(@tmp, "home")
      ENV["XDG_CONFIG_HOME"] = File.join(@tmp, "config")
      ENV["XDG_STATE_HOME"] = File.join(@tmp, "state")
      ENV["BOSUN_AGM"] = File.join(@tmp, "bin", "agm")
      ENV["BOSUN_WSM"] = File.join(@tmp, "bin", "wsm")
      Workspace.root = File.join(@tmp, "root")
    end

    def teardown
      Workspace.root = @saved_root
      ENV.replace(@saved_env)
      FileUtils.rm_rf(@tmp)
    end

    def root = Workspace.root
    attr_reader :tmp

    # Writes a file in the workspace, creating folders. Returns its full path.
    def write(path, content)
      full = File.expand_path(path, root)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, content)
      full
    end

    def read(path) = File.read(File.join(root, path))

    # Runs the block with stdout captured. Returns what was printed, without colors.
    def capture
      old = $stdout
      $stdout = StringIO.new
      yield
      $stdout.string.gsub(/\e\[[0-9;]*m/, "")
    ensure
      $stdout = old
    end

    # Runs the block with stderr captured; returns what was written.
    def capture_err
      old = $stderr
      $stderr = StringIO.new
      yield
      $stderr.string
    ensure
      $stderr = old
    end

    def tools(list = Coding::TOOLS + Skills::TOOLS + Tasks::TOOLS) = Registry.new(list)

    def call_tool(name, **input) = tools[name].call(input)

    # Writes an executable stub in the test's bin folder (BOSUN_AGM and BOSUN_WSM point there).
    def stub(name, script)
      path = File.join(@tmp, "bin", name)
      File.write(path, "#!/bin/bash\n#{script}\n")
      File.chmod(0o755, path)
      path
    end

    # A runner (Exec.run's signature) that records each argv and answers from +answers+:
    # argv => Exec::Result, or a lambda taking the argv; anything else is a missing command.
    class FakeRun
      attr_reader :calls

      def initialize(&answer)
        @answer = answer
        @calls = []
      end

      def call(argv, **opts)
        @calls << [argv, opts]
        @answer&.call(argv, opts) || Exec::Result.new("", "not found", nil)
      end

      def to_proc = method(:call).to_proc
    end

    def result(out = "", status = 0, err = "") = Exec::Result.new(out, err, status)

    # Waits up to +timeout+ seconds for the block to be true.
    def wait_for(timeout = 5)
      deadline = Time.now + timeout
      until (value = yield)
        raise Minitest::Assertion, "timed out waiting" if Time.now > deadline

        sleep 0.02
      end
      value
    end
  end
end
