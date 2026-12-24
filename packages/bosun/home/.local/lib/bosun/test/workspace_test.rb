# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class WorkspaceTest < Test
    def outside(pattern = /outside/, &)
      assert_match pattern, assert_raises(ArgumentError, &).message
    end

    test "resolve resolves a path against the root" do
      write("a/b.txt", "x")
      assert_equal File.join(root, "a/b.txt"), Workspace.resolve("a/b.txt")
      assert_equal root, Workspace.resolve(".")
    end

    test "resolve accepts a path that doesn't exist yet" do
      assert_equal File.join(root, "new/dir/file.rb"), Workspace.resolve("new/dir/file.rb")
    end

    test "resolve refuses .. that leaves the root" do
      outside(/outside the workspace/) { Workspace.resolve("../outside") }
      outside { Workspace.resolve("a/../../x") }
    end

    test "resolve refuses an absolute path outside the root" do
      outside { Workspace.resolve("/etc/hosts") }
    end

    test "resolve refuses a symlink that points outside the root" do
      Dir.mktmpdir do |other|
        File.symlink(other, File.join(root, "escape"))
        outside { Workspace.resolve("escape/secret") }
      end
    end

    test "resolve accepts a symlink that stays inside the root" do
      write("real/f.txt", "x")
      File.symlink(File.join(root, "real"), File.join(root, "link"))
      assert_equal File.join(root, "real/f.txt"), Workspace.resolve("link/f.txt")
    end

    test "resolve refuses a sibling folder whose name starts with the root's" do
      outside { Workspace.resolve("#{root}-other/x") }
    end

    test "relative gives paths relative to the root, and . for the root" do
      assert_equal "a/b", Workspace.relative(File.join(root, "a/b"))
      assert_equal ".", Workspace.relative(root)
    end

    test "root= stores the real path" do
      write("real/.keep", "")
      File.symlink(File.join(root, "real"), File.join(root, "link"))
      Workspace.root = File.join(root, "link")
      assert Workspace.root.end_with?("/real")
    end

    test "shell runs in the root and returns stdout, stderr and the exit status" do
      out, err, status = Workspace.shell("pwd; echo oops >&2; exit 3", timeout: 5)
      assert_equal [root, "oops\n", "exit 3"], [out.strip, err, status]
    end

    test "shell kills a command that runs past its timeout" do
      out, _err, status = Workspace.shell("echo started; sleep 5", timeout: 1)
      assert_equal "started\n", out
      assert_match(/Killed after 1s timeout/, status)
    end

    test "shell returns valid UTF-8, even for bytes that aren't" do
      out, = Workspace.shell("printf 'h\\303\\251llo \\377'", timeout: 5)
      assert_equal Encoding::UTF_8, out.encoding
      assert_predicate out, :valid_encoding?
      assert out.start_with?("héllo")
    end

    test "shell doesn't wait for a background job that holds the output open" do
      started = Time.now
      out, _err, status = Workspace.shell("echo hi; sleep 5 &", timeout: 10)
      assert_equal "hi\n", out
      assert_match(/exit 0.*background process/, status)
      assert_operator Time.now - started, :<, 4
    end

    test "shell kills the command and raises a Stop again (a signal in headless mode)" do
      thread = Thread.new do
        Thread.current.report_on_exception = false
        Workspace.shell("echo started; sleep 30", timeout: 60)
      end
      sleep 0.3
      started = Time.now
      thread.raise(Stop, "SIGTERM")
      assert_raises(Stop) { thread.value }
      assert_operator Time.now - started, :<, 5
    end

    test "utf8 relabels bytes as UTF-8 and replaces invalid ones" do
      assert_equal "café �", Workspace.utf8("caf\xC3\xA9 \xFF".b)
      assert_equal "", Workspace.utf8(nil)
    end
  end
end
