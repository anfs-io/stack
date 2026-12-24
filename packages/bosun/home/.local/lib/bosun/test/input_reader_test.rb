# frozen_string_literal: true

require_relative "test_helper"

module Bosun
  class InputReaderTest < Test
    def setup
      super
      @read, @write = IO.pipe
      @queue = Thread::Queue.new
      @reader = InputReader.new(@read, @queue, quiet: 0.15).start
    end

    def teardown
      @reader.stop
      [@read, @write].each { |io| io.close unless io.closed? }
      super
    end

    test "gathers what arrives until a quiet spell into one input, stripped" do
      @write.write("  line one\n")
      sleep 0.05
      @write.write("line two\n\n")
      assert_equal [:input, "line one\nline two"], @queue.pop(timeout: 2)
    end

    test "makes separate inputs of text with a quiet spell between" do
      @write.write("first\n")
      assert_equal [:input, "first"], @queue.pop(timeout: 2)
      @write.write("second\n")
      assert_equal [:input, "second"], @queue.pop(timeout: 2)
    end

    test "ignores blank input and ends with :eof, flushing what came last" do
      @write.write("   \n\n")
      sleep 0.3
      @write.write("last words")
      @write.close
      assert_equal [:input, "last words"], @queue.pop(timeout: 2)
      assert_equal :eof, @queue.pop(timeout: 2)
      assert_predicate @queue, :empty?
    end

    test "makes bytes that aren't UTF-8 valid" do
      @write.write("caf\xC3\xA9 \xFF\n".b)
      assert_equal [:input, "café �"], @queue.pop(timeout: 2)
    end
  end
end
