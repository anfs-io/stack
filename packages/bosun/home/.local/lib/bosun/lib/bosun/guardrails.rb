# frozen_string_literal: true

require "reline"
require_relative "term"

module Bosun
  # Counts model calls (steps) and tokens, from each response's usage.
  class Tally
    include Term

    attr_reader :steps, :phase_steps, :input, :output, :cache_read, :cache_write

    def initialize
      @steps = @phase_steps = @input = @output = @cache_read = @cache_write = 0
    end

    # +step+ is false for calls that aren't model turns, such as a compaction request.
    # When usage has iterations (e.g. a compaction call), they hold the real counts: the
    # top-level fields leave the summarization call out.
    def add(usage, step: true)
      @steps += 1 if step
      parts = usage.respond_to?(:iterations) && usage.iterations&.any? ? usage.iterations : [usage]
      parts.each do |u|
        @input += u.input_tokens.to_i
        @output += u.output_tokens.to_i
        @cache_read += u.cache_read_input_tokens.to_i # nil when caching isn't in play
        @cache_write += u.cache_creation_input_tokens.to_i
      end
    end

    # Adds another tally's counts. A phase's steps are kept apart from the lead's own steps,
    # so the step limit stays per agent while its tokens count toward the turn.
    def merge(other, phase: false)
      if phase
        @phase_steps += other.steps + other.phase_steps
      else
        @steps += other.steps
        @phase_steps += other.phase_steps
      end
      @input += other.input
      @output += other.output
      @cache_read += other.cache_read
      @cache_write += other.cache_write
      self
    end

    def tokens = @input + @output + @cache_read + @cache_write

    def to_s
      phases = @phase_steps.positive? ? " (+#{@phase_steps} in phases)" : ""
      "steps #{@steps}#{phases} · in #{k(@input)} · out #{k(@output)} · cache r #{k(@cache_read)} w #{k(@cache_write)}"
    end
  end

  # One turn's spending, with limits. Phases' tokens count toward the token limit.
  class Budget < Tally
    def initialize(max_steps:, max_tokens:)
      super()
      @max_steps = max_steps
      @max_tokens = max_tokens
    end

    # Why the turn must stop, or nil if there's budget left.
    def exhausted
      if @steps >= @max_steps then "step limit (#{@max_steps}) reached"
      elsif tokens >= @max_tokens then "token limit (#{k(@max_tokens)}) reached: #{k(tokens)} used"
      end
    end
  end

  # Asks the person before a destructive tool runs. One instance per session, so "a" sticks.
  class Gate
    include Term

    # +yolo+ is called on each check, so /settings yolo takes effect at once. +ask+ reads the
    # answer (Reline at the terminal; tests give their own).
    def initialize(yolo: -> { false }, ask: ->(prompt) { Reline.readline(prompt) })
      @yolo = yolo
      @ask = ask
      @always = [] # [tool name, approval key] pairs allowed for the rest of the session
    end

    # +indent+ matches the asking agent's output, so a phase's prompt sits inside the phase.
    def allow?(tool, input, indent: "")
      # A tool with an approval key (bash: the exact command) is allowed per key, not per tool,
      # so "a" for "git status" doesn't allow every later command.
      approval = [tool.name, tool.approval_key(input)]
      return true if @yolo.call || @always.include?(approval)

      always = approval[1] ? "a = always this exact call" : "a = always #{tool.name}"
      puts "#{indent}#{YELLOW}#{BOLD}#{tool.name}#{RESET} wants to run:"
      puts tool.preview(input).gsub(/^/, "#{indent}  ")
      case @ask.call("#{indent}#{YELLOW}Allow? [y/N/a] (#{always})#{RESET} ").to_s.strip.downcase
      when "y" then true
      when "a"
        @always << approval
        true
      else false # includes blank, anything else, and Ctrl-D (nil)
      end
    end
  end
end
