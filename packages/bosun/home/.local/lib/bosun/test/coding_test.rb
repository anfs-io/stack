# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class CodingTest < Test
    def refused(pattern, &)
      assert_match pattern, assert_raises(ArgumentError, &).message
    end

    def five_lines = write("f.txt", (1..5).map { |n| "line #{n}\n" }.join)

    test "read_file reads the whole file" do
      five_lines
      assert_equal read("f.txt"), call_tool("read_file", path: "f.txt")
    end

    test "read_file reads a line range with a header" do
      five_lines
      assert_equal "[lines 2-3 of 5]\nline 2\nline 3\n", call_tool("read_file", path: "f.txt", offset: 2, limit: 2)
    end

    test "read_file copes with a range past the end" do
      five_lines
      assert_equal "[line 9 is past the end: the file has 5 lines]", call_tool("read_file", path: "f.txt", offset: 9)
    end

    test "read_file refuses a folder" do
      FileUtils.mkdir_p(File.join(root, "dir"))
      refused(/is a directory/) { call_tool("read_file", path: "dir") }
    end

    test "write_file creates missing folders and reports the bytes written" do
      assert_equal "Wrote 5 bytes to a/b/c.txt", call_tool("write_file", path: "a/b/c.txt", content: "hello")
      assert_equal "hello", read("a/b/c.txt")
    end

    test "write_file refuses paths outside the workspace" do
      refused(/outside/) { call_tool("write_file", path: "../x", content: "") }
    end

    test "write_file previews the path, line count and first lines" do
      assert_equal "a.rb (2 lines)\nx\ny", tools["write_file"].preview(path: "a.rb", content: "x\ny\n")
    end

    def a_rb = write("a.rb", "def foo\n  1\nend\n\ndef bar\n  foo\nend\n")
    def edit(**input) = call_tool("edit_file", path: "a.rb", **input)

    test "edit_file replaces a unique match and reports its line" do
      a_rb
      assert_equal "Edited a.rb at line 5", edit(old_text: "def bar", new_text: "def baz")
      assert_includes read("a.rb"), "def baz\n  foo"
    end

    test "edit_file refuses an ambiguous match, with the count" do
      a_rb
      refused(/occurs 2 times/) { edit(old_text: "foo", new_text: "qux") }
      assert_includes read("a.rb"), "def foo"
    end

    test "edit_file replaces every match with replace_all" do
      a_rb
      assert_equal "Edited a.rb at line 1 (2 replacements)", edit(old_text: "foo", new_text: "qux", replace_all: true)
      refute_includes read("a.rb"), "foo"
    end

    test "edit_file refuses text that isn't in the file" do
      a_rb
      refused(/not found/) { edit(old_text: "nope", new_text: "x") }
    end

    test "edit_file refuses empty or unchanged text" do
      a_rb
      refused(/empty/) { edit(old_text: "", new_text: "x") }
      refused(/the same/) { edit(old_text: "end", new_text: "end", replace_all: true) }
    end

    test "edit_file refuses a missing file" do
      refused(/not a file/) { call_tool("edit_file", path: "nope.rb", old_text: "a", new_text: "b") }
    end

    test "edit_file writes backslashes in new_text literally" do
      a_rb
      edit(old_text: "def bar", new_text: "def bar \\1 \\\\0")
      assert_includes read("a.rb"), "def bar \\1 \\\\0\n"
    end

    test "edit_file keeps the file's last newline" do
      write("b.txt", "one\ntwo\n")
      call_tool("edit_file", path: "b.txt", old_text: "two", new_text: "three")
      assert_equal "one\nthree\n", read("b.txt")
    end

    test "edit_file previews the line and the -/+ lines" do
      a_rb
      preview = tools["edit_file"].preview(path: "a.rb", old_text: "def bar", new_text: "def baz").gsub(/\e\[[0-9;]*m/, "")
      assert_equal "a.rb:5\n- def bar\n+ def baz", preview
    end

    test "edit_file says in the preview when the text isn't found" do
      a_rb
      assert tools["edit_file"].preview(path: "a.rb", old_text: "zzz",
                                        new_text: "y").start_with?("a.rb (old_text not found)")
    end

    def tree
      %w[a.rb lib/b.rb lib/c.txt .hidden .git/HEAD node_modules/x/y.js tmp/t vendor/bundle/g.rb vendor/keep.rb]
        .each { |p| write(p, "") }
    end

    test "list_files lists files recursively, skipping tool folders" do
      tree
      assert_equal %w[.hidden a.rb lib/b.rb lib/c.txt vendor/keep.rb], call_tool("list_files").split("\n")
    end

    test "list_files filters with a glob relative to the folder" do
      tree
      assert_equal %w[a.rb lib/b.rb vendor/keep.rb], call_tool("list_files", glob: "**/*.rb").split("\n")
      assert_equal "lib/c.txt", call_tool("list_files", path: "lib", glob: "*.txt")
    end

    test "list_files says so when nothing matches" do
      tree
      assert_equal "(no files)", call_tool("list_files", glob: "*.py")
    end

    test "list_files lists a symlinked folder without following it" do
      Dir.mktmpdir do |other|
        File.write(File.join(other, "secret"), "")
        File.symlink(other, File.join(root, "outside"))
        listing = call_tool("list_files")
        assert_includes listing, "outside/ (symlinked folder, not followed)"
        refute_includes listing, "secret"
      end
    end

    test "list_files refuses a file as the folder" do
      tree
      refused(/not a folder/) { call_tool("list_files", path: "a.rb") }
    end

    test "delete_file deletes a file" do
      write("gone.txt", "")
      assert_equal "Deleted gone.txt", call_tool("delete_file", path: "gone.txt")
      refute_path_exists File.join(root, "gone.txt")
    end

    test "delete_file refuses a folder" do
      FileUtils.mkdir_p(File.join(root, "dir"))
      refused(/is a directory/) { call_tool("delete_file", path: "dir") }
    end

    test "bash returns the status, stdout and stderr" do
      assert_equal "exit 0\nstdout:\nhi\n\nstderr:\nerr\n", call_tool("bash", command: "echo hi; echo err >&2")
    end

    test "bash passes its timeout on" do
      assert call_tool("bash", command: "sleep 3", timeout: 1).start_with?("Killed after 1s timeout.")
    end

    test "bash is approved per exact command" do
      assert_equal "ls -la", tools["bash"].approval_key(command: "  ls -la ")
      assert_equal "$ ls", tools["bash"].preview(command: "ls")
    end

    test "bash commands carry the session's environment" do
      ENV["BOSUN_SESSION_ID"] = "1234abcd-session"
      ENV["AGM_AGENT"] = "bosun"
      assert_includes call_tool("bash", command: "echo $AGM_AGENT $BOSUN_SESSION_ID"), "bosun 1234abcd-session"
    end

    test "marks write_file, edit_file, delete_file and bash destructive" do
      assert_equal %w[write_file edit_file delete_file bash], Coding::TOOLS.select(&:destructive?).map(&:name)
    end

    test "asks agm's guard about write_file, edit_file and delete_file, by real path" do
      write("real/f.txt", "")
      File.symlink(File.join(root, "real"), File.join(root, "link"))
      %w[write_file edit_file delete_file].each do |name|
        assert_equal File.join(root, "real/f.txt"), tools[name].guard_path(path: "link/f.txt")
      end
      assert_nil tools["bash"].guard_path(command: "rm -rf x")
      assert_nil tools["read_file"].guard_path(path: "a")
    end

    test "names the workspace root in its prompt" do
      assert_includes Coding.prompt, "The workspace root is #{root};"
    end
  end
end
