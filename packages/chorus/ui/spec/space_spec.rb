# frozen_string_literal: true

# Chorus on a space's page (anfs-qen3r): the plugin's section of /spaces/<space> (core/ui's
# space_section), for a space whose docs store is its own and one that inherits it; none for a space
# with no docs store. The reads are real --json (wsm show anfs-dev and anfs-dev/orig, their space.yml
# cut short; the store's list, store show --space and the register's notices of the other specs).
# Run: core/containers/ui/bin/plugin-spec <this ui/>
require "plugin_helper"

RSpec.describe "the Items plugin on a space's page" do
  include PluginHelper

  let(:dir) { File.expand_path("..", __dir__) }
  let(:repo) { "anfs-dev/docs" }
  let(:in_force) { fixture("notices.json").select { it["in_force"] } }
  let(:none) { fixture("wsm-show-anfs-dev.json").merge("space" => "lone") }
  let(:fixtures) do
    {
      %w[chorus store list] => fixture("store-list.json"),
      %w[wsm repo list] => fixture("wsm-repo-list.json"),
      %w[wsm show anfs-dev] => fixture("wsm-show-anfs-dev.json"),
      %w[wsm show anfs-dev/orig] => fixture("wsm-show-anfs-dev-orig.json"),
      %w[wsm show lone] => none,
      %w[chorus store show --space anfs-dev] => fixture("store-show.json"),
      %w[chorus store show --space anfs-dev/orig] => fixture("store-show-orig.json"),
      ["chorus", "list", "--repo", repo] => fixture("list.json"),
      %w[chorus notice list --space anfs-dev --in-force] => in_force,
      %w[chorus notice list --space anfs-dev/orig --in-force] => []
    }
  end

  before do
    plugin_app(dir) do |argv|
      fixtures.fetch(argv) { { "exit" => 1, "error" => "no fixture for #{argv.join(" ")}" } }
    end
  end

  def section = last_response.body[%r{<section [^>]*data-plugin-section="chorus".*?</section>}m]

  it "shows the space's own docs store: its prefix and id, the guard, the open items, the notices in force, links" do
    get "/spaces/anfs-dev"

    expect(last_response).to be_ok
    expect(section).to include(">Chorus</h2>", ">anfs</strong>", "tkj76y3abc", "anfs-dev/docs, this space&#39;s",
                               ">block</code>", "the store&#39;s space&#39;s guard (space.yml)",
                               "on anfs-dev/runtime, core", ">Register<", ">anfs-dev/docs</code>")
    open = fixture("list.json").count { !%w[done dropped].include?(it["state"]) }
    expect(section).to match(%r{<a href="/items\?repo=anfs-dev/docs" class="chorus-open[^"]*">#{open}</a>})
    expect(in_force).not_to be_empty
    in_force.each { expect(section).to include(%(href="/register/#{it["id"]}?repo=anfs-dev/docs")) }
    expect(section).to include('href="/register?repo=anfs-dev/docs"', 'href="/items/search?repo=anfs-dev/docs"')
  end

  it "says a docs store inherited from above, and no notices in force" do
    get "/spaces/anfs-dev/orig"

    expect(section).to include("inherited from", 'href="/spaces/anfs-dev"', "no notices in force")
  end

  it "adds nothing for a space with no docs store" do
    get "/spaces/lone"

    expect(last_response).to be_ok
    expect(section).to be_nil
  end
end
