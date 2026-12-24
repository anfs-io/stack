# frozen_string_literal: true

require "anthropic"
require "fileutils"
require "json"
require "time"
require_relative "state"

module Bosun
  # A saved conversation: one JSON file in the workspace's sessions folder (State.sessions_dir,
  # under ${XDG_STATE_HOME:-~/.local/state}/bosun), rewritten after every turn, so a session can
  # be picked up again with /resume. With BOSUN_LOG on, every request and response also goes to
  # the workspace's logs folder, <session>.jsonl.
  class Session
    TITLE_LENGTH = 60

    attr_reader :path, :title, :turns, :toolset, :started_at

    def self.dir = State.sessions_dir
    def self.log_dir = State.logs_dir

    # Saved sessions, newest first. Files that can't be read are left out.
    def self.list
      Dir.glob(File.join(dir, "*.json")).reverse.filter_map do |path|
        load(path)
      rescue JSON::ParserError, KeyError
        nil
      end
    end

    # A saved session, with its messages ready to send again: assistant content goes back to
    # SDK block objects, so the code that reads block.type works as it did before saving.
    def self.load(path)
      data = JSON.parse(File.read(path), symbolize_names: true)
      messages = data.fetch(:messages).map do |m|
        next m unless m[:role] == "assistant" && m[:content].is_a?(Array)

        m.merge(content: Anthropic::Models::Beta::BetaMessage.new(content: m[:content]).content)
      end
      new(path: path, toolset: data[:toolset], title: data[:title], turns: data[:turns],
          started_at: Time.iso8601(data.fetch(:started_at)), model: data[:model], messages: messages)
    end

    # The model and messages are only set for a loaded session.
    attr_reader :model, :messages

    def initialize(toolset:, path: nil, title: nil, turns: 0, started_at: Time.now, model: nil, messages: [])
      @toolset = toolset
      @path = path
      @title = title
      @turns = turns
      @started_at = started_at
      @model = model
      @messages = messages
    end

    # Called with each user prompt: counts the turn, and the first prompt becomes the title.
    def turn!(prompt)
      @turns += 1
      @title = shorten(prompt) if @title.nil?
    end

    # Writes the session, atomically. Its file is named when it's first saved.
    def save(messages, model:)
      @path ||= new_path
      FileUtils.mkdir_p(File.dirname(@path))
      data = {started_at: @started_at.iso8601, updated_at: Time.now.iso8601, model: model,
              toolset: @toolset, title: @title, turns: @turns, messages: messages}
      File.write("#{@path}.tmp", JSON.generate(data)) # SDK blocks write themselves as API JSON
      File.rename("#{@path}.tmp", @path)
    end

    # Appends one model call to the session's request log.
    def log(params, message)
      @path ||= new_path
      FileUtils.mkdir_p(self.class.log_dir)
      line = JSON.generate(time: Time.now.iso8601, request: params, response: message)
      File.write(File.join(self.class.log_dir, "#{File.basename(@path, ".json")}.jsonl"), "#{line}\n", mode: "a")
    end

    private

    def shorten(prompt)
      line = prompt.to_s.strip.lines.first.to_s.strip
      line.length > TITLE_LENGTH ? "#{line[0, TITLE_LENGTH - 1]}…" : line
    end

    # <YYYYmmdd-HHMMSS>.json, with -2, -3... if a session started in the same second.
    def new_path
      base = File.join(self.class.dir, @started_at.strftime("%Y%m%d-%H%M%S"))
      path = "#{base}.json"
      n = 1
      path = "#{base}-#{n += 1}.json" while File.exist?(path)
      path
    end
  end
end
