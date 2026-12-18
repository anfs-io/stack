# frozen_string_literal: true

# The documents' pages and a unit's page (chorus format 2.1, anfs-v19zc; anfs-n5llj) against the
# ui: chorus docs, decisions and show's real --json (spec/fixtures, recorded 2026-12-18 from
# anfs-dev/docs after its migration to 2.1, $HOME as /home/me).
require "plugin_helper"

RSpec.describe "the Documents pages" do
  include PluginHelper

  let(:dir) { File.expand_path("..", __dir__) }
  let(:repo) { "anfs-dev/docs" }
  let(:reads) { [] }
  let(:fixtures) do
    {
      %w[chorus project list] => fixture("project-list.json"),
      %w[wsm repo list] => fixture("wsm-repo-list.json"),
      ["chorus", "list", "--repo", repo] => fixture("list.json"),
      ["chorus", "docs", "--repo", repo] => fixture("docs.json"),
      ["chorus", "decisions", "--repo", repo] => fixture("decisions.json"),
      ["chorus", "show", "standards/roda-apps.md", "--repo", repo] => fixture("show-roda-apps.json"),
      ["chorus", "show", "anfs-v19zc", "--repo", repo] => fixture("show-anfs-v19zc.json"),
      ["chorus", "show", "toolkit-api", "--repo", repo] => fixture("show-unit-toolkit-api.json"),
      ["chorus", "features", "toolkit-api", "--repo", repo] => [],
      ["chorus", "project", "show", "--repo", repo] => fixture("project-show.json"),
      %w[anfs inbox ls] => []
    }
  end

  before do
    plugin_app(dir) do |argv|
      reads << argv
      fixtures.fetch(argv) { { "exit" => 1, "error" => "no fixture for #{argv.join(" ")}" } }
    end
  end

  def body = last_response.body

  def doc_rows = body.scan(%r{<tr class="docs-row[^"]*" data-keys-row="" data-href="/docs/([^"]+)"}).flatten

  describe "the list (/docs)" do
    it "is every document but the logs, newest first, its description the row's second line" do
      get "/docs"

      expect(last_response).to be_ok
      expect(reads).to include(["chorus", "docs", "--repo", repo])
      expect(body).to include("68 documents", 'href="/docs" aria-current="page"')
      dates = doc_rows.map { |path| fixture("docs.json").find { it["path"] == path }["date"] }.compact
      expect(dates).to eq(dates.sort.reverse)
      expect(body).to include("Every source here already writes documents beside its work")
    end

    it "filters by type, status, unit, tag and month, and searches; a value not offered is dropped" do
      get "/docs", type: "standard"
      expect(doc_rows).to eq(["standards/roda-apps.md"])
      expect(body).to include("1 of 68 documents", '<option value="standard" selected>standard</option>')

      get "/docs", unit: "toolkit-api", type: "research"
      expect(doc_rows).to all(start_with("items/"))
      expect(doc_rows.size).to eq(2)

      get "/docs", tags: "proposal"
      expect(doc_rows).to include("AGENT-NATIVE.md", "notes/shell-sort.md")

      get "/docs", month: "2026-10"
      expect(doc_rows).to include("notes/once-eval.md")
      expect(doc_rows).not_to include("notes/cim-eval.md")

      get "/docs", q: "roda conventions"
      expect(doc_rows).to eq(["standards/roda-apps.md"])

      get "/docs", type: "<script>"
      expect(body).to include("68 documents")
    end

    it "pages a long list (Anfs::Pager), the filters kept in its links" do
      get "/docs", per: "10"
      expect(doc_rows.size).to eq(10)
      expect(body).to include("1–10 of 68 documents")
    end
  end

  describe "the decisions log (/docs/decisions)" do
    it "is every ADR and every unit's decision, newest first, each opening where it is written" do
      get "/docs/decisions"

      expect(last_response).to be_ok
      expect(body).to include('href="/docs/decisions" aria-current="page"', "95 decisions")
      expect(body).to include('data-href="/docs/adr/anfs-001-shell-bands-and-events.md" data-kind="adr"',
                              'data-href="/units/catalog#d1" data-kind="unit"')
      dates = body.scan(%r{<tr class="decision-row.*?tabular-nums">([0-9-]+)</td>}m).flatten
      expect(dates).to eq(dates.sort.reverse)
    end

    it "filters by kind, status, unit and month" do
      get "/docs/decisions", kind: "adr"
      expect(body.scan('data-kind="adr"').size).to eq(2)
      expect(body).not_to include('data-kind="unit"')

      get "/docs/decisions", unit: "catalog"
      expect(body).to include("catalog D1")
    end
  end

  describe "a document (/docs/<path>)" do
    it "shows its text, and its relations both ways: its unit, the items it names, what links to it" do
      get "/docs/standards/roda-apps.md"

      expect(last_response).to be_ok
      expect(reads).to include(["chorus", "show", "standards/roda-apps.md", "--repo", repo])
      expect(body).to include("<title>Roda apps: conventions · anfs</title>", ">standard<", "stable",
                              "How anfs builds its web apps", '<a href="/units/toolkit-api">toolkit-api</a>',
                              '<a href="/items/anfs-n5llj">anfs-n5llj</a>',
                              '<a href="/items/anfs-v19zc">items/anfs-v19zc-chorus-documents-one-typed-class-' \
                              "beside.md</a>",
                              '<a href="/docs/README.md">README.md</a>', "hash_branches")
      expect(body).not_to include("<h1>Roda apps: conventions</h1>") # its # line: the page's heading
    end

    it "refuses a path that leaves the source, and says what chorus said for one it does not know" do
      get "/docs/../chorus.yml"
      expect(last_response.status).to eq(404)

      get "/docs/notes/nope.md"
      expect(body).to include("chorus did not answer", "no fixture for chorus show notes/nope.md")
    end
  end

  describe "an item's typed attachments" do
    it "are a Documents section of its page: type, title, what it concluded" do
      get "/items/anfs-v19zc"

      section = body[%r{<section class="items-section docs-section">.*?</section>}m]
      expect(section).to include('data-type="research" data-relation="attached"',
                                 'href="/docs/items/anfs-v19zc-chorus-documents-one-typed-class-beside.research.md"',
                                 "Documents in chorus sources: inventory and survey",
                                 "Every source here already writes documents")
    end
  end

  describe "a unit's page (/units/<unit>)" do
    it "has its objective, its open items (the list's component), its documents and its text" do
      get "/units/toolkit-api"

      expect(last_response).to be_ok
      expect(body).to include("<title>toolkit-api · anfs</title>", "The toolkit has one API on a host",
                              'href="/items?unit=toolkit-api"',
                              'data-href="/items/anfs-skck?back=%2Funits%2Ftoolkit-api"',
                              'href="/docs/standards/roda-apps.md"', "of the unit", "of an item (anfs-xhlj)",
                              'href="/docs/decisions?unit=toolkit-api"', "units-about")
      expect(body).to include('<turbo-frame id="items-page" target="_top">')
    end

    it "sorts its items as asked, in its own address" do
      get "/units/toolkit-api", sort: "id", dir: "asc"

      expect(body).to include('href="/units/toolkit-api?sort=id&dir=desc"')
    end
  end

  # anfs-mvlf2: a page that named its project (?repo=) keeps it in every link, as the Items pages do
  describe "a page that named its project" do
    let(:named) { "repo=anfs-dev/docs" }

    it "keeps it in the list's tabs, rows, filter form and Clear" do
      get "/docs", repo: repo, type: "standard"

      expect(body).to include(%(href="/docs?#{named}" aria-current="page"), %(href="/docs/decisions?#{named}"),
                              %(data-href="/docs/standards/roda-apps.md?#{named}"),
                              '<input type="hidden" name="repo" value="anfs-dev/docs">',
                              %(<a href="/docs?#{named}" class="self-center text-sm"))
    end

    it "keeps it in the decisions' rows and a document's relations and breadcrumb" do
      get "/docs/decisions", repo: repo
      expect(body).to include(%(data-href="/units/catalog?#{named}#d1" data-kind="unit"))

      get "/docs/standards/roda-apps.md", repo: repo
      expect(body).to include(%(<a href="/units/toolkit-api?#{named}">toolkit-api</a>),
                              %(<a href="/items/anfs-n5llj?#{named}">anfs-n5llj</a>),
                              %(<a href="/docs?#{named}" class=))
    end
  end

  it "keeps the project setting for every page of the plugin" do
    get "/items/project", repo: repo, back: "/docs/decisions"

    expect(last_response.location).to eq("/docs/decisions")
  end
end
