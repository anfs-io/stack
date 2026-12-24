# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/fake_agm"

module Bosun
  class CoordinatorTest < Test
    include FakeAgm

    def coordinator = @coordinator ||= Coordinator.new(root: root, pid: 4242)

    def teardown
      @coordinator&.stop
      super
    end

    test "is offered at a space's root whose coordinator's harness is bosun" do
      fake_agm
      assert_predicate coordinator, :offered?
      assert_equal %w[acme acme-id-1], [coordinator.space, coordinator.space_id]
      assert_equal ["--json session show"], agm_calls
    end

    test "is not offered for another harness, outside a space's root, or without agm" do
      fake_agm(harness: "claude")
      refute_predicate coordinator, :offered?
      File.delete(File.join(root, "space.yml"))
      refute_predicate Coordinator.new(root: root), :offered?
      write("space.yml", "")
      File.delete(ENV.fetch("BOSUN_AGM"))
      refute_predicate Coordinator.new(root: root), :offered?
    end

    test "is not offered when session show fails or isn't JSON" do
      run = FakeRun.new { result("not json", 1) }
      write("space.yml", "")
      refute_predicate Coordinator.new(root: root, run: run), :offered?
      run = FakeRun.new { result(JSON.generate({harness: "bosun"}), 2) }
      refute_predicate Coordinator.new(root: root, run: run), :offered?
    end

    test "takes the lease with its pid and keeps the claim id" do
      fake_agm
      assert_equal :taken, coordinator.take
      assert_equal "9f1c2d3e-claim", coordinator.claim
      assert_predicate coordinator, :held?
      assert_includes agm_calls, "session claim --kind bosun --pid 4242"
    end

    test "says when another session holds the lease, or the take fails" do
      fake_agm(take: ["", 75])
      assert_equal :held, coordinator.take
      refute_predicate coordinator, :held?
      fake_agm(take: ["", 2])
      other = Coordinator.new(root: root)
      assert_equal :failed, other.take
      assert_match(/agm session claim failed \(exit 2\)/, other.problem)
    end

    test "queues each batch of events, prefixed, and listens again only when resumed" do
      fake_agm(listens: ["echo 'event e1'; exit 0", "exit 3", "echo 'event e2'; exit 0"])
      queue = Thread::Queue.new
      coordinator.take
      coordinator.start(queue)
      coordinator.resume
      kind, text = queue.pop(timeout: 5)
      assert_equal :events, kind
      assert_equal "#{Coordinator::BATCH}\nevent e1", text
      sleep 0.2
      assert_equal(1, agm_calls.count { |c| c.start_with?("__listen --claim 9f1c2d3e-claim") })

      coordinator.resume # exit 3 listens again at once, then the next batch
      assert_equal [:events, "#{Coordinator::BATCH}\nevent e2"], queue.pop(timeout: 5)
      assert_equal(3, agm_calls.count { |c| c.start_with?("__listen") })
    end

    test "stops a running listen when paused, and listens again on resume" do
      fake_agm(listens: ["", "echo 'event after'; exit 0"])
      queue = Thread::Queue.new
      coordinator.take
      coordinator.start(queue)
      coordinator.resume
      wait_for { agm_calls.include?("listening 1") }
      coordinator.pause
      wait_for { agm_calls.include?("killed 1") }
      assert_nil queue.pop(timeout: 0.3)
      coordinator.resume
      assert_equal [:events, "#{Coordinator::BATCH}\nevent after"], queue.pop(timeout: 5)
      refute_predicate coordinator, :lost?
    end

    test "says the lease is lost on any other exit, and stops listening" do
      fake_agm(listens: ["echo 'lease expired' >&2; exit 1"])
      queue = Thread::Queue.new
      coordinator.take
      coordinator.start(queue)
      coordinator.resume
      assert_equal [:lease_lost, "agm __listen exit 1: lease expired"], queue.pop(timeout: 5)
      assert_predicate coordinator, :lost?
      refute_predicate coordinator, :held?
      coordinator.resume
      sleep 0.2
      assert_equal(1, agm_calls.count { |c| c.start_with?("__listen") })
    end

    test "ends the listener and releases the lease on stop" do
      fake_agm
      queue = Thread::Queue.new
      coordinator.take
      coordinator.start(queue)
      coordinator.resume
      wait_for { agm_calls.include?("listening 1") }
      started = Time.now
      coordinator.stop
      assert_operator Time.now - started, :<, 5
      assert_includes agm_calls, "killed 1"
      assert_includes agm_calls, "session release --claim 9f1c2d3e-claim --reason session-end"
      assert_nil coordinator.claim
    end

    test "names the space and agm's instructions in the prompt while it holds the lease" do
      fake_agm
      assert_equal "", coordinator.prompt
      coordinator.offered?
      coordinator.take
      prompt = coordinator.prompt
      assert_includes prompt, "coordinator's lease of the space acme (acme-id-1)"
      assert_includes prompt, "agm help coordinator"
    end
  end
end
