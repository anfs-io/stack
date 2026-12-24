# frozen_string_literal: true

require_relative "input_reader"
require_relative "term"
require_relative "workspace"

module Bosun
  # A session no person types into: agm's session host (or a pipe) feeds stdin. It never
  # prompts: every tool runs without asking (file edits still pass agm's guard), and slash
  # commands and "!" lines are text for the model. Inputs and, when it holds the coordinator's
  # lease, the space's events are queued and run one turn each; the reply goes to stdout (the
  # session's log) and the session is saved after every turn.
  class Headless
    include Term

    START = "headless: tools run without asking; file edits pass agm's guard"
    PROMPT = "No person reads this terminal: you run headless. Never ask a question and wait for the " \
             "answer: none comes on this terminal. Messages arrive as input (`[agm message from " \
             "<sender>...]`) and the space's events as batches. Reply to a peer session with " \
             "`agm session send <session> \"<text>\"`; send a note to a space's coordinator with " \
             "`agm message send --to <space> \"<text>\"`. A question for the person goes out through " \
             "agm message: use the ask tool for it, never a shell command, and ask the space above you " \
             "(its coordinator reaches the person) or the one that asked you (see `agm help " \
             "coordinator` and `agm message ls --to person`). It returns at once, so carry on with " \
             "what doesn't depend on the answer."

    # +commands+ keeps the session (saving and usage); +coordinator+ is a Coordinator, or nil.
    # +out+ is where the log goes (default $stdout, where the agent prints too). +traps+ installs
    # the TERM, INT and HUP handlers (off in tests).
    def initialize(agent:, commands:, messages:, input: $stdin, coordinator: nil, quiet: 0.3,
                   out: nil, err: $stderr, traps: true)
      @agent = agent
      @commands = commands
      @messages = messages
      @input = input
      @coordinator = coordinator
      @quiet = quiet
      @out = out
      @err = err
      @traps = traps
      @queue = Thread::Queue.new
      @stdin_open = true
    end

    attr_reader :queue

    # Ends the run from another thread (tests; the signal handlers raise Stop instead).
    def stop! = @queue << :stop

    # Runs until stdin ends (or, holding the coordinator's lease, until the lease is lost),
    # or a signal. Returns the exit status, 0.
    def run
      traps = install_traps if @traps
      @err.puts START
      take_lease
      @reader = InputReader.new(@input, @queue, quiet: @quiet).start
      serve
      0
    rescue Stop
      0
    ensure
      restore_traps(traps) if traps
      @reader&.stop
      @coordinator&.stop if @coordinator&.claim
    end

    private

    def serve
      loop do
        @coordinator.resume if listening?
        case (item = @queue.pop)
        in :stop then return
        in :eof
          @stdin_open = false
          return unless listening?
        in [:lease_lost, why]
          @err.puts "coordinator: the lease of #{@coordinator.space} is lost (#{why}); not listening any more"
          return unless @stdin_open
        in [:input | :events, text]
          @coordinator&.pause if listening?
          turn(text)
        else raise ArgumentError, "unexpected input #{item.inspect}"
        end
      end
    end

    def listening? = @coordinator&.held?
    def out = @out || $stdout

    def take_lease
      return unless @coordinator&.offered?

      case @coordinator.take
      when :taken
        @err.puts "coordinator: holding the lease of #{@coordinator.space} (claim #{@coordinator.claim}); " \
                  "listening for its events"
        @coordinator.start(@queue)
      when :held
        @err.puts "coordinator: another session holds the lease of #{@coordinator.space}; not listening"
      else
        @err.puts "coordinator: #{@coordinator.problem}; not listening"
      end
    end

    # One turn; an error drops it (the history stays valid) and the run goes on.
    def turn(text)
      out.puts "#{GREEN}you>#{RESET} #{text.gsub("\n", "\n     ")}"
      @commands.session.turn!(text)
      @messages << {role: "user", content: text}
      budget = @agent.run(@messages)
      out.puts "#{DIM}#{budget}#{RESET}"
    rescue Stop
      @agent.interrupted!(@messages)
      raise
    rescue Anthropic::Errors::APIError => e
      @err.puts "API error: #{e.message}"
      @agent.drop_turn!(@messages)
    rescue StandardError => e
      @err.puts "error: #{e.class}: #{e.message}"
      @agent.drop_turn!(@messages)
    ensure
      @commands.turn_done(@agent.budget)
      @commands.save_session
      out.flush
    end

    # A signal ends the run: Stop is raised in the main thread, wherever it is (waiting for
    # input, or in a turn, which is closed as after Ctrl-C).
    def install_traps
      %w[TERM INT HUP].to_h do |signal|
        [signal, Signal.trap(signal) { raise Stop, "SIG#{signal}" }]
      end
    end

    def restore_traps(traps) = traps.each { |signal, old| Signal.trap(signal, old || "DEFAULT") }
  end
end
