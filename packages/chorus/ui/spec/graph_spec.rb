# frozen_string_literal: true

# The derived ready queue in the ui (anfs-rbv2c): chorus list's blocked and blocked_by on the List
# (the state's word, a mark, a Blocked filter) and the Board (a Blocked column, Ready only what can
# start, what each waits on); an item's Dependencies (chorus graph <id>: the Mermaid flowchart and
# its layers) and its After, Blocked by, Depth and Unblocks; a unit's. The list is spec/fixtures'
# list.json with chorus 0.31's keys merged in; the graphs chorus graph's real --json
# (graph-anfs-0pj3.json, graph-unit-secrets.json: anfs-dev/docs, 2026-12-19, $HOME as /home/me).
# Run: core/containers/ui/bin/plugin-spec <this ui/>
require "plugin_helper"

RSpec.describe "the Items plugin's ready queue and graph" do
  include PluginHelper

  let(:dir) { File.expand_path("..", __dir__) }
  let(:repo) { "anfs-dev/docs" }
  # anfs-1whd (ready) waits on anfs-2erw (ready); anfs-0a2f (draft) on anfs-1whd
  let(:derived) do
    { "anfs-1whd" => { "blocked" => true, "blocked_by" => ["anfs-2erw"], "depth" => 1, "unblocks" => 1 },
      "anfs-0a2f" => { "blocked" => true, "blocked_by" => ["anfs-1whd"], "depth" => 2, "unblocks" => 0 },
      "anfs-2erw" => { "blocked" => false, "blocked_by" => [], "depth" => 0, "unblocks" => 2 } }
  end
  let(:list) do
    fixture("list.json").map do |item|
      closed = %w[done dropped].include?(item["state"])
      base = { "blocked" => false, "blocked_by" => [], "depth" => closed ? nil : 0, "unblocks" => closed ? nil : 0 }
      item.merge(base, derived.fetch(item["id"], {}))
    end
  end
  let(:item) do
    fixture("show-anfs-skck.json").merge("id" => "anfs-0pj3", "after" => ["anfs-dnae"], "blocked_by" => ["anfs-dnae"],
                                         "blocks" => %w[anfs-2ee4 anfs-qnx7 anfs-z9ih], "blocked" => true,
                                         "depth" => 1, "unblocks" => 4)
  end
  let(:fixtures) do
    {
      %w[chorus store list] => fixture("store-list.json"),
      %w[wsm repo list] => fixture("wsm-repo-list.json"),
      ["chorus", "list", "--repo", repo] => list,
      ["chorus", "show", "anfs-0pj3", "--repo", repo] => item,
      ["chorus", "questions", "anfs-0pj3", "--repo", repo] => [],
      ["chorus", "graph", "anfs-0pj3", "--repo", repo] => fixture("graph-anfs-0pj3.json"),
      ["chorus", "show", "anfs-skck", "--repo", repo] => fixture("show-anfs-skck.json"),
      ["chorus", "graph", "anfs-skck", "--repo", repo] => [fixture("graph-anfs-0pj3.json").first.merge(
        "id" => "anfs-skck", "root" => true, "unblocks" => 0
      )],
      ["chorus", "show", "secrets", "--repo", repo] => { "id" => "secrets", "kind" => "unit", "state" => "active",
                                                         "fields" => {}, "body" => "# secrets\n", "documents" => [] },
      ["chorus", "features", "secrets", "--repo", repo] => [],
      ["chorus", "store", "show", "--repo", repo] => fixture("store-show.json"),
      ["chorus", "graph", "--unit", "secrets", "--repo", repo] => fixture("graph-unit-secrets.json"),
      %w[anfs inbox ls] => []
    }
  end

  before do
    plugin_app(dir) do |argv|
      missing = { "exit" => 1, "error" => "no fixture for #{argv.join(" ")}" }
      fixtures.fetch(argv) { fixtures.fetch(argv - ["--up"], missing) }
    end
  end

  def body = last_response.body

  def row(id) = body[%r{<tr [^>]*data-id="#{id}".*?</tr>}m]

  def columns
    body.scan(%r{<section class="items-column items-column-(\w+) .*?</span>\w+<span class="[^"]*">(\d+)</span>}m).to_h
  end

  describe "the list" do
    it "says Blocked for a ready item that waits, marks a waiting draft, what it waits on in the tooltip" do
      get "/items"

      expect(row("anfs-1whd")).to include("Blocked", 'title="Waits on anfs-2erw"')
      expect(row("anfs-1whd")).not_to include("items-blocked")
      expect(row("anfs-0a2f")).to include('class="items-blocked', ">blocked</span>", "Draft")
      expect(row("anfs-2erw")).to include("Ready")
      expect(row("anfs-2erw")).not_to include("Waits on")
    end

    it "filters by Blocked: yes or no, for open items" do
      get "/items?blocked=yes"

      expect(body.scan(/data-keys-row="" data-href="[^"]+" data-id="([^"]+)"/).flatten)
        .to contain_exactly("anfs-1whd", "anfs-0a2f")
      expect(body).to include('name="blocked"')
      get "/items?blocked=no&state=ready"
      expect(body.scan(/data-keys-row="" data-href="[^"]+" data-id="([^"]+)"/).flatten)
        .to contain_exactly("anfs-skck", "anfs-ox8c", "anfs-2erw")
    end

    it "groups Blocked after Ready by state" do
      get "/items?group=state"

      expect(body.scan(/<tbody class="[^"]*items-group[^"]*" data-group="([^"]*)"/).flatten)
        .to eq(%w[active ready blocked draft])
    end
  end

  it "puts a ready item that waits in the board's Blocked column, with what it waits on; Ready can start" do
    get "/items/board"

    expect(columns).to eq("active" => "1", "ready" => "2", "blocked" => "1", "draft" => "5", "done" => "3")
    blocked = body[%r{items-column-blocked.*?</section>}m]
    expect(blocked).to include("anfs-1whd", "Waits on", '<a href="/items/anfs-2erw?back=')
    expect(body[%r{items-column-ready .*?</section>}m]).not_to include("anfs-1whd")
    expect(body[%r{items-column-draft.*?</section>}m]).to include('class="items-blocked')
    expect(body).to include('href="/items/board?column=blocked"')
  end

  describe "an item" do
    it "draws its dependency graph both ways, as Mermaid and as layers, each item linked" do
      get "/items/anfs-0pj3"

      expect(last_response).to be_ok
      graph = body[%r{<section class="items-section items-graph".*?</section>}m]
      expect(graph).to include("Dependencies</h2>", "Waits on 1; depth 1; unblocks 4.", 'class="diagram',
                               "flowchart LR", "anfs_dnae --&gt; anfs_0pj3", "class anfs_0pj3 root",
                               "Layer 0: can start", "Layer 3")
      expect(graph).to match(/class [a-z0-9_,]*anfs_0pj3[a-z0-9_,]* blocked/)
      expect(graph.scan(%r{<a href="(/items/[^"]+)" class="shrink-0}).flatten.first(2))
        .to eq(["/items/anfs-dnae", "/items/anfs-0pj3"])
      expect(graph).to include("unblocks 5")
    end

    it "says After, Blocked by, Blocks, Depth and Unblocks among its properties" do
      get "/items/anfs-0pj3"

      facts = body[%r{<aside class="items-properties.*?</aside>}m]
      expect(facts).to include(">After</dt>", ">Blocked by</dt>", ">Blocks</dt>", ">Depth</dt>", ">Unblocks</dt>",
                               '<a href="/items/anfs-dnae">anfs-dnae</a>', "<dd class=\"m-0 min-w-0\">4</dd>")
    end

    it "has no Dependencies section when its graph is itself alone, or chorus has no graph" do
      get "/items/anfs-skck"
      expect(body).not_to include("items-graph")

      fixtures.delete(["chorus", "graph", "anfs-0pj3", "--repo", repo])
      get "/items/anfs-0pj3"
      expect(last_response).to be_ok
      expect(body).not_to include("items-graph")
    end
  end

  it "draws a unit's open items and what they wait on, on the unit's page" do
    get "/units/secrets"

    expect(last_response).to be_ok
    graph = body[%r{<section class="items-section items-graph".*?</section>}m]
    expect(graph).to include("Dependencies of its open items</h2>", "flowchart LR", "Layer 0: can start",
                             "/items/anfs-dnae")
  end
end
