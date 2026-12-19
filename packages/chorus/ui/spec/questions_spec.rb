# frozen_string_literal: true

# Questions beside an item (anfs-nvjor): the answer panel on the item's page, its POST as chorus
# answer, the inbox (/items/questions), the rail's count and Home's lines. The reads are chorus's
# real --json (spec/fixtures/questions-anfs-skck.json, recorded from chorus questions, its item
# renamed to anfs-skck). Run: core/containers/ui/bin/plugin-spec <this ui/>
require "plugin_helper"

RSpec.describe "the Items plugin's questions" do
  include PluginHelper

  let(:dir) { File.expand_path("..", __dir__) }
  let(:repo) { "anfs-dev/docs" }
  let(:questions) { fixture("questions-anfs-skck.json") }
  let(:fixtures) do
    {
      %w[chorus project list] => fixture("project-list.json"),
      %w[wsm repo list] => fixture("wsm-repo-list.json"),
      ["chorus", "list", "--repo", repo] => fixture("list.json"),
      ["chorus", "show", "anfs-skck", "--repo", repo] => fixture("show-anfs-skck.json"),
      ["chorus", "questions", "anfs-skck", "--repo", repo] => questions,
      ["chorus", "questions", "--repo", repo] => questions,
      %w[anfs inbox ls] => []
    }
  end

  before do
    plugin_app(dir) do |argv|
      fixtures.fetch(argv) { { "exit" => 1, "error" => "no fixture for #{argv.join(" ")}" } }
    end
  end

  def body = last_response.body

  def panel = body[%r{<section id="qa".*?</section>}m]

  def question(id) = panel[%r{<article id="qa-#{id}".*?</article>}m]

  describe "the answer panel, beside the document" do
    it "draws a form per question, each its type's field, with what is answered and by whom" do
      get "/items/anfs-skck"

      expect(last_response).to be_ok
      expect(panel).to include("Questions", "2 of 4 open")
      expect(question("Q1")).to include('type="hidden" name="value" value="false"',
                                        'type="checkbox" name="value" value="true"',
                                        'name="q" value="Q1"', 'name="repo" value="anfs-dev/docs"',
                                        'action="/items/anfs-skck/answers"', 'value="discuss"', "Asked by claude-code")
      expect(question("Q2")).to match(%r{<option value="files" selected>files</option>})
      expect(question("Q2")).to include("Answered by human:tester", "for now")
      expect(question("Q3")).to match(/name="value\[\]" value="mac" checked/)
      expect(question("Q3")).to match(/name="value\[\]" value="linux" class/)
      expect(question("Q4")).to include('<textarea name="value"', "<strong>Markdown</strong>")
      # beside the document: the side column, before the properties
      expect(body.index('id="qa"')).to be < body.index('aria-label="Properties"')
      expect(body.index('id="qa"')).to be > body.index("items-section")
    end

    it "reads only, for a viewer who may not act" do
      ui.opts[:local_only] = false
      get "/items/anfs-skck", {}, { "REMOTE_ADDR" => "192.168.1.20" }

      expect(panel).to include("Read-only here.", "files", "mac, pi")
      expect(panel).not_to include("<form")
    end

    it "draws no panel for an item with no questions" do
      fixtures[["chorus", "questions", "anfs-skck", "--repo", repo]] = []
      get "/items/anfs-skck"

      expect(body).not_to include('id="qa"', "could not be read")
    end

    it "says in a quiet line when they could not be read (an older chorus)" do
      fixtures[["chorus", "questions", "anfs-skck", "--repo", repo]] = { "exit" => 1, "error" => "refused" }
      get "/items/anfs-skck"

      expect(body).to include("Its questions could not be read")
      expect(body).not_to include('id="qa"')
    end
  end

  describe "POST /items/:id/answers, only as a job running chorus answer" do
    def answer(params) = write("/items/anfs-skck/answers", { repo:, **params }, method: :post)

    def argv = plugin_jobs.started.last[:argv]

    it "answers a bool, a select, a multi (none: -) and a text, the value after --, the note" do
      answer(q: "Q1", act: "answer", value: "true", note: "")
      expect(last_response).to be_ok
      expect(argv).to eq(["chorus", "answer", "anfs-skck", "Q1", "--repo", repo, "--note", "-", "--", "true"])
      expect(plugin_jobs.started.last.slice(:subject, :verb)).to eq(subject: "anfs-skck", verb: "answer")

      answer(q: "Q2", act: "answer", value: "sqlite", note: " later ")
      expect(argv).to eq(["chorus", "answer", "anfs-skck", "Q2", "--repo", repo, "--note", "later", "--", "sqlite"])

      answer(q: "Q3", act: "answer", value: %w[mac linux])
      expect(argv).to eq(["chorus", "answer", "anfs-skck", "Q3", "--repo", repo, "--", "mac,linux"])
      answer(q: "Q3", act: "answer")
      expect(argv).to eq(["chorus", "answer", "anfs-skck", "Q3", "--repo", repo, "--", "-"])

      answer(q: "Q4", act: "answer", value: "-x\nand more", note: "n")
      expect(argv.last(2)).to eq(["--", "-x\nand more"])
    end

    it "sends one back to discuss, with its note; a blank text with a note is the note alone" do
      answer(q: "Q4", act: "discuss", value: "", note: "talk first")
      expect(argv).to eq(["chorus", "answer", "anfs-skck", "Q4", "--repo", repo, "--note", "talk first", "--discuss"])

      answer(q: "Q4", act: "answer", value: " ", note: "just a note")
      expect(argv).to eq(["chorus", "answer", "anfs-skck", "Q4", "--repo", repo, "--note", "just a note"])
    end

    it "refuses (422) a question that is no Q<n>, another act, a project it does not know, nothing to say" do
      [{ q: "Q1;x", act: "answer", value: "true" }, { q: "Q1", act: "withdraw" },
       { q: "Q1", act: "answer", value: "true", repo: "other/docs" },
       { q: "Q4", act: "answer", value: "" }].each do |params|
        answer(params)
        expect(last_response.status).to eq(422), params.inspect
      end
      expect(plugin_jobs.started).to be_empty
    end

    it "is refused (403) from another machine" do
      ui.opts[:local_only] = false
      token = csrf_token
      remote = { "HTTP_ORIGIN" => "http://localhost", "REMOTE_ADDR" => "192.168.1.20", "HTTP_X_CSRF_TOKEN" => token }
      custom_request("POST", "/items/anfs-skck/answers", { repo:, q: "Q1", value: "true" }, remote)
      expect(last_response.status).to eq(403)
      expect(plugin_jobs.started).to be_empty
    end
  end

  describe "the inbox, /items/questions" do
    # each row's question: its link, the item's page (with its project) at its form
    def rows = body.scan(%r{<a href="/items/anfs-skck\?repo=anfs-dev/docs#qa-(Q\d)" class="font-medium">}).flatten

    it "lists the open questions, the oldest first, each linking to its form; the count and the facets" do
      get "/items/questions"

      expect(last_response).to be_ok
      expect(rows).to eq(%w[Q1 Q4])
      expect(body).to include("2 of 4 questions", 'id="question-filters"', "Ship it behind a flag?")
      expect(body).to match(/name="state" value="open" checked|name="state" value="open"[^>]*>/)
      expect(body).to include('aria-current="page"') # its tab
    end

    it "shows the answered ones when the state filter asks, and filters by type" do
      get "/items/questions?state=answered"
      expect(rows).to eq(%w[Q2 Q3])

      get "/items/questions?type=bool"
      expect(rows).to eq(%w[Q1])
      expect(body).to include("Clear the filters")
    end

    it "sorts by a header" do
      get "/items/questions?sort=prompt&dir=desc"
      expect(rows).to eq(%w[Q1 Q4])
      get "/items/questions?sort=prompt&dir=asc"
      expect(rows).to eq(%w[Q4 Q1])
    end

    it "is in the rail under Items, with the open count, and on Home" do
      get "/items/questions"
      rail = body[%r{<nav aria-label="Places \(rail\)".*?</nav>}m]
      expect(rail).to match(%r{href="/items/questions"[^>]*>.*?Questions.*?2}m)

      get "/"
      expect(body).to include("Questions for you", "anfs-skck Q1: Ship it behind a flag?",
                              'href="/items/anfs-skck?repo=anfs-dev/docs#qa-Q1"')
    end
  end
end
