# frozen_string_literal: true

require_relative "workspace"

module Bosun
  # Runs the external commands bosun talks to (agm, wsm): argv, stdin /dev/null, stdout and
  # stderr captured. Everything that calls one takes a +run:+ callable with this signature, so
  # tests put their own in its place.
  module Exec
    # +status+ is the exit status (128 + the signal for a killed command), or nil when the
    # command could not be started (not installed, not executable).
    Result = Struct.new(:out, :err, :status) do
      def ran? = !status.nil?
      def ok? = status.zero?
    end

    module_function

    # +timeout+ in seconds (nil: no limit); +on_spawn+ is called with the child's pid, so a
    # caller can stop a long-running command (agm __listen) from another thread. The child leads
    # its own process group: stopping it (Exec.stop, or the timeout) stops its children too.
    def run(argv, chdir: nil, env: {}, timeout: 60, on_spawn: nil)
      out_r, out_w = IO.pipe
      err_r, err_w = IO.pipe
      opts = {in: File::NULL, out: out_w, err: err_w, pgroup: true}
      opts[:chdir] = chdir if chdir
      begin
        pid = Process.spawn(env, *argv.map(&:to_s), **opts)
      rescue SystemCallError => e
        [out_r, out_w, err_r, err_w].each(&:close)
        return Result.new("", e.message, nil)
      end
      [out_w, err_w].each(&:close)
      on_spawn&.call(pid)
      readers = [out_r, err_r].map { |io| Thread.new { quiet_thread { io.read.to_s } } }
      waiter = Thread.new { Process.wait2(pid).last }
      unless waiter.join(timeout)
        stop(pid)
        stop(pid, "KILL") unless waiter.join(2)
      end
      status = waiter.value
      out, err = readers.map { |t| t.join(2) ? Workspace.utf8(t.value) : "" }
      Result.new(out, err, status.exitstatus || (128 + status.termsig.to_i))
    ensure
      [out_r, err_r].each { |io| io&.close unless io&.closed? }
    end

    # Stops a command Exec.run started, and its children (the process itself, should its group
    # not be set up yet).
    def stop(pid, signal = "TERM") = Workspace.kill(-pid, signal) || Workspace.kill(pid, signal)

    # A reader whose pipe is closed under it (a grandchild kept it open) ends quietly.
    def quiet_thread
      Thread.current.report_on_exception = false
      yield
    rescue IOError
      ""
    end

    # The command for agm or wsm: BOSUN_AGM / BOSUN_WSM, or the name, found on PATH.
    def agm = command("BOSUN_AGM", "agm")
    def wsm = command("BOSUN_WSM", "wsm")

    def command(variable, name)
      value = ENV.fetch(variable, "")
      value.empty? ? name : value
    end
  end
end
