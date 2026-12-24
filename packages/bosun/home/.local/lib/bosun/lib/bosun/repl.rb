# frozen_string_literal: true

require "fileutils"
require "reline"
require_relative "commands"
require_relative "state"
require_relative "term"
require_relative "workspace"

module Bosun
  # Outer loop at a terminal: read a line from the person, hand the turn to Agent#run (the
  # inner loop). Slash commands and "! cmd" lines run here.
  class REPL
    include Term

    # +readline+ reads a line (Reline at the terminal; tests give their own).
    def initialize(agent:, commands:, messages:, readline: ->(prompt) { Reline.readline(prompt) })
      @agent = agent
      @commands = commands
      @messages = messages
      @readline = readline
    end

    def run
      setup_reline
      loop do
        input = read or break
        next if input.empty?
        break if %w[exit quit].include?(input)

        remember(input)
        if Commands.command?(input) then command(input)
        elsif input.start_with?("!") then @commands.shell(input) # Ctrl-C kills it, in Workspace.shell
        else turn(input)
        end
      end
      puts
      0
    end

    private

    # Tab completes commands, setting names after /settings, and otherwise workspace paths.
    # Input history is the workspace's own, in the state folder.
    def setup_reline
      Reline.completion_append_character = nil # no space after "lib/", so Tab can go on
      Reline.completion_proc = ->(target, before) { @commands.complete(target, before, Workspace.root) }
      @history = State.history_file
      return unless File.exist?(@history)

      File.readlines(@history, chomp: true).last(1000).each { |l| Reline::HISTORY << l }
    end

    # The next line, stripped; nil at Ctrl-D. Ctrl-C at the prompt clears the line.
    def read
      @readline.call("#{GREEN}you>#{RESET} ")&.strip
    rescue Interrupt
      puts
      ""
    end

    def remember(input)
      return if Reline::HISTORY.to_a.last == input # skip consecutive repeats

      Reline::HISTORY << input
      FileUtils.mkdir_p(File.dirname(@history))
      File.write(@history, "#{input}\n", mode: "a") # append now, so a crash loses nothing
    end

    def command(input)
      @commands.call(input)
    rescue Anthropic::Errors::APIError => e
      warn "API error: #{e.message}"
    rescue Interrupt
      puts "\n#{RED}Interrupted.#{RESET}"
    end

    def turn(input)
      @commands.session.turn!(input)
      @messages << {role: "user", content: @commands.user_message(input)}
      budget = @agent.run(@messages)
      @commands.shell_sent!
      puts "#{DIM}#{budget}#{RESET}"
    rescue Anthropic::Errors::APIError => e
      warn "API error: #{e.message}"
      @agent.drop_turn!(@messages) # so the history stays valid
    rescue Interrupt # Ctrl-C: keep what the turn did, and close it so history stays valid
      puts "\n#{RED}Interrupted.#{RESET}"
      @agent.interrupted!(@messages)
      @commands.shell_sent!
    ensure
      @commands.turn_done(@agent.budget) # a failed turn's calls still cost tokens
      @commands.save_session             # after every turn, failed or not
    end
  end
end
