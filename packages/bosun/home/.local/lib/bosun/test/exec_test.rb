# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class ExecTest < Test
    test "runs a command with stdin closed, and returns its output and exit status" do
      script = stub("probe", 'echo "out $1"; echo err >&2; read -r line && echo "read $line"; pwd; exit 4')
      result = Exec.run([script, "x"], chdir: root)
      assert_equal "out x\n#{root}\n", result.out
      assert_equal "err\n", result.err
      assert_equal 4, result.status
      assert_predicate result, :ran?
      refute_predicate result, :ok?
    end

    test "passes extra environment variables" do
      script = stub("env", 'echo "$AGM_AGENT"')
      assert_equal "bosun\n", Exec.run([script], env: {"AGM_AGENT" => "bosun"}).out
    end

    test "says a command that isn't there didn't run" do
      result = Exec.run([File.join(tmp, "bin/nothing")])
      refute_predicate result, :ran?
      assert_nil result.status
    end

    test "kills a command past its timeout" do
      script = stub("slow", "sleep 10")
      started = Time.now
      result = Exec.run([script], timeout: 0.5)
      assert_equal 128 + Signal.list["TERM"], result.status
      assert_operator Time.now - started, :<, 5
    end

    test "hands out the child's pid, so another thread can stop it" do
      script = stub("wait", "sleep 10")
      result = Exec.run([script], timeout: nil, on_spawn: ->(pid) { Exec.stop(pid) })
      assert_equal 128 + Signal.list["TERM"], result.status
    end

    test "finds agm and wsm on PATH, or where BOSUN_AGM and BOSUN_WSM say" do
      assert_equal File.join(tmp, "bin/agm"), Exec.agm
      ENV.delete("BOSUN_AGM")
      ENV["BOSUN_WSM"] = ""
      assert_equal %w[agm wsm], [Exec.agm, Exec.wsm]
    end
  end
end
