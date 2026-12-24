# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class StateTest < Test
    test "keys a workspace by a filename-safe slug of its root" do
      assert_equal "Users-me-my-project", State.key("/Users/me/my project")
      assert_equal "a.b_c-d", State.key("/a.b_c-d")
      assert_equal "root", State.key("/")
      refute_includes State.key(root), "/"
    end

    test "puts sessions, logs and history under XDG_STATE_HOME/bosun" do
      key = State.key(root)
      assert_equal File.join(tmp, "state/bosun/sessions", key), State.sessions_dir
      assert_equal File.join(tmp, "state/bosun/logs", key), State.logs_dir
      assert_equal File.join(tmp, "state/bosun/history", key), State.history_file
    end

    test "falls back to ~/.local/state and ~/.config" do
      ENV.delete("XDG_STATE_HOME")
      ENV["XDG_CONFIG_HOME"] = ""
      assert_equal File.join(Dir.home, ".local/state/bosun"), State.state_dir
      assert_equal File.join(Dir.home, ".config/bosun"), State.config_dir
    end
  end
end
