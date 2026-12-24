# frozen_string_literal: true

require "net/http"
require_relative "test_helper"

module Bosun
  # The agent's real requests, through the real anthropic gem, against FakeAPI.
  class FakeAPITest < Test
    def start_api(*replies)
      @api = FakeAPI.new(replies).start
    end

    def teardown
      @api&.stop
      super
    end

    def client = Anthropic::Client.new(api_key: "test-key", base_url: @api.url, max_retries: 0)

    def agent_run(prompt = "hi", **overrides)
      @settings = FakeSettings.new(client, **overrides)
      @messages = [{role: "user", content: prompt}]
      agent = Agent.new(settings: @settings, system: "the system prompt", tools: tools, gate: Gate.new(yolo: -> { true }))
      budget = nil
      @shown = capture { budget = agent.run(@messages) }
      budget
    end

    def text(words, usage: {}) = {content: [{type: "text", text: words}], stop_reason: "end_turn", usage: usage}

    def tool_use(*calls, usage: {})
      {content: calls.map { |name, input| {type: "tool_use", name: name, input: input} }, stop_reason: "tool_use",
       usage: usage}
    end

    test "streams a plain reply to the agent" do
      start_api(text("Hello from the fake API, streamed in pieces.", usage: {input_tokens: 120, output_tokens: 9}))
      budget = agent_run(BOSUN_MODEL: "claude-test-model")
      assert_equal "ai> Hello from the fake API, streamed in pieces.\n", @shown
      assert_equal "steps 1 · in 120 · out 9 · cache r 0 w 0", budget.to_s

      request = @api.requests.first
      assert_equal ["POST", "/v1/messages"], request.values_at(:method, :path)
      assert_equal "compact-2026-09-04", request[:headers]["anthropic-beta"]
      refute_nil request[:headers]["anthropic-version"]
      assert request[:headers]["x-api-key"] || request[:headers]["authorization"]
      body = request[:body]
      assert_equal ["claude-test-model", 32_000, true], body.values_at("model", "max_tokens", "stream")
      assert_equal({"type" => "ephemeral"}, body["system"].last["cache_control"])
      assert_equal "the system prompt", body["system"].last["text"]
      assert_equal({"type" => "ephemeral"}, body["tools"].last["cache_control"])
      assert(body["tools"][0...-1].none? { |t| t.key?("cache_control") })
      assert_equal({"type" => "ephemeral"}, body["messages"].last["content"].last["cache_control"])
    end

    test "runs a tool_use turn that reads a file and runs bash, and sends the results back" do
      write("notes.txt", "remember the milk\n")
      start_api(tool_use(["read_file", {path: "notes.txt"}], ["bash", {command: "echo from-bash"}]),
                text("The note says to remember the milk."))
      agent_run
      assert_includes @shown, "· read_file notes.txt"
      assert_includes @shown, "ai> The note says to remember the milk."

      first, second = @api.messages_bodies
      assert_equal 2, @api.messages_bodies.size
      calls = second["messages"][1]["content"]
      assert_equal(%w[tool_use tool_use], calls.map { |b| b["type"] })
      assert_equal([{"path" => "notes.txt"}, {"command" => "echo from-bash"}], calls.map { |b| b["input"] })
      results = second["messages"][2]["content"]
      assert_equal(%w[tool_result tool_result], results.map { |b| b["type"] })
      assert_equal(calls.map { |b| b["id"] }, results.map { |b| b["tool_use_id"] })
      assert_equal "remember the milk\n", results[0]["content"]
      assert_includes results[1]["content"], "exit 0\nstdout:\nfrom-bash"
      assert_equal({"type" => "ephemeral"}, results.last["cache_control"])
      assert_equal first["tools"], second["tools"]
    end

    test "compacts mid-turn: the summary block comes back whole and leads the next request" do
      summary = {content: [{type: "compaction", content: "Summary: the user asked for the file list."}],
                 stop_reason: "compaction",
                 usage: {input_tokens: 0, output_tokens: 0,
                         iterations: [{type: "compaction", input_tokens: 4000, output_tokens: 200}]}}
      start_api(tool_use(["list_files", {}], usage: {input_tokens: 5000}), summary, text("Carried on after the summary."))
      budget = agent_run(BOSUN_COMPACT_AT: 1000)
      assert_includes @shown, "compacted context: 5.0k → 50 tokens"
      assert_includes @shown, "ai> Carried on after the summary."
      assert_equal 2, budget.steps
      assert_equal 5000 + 4000 + 10, budget.input

      compact, after = @api.messages_bodies.drop(1)
      assert_equal "summarize", compact["compaction"]["type"]
      assert_equal Context::SUMMARY_INSTRUCTIONS, compact["compaction"]["instructions"]
      count = @api.requests.find { |r| r[:path] == "/v1/messages/count_tokens" }
      assert_equal "compact-2026-09-04", count[:headers]["anthropic-beta"]
      block = after["messages"][0]["content"][0]
      assert_equal %w[assistant compaction], [after["messages"][0]["role"], block["type"]]
      assert_equal "Summary: the user asked for the file list.", block["content"]
      assert block["signature"].start_with?("fake-signature")
      assert_equal({"role" => "user", "content" => [{"type" => "text", "text" => Context::CONTINUE,
                                                     "cache_control" => {"type" => "ephemeral"}}]}, after["messages"][1])
    end

    test "answers a request without stream with the message's JSON" do
      start_api({content: [{type: "tool_use", id: "toolu_given", name: "bash", input: {command: "ls"}}],
                 stop_reason: "tool_use"})
      message = client.messages.create(model: "m", max_tokens: 100, messages: [{role: "user", content: "hi"}])
      assert_equal [:tool_use, "toolu_given", {command: "ls"}],
                   [message.content.first.type, message.content.first.id, message.content.first.input.to_h]
      assert_equal :tool_use, message.stop_reason
      assert_nil @api.requests.first[:body]["stream"]
    end

    test "fails with a 500 api_error when no scripted reply is left" do
      start_api
      error = assert_raises(Anthropic::Errors::InternalServerError) do
        client.messages.create(model: "m", max_tokens: 1, messages: [{role: "user", content: "hi"}])
      end
      assert_includes error.message, "fake API: no scripted reply left"
    end

    def post(path, body)
      Net::HTTP.post(URI("#{@api.url}#{path}"), body, "content-type" => "application/json")
    end

    test "refuses a request without model, max_tokens or messages, or with a body that isn't JSON" do
      start_api(text("never sent"))
      response = post("/v1/messages", JSON.generate({model: "m", messages: []}))
      assert_equal "400", response.code
      assert_equal "invalid_request_error", JSON.parse(response.body)["error"]["type"]
      assert_includes JSON.parse(response.body)["error"]["message"], "max_tokens"
      assert_equal "400", post("/v1/messages", "not json").code
      assert_equal "400", post("/v1/messages/count_tokens", JSON.generate({messages: []})).code
      assert_equal "404", post("/v1/other", "{}").code
      assert_equal "200", post("/v1/messages?beta=true", JSON.generate({model: "m", max_tokens: 1, messages: []})).code
    end

    test "streams events as the Messages API does" do
      start_api({content: [{type: "text", text: "Hi"}, {type: "tool_use", name: "bash", input: {command: "ls"}}],
                 stop_reason: "tool_use"})
      response = post("/v1/messages", JSON.generate({model: "m", max_tokens: 1, messages: [], stream: true}))
      assert_equal "text/event-stream", response["content-type"]
      events = response.body.split("\n\n").map do |chunk|
        type, data = chunk.lines(chomp: true)
        [type.delete_prefix("event: "), JSON.parse(data.delete_prefix("data: "))]
      end
      assert_equal %w[message_start ping content_block_start content_block_delta content_block_stop
                      content_block_start content_block_delta content_block_delta content_block_delta
                      content_block_delta content_block_stop message_delta message_stop], events.map(&:first)
      assert_equal [], events[0][1]["message"]["content"]
      assert_equal({"type" => "text", "text" => ""}, events[2][1]["content_block"])
      assert_equal "", events[6][1]["delta"]["partial_json"]
      assert_equal({"command" => "ls"}, JSON.parse(events[6..9].map { |_, d| d["delta"]["partial_json"] }.join))
      assert_equal({"stop_reason" => "tool_use", "stop_sequence" => nil}, events[11][1]["delta"])
    end

    test "runs as a script for bats: writes its port, logs each request, never the key" do
      dir = File.join(tmp, "script")
      FileUtils.mkdir_p(dir)
      File.write(File.join(dir, "replies.json"), JSON.generate([text("from the script")]))
      script = File.expand_path("support/fake_api.rb", __dir__)
      pid = Process.spawn(RbConfig.ruby, script, "--script", "#{dir}/replies.json", "--port-file", "#{dir}/port",
                          "--log", "#{dir}/log.jsonl", in: File::NULL, out: File::NULL, err: File::NULL)
      port = wait_for(15) { File.exist?("#{dir}/port") && File.read("#{dir}/port").strip }
      @api = Struct.new(:url, :stop).new("http://127.0.0.1:#{port}", nil)
      message = client.messages.create(model: "m", max_tokens: 5, messages: [{role: "user", content: "hi"}])
      assert_equal "from the script", message.content.first.text
      line = JSON.parse(File.readlines("#{dir}/log.jsonl").first)
      assert_equal %w[POST /v1/messages], line.values_at("method", "path")
      assert line["headers"]["authorization"] || line["headers"]["x-api-key"]
      refute_includes File.read("#{dir}/log.jsonl"), "test-key"
      assert_equal "m", line["body"]["model"]
    ensure
      if pid
        Process.kill("TERM", pid)
        Process.wait(pid)
      end
      @api = nil
    end
  end
end
