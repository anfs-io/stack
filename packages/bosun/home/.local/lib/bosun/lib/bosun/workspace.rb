# frozen_string_literal: true

require "open3"

module Bosun
  # Raised in the main thread by a signal (TERM, INT, HUP) in headless mode: the run ends. An
  # Interrupt, so the code that cleans up after Ctrl-C (the stream, a shell command) runs too.
  class Stop < Interrupt; end

  # The workspace every toolset works in: its root, paths that must stay inside it, and the
  # shell runner shared by the bash tool and "! cmd".
  module Workspace
    class << self
      # The workspace root, as a real path. exe/bosun sets it from --root; tests point it at a
      # temporary folder.
      attr_reader :root

      def root=(dir)
        @root = File.realpath(dir)
      end
    end
    self.root = Dir.pwd

    module_function

    # Resolve +path+ against the root, following symlinks, and refuse anything outside it.
    # For paths that don't exist yet, the nearest existing ancestor is checked instead.
    def resolve(path)
      full = File.expand_path(path.to_s, root)
      probe = full
      probe = File.dirname(probe) until File.exist?(probe)
      real = File.join(File.realpath(probe), full.delete_prefix(probe))
      real = real.chomp("/") unless real == "/"
      raise ArgumentError, "#{path} is outside the workspace root" unless real == root || real.start_with?("#{root}/")

      real
    end

    def relative(real) = real == root ? "." : real.delete_prefix("#{root}/")

    # Text as valid UTF-8: pipes and binary files give bytes, and the API request is JSON.
    # Bytes that aren't UTF-8 become U+FFFD.
    def utf8(text) = text.to_s.dup.force_encoding(Encoding::UTF_8).scrub

    # Runs +command+ with bash in the root, stdin closed. Returns [stdout, stderr, status], where
    # status is "exit N", or says the command was killed (timeout, or Ctrl-C at the prompt).
    # Output is UTF-8 (see utf8). A Stop (a signal in headless mode) kills the command and is
    # raised again.
    def shell(command, timeout:)
      stop = nil
      result = Open3.popen3("bash", "-c", command, chdir: root, pgroup: true) do |stdin, out, err, wait|
        stdin.close
        bufs = [+"", +""]
        readers = [out, err].zip(bufs).map do |io, buf|
          # Reads until EOF, or until the pipe is closed under it (see below).
          Thread.new do
            loop { buf << io.readpartial(4096) }
          rescue IOError # EOFError too
            nil
          end
        end
        begin
          if wait.join(timeout)
            status = "exit #{wait.value.exitstatus}"
            # A background job ("cmd &") inherits the pipes and can hold them open long after
            # the command exits. Don't wait for it: take what has arrived.
            unless readers.all? { |t| t.join(1) }
              status += " (a background process still holds the output; not waiting for it)"
            end
            next [utf8(bufs[0]), utf8(bufs[1]), status]
          end
          status = "Killed after #{timeout}s timeout."
        rescue Interrupt => e
          status = "Killed by Ctrl-C."
          stop = e if e.is_a?(Stop)
        end
        # pgroup: true makes the command its own process group, so this kills its children too.
        kill(-wait.pid, "TERM")
        kill(-wait.pid, "KILL") unless wait.join(2)
        readers.each { |t| t.join(1) }
        [utf8(bufs[0]), utf8(bufs[1]), status]
      end
      raise stop if stop

      result
    end

    def kill(pid, signal)
      Process.kill(signal, pid)
    rescue SystemCallError
      nil
    end
  end
end
