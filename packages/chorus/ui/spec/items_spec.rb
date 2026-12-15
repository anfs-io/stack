# frozen_string_literal: true

# The Items plugin against the ui (core/containers/ui's plugin_helper): its reads answered from
# chorus's and wsm's real --json output (spec/fixtures, recorded 2026-12-16 from anfs-dev/docs,
# $HOME as /home/me), its writes the argv of a job. Run: core/containers/ui/bin/plugin-spec <this ui/>
require "plugin_helper"

RSpec.describe "the Items plugin" do
  include PluginHelper

  let(:dir) { File.expand_path("..", __dir__) }
  let(:repo) { "anfs-dev/docs" }
  let(:inbox) { [] }
  let(:reads) { [] }
  let(:fixtures) do
    {
      %w[chorus project list] => fixture("project-list.json"),
      %w[wsm repo list] => fixture("wsm-repo-list.json"),
      ["chorus", "list", "--repo", repo] => fixture("list.json"),
      ["chorus", "show", "anfs-skck", "--repo", repo] => fixture("show-anfs-skck.json"),
      %w[anfs inbox ls] => inbox
    }
  end

  before do
    plugin_app(dir) do |argv|
      reads << argv
      fixtures.fetch(argv) { { "exit" => 1, "error" => "no fixture for #{argv.join(" ")}" } }
    end
  end

  def body = last_response.body

  describe "the list" do
    it "groups by state (ready, draft, done), the highest priority first, with the filter's tokens" do
      get "/items"

      expect(last_response).to be_ok
      expect(body).to include('<option value="anfs-dev/docs" selected>anfs (anfs-dev/docs)</option>')
      groups = body.scan(%r{<th colspan="7" scope="rowgroup"><strong>(\w+)</strong>}).flatten
      expect(groups).to eq(%w[ready draft done])
      ready = body[%r{rowgroup"><strong>ready.*?</tbody>}m]
      expect(ready.scan(/data-id="([^"]+)"/).flatten.first).to eq("anfs-skck") # P0 first
      expect(body).to include('data-tokens="state:ready kind:plan unit:toolkit-api needs:person priority:0 ' \
                              'progress:active"')
      expect(body).to include('data-href="/items/anfs-skck"',
                              'data-branch="anfs-skck-a-linear-style-ui-over-chorus-items-for"')
      expect(reads).to include(["chorus", "list", "--repo", repo])
    end

    it "groups by unit with ?group=unit" do
      get "/items", group: "unit"

      groups = body.scan(%r{scope="rowgroup"><strong>([\w-]+)</strong>}).flatten
      expect(groups).to eq(groups.sort)
      expect(groups).to include("toolkit-api", "chorus", "remote-agents")
    end

    it "badges what waits on the person, progress, kind, and tasks" do
      get "/items"

      expect(body).to include('class="badge tone-warn" title="**Needs the person:**', "needs you",
                              '<span class="badge tone-warn">active</span>', "3 of 6")
    end

    it "offers the keys: S, P, ⌘K, ⌘., ⌘⇧., and the menus that write" do
      get "/items"

      %w[s p mod+k mod+. mod+shift+.].each { expect(body).to include(%(data-key="#{it}")) }
      expect(body).to include('id="items-state-form" method="post" action="/items/action"',
                              '<input type="hidden" name="repo" value="anfs-dev/docs">',
                              'name="state" value="dropped" disabled', 'name="priority" value="0" disabled')
    end
  end

  it "shows the board: draft, ready, active (derived, read only), done" do
    get "/items/board"

    columns = body.scan(/<section class="items-column items-column-(\w+)"><h2>[^<]+<span class="muted"> (\d+)/).to_h
    expect(columns).to eq("draft" => "5", "ready" => "3", "active" => "1", "done" => "3")
    expect(body[%r{items-column-active.*?</section>}m]).to include("read only", "anfs-skck")
  end

  describe "an item" do
    it "shows its fields, sections as markdown, tasks, branches, commits and its Log" do
      get "/items/anfs-skck"

      expect(last_response).to be_ok
      expect(body).to include("<title>anfs-skck · anfs</title>", "A Linear-style ui over chorus items",
                              '<progress value="3" max="6"></progress> 3 of 6', "core:anfs-skck-ui",
                              "<h3>Design: the plugin seam (T004)</h3>", "<h3>Tasks</h3>",
                              "☑ T001 chorus: JSON arrays", "☐ T005", "stack@03da2d3",
                              "written by claude-code", 'data-keys-back="/items"', 'aria-selected="true"')
      expect(body[%r{<h3>Timeline.*?</section>}m]).to include("T001-T003 done in stack@ab1548d")
      expect(body).not_to include("<h3>Log</h3>")
    end

    it "says what chorus said when it fails" do
      get "/items/anfs-zzzz"

      expect(body).to include("chorus did not answer", "no fixture for chorus show anfs-zzzz")
    end
  end

  describe "waiting on you" do
    let(:inbox) do
      [{ "id" => "1a2b3c4d", "step" => "verify", "space" => "anfs-dev", "what" => "approve", "age" => "2h",
         "status" => "waiting" }]
    end

    it "lists the items that need the person with their line, then the inbox" do
      get "/items/waiting"

      expect(body).to include("Items (3)", "anfs-skck", "anfs-dj40", "anfs-j0ud", "<strong>Needs the person:</strong>",
                              "The inbox", "1a2b3c4d", "anfs inbox")
      expect(body).not_to include("anfs-ox8c")
    end

    it "counts them in the nav" do
      get "/items"

      expect(body).to include('<a href="/items/waiting" class="plugin-nav">Waiting on you<span class="count">3</span>')
    end
  end

  describe "the project setting" do
    it "is kept per browser, and only a project chorus and wsm both know" do
      get "/items/project", repo: repo, back: "/items/board"

      expect(last_response.status).to eq(302)
      expect(last_response.headers["location"]).to eq("/items/board")
      expect(last_response.headers["set-cookie"]).to include("anfs_items_repo=anfs-dev%2Fdocs", "path=/items")

      get "/items/project", back: "https://evil.example/"
      expect(last_response.headers["location"]).to eq("/items")
    end

    it "addresses a project by its source's wsm id (chorus 0.11: found from its chorus.yml), the directory aside" do
      fixtures[%w[chorus project list]] = fixture("project-list.json").map { it.merge("source" => "/elsewhere/docs") }

      get "/items"

      expect(body).to include('<option value="anfs-dev/docs" selected>anfs (anfs-dev/docs)</option>')
    end

    it "says so when no project can be addressed" do
      fixtures[%w[wsm repo list]] = []

      get "/items"

      expect(body).to include("No chorus project whose source wsm knows")
    end
  end

  describe "writes, only as jobs running chorus state or set" do
    it "sets a state" do
      act "/items/action", verb: "state", subject: "anfs-skck", repo:, state: "done"

      expect(last_response).to be_ok
      expect(plugin_jobs.started).to eq([{ argv: ["chorus", "state", "anfs-skck", "done", "--repo", repo],
                                           subject: "anfs-skck", verb: "state" }])
    end

    it "sets a priority" do
      act "/items/action", verb: "priority", subject: "anfs-1whd", repo:, priority: "2"

      expect(plugin_jobs.started.first[:argv]).to eq(["chorus", "set", "anfs-1whd", "priority", "2", "--repo", repo])
    end

    it "refuses anything else: another state, a priority out of range, an id or a project it does not know" do
      [{ verb: "state", subject: "anfs-skck", repo:, state: "active" },
       { verb: "priority", subject: "anfs-skck", repo:, priority: "7" },
       { verb: "state", subject: "anfs-skck; rm -rf", repo:, state: "done" },
       { verb: "state", subject: "anfs-skck", repo: "other/docs", state: "done" },
       { verb: "promote", subject: "anfs-skck", repo: }].each do |params|
        act "/items/action", params
        expect(last_response.status).to eq(422), params.inspect
      end
      expect(plugin_jobs.started).to be_empty
    end
  end
end
