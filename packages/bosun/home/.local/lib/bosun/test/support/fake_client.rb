# frozen_string_literal: true

module Bosun
  # Stands in for Anthropic::Client in agent tests. Each call to beta.messages.stream takes the
  # next scripted reply; every request is recorded for inspection. Content blocks are real SDK
  # objects, so code that reads them (and sessions that save them) sees what the API returns.
  class FakeClient
    Usage = Struct.new(:input_tokens, :output_tokens, :cache_read_input_tokens,
                       :cache_creation_input_tokens, keyword_init: true)
    Message = Struct.new(:stop_reason, :content, :usage, :stop_details, keyword_init: true)
    Block = Struct.new(:type, keyword_init: true) # only for stream events
    Details = Struct.new(:category, :explanation, keyword_init: true)
    Event = Struct.new(:type, :content_block, :text)
    Count = Struct.new(:input_tokens)

    # SDK content blocks, built from API-shaped hashes.
    def self.blocks(*hashes) = Anthropic::Models::Beta::BetaMessage.new(content: hashes).content
    def self.block(**hash) = blocks(hash).first

    # A scripted reply. +chunks+ are its text, streamed in pieces; +error+ is raised after
    # +after+ chunks (an API error, or Interrupt for Ctrl-C).
    Reply = Struct.new(:message, :chunks, :error, :after, keyword_init: true)

    # One scripted stream.
    class Stream
      attr_reader :closed

      def initialize(reply)
        @reply = reply
      end

      def each
        unless @reply.chunks.empty?
          yield Event.new(:content_block_start, Block.new(type: :text))
          @reply.chunks.each_with_index do |chunk, i|
            raise @reply.error if @reply.error && i == @reply.after

            yield Event.new(:text, nil, chunk)
          end
          yield Event.new(:content_block_stop, Block.new(type: :text))
        end
        raise @reply.error if @reply.error
      end

      def accumulated_message = @reply.message
      def close = @closed = true
    end

    attr_reader :requests, :streams
    attr_accessor :count

    def initialize
      @replies = []
      @requests = []
      @streams = []
      @count = 50
      @ids = 0
    end

    def beta = self
    def messages = self

    def stream(**params)
      @requests << params
      reply = @replies.shift or raise "FakeClient: no scripted reply left"
      @streams << Stream.new(reply)
      @streams.last
    end

    def count_tokens(**) = Count.new(@count)

    # Script helpers: each queues one reply and returns self, so they chain.

    def text(*chunks, stop: :end_turn, usage: {})
      queue(Message.new(stop_reason: stop, content: FakeClient.blocks({type: "text", text: chunks.join}),
                        usage: usage(**usage)), chunks)
    end

    # +calls+ are [name, input] pairs; ids are toolu_1, toolu_2, ...
    def tool_calls(*calls, text: nil, stop: :tool_use, usage: {})
      hashes = calls.map { |(name, input)| {type: "tool_use", id: "toolu_#{@ids += 1}", name: name, input: input} }
      hashes.unshift({type: "text", text: text}) if text
      queue(Message.new(stop_reason: stop, content: FakeClient.blocks(*hashes), usage: usage(**usage)),
            text ? [text] : [])
    end

    def compaction(summary = "summary of the session", usage: {})
      queue(Message.new(stop_reason: :compaction, content: FakeClient.blocks({type: "compaction", content: summary}),
                        usage: usage(**usage)), [])
    end

    def refusal(category: :cyber, explanation: "declined")
      queue(Message.new(stop_reason: :refusal, content: [], usage: usage,
                        stop_details: Details.new(category: category, explanation: explanation)), [])
    end

    def error(error, chunks: [], after: 0)
      @replies << Reply.new(message: nil, chunks: chunks, error: error, after: after)
      self
    end

    def usage(input: 100, output: 10, cache_read: 0, cache_write: 0)
      Usage.new(input_tokens: input, output_tokens: output, cache_read_input_tokens: cache_read,
                cache_creation_input_tokens: cache_write)
    end

    private

    def queue(message, chunks)
      @replies << Reply.new(message: message, chunks: chunks, error: nil, after: 0)
      self
    end
  end

  # Settings for agent tests: the built-in defaults, with overrides, and the fake client.
  class FakeSettings
    attr_reader :client

    def initialize(client, **overrides)
      @client = client
      @values = Settings::SPEC.transform_values { |(_, default)| default }.merge(overrides.transform_keys(&:to_s))
    end

    def [](name) = @values.fetch(name)

    def []=(name, value)
      @values[name] = value
    end
  end
end
