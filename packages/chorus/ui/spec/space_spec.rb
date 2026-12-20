# frozen_string_literal: true

# Chorus on a space's page (anfs-qen3r, anfs-hgiui): the guard section of /spaces/<space> (core/ui's
# space_section), for a space whose docs store is its own and one that inherits it; none for a space
# with no docs store. The reads are real --json (wsm show anfs-dev and anfs-dev/orig, their
# space.yml cut short; chorus store show --space).
# Run: core/containers/ui/bin/plugin-spec <this ui/>
require "plugin_helper"

RSpec.describe "the chorus plugin on a space's page" do
  include PluginHelper

  let(:dir) { File.expand_path("..", __dir__) }
  let(:none) { fixture("wsm-show-anfs-dev.json").merge("space" => "lone") }
  let(:fixtures) do
    {
      %w[wsm show anfs-dev] => fixture("wsm-show-anfs-dev.json"),
      %w[wsm show anfs-dev/orig] => fixture("wsm-show-anfs-dev-orig.json"),
      %w[wsm show lone] => none,
      %w[chorus store show --space anfs-dev] => fixture("store-show.json"),
      %w[chorus store show --space anfs-dev/orig] => fixture("store-show-orig.json")
    }
  end

  before do
    plugin_app(dir) do |argv|
      fixtures.fetch(argv) { { "exit" => 1, "error" => "no fixture for #{argv.join(" ")}" } }
    end
  end

  def section = last_response.body[%r{<section [^>]*data-plugin-section="guard".*?</section>}m]

  it "shows the guard on the space's own docs store: its level, where it is set, the repos it covers" do
    get "/spaces/anfs-dev"

    expect(last_response).to be_ok
    expect(section).to include(">Guard</h2>", ">block</code>", "the space&#39;s guard (space.yml)",
                               "anfs-dev/runtime, core")
    expect(section).not_to include("Open items", "/items")
  end

  it "says a guard inherited from above" do
    get "/spaces/anfs-dev/orig"

    expect(section).to include(">block</code>", "the guard of anfs-dev (space.yml)")
  end

  it "adds nothing for a space with no docs store" do
    get "/spaces/lone"

    expect(last_response).to be_ok
    expect(section).to be_nil
  end
end
