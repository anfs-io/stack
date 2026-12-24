# frozen_string_literal: true

if $PROGRAM_NAME == __FILE__ # as a script, with the app's bundle (BUNDLE_PATH from the caller)
  ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../../Gemfile", __dir__)
  require "bundler/setup"
end

require "json"
require "logger"
require "webrick"

module Bosun
  # A fake Anthropic Messages API on 127.0.0.1, for tests that run the real anthropic gem:
  # point ANTHROPIC_BASE_URL (or the client's base_url) at #url. Replies are scripted in order,
  # one per POST /v1/messages; POST /v1/messages/count_tokens answers {"input_tokens": N}.
  #
  # A reply is {"content" => [blocks], "stop_reason" => ..., "usage" => {...}}; a tool_use block
  # gets an id if it has none, a compaction block a signature. A request with "stream": true is
  # answered with server-sent events, as the API streams; otherwise with the message's JSON.
  # With no reply left, a 500 api_error.
  #
  # From Minitest: FakeAPI.new(replies).start, then #url, #requests (each {method:, path:,
  # query:, headers:, body:}), #stop. As a script, for bats:
  #   ruby test/support/fake_api.rb --script FILE --port-file FILE [--log FILE]
  # where FILE is a JSON array of replies; the port is written once it listens, and each request
  # is logged as a JSON line (method, path, query, the anthropic-beta and anthropic-version
  # headers, whether x-api-key or authorization was sent (never their values; the gem sends
  # the key as authorization: Bearer), and the body).
  class FakeAPI
    DEFAULT_USAGE = {"input_tokens" => 10, "output_tokens" => 5}.freeze

    attr_reader :requests, :port

    def initialize(replies = [], count_tokens: 50, log: nil)
      @replies = replies.map { |r| JSON.parse(JSON.generate(r)) } # string keys throughout
      @count_tokens = count_tokens
      @log = log
      @requests = []
      @mutex = Mutex.new
      @ids = 0
    end

    def start
      @server = WEBrick::HTTPServer.new(BindAddress: "127.0.0.1", Port: 0, Logger: WEBrick::Log.new(File::NULL),
                                        AccessLog: [])
      @port = @server.config[:Port]
      @server.mount_proc("/") { |req, res| serve(req, res) }
      @thread = Thread.new { @server.start }
      self
    end

    def url = "http://127.0.0.1:#{@port}"

    def stop
      @server&.shutdown
      @thread&.join(5)
    end

    # Queues more replies.
    def push(*replies) = @mutex.synchronize { @replies.concat(replies.map { |r| JSON.parse(JSON.generate(r)) }) }

    # The body of each POST /v1/messages, parsed.
    def messages_bodies = @requests.select { |r| r[:path] == "/v1/messages" }.map { |r| r[:body] }

    private

    def serve(req, res)
      body = begin
        JSON.parse(req.body.to_s)
      rescue JSON::ParserError
        nil
      end
      record(req, body)
      return error(res, 404, "not_found_error", "fake API: no #{req.request_method} #{req.path}") unless
        req.request_method == "POST" && %w[/v1/messages /v1/messages/count_tokens].include?(req.path)
      return error(res, 400, "invalid_request_error", "fake API: the body is not a JSON object") unless body.is_a?(Hash)

      if req.path == "/v1/messages/count_tokens"
        missing = %w[model messages].reject { |k| body.key?(k) }
        return error(res, 400, "invalid_request_error", "fake API: #{missing.join(", ")}: Field required") if missing.any?

        return json(res, 200, {"input_tokens" => @count_tokens})
      end

      missing = %w[model max_tokens messages].reject { |k| body.key?(k) }
      return error(res, 400, "invalid_request_error", "fake API: #{missing.join(", ")}: Field required") if missing.any?

      reply = @mutex.synchronize { @replies.shift }
      return error(res, 500, "api_error", "fake API: no scripted reply left") unless reply

      message = build(reply, body["model"])
      body["stream"] ? sse(res, message) : json(res, 200, message)
    end

    def record(req, body)
      entry = {method: req.request_method, path: req.path, query: req.query_string.to_s,
               headers: {"anthropic-beta" => req["anthropic-beta"], "anthropic-version" => req["anthropic-version"],
                         "x-api-key" => !req["x-api-key"].to_s.empty?,
                         "authorization" => !req["authorization"].to_s.empty?},
               body: body}
      @mutex.synchronize do
        @requests << entry
        File.write(@log, "#{JSON.generate(entry)}\n", mode: "a") if @log
      end
    end

    def build(reply, model)
      n = @mutex.synchronize { @ids += 1 }
      content = Array(reply["content"]).each_with_index.map do |block, i|
        block = block.dup
        block["id"] ||= "toolu_fake_#{n}_#{i}" if block["type"] == "tool_use"
        block["input"] ||= {} if block["type"] == "tool_use"
        block["signature"] ||= "fake-signature-#{n}" if block["type"] == "compaction"
        block
      end
      {"id" => "msg_fake_#{n}", "type" => "message", "role" => "assistant", "model" => model,
       "content" => content, "stop_reason" => reply["stop_reason"] || "end_turn", "stop_sequence" => nil,
       "usage" => DEFAULT_USAGE.merge(reply["usage"] || {})}
    end

    def json(res, status, data)
      res.status = status
      res["content-type"] = "application/json"
      res["request-id"] = "req_fake"
      res.body = JSON.generate(data)
    end

    def error(res, status, type, message)
      json(res, status, {"type" => "error", "error" => {"type" => type, "message" => message}})
    end

    # The message as the API streams it.
    def sse(res, message)
      events = []
      usage = message["usage"]
      start_usage = usage.merge("output_tokens" => 1).except("iterations")
      events << ["message_start", {"type" => "message_start",
                                   "message" => message.merge("content" => [], "stop_reason" => nil,
                                                              "usage" => start_usage)}]
      events << ["ping", {"type" => "ping"}]
      message["content"].each_with_index { |block, i| events.concat(block_events(block, i)) }
      events << ["message_delta", {"type" => "message_delta",
                                   "delta" => {"stop_reason" => message["stop_reason"], "stop_sequence" => nil},
                                   "usage" => usage}]
      events << ["message_stop", {"type" => "message_stop"}]
      res.status = 200
      res["content-type"] = "text/event-stream"
      res["cache-control"] = "no-cache"
      res["request-id"] = "req_fake"
      res.body = events.map { |type, data| "event: #{type}\ndata: #{JSON.generate(data)}\n\n" }.join
    end

    def block_events(block, index)
      start = ->(b) { ["content_block_start", {"type" => "content_block_start", "index" => index, "content_block" => b}] }
      delta = ->(d) { ["content_block_delta", {"type" => "content_block_delta", "index" => index, "delta" => d}] }
      stop = ["content_block_stop", {"type" => "content_block_stop", "index" => index}]
      case block["type"]
      when "text"
        pieces(block["text"].to_s).map { |t| delta.call({"type" => "text_delta", "text" => t}) }
                                  .unshift(start.call(block.merge("text" => ""))) << stop
      when "tool_use"
        json = JSON.generate(block["input"])
        ([""] + pieces(json)).map { |p| delta.call({"type" => "input_json_delta", "partial_json" => p}) }
                             .unshift(start.call(block.merge("input" => {}))) << stop
      else # compaction (and anything else) arrives whole, with no deltas
        [start.call(block), stop]
      end
    end

    def pieces(text, size = 7) = text.empty? ? [] : text.scan(/.{1,#{size}}/m)
  end
end

if $PROGRAM_NAME == __FILE__
  require "optparse"
  opts = {}
  OptionParser.new do |o|
    o.banner = "usage: ruby fake_api.rb --script FILE --port-file FILE [--log FILE]"
    o.on("--script FILE") { |f| opts[:script] = f }
    o.on("--port-file FILE") { |f| opts[:port_file] = f }
    o.on("--log FILE") { |f| opts[:log] = f }
  end.parse!
  abort "fake_api: --script and --port-file are required" unless opts[:script] && opts[:port_file]

  api = Bosun::FakeAPI.new(JSON.parse(File.read(opts[:script])), log: opts[:log]).start
  File.write("#{opts[:port_file]}.tmp", "#{api.port}\n")
  File.rename("#{opts[:port_file]}.tmp", opts[:port_file])
  done = Thread::Queue.new
  %w[TERM INT HUP].each { |s| Signal.trap(s) { done << s } }
  done.pop
  api.stop
end
