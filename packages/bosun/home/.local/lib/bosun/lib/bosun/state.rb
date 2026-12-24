# frozen_string_literal: true

module Bosun
  # Where bosun keeps its files, XDG style: settings and the person's instructions in
  # ${XDG_CONFIG_HOME:-~/.config}/bosun, and each workspace's sessions, request logs and input
  # history in ${XDG_STATE_HOME:-~/.local/state}/bosun, under a key made from the workspace root.
  module State
    module_function

    def config_dir = File.join(xdg("XDG_CONFIG_HOME", ".config"), "bosun")
    def state_dir = File.join(xdg("XDG_STATE_HOME", ".local/state"), "bosun")

    # A filename-safe slug of the workspace root: /Users/me/my project -> Users-me-my-project.
    def key(root = Workspace.root)
      slug = root.to_s.delete_prefix("/").gsub(/[^A-Za-z0-9._-]+/, "-").delete_suffix("-")
      slug.empty? ? "root" : slug
    end

    def sessions_dir(root = Workspace.root) = File.join(state_dir, "sessions", key(root))
    def logs_dir(root = Workspace.root) = File.join(state_dir, "logs", key(root))
    def history_file(root = Workspace.root) = File.join(state_dir, "history", key(root))

    def xdg(name, fallback)
      dir = ENV.fetch(name, "")
      dir.empty? ? File.join(Dir.home, fallback) : dir
    end
  end
end
