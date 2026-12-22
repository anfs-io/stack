# frozen_string_literal: true

# Chorus on a space's page (anfs-qen3r, anfs-hgiui): the guard section of /spaces/<space> (core/ui's
# space_section), for a space whose docs store is its own and one that inherits it; none for a space
# with no docs store, or when chorus cannot say. The reads are real --json (wsm show anfs-dev and
# anfs-dev/orig, their space.yml cut short; chorus store show --space).
# Run: core/containers/ui/bin/plugin-test <this ui/>
require "plugin_helper"
require_relative "../lib/chorus_ui"

# The chorus plugin on a space's page: what every test below shares
class ChorusGuardBase < PluginTest
  def dir = File.expand_path("..", __dir__)

  # A space named name whose page is wsm show anfs-dev's, and chorus store show's answer for it
  def space(name, store)
    fixtures[["wsm.show", { "space" => name }]] = fixture("wsm-show-anfs-dev.json").merge("space" => name)
    fixtures[["chorus.store.show", { "space" => name }]] = store
  end

  def fixtures
    @fixtures ||= {
      ["wsm.show", { "space" => "anfs-dev" }] => fixture("wsm-show-anfs-dev.json"),
      ["wsm.show", { "space" => "anfs-dev/orig" }] => fixture("wsm-show-anfs-dev-orig.json"),
      ["wsm.show", { "space" => "lone" }] => fixture("wsm-show-anfs-dev.json").merge("space" => "lone"),
      ["chorus.store.show", { "space" => "anfs-dev" }] => fixture("store-show.json"),
      ["chorus.store.show", { "space" => "anfs-dev/orig" }] => fixture("store-show-orig.json")
    }
  end

  def setup
    super
    plugin_app(dir) do |method, params|
      fixtures.fetch([method, params]) { { "exit" => 1, "error" => "no fixture for #{method} #{params}" } }
    end
  end

  def section = last_response.body[%r{<section [^>]*data-plugin-section="guard".*?</section>}m]
end

class ChorusGuardSectionTest < ChorusGuardBase
  test "shows the guard on the space's own docs store: its level, where it is set, the repos it covers" do
    get "/admin/spaces/anfs-dev"

    assert_predicate last_response, :ok?
    assert_has section, ">Guard</h2>", ">block</code>", "the space&#39;s guard (space.yml)", "anfs-dev/runtime, core"
    refute_has section, "Open items", "/items"
  end

  test "says a guard inherited from above" do
    get "/admin/spaces/anfs-dev/orig"

    assert_has section, ">block</code>", "the guard of anfs-dev (space.yml)"
  end

  test "adds nothing for a space with no docs store" do
    get "/admin/spaces/lone"

    assert_predicate last_response, :ok?
    assert_nil section
  end

  test "adds nothing when chorus store show fails (exit 1, or an older chorus not opened to rpc)" do
    space("broken", { "exit" => 1, "error" => "chorus: store show: no such space" })
    space("older", { "exit" => 2, "error" => "refused: chorus is not a toolkit tool" })

    %w[broken older].each do |name|
      get "/admin/spaces/#{name}"
      assert_predicate last_response, :ok?
      assert_nil section, name
    end
  end

  test "says when the level is this machine's CHORUS_LEVEL, not the space's file" do
    space("env", fixture("store-show.json").merge("space" => "env", "level" => "warn", "level_from" => "env"))

    get "/admin/spaces/env"

    assert_has section, ">warn</code>", "this machine&#39;s CHORUS_LEVEL"
    refute_has section, "space.yml"
  end

  test "says no repository here when the guard covers none" do
    space("bare", fixture("store-show.json").merge("space" => "bare", "repos" => []))

    get "/admin/spaces/bare"

    assert_has section, ">block</code>", "no repository here"
  end

  test "adds nothing when chorus names no level" do
    space("unset", fixture("store-show.json").merge("space" => "unset", "level" => ""))

    get "/admin/spaces/unset"

    assert_predicate last_response, :ok?
    assert_nil section
  end
end

# ChorusUi::Guard.of: store show's row as the section's facts, pure
class ChorusGuardOfTest < UiTest
  def row = JSON.parse(File.read(File.join(__dir__, "fixtures", "store-show.json")))

  def of(...) = ChorusUi::Guard.of(...)

  test "is the space's own store: its level, where it is set, the repos' ids" do
    assert_attributes of(row, "anfs-dev"), space: "anfs-dev", repository: "anfs-dev/docs", from: "own",
                                           level: "block", level_from: "file", repos: %w[anfs-dev/runtime core]
  end

  test "names the space a store is inherited from" do
    assert_equal "anfs-dev", of(row, "anfs-dev/orig").from
  end

  test "is nil for a row with no store, or no level" do
    assert_nil of({}, "lone")
    assert_nil of(row.merge("source" => { "id" => "" }), "anfs-dev")
    assert_nil of(row.merge("level" => ""), "anfs-dev")
    assert_nil of(row.merge("level" => nil), "anfs-dev")
  end

  test "keeps only the repos with an id" do
    repos = [{ "id" => "core" }, { "id" => "" }, { "path" => "/x" }]
    assert_equal %w[core], of(row.merge("repos" => repos), "anfs-dev").repos
    assert_empty of(row.merge("repos" => nil), "anfs-dev").repos
  end
end
