# frozen_string_literal: true

# The register (anfs-zil8n): the Register page (chorus notice list, a list page of the shared
# parts), a notice's page (chorus notice show: RACI, what names it, the answer panel for the
# responses), its POST as chorus notice respond, the rail's count and Home's lines. The reads are
# chorus's real --json (spec/fixtures/notices.json, notice-show*.json, recorded from a temp tree:
# org/marketing published v1 to org/tech Informed, v2 superseding it with org/tech Responsible and
# org/product Consulted, and a proposal Consulting org/tech; read as org/tech's store).
# Run: core/containers/ui/bin/plugin-spec <this ui/>
require "plugin_helper"

RSpec.describe "the Items plugin's register" do
  include PluginHelper

  let(:dir) { File.expand_path("..", __dir__) }
  let(:repo) { "anfs-dev/docs" }
  let(:notices) { fixture("notices.json") }
  let(:v1) { notices[0]["id"] }
  let(:v2) { notices[1]["id"] }
  let(:proposal) { notices[2]["id"] }
  let(:fixtures) do
    {
      %w[chorus store list] => fixture("store-list.json"),
      %w[wsm repo list] => fixture("wsm-repo-list.json"),
      ["chorus", "list", "--repo", repo] => fixture("list.json"),
      ["chorus", "questions", "--repo", repo] => [],
      ["chorus", "notice", "list", "--repo", repo] => notices,
      ["chorus", "notice", "show", v2, "--repo", repo] => fixture("notice-show.json"),
      ["chorus", "notice", "show", proposal, "--repo", repo] => fixture("notice-show-proposed.json"),
      %w[anfs inbox ls] => []
    }
  end

  before do
    plugin_app(dir) do |argv|
      fixtures.fetch(argv) { { "exit" => 1, "error" => "no fixture for #{argv.join(" ")}" } }
    end
  end

  def body = last_response.body

  def rows = body.scan(/<tr class="register-row[^"]*" data-id="([^"]+)"/).flatten

  describe "the Register page, /register" do
    it "lists every notice, the newest first, with the count, the facets and the store's space" do
      get "/register"

      expect(last_response).to be_ok
      expect(rows).to eq([proposal, v2, v1])
      expect(body).to include("Register", "3 notices", 'id="notice-filters"', "Brand guideline v2", "Colour palette")
      expect(body).to include("Published by", "My role", "org/marketing")
      expect(body).to include("Responsible", "Consulted", "Informed")
      expect(body).to include(%(href="/register/#{v2}"))
      expect(body).not_to include("could not be read")
    end

    it "filters by state and by my role, with Clear; sorts by a header" do
      get "/register?state=final"
      expect(rows).to eq([v2])
      expect(body).to include("Clear the filters")

      get "/register?role=consulted"
      expect(rows).to eq([proposal])

      get "/register?sort=title&dir=asc"
      expect(rows).to eq([v1, v2, proposal])
    end

    it "says so when nothing is published" do
      fixtures[["chorus", "notice", "list", "--repo", repo]] = []
      get "/register"
      expect(last_response).to be_ok
      expect(body).to include("Nothing is published in the register yet.")
    end

    it "says so when the register could not be read (an older chorus)" do
      fixtures[["chorus", "notice", "list", "--repo", repo]] = { "exit" => 1, "error" => "unknown command" }
      get "/register"
      expect(last_response).to be_ok
      expect(body).to include("unknown command")
    end
  end

  describe "a notice, /register/:id" do
    def raci = body[%r{<section class="items-section register-raci">.*?</section>}m]

    def panel = body[%r{<section id="qa".*?</section>}m]

    it "shows what it says, each addressed space's status, what acts on it, and what names it" do
      get "/register/#{v2}"

      expect(last_response).to be_ok
      expect(body).to include("Brand guideline v2", "<strong>new logo</strong>", "m1m2m3m4m5:mkt-br4n")
      expect(raci).to match(%r{data-space="org/tech" data-role="responsible".*?acting.*?tech-a1a1}m)
      expect(raci).to match(%r{data-space="org/product" data-role="consulted".*?commented.*?Fine by us}m)
      expect(raci).to include("Accountable")
      expect(body).to include("Named by", "Apply the brand", "Supersedes", v1)
      expect(body).to include("org/tech: Responsible")
    end

    it "draws the answer panel for the responses, posting to the notice's responses" do
      get "/register/#{proposal}"

      expect(panel).to include("Responses", %(action="/register/#{proposal}/responses"),
                               'name="q" value="Q1"', 'name="repo" value="anfs-dev/docs"')
    end

    it "reads only for a viewer who may not act" do
      ui.opts[:local_only] = false
      get "/register/#{proposal}", {}, { "REMOTE_ADDR" => "192.168.1.20" }

      expect(panel).to include("Read-only here.")
      expect(panel).not_to include("<form")
    end
  end

  describe "POST /register/:id/responses, only as a job running chorus notice respond" do
    def respond(params) = write("/register/#{proposal}/responses", { repo:, **params }, method: :post)

    def argv = plugin_jobs.started.last[:argv]

    it "acknowledges, comments, and sends one to discuss" do
      respond(q: "Q1", act: "answer", value: "true", note: "")
      expect(last_response).to be_ok
      expect(argv).to eq(["chorus", "notice", "respond", proposal, "--repo", repo, "--question", "Q1", "--ack", "yes",
                          "--comment", "-"])
      expect(plugin_jobs.started.last.slice(:subject, :verb)).to eq(subject: proposal, verb: "respond")

      respond(q: "Q1", act: "answer", value: "false", note: " not yet ")
      expect(argv.last(4)).to eq(["--ack", "no", "--comment", "not yet"])

      respond(q: "Q1", act: "discuss", note: "talk first")
      expect(argv.last(3)).to eq(["--comment", "talk first", "--discuss"])
    end

    it "refuses (422) a question that is no Q<n>, another act, a project it does not know" do
      [{ q: "Q1;x", act: "answer", value: "true" }, { q: "Q1", act: "withdraw" },
       { q: "Q1", act: "answer", value: "true", repo: "other/docs" }].each do |params|
        respond(params)
        expect(last_response.status).to eq(422), params.inspect
      end
      expect(plugin_jobs.started).to be_empty
    end
  end

  it "is in the rail under Work, with what is owed, and on Home" do
    get "/register"
    rail = body[%r{<nav aria-label="Places \(rail\)".*?</nav>}m]
    expect(rail).to match(%r{href="/register"[^>]*>.*?Register.*?1}m)

    get "/"
    expect(body).to include("Notices for you", "#{proposal} Colour palette (org/tech: consulted)",
                            %(href="/register/#{proposal}?repo=anfs-dev/docs"))
  end
end
