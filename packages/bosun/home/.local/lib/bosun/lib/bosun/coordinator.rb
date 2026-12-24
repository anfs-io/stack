# frozen_string_literal: true

require "json"
require_relative "exec"
require_relative "workspace"

module Bosun
  # The coordinator's lease of a space, for a headless session at the space's root whose space
  # chooses bosun as its coordinator's harness. It takes the lease (agm session claim), listens
  # for the space's events (agm __listen, which keeps the cursor), and releases the lease at the
  # end. While a turn runs it doesn't listen: events that arrive meanwhile come as the next batch.
  class Coordinator
    HELD = 75  # agm session claim: another session holds the lease
    AGAIN = 3  # agm __listen: nothing yet, listen again
    BATCH = "[A batch of the space's events, for its coordinator. `wsm event ls` and " \
            "`agm message show <id>` read more.]"

    attr_reader :root, :space, :space_id, :claim, :problem

    # +pid+ is the session's process (the lease's holder).
    def initialize(root:, pid: Process.pid, run: Exec.method(:run), agm: -> { Exec.agm })
      @root = root
      @pid = pid
      @run = run
      @agm = agm
      @mutex = Mutex.new
      @permits = Thread::Queue.new
      @listening = @paused = @quit = @killed = @lost = false
      @child = nil
    end

    # Whether the root is a space's root whose coordinator's harness is bosun (agm --json
    # session show's harness). Records the space's name and id.
    def offered?
      return false unless File.file?(File.join(@root, "space.yml"))

      result = agm("--json", "session", "show")
      return false unless result.ran? && [0, 1].include?(result.status) # 1: no live holder

      data = JSON.parse(result.out.strip)
      return false unless data.is_a?(Hash)

      @space = data["space"]
      @space_id = data["space_id"]
      data["harness"] == "bosun"
    rescue JSON::ParserError
      false
    end

    # Takes the lease: :taken (the claim id is in #claim), :held (another session holds it) or
    # :failed (#problem says why).
    def take
      result = agm("session", "claim", "--kind", "bosun", "--pid", @pid.to_s)
      return :held if result.status == HELD

      @claim = result.out.strip if result.ran? && result.ok?
      return :taken if @claim && !@claim.empty?

      @claim = nil
      @problem = failure(result)
      :failed
    end

    def held? = !@claim.nil? && !@lost
    def lost? = @lost

    # Starts the listener thread; batches go on +queue+ as [:events, text], a lost lease as
    # [:lease_lost, why]. It listens only after #resume.
    def start(queue)
      @queue = queue
      @thread = Thread.new { listen_loop }
      self
    end

    # Listen (again), unless already listening or the lease is gone.
    def resume
      @mutex.synchronize do
        return if @listening || @quit || @lost || !@thread

        @listening = true
        @paused = false
        @permits << :go
      end
    end

    # Stop listening while a turn runs: a running agm __listen is stopped (TERM).
    def pause
      @mutex.synchronize do
        @paused = true
        @listening = false
        kill_child
      end
    end

    # Ends the listener (TERM its child) and releases the lease.
    def stop
      @mutex.synchronize do
        @quit = true
        kill_child
      end
      @permits << :quit
      @thread&.join(5)
      release
    end

    def release
      return unless @claim

      agm("session", "release", "--claim", @claim, "--reason", "session-end")
      @claim = nil
    end

    # Added to the headless system prompt while the session holds the lease.
    def prompt
      return "" unless held?

      id = @space_id ? " (#{@space_id})" : ""
      "\n\nYou hold the coordinator's lease of the space #{@space}#{id}: you are its coordinator. " \
        "Your instructions as coordinator are agm's: read `agm help coordinator`; the space adds its own. " \
        "The space's events arrive as batches."
    end

    private

    def agm(*args, **) = @run.call([@agm.call, *args], chdir: @root, timeout: 60, **)

    def failure(result)
      return "agm is not installed (#{result.err.strip})" unless result.ran?

      detail = [result.err, result.out].map(&:strip).reject(&:empty?).first
      "agm session claim failed (exit #{result.status})#{": #{detail}" if detail}"
    end

    def listen_loop
      loop do
        return if @permits.pop == :quit

        listen_until_batch or return
      end
    end

    # Listens until a batch arrives (true), the listener is paused (true) or the lease is lost
    # or the listener ends (false).
    def listen_until_batch
      loop do
        @mutex.synchronize do
          return false if @quit
          return true if @paused

          @killed = false
        end
        result = agm("__listen", "--claim", @claim, timeout: nil, on_spawn: method(:spawned))
        killed = @mutex.synchronize do
          @child = nil
          return false if @quit

          @killed
        end
        return true if killed

        case result.status
        when 0
          batch = result.out.strip
          next if batch.empty?

          @mutex.synchronize { @listening = false }
          @queue << [:events, "#{BATCH}\n#{batch}"]
          return true
        when AGAIN then next
        else
          @mutex.synchronize { @lost = true }
          @queue << [:lease_lost, lost_reason(result)]
          return false
        end
      end
    end

    def lost_reason(result)
      return "agm is not installed" unless result.ran?

      detail = [result.err, result.out].map(&:strip).reject(&:empty?).first
      "agm __listen exit #{result.status}#{": #{detail}" if detail}"
    end

    # The listen child started: stop it at once if a pause or the end came first.
    def spawned(pid)
      @mutex.synchronize do
        @child = pid
        kill_child if @paused || @quit
      end
    end

    def kill_child
      return unless @child

      @killed = true
      Exec.stop(@child)
    end
  end
end
