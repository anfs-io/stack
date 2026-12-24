# frozen_string_literal: true

require "io/wait"
require_relative "workspace"

module Bosun
  # Reads a headless session's stdin on a thread. An input is the text that arrives until
  # +quiet+ seconds pass with nothing more (a message delivered to the terminal can be several
  # lines), stripped; blank input is ignored. Inputs go on the queue as [:input, text]; the end
  # of stdin as :eof.
  class InputReader
    def initialize(io, queue, quiet: 0.3)
      @io = io
      @queue = queue
      @quiet = quiet
    end

    def start
      @thread = Thread.new { read_loop }
      self
    end

    def stop = @thread&.kill

    private

    def read_loop
      Thread.current.report_on_exception = false
      buffer = +""
      loop do
        ready = @io.wait_readable(buffer.empty? ? nil : @quiet)
        unless ready
          flush(buffer)
          next
        end
        begin
          buffer << @io.readpartial(65_536)
        rescue IOError # EOFError too
          flush(buffer)
          @queue << :eof
          return
        end
      end
    end

    def flush(buffer)
      text = Workspace.utf8(buffer).strip
      buffer.clear
      @queue << [:input, text] unless text.empty?
    end
  end
end
