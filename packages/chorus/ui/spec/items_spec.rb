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
      # written for anfs-krnm (anfs's docs keep no catalog yet), in chorus features' and project show's keys
      ["chorus", "features", "crm", "--repo", repo] => fixture("features-crm.json"),
      ["chorus", "features", "toolkit-api", "--repo", repo] => [],
      ["chorus", "project", "show", "--repo", repo] => fixture("project-show.json"),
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

  def ids = body.scan(/data-keys-row="" data-href="[^"]+" data-id="([^"]+)"/).flatten

  describe "the list" do
    it "is one line per item, grouped Active, Ready, Draft, the highest priority first; done left out" do
      get "/items"

      expect(last_response).to be_ok
      groups = body.scan(/<section class="items-group" aria-label="(\w+)">/).flatten
      expect(groups).to eq(%w[Active Ready Draft])
      expect(body[%r{aria-label="Active".*?</section>}m]).to include('data-id="anfs-skck"')
      expect(ids).not_to include("anfs-6p3i", "anfs-08jy", "anfs-08pp")
      expect(body).to include('data-href="/items/anfs-skck"',
                              'data-branch="anfs-skck-a-linear-style-ui-over-chorus-items-for"',
                              "All done and dropped (3) ›", "9 of 12 items")
      expect(reads).to include(["chorus", "list", "--repo", repo])
    end

    it "shows the done and dropped when a state filter asks for them" do
      get "/items?state=done"

      expect(ids).to contain_exactly("anfs-6p3i", "anfs-08jy", "anfs-08pp")
      expect(body).to include('aria-label="Done"')
    end

    it "groups by unit with ?group=unit" do
      get "/items", group: "unit"

      groups = body.scan(/<section class="items-group" aria-label="([\w-]+)">/).flatten
      expect(groups).to eq(groups.sort)
      expect(groups).to include("toolkit-api", "chorus", "remote-agents")
    end

    it "marks what waits on you (the ask its tooltip), P0 and P1, the state as an icon, and the age" do
      get "/items"

      expect(body).to match(/<span class="needs-you [^"]*" title="review this design before T005/)
      expect(body).to include('title="Priority 0">P0</span>', '<span class="sr-only">active</span>')
      expect(body).to match(%r{<span class="age [^"]*">(today|\d+ (days?|weeks|months))</span>})
    end

    it "offers the keys: S, P, ⌘K, ⌘., ⌘⇧., in a bar shown with a selection, and the menus that write" do
      get "/items"

      %w[s p mod+k mod+. mod+shift+.].each { expect(body).to include(%(data-key="#{it}")) }
      expect(body).to match(/class="items-toolbar [^"]*hidden[^"]*" data-items--items-target="bar"/)
      expect(body).to include('id="items-state-form" method="post" action="/items/action"',
                              '<input type="hidden" name="repo" value="anfs-dev/docs">',
                              'name="state" value="dropped" disabled', 'name="priority" value="0" disabled')
    end

    it "offers no writes to a viewer who may not act (another machine), and says it only reads" do
      ui.opts[:local_only] = false
      get "/items", {}, { "REMOTE_ADDR" => "192.168.1.20" }

      expect(body).to include("Read-only here", 'data-key="mod+."')
      expect(body).not_to include('data-key="s"', "items-state-form", "items-palette")
    end
  end

  describe "a page at a time (anfs-i1rk)" do
    def groups = body.scan(/<section class="items-group" aria-label="(\w+)">/).flatten

    it "pages the filtered list in its grouped order, the groups within the page, their whole size in the header" do
      get "/items?per=3"
      first = ids
      expect(first.size).to eq(3)
      expect(groups).to eq(%w[Active Ready])
      expect(body).to include("1–3 of 9 items", "Page 1 of 3")
      expect(body).to match(%r{href="/items\?page=2&per=3" [^>]*rel="next"[^>]*data-turbo-frame="items-page"})
      expect(body).not_to include("All done and dropped") # after the last page

      get "/items?per=3&page=2"
      expect(ids.size).to eq(3)
      expect(ids & first).to be_empty
      expect(groups).to eq(%w[Ready Draft])
      expect(body).to include("4–6 of 9 items", '<span class="font-normal text-muted-foreground tabular-nums">5</span>',
                              "continued")

      get "/items?per=3&page=3"
      expect(ids.size).to eq(3)
      expect(body).to include("All done and dropped (3) ›")
    end

    it "keeps the filters in the page links, and per in the filter bar's form and links; a filter starts at page 1" do
      get "/items?state=draft&per=2&page=2"

      expect(groups).to eq(["Draft"])
      expect(body).to include("3–4 of 5 items", '<input type="hidden" name="per" value="2">')
      expect(body).to match(%r{href="/items\?state=draft&page=3&per=2" [^>]*rel="next"})
      expect(body).to match(%r{<a href="/items\?per=2" class="items-chip-x}) # the chip's ×: no page
    end

    it "says a page past the last is not there, and links the last" do
      get "/items?per=4&page=7"

      expect(last_response).to be_ok
      expect(ids).to be_empty
      expect(body).to include("There is no page 7", 'href="/items?page=3&per=4"')
    end

    it "shows the whole list on one page by default (50), with no pages" do
      get "/items"

      expect(ids.size).to eq(9)
      expect(body).not_to include('role="navigation"')
    end
  end

  describe "the filter bar" do
    def checked(key) = body.scan(/name="#{key}" value="([^"]+)" checked>/).flatten

    it "is a GET form that reloads the page's frame and advances the URL, F, /, Apply for no JS" do
      get "/items"

      expect(body).to include('<turbo-frame id="items-page" target="_top">',
                              '<form method="get" action="/items" class="items-filters mb-3" ' \
                              'data-turbo-frame="items-page" data-turbo-action="advance" ' \
                              'data-controller="items--filters"',
                              'data-key="f" data-key-label="Add a filter"', 'data-controller="ruby-ui--combobox"',
                              'data-action="ruby-ui--combobox#togglePopover"', "data-keys-filter",
                              'data-items--filters-target="apply">Apply</button>', "9 of 12 items")
      expect(body).to match(/<input type="search" [^<]*data-keys-filter=""[^<]*name="q" value=""/)
      expect(body).not_to include("items-chip-key", ">Clear<")
    end

    it "offers every declared filter, its choices from the items, with how many each would show" do
      get "/items"

      menu = body[%r{data-ruby-ui--combobox-target="popover".*?No filter matches</div>}m]
      expect(menu.scan(/role="group" label="(\w+)"/).flatten).to eq(%w[State Kind Unit Priority Needs Assignee Tags])
      choices = ->(key) { menu.scan(/name="#{key}" value="([^"]+)"/).flatten }
      expect(choices.call("state")).to eq(%w[draft ready done dropped])
      expect(choices.call("kind")).to eq(%w[bug idea plan task])
      expect(choices.call("priority")).to eq(%w[0 1 2 3 4 none])
      expect(choices.call("needs")).to eq(%w[person none])
      expect(choices.call("assignee")).to eq(%w[none])
      expect(choices.call("tags")).to eq(%w[now-units toolkit none])
      count = ->(text, n) { %r{data-text="#{text}"[^>]*><span>[^<]+</span><span class="items-choice-count[^"]*">#{n}<} }
      expect(menu).to match(count.call("State: ready", 4)).and match(count.call("Priority: P0", 1))
      # a choice nothing would show is muted
      expect(menu).to match(/text-muted-foreground" role="option" [^<]*><input [^<]*data-text="State: dropped"/)
    end

    it "filters server-side: several values of one filter any, filters all, chips for each" do
      get "/items?state=ready&state=draft&kind=bug,task"

      expect(ids).to contain_exactly("anfs-1whd", "anfs-2erw", "anfs-ox8c", "anfs-dj40", "anfs-j0ud", "anfs-0a2f")
      expect(checked("state")).to eq(%w[draft ready])
      expect(checked("kind")).to eq(%w[bug task])
      expect(body).to include('text-muted-foreground">State</span>', ">is any of</a>", ">draft, ready</button>",
                              'text-muted-foreground">Kind</span>', "6 of 12 items",
                              'href="/items?kind=bug&kind=task" class="items-chip-x',
                              'href="/items?state=draft&state=ready&kind=bug&kind=task&not=state" ' \
                              'class="items-chip-op')
      expect(body).to match(%r{<a href="/items" [^>]*items-clear[^>]*data-turbo-frame="items-page"[^>]*>Clear</a>})
      # the counts on a filter's choices hold the other filters: bugs and tasks by state
      expect(body).to match(%r{data-text="State: done"[^>]*><span>done</span><span class="items-choice-count[^"]*">1<})
    end

    it "negates a filter with not=<key> or chorus's ^, and matches none (no value)" do
      get "/items?state=done&not=state&priority=none"
      expect(ids.size).to eq(8)
      expect(body).to include(">is not</a>", '<input type="hidden" name="not" value="state">')

      get "/items?state=^done,dropped&needs=person"
      expect(ids).to contain_exactly("anfs-skck", "anfs-dj40", "anfs-j0ud")
    end

    it "searches the id and title, every word" do
      get "/items?q=LINEAR%20ui"
      expect(ids).to eq(["anfs-skck"])

      get "/items?q=anfs-1whd"
      expect(ids).to eq(["anfs-1whd"])
    end

    it "reads only declared params and values that are a filter's choices; the rest never reaches the page" do
      get "/items?state=active&state=%3Cscript%3E&unit=CHORUS&evil=1&q=#{"x" * 300}"

      expect(checked("state")).to be_empty
      expect(checked("unit")).to eq(["chorus"])
      expect(body).not_to include("<script>", "evil")
      expect(body).to include("maxlength=\"200\"", "No item matches.")
      expect(body).not_to include("x" * 201)
    end

    it "keeps the filters across List and Board, and the grouping" do
      get "/items?unit=chorus&group=unit"

      expect(body).to match(%r{<a href="/items/board\?unit=chorus&group=unit" [^>]*class="[^"]*">Board</a>})
      expect(body).to include('<input type="hidden" name="group" value="unit">',
                              'href="/items?unit=chorus" data-turbo-frame="items-page" data-turbo-action="advance" ')
      expect(body.scan(/<section class="items-group" aria-label="([\w-]+)">/).flatten).to eq(["chorus"])
    end

    it "filters the board's columns" do
      get "/items/board?kind=bug"

      expect(columns).to eq("active" => "0", "ready" => "2", "draft" => "0", "done" => "1")
      expect(body).to include('action="/items/board" class="items-filters', "3 of 12 items")
      expect(body).not_to include("items-group-by")
    end
  end

  describe "the filters' model (ChorusUi::Filters)" do
    let(:items) { fixture("list.json") }

    it "takes repeated and comma values, case-insensitively, as the choice is written" do
      filters = ChorusUi::Filters.parse("state=READY,draft&state=ready&tags=Toolkit", items)

      expect(filters.selected).to eq("state" => %w[draft ready], "tags" => ["toolkit"])
      expect(filters.href("/items")).to eq("/items?state=draft&state=ready&tags=toolkit")
    end

    it "takes a query string it cannot parse as no filter" do
      expect(ChorusUi::Filters.parse("q=%E0%A4%A&state=%", items).any?).to be(false)
    end
  end

  def columns
    body.scan(%r{<section class="items-column items-column-(\w+) .*?</span>\w+<span class="[^"]*">(\d+)</span>}m).to_h
  end

  it "shows the board: active (derived, read only), ready, draft, done; on a phone one column at a time" do
    get "/items/board"

    expect(columns).to eq("active" => "1", "ready" => "3", "draft" => "5", "done" => "3")
    expect(body[%r{items-column-active.*?</section>}m]).to include("read only", "anfs-skck")
    expect(body).to include('<nav aria-label="Columns"', 'href="/items/board?column=draft"')
    expect(body).to match(/items-column-draft [^"]*max-sm:hidden/)
    expect(body).not_to match(/items-column-ready [^"]*max-sm:hidden/)
    get "/items/board?column=draft"
    expect(body).to match(/items-column-ready [^"]*max-sm:hidden/)
  end

  describe "an item" do
    it "shows its title, the ask once, the body left and its properties right, the commits folded, its Log" do
      get "/items/anfs-skck"

      expect(last_response).to be_ok
      expect(body).to include("<title>anfs-skck · anfs</title>", "A Linear-style ui over chorus items",
                              '<progress value="3" max="6" class="mr-1 w-16 align-middle"></progress>3 of 6',
                              "core:anfs-skck-ui", "Design: the plugin seam (T004)</h2>", "Tasks</h2>",
                              "☑ T001 chorus: JSON arrays", "☐ T005", "stack@03da2d3",
                              '<dt class="text-muted-foreground">Written by</dt>', 'data-keys-back="/items"',
                              "data-item-page", 'aria-label="Properties"', ">Properties</summary>")
      expect(body).not_to include('aria-selected="true"')
      expect(body.scan("review this design before T005").size).to eq(1) # the box, not the body's paragraph again
      expect(body).to match(%r{<summary [^>]*>\d+ commits?, (all merged|\d+ not merged)</summary>})
      expect(body[%r{Timeline</h2>.*?</section>}m]).to include("T001-T003 done in stack@ab1548d")
      expect(body).not_to include("Log</h2>")
    end

    it "says what chorus said when it fails" do
      get "/items/anfs-zzzz"

      expect(body).to include("chorus did not answer", "no fixture for chorus show anfs-zzzz")
    end
  end

  describe "a unit's feature catalog" do
    it "is one table in build order: #, P, feature and what, area, state, the item or the row's slug" do
      get "/items/units/crm"

      expect(last_response).to be_ok
      expect(reads).to include(["chorus", "features", "crm", "--repo", repo])
      expect(body).to include("crm: features", "4 features, in build order: 1 done, 1 scheduled as items, 1 deferred.")
      features = body.scan(/<td class="title">(?:<a [^>]*>|<span>)([^<]+)</).flatten
      expect(features).to eq(["Contacts", "Filters, sort | search", "Duplicate merge", "Deal outcome"])
      expect(body).to include('data-href="/items/anfs-skck"', "Every list filtered, sorted and searched alike",
                              '<code title="Chorus-Item: crm#deal-outcome">crm#deal-outcome</code>')
      first = %r{<tr class="quiet" data-keys-row="" data-href="/items/anfs-skck".*?<td class="num muted">1</td>}
      expect(body).to match(first)
      expect(body).to match(%r{badge tone-warn[^"]*">deferred</span>})
      expect(body).to match(%r{badge tone-warn[^"]*">active</span>})
    end

    it "says what each priority means, from the project's chorus.yml" do
      get "/items/units/crm"

      expect(body).to include("<dt>P1</dt><dd>a small team misses it in week one</dd>")
    end

    it "says how to keep one when the unit has none" do
      get "/items/units/toolkit-api"

      expect(last_response).to be_ok
      expect(body).to include("toolkit-api keeps no feature catalog", "units/toolkit-api.features.md")
    end

    it "is linked from an item's unit and from the list's unit groups" do
      get "/items/anfs-skck"
      expect(body).to include('<a href="/items/units/toolkit-api">toolkit-api</a>')
      get "/items", group: "unit"
      expect(body).to match(%r{<a href="/items/units/chorus" class="items-catalog-link [^"]*">features</a>})
    end

    it "groups the list by area (area/ tags) when an item has one" do
      get "/items"
      expect(body).not_to include("group=area")
      items = [{ "id" => "a", "tags" => ["area/records"] }, { "id" => "b", "tags" => [] }]
      expect(ChorusUi.group(items, "area").map(&:first)).to eq(["records", ""])
      expect(ChorusUi::Filters.parse("group=area", []).group).to eq("area")
      expect(ChorusUi::Filters.parse("group=nope", []).group).to eq("state")
    end
  end

  describe "waiting on you" do
    let(:inbox) do
      [{ "id" => "1a2b3c4d", "step" => "verify", "space" => "anfs-dev", "what" => "approve", "age" => "2h",
         "status" => "waiting" }]
    end

    it "lists the items that need the person with the whole ask, the longest waiting first, then the inbox" do
      get "/items/waiting"

      expect(ids).to eq(%w[anfs-dj40 anfs-j0ud anfs-skck])
      expect(body).to include("review this design before T005", "(d) adding a markdown gem", "The inbox", "1a2b3c4d",
                              "anfs inbox", "1 of 3")
      expect(body).not_to include("anfs-ox8c", "<strong>Needs the person:</strong>")
    end

    it "shows one at a time on a phone (?at=), with Previous and Next" do
      get "/items/waiting?at=1"

      expect(body).to include("2 of 3", 'href="/items/waiting?at=0"', 'href="/items/waiting?at=2"')
      cards = body.scan(/<div class="([^"]*items-waiting [^"]*)" data-keys-row/).flatten
      expect(cards.map { it.include?("max-sm:hidden") }).to eq([true, false, true])
    end

    it "says so when nothing waits, in one line each" do
      fixtures[["chorus", "list", "--repo", repo]] = []
      fixtures[%w[anfs inbox ls]] = []

      get "/items/waiting"

      expect(body).to include("Nothing waits on you.", "Nothing waits in the inbox.")
      expect(body).not_to include("The inbox</h2>")
    end

    it "counts them in Work, and puts them on Home" do
      get "/items"
      expect(body).to match(%r{>Work<span class="count [^"]*" aria-label="3 waiting on you">3</span>})

      get "/"
      expect(body).to include(">Waiting on you<", 'href="/items/anfs-dj40?repo=anfs-dev/docs"',
                              "anfs-skck A Linear-style ui")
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

      expect(body).to include('<span class="items-project">anfs</span>') # one project: its name, no choice
      fixtures[%w[chorus project list]] += [fixture("project-list.json").first.merge("project" => "cnfs",
                                                                                     "source_id" => "cnfs/docs")]
      fixtures[%w[wsm repo list]] += [{ "repository" => "cnfs/docs", "dir" => "/x" }]
      ui.opts[:plugins]["items"].changed!
      get "/items"
      expect(body).to include('<option value="anfs-dev/docs" selected>anfs (anfs-dev/docs)</option>',
                              '<option value="cnfs/docs">cnfs (cnfs/docs)</option>')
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
