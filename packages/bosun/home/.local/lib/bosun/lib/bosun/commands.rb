# frozen_string_literal: true

require_relative "guardrails"
require_relative "context"
require_relative "workspace"
require_relative "skills"
require_relative "session"
require_relative "settings"
require_relative "term"

module Bosun
  # Slash commands: input like "/usage" runs here and never reaches the model.
  class Commands
    include Term

    HELP = {
      "/usage" => "Tokens used this session (phases included), with an estimated cost",
      "/compact" => "Summarize the conversation now, whatever BOSUN_COMPACT_AT says",
      "/clear" => "Forget the conversation and start a new session",
      "/resume" => "List saved sessions; /resume N picks one up again",
      "/settings" => "Show settings; /settings NAME VALUE changes one for this session",
      "/skills" => "List the skills (.agents/skills, ~/.agents/skills), and any skipped with the reason",
      "/help" => "List these commands",
      "! cmd" => "Run a shell command in the workspace; the model sees it with your next message"
    }.freeze
    NAMES = HELP.keys.grep(%r{\A/}).freeze
    SHELL_TIMEOUT = 300 # seconds; Ctrl-C stops a command sooner
    RESUME_LIST = 10    # sessions /resume lists

    # List prices in USD per million tokens: [input, output, cache read]. Cache writes are
    # 1.25x input (5-minute TTL). From the claude-api skill's model table (cached 2026-11-03);
    # check https://platform.claude.com/docs/en/about-claude/pricing before trusting them.
    PRICES = {
      "claude-haiku-5-5" => [0.10, 0.50, 0.01],
      "claude-sonnet-5-5" => [2.00, 10.00, 0.10],
      "claude-opus-5-5" => [4.00, 20.00, 0.20],
      "claude-fable-5-2" => [8.00, 40.00, 0.20]
    }.freeze

    # A command is "/word" with no further slash, so a message starting with a path such as
    # "/etc/hosts: what is this?" still goes to the model.
    def self.command?(line) = line.match?(%r{\A/[a-z]+(\s|\z)})

    # The session being saved: replaced by /clear and /resume.
    attr_reader :session

    def initialize(agent:, messages:, settings:)
      @agent = agent
      @messages = messages # the conversation, changed in place
      @settings = settings
      @session = Session.new(toolset: settings["toolset"])
      @spent = Tally.new # every turn's spending, phases included
      @turns = 0
      @cost = 0.0          # priced per turn, at the model that turn ran on
      @unpriced = []       # models seen without a price table
      @shell_log = []      # "!" commands not yet sent to the model
    end

    # "! cmd": runs the command now and shows the output. The model sees it with the next message.
    def shell(line)
      command = line.delete_prefix("!").strip
      return puts("usage: ! <command>   (runs with bash in the workspace root)") if command.empty?

      out, err, status = Workspace.shell(command, timeout: SHELL_TIMEOUT)
      print out
      print "#{RED}#{err}#{RESET}" unless err.empty?
      puts "#{DIM}#{status}#{RESET}" unless status == "exit 0"
      body = Context.fit("#{out}#{"\nstderr:\n#{err}" unless err.empty?}", @settings["BOSUN_MAX_RESULT"])
      @shell_log << "<shell command=#{command.inspect} status=#{status.inspect}>\n#{body.chomp}\n</shell>"
    end

    # The next user message, with any "!" commands since the last one put in front of it.
    def user_message(input)
      return input if @shell_log.empty?

      "The user ran these shell commands themselves (output shown to them already):\n" \
        "#{@shell_log.join("\n")}\n\n#{input}"
    end

    # Call once the message from user_message is safely in the history.
    def shell_sent! = @shell_log.clear

    # Saves the conversation, after a turn or a compaction. Nothing is written until there is
    # something to save.
    def save_session
      @session.save(@messages, model: @settings["BOSUN_MODEL"]) unless @messages.empty?
    end

    # Records a finished turn's (or a failed turn's partial) spending.
    def turn_done(tally)
      @turns += 1
      record(tally) if tally
    end

    def call(line)
      name, *args = line.split
      case name
      when "/usage" then usage
      when "/compact" then compact
      when "/clear" then clear
      when "/resume" then resume(*args)
      when "/settings" then settings(*args)
      when "/skills" then skills
      when "/help" then help
      else
        puts "Unknown command #{name}."
        help
      end
    end

    # Tab completion. +target+ is the word under the cursor, +before+ the text ahead of it.
    def complete(target, before, root)
      if before.strip.empty? && target.start_with?("/")
        NAMES.grep(/\A#{Regexp.escape(target)}/)
      elsif before.strip == "/settings"
        Settings::SPEC.keys.grep(/\A#{Regexp.escape(target)}/i)
      elsif before.strip == "/settings yolo"
        %w[on off].grep(/\A#{Regexp.escape(target)}/)
      else
        Dir.glob("#{target.gsub(/[\[\]{}*?\\]/) { "\\#{_1}" }}*", File::FNM_DOTMATCH, base: root)
           .reject { |p| %w[. ..].include?(File.basename(p)) }
           .map { |p| File.directory?(File.join(root, p)) ? "#{p}/" : p }
      end
    end

    private

    def record(tally)
      @spent.merge(tally)
      model = @settings["BOSUN_MODEL"]
      if (price = PRICES[model])
        input, output, read = price
        @cost += ((tally.input * input) + (tally.cache_write * input * 1.25) +
                  (tally.cache_read * read) + (tally.output * output)) / 1_000_000.0
      elsif tally.tokens.positive?
        @unpriced |= [model]
      end
    end

    def usage
      puts "session · #{@turns} turn#{"s" unless @turns == 1} · #{@spent}"
      if @unpriced.empty?
        puts "#{DIM}estimated cost ≈ $#{format("%.4f", @cost)} at list prices " \
             "(an estimate: prices are hard-coded and may be out of date)#{RESET}"
      else
        puts "#{DIM}estimated cost ≈ $#{format("%.4f", @cost)}, not counting turns on " \
             "#{@unpriced.join(", ")} (no price table)#{RESET}"
      end
    end

    def compact
      tally = @agent.compact_now(@messages)
      return puts("Nothing to compact yet.") unless tally

      record(tally)
      puts "#{DIM}#{tally}#{RESET}"
      save_session
    end

    def clear
      @messages.clear
      @shell_log.clear
      @agent.reset!
      @session = Session.new(toolset: @settings["toolset"])
      puts "Conversation cleared; this is a new session. (The old one is in /resume; usage is kept: see /usage.)"
    end

    def resume(number = nil)
      sessions = Session.list
      return puts("No saved sessions yet.") if sessions.empty?
      return list_sessions(sessions) unless number

      chosen = sessions[number.to_i - 1] if number.to_i.positive?
      return puts("No session #{number}. #{sessions.size} saved: see /resume.") unless chosen

      @messages.replace(chosen.messages)
      @shell_log.clear
      @agent.reset!
      @session = chosen
      puts "Resumed #{chosen.title.inspect} (#{plural(chosen.turns, "turn")}). Carry on where you left off."
      return unless chosen.toolset != @settings["toolset"]

      puts "#{YELLOW}It was saved with toolset #{chosen.toolset || "(none)"}, this run has " \
           "#{@settings["toolset"] || "(none)"}: its tool calls may name tools that aren't loaded.#{RESET}"
    end

    def list_sessions(sessions)
      sessions.first(RESUME_LIST).each_with_index do |s, i|
        current = s.path == @session.path ? " #{DIM}(current)#{RESET}" : ""
        puts "  #{(i + 1).to_s.rjust(2)}  #{s.started_at.strftime("%Y-%m-%d %H:%M")}  " \
             "#{plural(s.turns, "turn").ljust(9)}  #{s.title}#{current}"
      end
      puts "  #{DIM}… and #{sessions.size - RESUME_LIST} older#{RESET}" if sessions.size > RESUME_LIST
      puts "  #{DIM}/resume N picks one up again.#{RESET}"
    end

    def plural(n, word) = "#{n} #{word}#{"s" unless n == 1}"

    def settings(name = nil, *value)
      return show_settings unless name

      name = Settings::SPEC.keys.find { |k| k.casecmp?(name) } || name
      new_value = @settings.set(name, value.join(" "))
      puts "#{name} = #{@settings.show(name)} (this session only; applies from the next turn)"
      if name == "yolo" && new_value
        puts "\e[41;97;1m yolo: destructive tools now run WITHOUT asking \e[0m"
      elsif name == "BOSUN_MODEL"
        puts "#{YELLOW}The prompt cache is per model, so the next turn re-reads the whole conversation " \
             "at full price.#{RESET}"
        unless PRICES[new_value]
          puts "#{YELLOW}No price table for #{new_value}: /usage will show tokens only for its turns.#{RESET}"
        end
      end
    rescue ArgumentError => e
      puts "#{e.message}. Changeable: #{Settings::EDITABLE.join(", ")}"
    end

    def show_settings
      rows = @settings.rows
      width = rows.map { |r| r[0].length }.max
      value_width = rows.map { |r| r[1].length }.reject { |n| n > 30 }.max # a long root doesn't widen all
      rows.each do |name, shown, source, editable|
        lock = editable ? "" : " · read-only"
        puts "  #{name.ljust(width)}  #{shown.ljust(value_width)}  #{DIM}(#{source}#{lock})#{RESET}"
      end
    end

    def skills
      found, skipped = Skills.scan
      if found.empty? && skipped.empty?
        return puts("No skills yet. Add .agents/skills/<name>/SKILL.md, or ask the agent to create one.")
      end

      width = found.map { |s| s.name.length }.max.to_i
      found.each do |s|
        text = s.description.length > 100 ? "#{s.description[0, 97]}..." : s.description
        puts "  #{s.name.ljust(width)}  #{DIM}#{text}#{RESET}"
      end
      skipped.each { |folder, why| puts "  #{RED}#{folder}: skipped, #{why}#{RESET}" }
    end

    def help
      HELP.each { |name, text| puts "  #{name.ljust(10)} #{text}" }
      puts "  #{DIM}Tab completes commands, setting names and workspace paths.#{RESET}"
    end
  end
end
