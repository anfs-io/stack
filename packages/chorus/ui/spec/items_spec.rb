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
      %w[chorus store list] => fixture("store-list.json"),
      %w[wsm repo list] => fixture("wsm-repo-list.json"),
      ["chorus", "list", "--repo", repo] => fixture("list.json"),
      ["chorus", "show", "anfs-skck", "--repo", repo] => fixture("show-anfs-skck.json"),
      # written for anfs-krnm (anfs's docs keep no catalog yet), in chorus features' and project show's keys
      ["chorus", "features", "crm", "--repo", repo] => fixture("features-crm.json"),
      ["chorus", "features", "toolkit-api", "--repo", repo] => [],
      ["chorus", "store", "show", "--repo", repo] => fixture("store-show.json"),
      ["chorus", "show", "crm", "--repo", repo] => { "id" => "crm", "kind" => "unit", "state" => "active",
                                                     "fields" => { "objective" => "Contacts and deals" },
                                                     "body" => "# crm\n\nThe CRM.\n", "documents" => [] },
      ["chorus", "show", "toolkit-api", "--repo", repo] => fixture("show-unit-toolkit-api.json"),
      %w[anfs inbox ls] => inbox
    }
  end

  before do
    plugin_app(dir) do |argv|
      reads << argv
      # a list read up the tree (--up) is the store's own list where a test gives no other
      missing = { "exit" => 1, "error" => "no fixture for #{argv.join(" ")}" }
      fixtures.fetch(argv) { fixtures.fetch(argv - ["--up"], missing) }
    end
  end

  def body = last_response.body

  def ids = body.scan(/data-keys-row="" data-href="[^"]+" data-id="([^"]+)"/).flatten

  def groups = body.scan(/<tbody class="[^"]*items-group[^"]*" data-group="([^"]*)"/).flatten

  it "puts Items and Documents in the rail's Work after Spaces, their pages as their trees (core/ui 0.33)" do
    get "/docs/decisions"

    rail = body[%r{<nav aria-label="Places \(rail\)".*?</nav>}m]
    expect(rail.scan(/<a href="([^"]+)" class="rail-link"[^>]* title="([^"]+)"/).first(4))
      .to eq([["/", "Home"], ["/spaces", "Spaces"], ["/items", "Items"], ["/docs", "Documents"]])
    expect(rail).to include('href="/items/board"', 'href="/items/waiting"')
    expect(rail).to match(%r{<a href="/docs/decisions" class="rail-link" aria-current="page" data-depth="1">})
  end

  describe "the list" do
    it "is a table, one row per item, not grouped: the most urgent first, then the latest changed; done left out" do
      get "/items"

      expect(last_response).to be_ok
      expect(groups).to be_empty
      expect(ids.first(2)).to eq(%w[anfs-skck anfs-2erw]) # P0, then the latest changed
      rest = ids.drop(2).map { |id| fixture("list.json").find { it["id"] == id } }
      updated = rest.map { [it["closed"], it["created"]].compact.max }
      expect(updated).to eq(updated.sort.reverse)
      expect(ids).not_to include("anfs-6p3i", "anfs-08jy", "anfs-08pp")
      expect(body).to include('data-href="/items/anfs-skck"',
                              'data-branch="anfs-skck-a-linear-style-ui-over-chorus-items-for"',
                              "All done and dropped (3) ›", "9 of 12 items")
      expect(reads).to include(["chorus", "list", "--repo", repo, "--up"])
    end

    it "shows the done and dropped when a state filter asks for them" do
      get "/items?state=done"

      expect(ids).to contain_exactly("anfs-6p3i", "anfs-08jy", "anfs-08pp")
    end

    it "groups when asked, ?group=state: Active, Ready, Draft, each sorted, kept in the bar's form" do
      get "/items?group=state"

      expect(groups).to eq(%w[active ready draft])
      expect(body[%r{data-group="active".*?</tbody>}m]).to include('data-id="anfs-skck"')
      expect(body).to include('<input type="hidden" name="group" value="state">',
                              '<th colspan="8" scope="rowgroup"')
    end

    it "groups by unit with ?group=unit, the units by name" do
      get "/items", group: "unit"

      expect(groups).to eq(groups.sort)
      expect(groups).to include("toolkit-api", "chorus", "remote-agents")
    end

    it "offers Group as a choice in the sidebar: none (the default, current), state, unit; area when an item has one" do
      get "/items?unit=chorus"

      bar = body[%r{<h3 [^>]*>Group</h3>.*?</div></div>}m]
      expect(bar.scan(/aria-label="Group: (\w+)"/).flatten).to eq(%w[none state unit])
      expect(bar).to match(%r{<a href="/items\?unit=chorus" [^>]*aria-current="true" aria-label="Group: none"})
      expect(bar).to include('href="/items?unit=chorus&group=state"')
      expect(body).not_to include('name="group"')
    end

    it "marks what waits on you (the ask its tooltip), P0 and P1, the state as an icon, and the age" do
      get "/items"

      expect(body).to match(/<span class="needs-you [^"]*" title="review this design before T005/)
      expect(body).to include('title="Priority 0">P0</span>', '<span class="sr-only">active</span>')
      age = /(today|\d+ (days?|weeks|months))/
      expect(body).to match(/<td class="[^"]* age [^"]*"><time datetime="[\d-]+" title="Updated [\d-]+">#{age}</)
    end

    it "offers the keys: S, P, ⌘K, ⌘., ⌘⇧., in a bar shown with a selection, and the menus that write" do
      get "/items"

      %w[s p mod+k mod+. mod+shift+.].each { expect(body).to include(%(data-key="#{it}")) }
      expect(body).to match(/class="items-toolbar [^"]*hidden[^"]*" data-items--items-target="bar"/)
      expect(body).to include('id="items-state-form" method="patch" action="/items" data-items--items-target="form"',
                              '<input type="hidden" name="repo" value="anfs-dev/docs">',
                              'data-write="/items/anfs-skck"', '<meta name="csrf-token" content="',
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
    it "pages the sorted list, and when grouped in its grouped order, the groups within the page" do
      get "/items?per=3"
      first = ids
      expect(first.size).to eq(3)
      expect(groups).to be_empty
      expect(body).to include("1–3 of 9 items", "Page 1 of 3")
      expect(body).to match(%r{href="/items\?page=2&per=3" [^>]*rel="next"[^>]*data-turbo-frame="items-page"})
      expect(body).not_to include("All done and dropped") # after the last page

      get "/items?group=state&per=3&page=2"
      expect(ids.size).to eq(3)
      expect(groups).to eq(%w[ready draft])
      expect(body).to include("4–6 of 9 items", '<span class="font-normal text-muted-foreground tabular-nums">5</span>',
                              "continued")

      get "/items?per=3&page=3"
      expect(ids.size).to eq(3)
      expect(body).to include("All done and dropped (3) ›")
    end

    it "keeps the filters in the page links, and per in the filter bar's form and links; a filter starts at page 1" do
      get "/items?state=draft&per=2&page=2"

      expect(body).to include("3–4 of 5 items", '<input type="hidden" name="per" value="2">')
      expect(body).to match(%r{href="/items\?state=draft&page=3&per=2" [^>]*rel="next"})
      expect(body).to match(%r{<a href="/items\?per=2" [^>]*class="items-clear}) # Clear: no page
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

  describe "sorting by a column's header, on the server (anfs-6vcb)" do
    let(:items) { fixture("list.json").reject { ChorusUi::CLOSED.include?(it["state"]) } }

    # The values a column sorts by, in the order the page shows its rows
    def values(key)
      column = ChorusUi::SORT_COLUMNS.find { it.key == key }
      ids.map { |id| column.value.call(items.find { it["id"] == id }) }
    end

    def in_order?(key, dir)
      column = ChorusUi::SORT_COLUMNS.find { it.key == key }
      present = values(key).reject { Anfs::Sort.blank?(it) }
      keys = present.map { Anfs::Sort.key(it, column.type || Anfs::Sort.detect(present)) }
      blanks_last = values(key).drop(present.size).all? { Anfs::Sort.blank?(it) }
      blanks_last && keys.each_cons(2).all? { |a, b| dir == "asc" ? (a <=> b) <= 0 : (a <=> b) >= 0 }
    end

    it "sorts the whole list by each column, either way, blanks last" do
      ChorusUi::SORT_COLUMNS.map(&:key).product(%w[asc desc]).each do |key, dir|
        get "/items?sort=#{key}&dir=#{dir}"

        expect(ids.size).to eq(9), "#{key} #{dir}"
        expect(in_order?(key, dir)).to be(true), "#{key} #{dir}: #{values(key).inspect}"
        expect(body).to include(%(aria-sort="#{dir == "asc" ? "ascending" : "descending"}" data-sort-key="#{key}"))
        expect(body.scan("aria-sort=").size).to eq(1)
      end
    end

    it "orders state as the board does, priority as a number, who it waits on you first, updated by date" do
      get "/items?sort=state"
      expect(ids.first).to eq("anfs-skck") # active
      expect(ids.last(5)).to all(satisfy { |id| items.find { it["id"] == id }["state"] == "draft" })

      get "/items?sort=waiting"
      expect(ids.first(3)).to contain_exactly("anfs-skck", "anfs-dj40", "anfs-j0ud")

      get "/items?sort=updated&dir=asc"
      expect(ids.first).to eq("anfs-0a2f") # 2026-10-14
      get "/items?sort=updated"
      expect(ids.first(2)).to contain_exactly("anfs-skck", "anfs-2erw") # a time's first click: the newest
      expect(body).to include('aria-sort="descending" data-sort-key="updated"')

      get "/items?sort=title"
      expect(values("title")).to eq(values("title").sort_by(&:downcase))
    end

    it "marks the default (priority, the most urgent first), and links each header to its next direction from page 1" do
      get "/items?unit=remote-agents&per=2&page=2"

      expect(body).to include('aria-sort="ascending" data-sort-key="priority"')
      head = ->(key) { body[/data-sort-key="#{key}"><a href="([^"]+)"/, 1] }
      expect(head.call("priority")).to eq("/items?unit=remote-agents&sort=priority&dir=desc&per=2")
      expect(head.call("title")).to eq("/items?unit=remote-agents&sort=title&dir=asc&per=2")
      expect(head.call("updated")).to eq("/items?unit=remote-agents&sort=updated&dir=desc&per=2")
      expect(body).to include('data-turbo-frame="items-page" data-turbo-action="advance" title="Sort by Title"')
    end

    it "sorts the filtered list before paging it, and keeps the order in the pages', filters' and bar's links" do
      get "/items?unit=remote-agents&sort=updated&dir=asc&per=2"
      first = ids
      get "/items?unit=remote-agents&sort=updated&dir=asc&per=2&page=2"
      expect(first + ids).to eq(%w[anfs-dj40 anfs-ox8c anfs-2erw]) # 12-15, 12-15 (by id), 12-16

      expect(body).to include("3–3 of 3 items", '<input type="hidden" name="sort" value="updated">',
                              '<input type="hidden" name="dir" value="asc">')
      expect(body).to match(%r{href="/items\?unit=remote-agents&sort=updated&dir=asc&per=2" [^>]*rel="prev"})
      expect(body).to match(%r{<a href="/items\?sort=updated&dir=asc&per=2" [^>]*class="items-clear})
      expect(body).to match(%r{<a href="/items/board\?unit=remote-agents&sort=updated&dir=asc&per=2" })
    end

    it "sorts within the groups when grouped" do
      get "/items?group=state&sort=updated&dir=asc"

      expect(groups).to eq(%w[active ready draft])
      draft = body[%r{data-group="draft".*?</tbody>}m].scan(/data-id="([^"]+)"/).flatten
      expect(draft.first).to eq("anfs-0a2f")
    end

    it "reads only a declared column and direction" do
      get "/items?sort=%3Cscript%3E&dir=up"

      expect(body).to include('aria-sort="ascending" data-sort-key="priority"')
      expect(body).not_to include("<script>")
    end

    it "offers a Sort select on a phone: the column and the order, the view's other params kept" do
      get "/items?unit=chorus&group=unit&sort=title&dir=desc&page=1"

      form = body[%r{<div class="sort-select items-sort.*?</form>}m]
      expect(form).to include('action="/items"', 'data-turbo-frame="items-page"', 'data-controller="sort-form"',
                              '<input type="hidden" name="unit" value="chorus">',
                              '<input type="hidden" name="group" value="unit">',
                              '<option value="title" selected>Title</option>', '<option value="desc" selected>')
      expect(form).not_to include("Default order", 'name="page"')
      expect(body).to include("sm:hidden") # the phone's; the headers are hidden there (max-sm:hidden)
    end
  end

  describe "breadcrumbs and the way back (anfs-6vcb)" do
    def crumbs = body[%r{<nav aria-label="breadcrumb".*?</nav>}m]
    def crumb_links = crumbs.scan(%r{<a href="([^"]*)"[^>]*>([^<]+)</a>})

    it "carries the list as it is (filters, sort, group, page) in every item link" do
      get "/items?state=ready&sort=title&group=state&per=2&page=2"

      back = "%2Fitems%3Fstate%3Dready%26group%3Dstate%26sort%3Dtitle%26dir%3Dasc%26per%3D2%26page%3D2"
      hrefs = body.scan(/data-href="([^"]+)"/).flatten
      expect(hrefs.size).to eq(2)
      expect(hrefs).to all(match(%r{\A/items/anfs-\w{4}\?back=#{back}\z}))
    end

    it "puts Work › Items › the id on an item, Items going back to the list as it was" do
      get "/items/anfs-skck", back: "/items?state=ready&sort=title&page=2"

      expect(crumbs).to include(">Work</span>", 'aria-current="page"', ">anfs-skck</span>")
      expect(crumb_links).to eq([["/items?state=ready&sort=title&page=2", "Items"]])
      expect(body).to include('data-keys-back="/items?state=ready&sort=title&page=2"')
    end

    it "goes back to the plain list for a back that is not an Items page of this site" do
      ["https://evil.example/items", "//evil.example/items", "/system", "/items/../jobs", "javascript:alert(1)"]
        .each do |back|
        get "/items/anfs-skck", back: back
        expect(crumb_links).to eq([["/items", "Items"]]), back
      end
    end

    it "names the board, Waiting on you and a unit's catalog when it was opened from them" do
      get "/items/anfs-skck", back: "/items/board?column=draft"
      expect(crumb_links).to eq([["/items", "Items"], ["/items/board?column=draft", "Board"]])

      get "/items/waiting"
      expect(body).to include('data-href="/items/anfs-dj40?back=%2Fitems%2Fwaiting"')
      get "/items/anfs-skck", back: "/items/waiting"
      expect(crumb_links).to eq([["/items", "Items"], ["/items/waiting", "Waiting on you"]])

      get "/units/crm"
      expect(crumb_links).to eq([["/items", "Items"]])
      expect(crumbs).to include(">crm</span>")
      expect(body).to include('data-href="/items/anfs-skck?back=%2Funits%2Fcrm"')
      expect(body).not_to include("filter-fold", "item-filters") # a unit's list has no sidebar
      get "/items/anfs-skck", back: "/units/crm"
      expect(crumb_links).to eq([["/items", "Items"], ["/units/crm", "crm"]])
    end

    it "carries the board as it is in its cards' links" do
      get "/items/board?kind=bug&column=done"

      expect(body).to include('data-href="/items/anfs-1whd?back=%2Fitems%2Fboard%3Fkind%3Dbug%26column%3Ddone"')
    end
  end

  describe "the filter sidebar (core/ui's Views::FilterSidebar, anfs-oyg9s)" do
    def checked(key) = sidebar.scan(/name="#{key}" value="([^"]+)" checked[ >]/).flatten
    def sidebar = body[%r{<aside id="item-filters".*?</aside>}m]

    def count(key, value, shown)
      %r{name="#{key}" value="#{value}"[^>]*><span[^>]*>[^<]+</span><span[^>]*>#{shown}</span>}
    end

    it "is a GET form beside the list that reloads the page's frame and advances the URL, /, Apply for no JS" do
      get "/items"

      expect(body).to include('<turbo-frame id="items-page" target="_top">', 'data-controller="filter-sidebar"',
                              '<form method="get" action="/items" class="filter-sidebar-form flex flex-col gap-4" ' \
                              'data-turbo-frame="items-page" data-turbo-action="advance" data-controller="facets"',
                              "data-keys-filter",
                              'data-facets-target="apply">Apply</button>', "9 of 12 items")
      expect(body).to match(/<input type="search" [^<]*data-keys-filter=""[^<]*name="q" value=""/)
      expect(body).not_to include("items--filters", "Clear the filters")
      # the phone's Filters button; on a desktop the arrow at the table's top-left corner, before its headers
      expect(body).to include('href="#item-filters"', 'data-action="filter-sidebar#open"')
      fold = body[/<button[^>]*class="filter-fold[^>]*>/]
      expect(fold).to include('aria-controls="item-filters"', 'data-action="filter-sidebar#toggle"')
      expect(body.index("filter-fold")).to be < body.index("<thead")
    end

    it "offers every declared filter as checkboxes, its choices from the items, with how many each would show" do
      get "/items"

      expect(sidebar.scan(%r{<h3 [^>]*>(\w+)</h3>}).flatten)
        .to eq(%w[State Kind Unit Priority Needs Assignee Tags Group])
      choices = ->(key) { sidebar.scan(/name="#{key}" value="([^"]+)"/).flatten }
      expect(choices.call("state")).to eq(%w[draft ready done dropped])
      expect(choices.call("kind")).to eq(%w[bug idea plan task])
      expect(choices.call("priority")).to eq(%w[0 1 2 3 4 none])
      expect(choices.call("needs")).to eq(%w[person none])
      expect(choices.call("assignee")).to eq(%w[none])
      expect(choices.call("tags")).to eq(%w[now-units toolkit none])
      expect(sidebar).to match(count("state", "ready", 4)).and match(count("priority", "0", 1))
      expect(sidebar).to include(">P0</span>")
      # a choice nothing would show is muted
      expect(sidebar).to match(/text-muted-foreground"><input type="checkbox" name="state" value="dropped"/)
    end

    it "filters server-side: several values of one filter any, filters all, the ticked checked" do
      get "/items?state=ready&state=draft&kind=bug,task"

      expect(ids).to contain_exactly("anfs-1whd", "anfs-2erw", "anfs-ox8c", "anfs-dj40", "anfs-j0ud", "anfs-0a2f")
      expect(checked("state")).to eq(%w[draft ready])
      expect(checked("kind")).to eq(%w[bug task])
      expect(body).to include("6 of 12 items",
                              'href="/items?state=draft&state=ready&kind=bug&kind=task&not=state" ' \
                              'data-turbo-frame="items-page" data-turbo-action="advance" ' \
                              'class="text-xs">Leave them out')
      expect(body).to match(%r{<a href="/items" [^>]*class="items-clear[^"]*">Clear the filters</a>})
      # the counts on a filter's choices hold the other filters: bugs and tasks by state
      expect(sidebar).to match(count("state", "done", 1))
    end

    it "puts the count and Clear in the page's header with the tabs, above the sidebar and the list (anfs-kygen)" do
      get "/items?state=ready"

      head = body[%r{<div class="filter-head[^"]*"><header class="items-head.*?</header>}m]
      expect(head).to include('aria-label="Items"', 'class="items-count', 'class="items-clear',
                              'data-action="filter-sidebar#open"')
      expect(body.index("filter-head")).to be < body.index('<div class="filter-panes')
      expect(body[/<div class="filter-main.*/m]).not_to include("items-count")
      # Waiting has no sidebar: its header as before, no count
      get "/items/waiting"
      expect(body).to include('<header class="items-head')
      expect(body).not_to include("filter-head", "items-count")
    end

    it "negates a filter with not=<key> or chorus's ^, and matches none (no value)" do
      get "/items?state=done&not=state&priority=none"
      expect(ids.size).to eq(8)
      expect(body).to include("Leaving out the ticked.", ">Show only them</a>",
                              '<input type="hidden" name="not" value="state">')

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
      expect(groups).to eq(["chorus"])
    end

    it "filters the board's columns" do
      get "/items/board?kind=bug"

      expect(columns).to eq("active" => "0", "ready" => "2", "draft" => "0", "done" => "1")
      expect(body).to include('action="/items/board" class="filter-sidebar-form', "3 of 12 items", "filter-fold")
      expect(body).not_to include('aria-label="Group"')
    end
  end

  # anfs-hw0r8: the store's items and those of the stores above it (its parent spaces' docs)
  describe "the stores above (chorus list --up)" do
    let(:org) { "org/docs" }
    let(:above) do
      { "id" => "org-br4n", "kind" => "plan", "state" => "ready", "unit" => "brand", "title" => "Brand guideline",
        "path" => "/home/me/spaces/org/docs/items/org-br4n-brand-guideline.md", "created" => "2026-12-01",
        "store" => "org" }
    end

    before do
      fixtures[%w[chorus store list]] += [fixture("store-list.json").first.merge("store" => "org", "space" => "org",
                                                                                 "source_id" => org)]
      fixtures[%w[wsm repo list]] += [{ "repository" => org, "dir" => "/home/me/spaces/org/docs" }]
      fixtures[["chorus", "list", "--repo", repo, "--up"]] =
        fixture("list.json").map { it.merge("store" => "anfs") } + [above]
    end

    it "lists them with its own, a Store facet when there are two, each row linked in its own store" do
      get "/items"

      expect(ids).to include("org-br4n", "anfs-skck")
      aside = body[%r{<aside id="item-filters".*?</aside>}m]
      expect(aside).to include(">Store<")
      expect(aside).to match(/name="store" value="org"/)
      expect(body).to include('data-href="/items/org-br4n?repo=org/docs"', 'data-write="/items/org-br4n?repo=org/docs"',
                              'href="/items/org-br4n?repo=org/docs"')
      expect(body).to include('data-href="/items/anfs-skck"')

      get "/items", store: "org"
      expect(ids).to eq(["org-br4n"])
    end

    it "offers no Store facet for a store at the top (one store)" do
      fixtures[["chorus", "list", "--repo", repo, "--up"]] = fixture("list.json").map { it.merge("store" => "anfs") }
      get "/items"

      expect(body[%r{<aside id="item-filters".*?</aside>}m]).not_to include(">Store<")
    end
  end

  # anfs-yntw1, anfs-hw0r8: chorus search over the store and those above it
  describe "search" do
    let(:found) do
      [{ "ref" => "anfs-skck", "type" => "item", "store" => "anfs", "snippet" => "A Linear-style «ui» over items",
         "title" => "A Linear-style ui", "kind" => "plan", "state" => "ready", "unit" => "chorus" },
       { "ref" => "notes/ui.md", "type" => "doc", "store" => "anfs", "snippet" => "The «ui» <b>notes</b>",
         "title" => "Ui notes", "kind" => "note" },
       { "ref" => "anfs-skck#Q1", "type" => "qa", "store" => "anfs", "snippet" => "Which «ui»?",
         "title" => "Which ui?" },
       { "ref" => "core@abc1234", "type" => "commit", "store" => "anfs", "snippet" => "ui 0.31: the «ui» search",
         "title" => "ui 0.31: the ui search", "state" => "merged" }]
    end

    before { fixtures[["chorus", "search", "--repo", repo, "--limit", "200", "ui"]] = found }

    def rows_found = body.scan(/<tr class="search-row[^"]*"([^>]*)>/).flatten

    it "is a tab of Items and the top bar's box: what to type, before any word" do
      get "/items/search"

      expect(last_response).to be_ok
      expect(body).to include("Type words to look for", '<form action="/items/search" method="get" role="search"')
      expect(body).to match(%r{<a href="/items/search"[^>]*aria-current="page"})
      expect(reads.map { it.first(2) }).not_to include(%w[chorus search])
    end

    it "lists what chorus found, in its order, each linked to its page, what matched marked, the text escaped" do
      get "/items/search", q: "ui"

      expect(reads).to include(["chorus", "search", "--repo", repo, "--limit", "200", "ui"])
      expect(rows_found.size).to eq(4)
      expect(body).to include('data-href="/items/anfs-skck"', 'data-href="/docs/notes/ui.md"',
                              'data-href="/items/anfs-skck#qa-Q1"')
      expect(body).to include('<mark class="rounded-sm bg-warning/30 px-0.5 text-foreground">ui</mark>',
                              "The <mark", "&lt;b&gt;notes&lt;/b&gt;")
      expect(rows_found.last).not_to include("data-href") # a commit has no page
      expect(body).to include("4 results")
      # a facet of what it found; Store only when there are two
      aside = body[%r{<aside id="search-filters".*?</aside>}m]
      expect(aside).to include('name="q" value="ui"', ">Type<")
      expect(aside).not_to include(">Store<")
    end

    it "narrows by a facet, keeping the words; Clear keeps them too" do
      get "/items/search", q: "ui", type: "item,doc"

      expect(rows_found.size).to eq(2)
      expect(body).to include('href="/items/search?q=ui"')
    end

    it "passes no word that looks like an option, and says what chorus said when it fails" do
      get "/items/search", q: "--json ui -x"
      expect(reads).to include(["chorus", "search", "--repo", repo, "--limit", "200", "ui"])

      fixtures[["chorus", "search", "--repo", repo, "--limit", "200", "bad"]] = { "exit" => 64,
                                                                                  "error" => "chorus: bad" }
      get "/items/search", q: "bad"
      expect(body).to include("chorus: bad")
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

    it "lists its references out and its backlinks in, each linked in its own store (anfs-ivt4w)" do
      ref = lambda do |id, type, store, repo, title, via, **more|
        { "id" => id, "type" => type, "store" => store, "store_id" => "#{store}0000000"[0, 10], "repo" => repo,
          "path" => "/home/me/x", "title" => title, "state" => "ready", "via" => via, "url" => nil }.merge(more)
      end
      item = fixture("show-anfs-skck.json").merge(
        "refs" => [ref.call("rws-b1b1", "item", "rws", "rws/docs", "Beta plan", "refs", "resolved" => true),
                   ref.call("notes/guide.md", "doc", "rws", "rws/docs", "The guide", "refs", "resolved" => true),
                   ref.call("anfs-v19zc", "item", "anfs", repo, "Documents", "prose", "resolved" => true),
                   ref.call("dup-0001", "item", "dup", "gamma/docs", "Gamma one", "prose",
                            "resolved" => true, "ambiguous" => true),
                   ref.call("rws-nope", "item", "rws", nil, nil, "refs", "resolved" => false)],
        "backlinks" => [ref.call("rws-b2b2", "item", "rws", "rws/docs", "Beta base", "prose,link")]
      )
      fixtures[["chorus", "show", "anfs-skck", "--repo", repo]] = item
      get "/items/anfs-skck"

      expect(last_response).to be_ok
      refs = body[%r{<section class="items-section items-refs">.*?</section>}m]
      expect(refs).to include("References</h2>", "Names</h3>", "Named by</h3>")
      names = refs[%r{data-refs="names".*?</ul>}m]
      expect(names.scan(/<a href="([^"]+)"/).flatten)
        .to eq(["/items/rws-b1b1?repo=rws/docs", "/docs/notes/guide.md?repo=rws/docs",
                "/items/anfs-v19zc?repo=anfs-dev/docs", "/items/dup-0001?repo=gamma/docs"])
      expect(names).to include("Beta plan", "The guide", "front matter", "text", "ambiguous prefix", "not found",
                               '<code class="font-mono text-xs [overflow-wrap:anywhere]">rws-nope</code>')
      # its own store is not named; another's is
      expect(names).to include('<span title="rws0000000">rws</span>')
      expect(names).not_to include(">anfs</span>")
      expect(refs[%r{data-refs="named-by".*?</ul>}m]).to include("/items/rws-b2b2?repo=rws/docs", "Beta base", "text")
    end

    it "has no References section when it names nothing and nothing names it" do
      get "/items/anfs-skck"

      expect(body).not_to include("items-refs")
    end

    it "says what chorus said when it fails" do
      get "/items/anfs-zzzz"

      expect(body).to include("chorus did not answer", "no fixture for chorus show anfs-zzzz")
    end
  end

  describe "a unit's feature catalog (a section of the unit's page)" do
    it "is one table in build order: #, P, feature and what, area, state, the item or the row's slug" do
      get "/units/crm"

      expect(last_response).to be_ok
      expect(reads).to include(["chorus", "features", "crm", "--repo", repo])
      expect(body).to include("crm: features", "4 features, in build order: 1 done, 1 scheduled as items, 1 deferred.")
      features = body.scan(/<td class="title">(?:<a [^>]*>|<span>)([^<]+)</).flatten
      expect(features).to eq(["Contacts", "Filters, sort | search", "Duplicate merge", "Deal outcome"])
      expect(body).to include('data-href="/items/anfs-skck?back=%2Funits%2Fcrm"',
                              "Every list filtered, sorted and searched alike",
                              '<code title="Chorus-Item: crm#deal-outcome">crm#deal-outcome</code>')
      first = %r{<tr class="quiet" data-keys-row="" data-href="/items/anfs-skck[^"]*".*?<td class="num muted">1</td>}
      expect(body).to match(first)
      expect(body).to match(%r{badge tone-warn[^"]*">deferred</span>})
      expect(body).to match(%r{badge tone-warn[^"]*">active</span>})
    end

    it "says what each priority means, from the project's chorus.yml" do
      get "/units/crm"

      expect(body).to include("<dt>P1</dt><dd>a small team misses it in week one</dd>")
    end

    it "is left out when the unit keeps none; the old catalog path goes to the unit's page" do
      get "/units/toolkit-api"

      expect(last_response).to be_ok
      expect(body).not_to include("units-catalog")
      get "/items/units/toolkit-api"
      expect(last_response.status).to eq(301)
      expect(last_response.location).to eq("/units/toolkit-api")
    end

    it "is linked from an item's unit and from the list's unit groups" do
      get "/items/anfs-skck"
      expect(body).to include('<a href="/units/toolkit-api">toolkit-api</a>')
      get "/items", group: "unit"
      expect(body).to include('<a href="/units/chorus" class="items-catalog-link')
    end

    it "groups the list by area (area/ tags) when an item has one" do
      get "/items"
      expect(body).not_to include("group=area")
      items = [{ "id" => "a", "tags" => ["area/records"] }, { "id" => "b", "tags" => [] }]
      expect(ChorusUi.group(items, "area").map(&:first)).to eq(["records", ""])
      expect(ChorusUi::Filters.parse("group=area", []).group).to eq("area")
      expect(ChorusUi::Filters.parse("group=nope", []).group).to eq("none")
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
      expect(last_response.headers["set-cookie"]).to include("anfs_items_repo=anfs-dev%2Fdocs", "path=/;")

      get "/items/project", back: "https://evil.example/"
      expect(last_response.headers["location"]).to eq("/items")
    end

    it "addresses a store by its wsm id (a space's role: docs), the directory aside, labelled by its space" do
      fixtures[%w[chorus store list]] = fixture("store-list.json").map { it.merge("source" => "/elsewhere/docs") }

      get "/items"

      expect(body).to include('<span class="items-project">anfs-dev</span>') # one store: its space, no choice
      cnfs = { "store" => "cnfs", "space" => "cnfs", "source_id" => "cnfs/docs" }
      fixtures[%w[chorus store list]] += [fixture("store-list.json").first.merge(cnfs)]
      fixtures[%w[wsm repo list]] += [{ "repository" => "cnfs/docs", "dir" => "/x" }]
      ui.opts[:plugins]["items"].changed!
      get "/items"
      expect(body).to include('<option value="anfs-dev/docs" selected>anfs-dev (anfs-dev/docs)</option>',
                              '<option value="cnfs/docs">cnfs (cnfs/docs)</option>')
    end

    it "labels a project of chorus 0.25 (no space) by its name" do
      fixtures[%w[chorus store list]] = fixture("store-list.json").map { it.merge("space" => "-", "project" => true) }

      get "/items"

      expect(body).to include('<span class="items-project">anfs</span>')
    end

    it "says so when no project can be addressed" do
      fixtures[%w[wsm repo list]] = []

      get "/items"

      expect(body).to include("No docs store whose repository wsm knows")
    end
  end

  # anfs-mvlf2: a page of a project the request named (?repo=) links to that project's pages; the
  # cookie's or the first project's links name none (the next request chooses it anyway)
  describe "another project's pages (?repo=)" do
    let(:rws) { "rws/docs" }
    let(:rws_item) do
      fixture("show-anfs-skck.json").merge("id" => "rws-udlp", "unit" => "sites", "after" => ["rws-a1b2"],
                                           "blocks" => ["rws-c3d4"])
    end

    def crumbs = body[%r{<nav aria-label="breadcrumb".*?</nav>}m]
    def crumb_links = crumbs.scan(%r{<a href="([^"]*)"[^>]*>([^<]+)</a>})

    before do
      fixtures[%w[chorus store list]] += [fixture("store-list.json").first.merge("store" => "rws", "space" => "rws",
                                                                                 "source_id" => rws)]
      fixtures[%w[wsm repo list]] += [{ "repository" => rws, "dir" => "/home/me/spaces/rws/docs" }]
      fixtures[["chorus", "show", "rws-udlp", "--repo", rws]] = rws_item
      fixtures[["chorus", "list", "--repo", rws]] = fixture("list.json").first(3).map { it.merge("unit" => "sites") }
      fixtures[["chorus", "show", "sites", "--repo", rws]] = fixtures[["chorus", "show", "crm", "--repo", repo]]
      fixtures[["chorus", "features", "sites", "--repo", rws]] = []
      fixtures[["chorus", "store", "show", "--repo", rws]] = fixture("store-show.json")
    end

    it "links an item's unit, Blocked by, Blocks and the breadcrumb to that project" do
      get "/items/rws-udlp", repo: rws

      expect(body).to include('<a href="/units/sites?repo=rws/docs">sites</a>',
                              '<a href="/items/rws-a1b2?repo=rws/docs">rws-a1b2</a>',
                              '<a href="/items/rws-c3d4?repo=rws/docs">rws-c3d4</a>',
                              'data-keys-back="/items?repo=rws/docs"')
      expect(crumb_links).to eq([["/items?repo=rws/docs", "Items"]])
    end

    it "keeps it on the way back, and in the unit's page, its list and its filters" do
      get "/items/rws-udlp", repo: rws, back: "/units/sites?repo=rws/docs"
      expect(crumb_links).to eq([["/items?repo=rws/docs", "Items"], ["/units/sites?repo=rws/docs", "sites"]])

      get "/units/sites", repo: rws
      expect(last_response).to be_ok
      expect(reads).to include(["chorus", "show", "sites", "--repo", rws])
      expect(crumb_links).to eq([["/items?repo=rws/docs", "Items"]])
      expect(body).to include('href="/items?repo=rws/docs&unit=sites"',
                              'data-href="/items/anfs-skck?repo=rws/docs&back=%2Funits%2Fsites%3Frepo%3Drws%2Fdocs"')
    end

    it "keeps it in the list's filter links, tabs, rows and the sidebar's form and links" do
      get "/items", repo: rws, state: "ready"

      aside = body[%r{<aside id="item-filters".*?</aside>}m]
      expect(aside).to include('<input type="hidden" name="repo" value="rws/docs">',
                               'href="/items?repo=rws/docs&state=ready&not=state"', # Leave them out
                               'href="/items?repo=rws/docs&state=ready&group=state"') # Group
      expect(aside.scan(/<a href="([^"]+)"/).flatten).to all(include("repo=rws/docs"))

      back = "%2Fitems%3Frepo%3Drws%2Fdocs%26state%3Dready"
      expect(body).to include('<input type="hidden" name="repo" value="rws/docs">',
                              'href="/items/board?repo=rws/docs&state=ready"', 'href="/items?repo=rws/docs"',
                              "data-href=\"/items/anfs-skck?repo=rws/docs&back=#{back}\"")
      expect(body.scan(/data-href="([^"]+)"/).flatten).to all(include("repo=rws/docs"))
    end

    it "keeps the query when /items/units/:unit moves to /units/:unit" do
      get "/items/units/sites", repo: rws

      expect(last_response.status).to eq(301)
      expect(last_response.location).to eq("/units/sites?repo=rws%2Fdocs")
    end

    it "leaves the links of a page that named no project as they were" do
      get "/items/anfs-skck"

      expect(body).to include('<a href="/units/toolkit-api">toolkit-api</a>')
      expect(crumb_links).to eq([["/items", "Items"]])
      expect(body).not_to include("repo=anfs-dev")
    end
  end

  describe "writes, PATCH /items/:id, only as jobs running chorus state or set" do
    it "sets a state" do
      write "/items/anfs-skck", { repo:, state: "done" }

      expect(last_response).to be_ok
      expect(plugin_jobs.started).to eq([{ argv: ["chorus", "state", "anfs-skck", "done", "--repo", repo],
                                           subject: "anfs-skck", verb: "state" }])
    end

    it "sets a priority" do
      write "/items/anfs-1whd", { repo:, priority: "2" }

      expect(plugin_jobs.started.first[:argv]).to eq(["chorus", "set", "anfs-1whd", "priority", "2", "--repo", repo])
    end

    it "refuses anything else: another state, a priority out of range, a project it does not know, no write" do
      [{ repo:, state: "active" }, { repo:, priority: "7" }, { repo: "other/docs", state: "done" },
       { repo:, promote: "1" }, { repo:, state: "" }].each do |params|
        write "/items/anfs-skck", params
        expect(last_response.status).to eq(422), params.inspect
      end
      expect(plugin_jobs.started).to be_empty
    end

    it "answers 400 to a param of the wrong shape, 404 to what is not an item's id" do
      write "/items/anfs-skck", { repo:, state: %w[done ready] }
      expect(last_response.status).to eq(400)
      write "/items/anfs-skck;rm", { repo:, state: "done" }
      expect(last_response.status).to eq(404)
      expect(plugin_jobs.started).to be_empty
    end

    it "is refused (403) without the page's CSRF token, from another site, or another machine" do
      custom_request("PATCH", "/items/anfs-skck", { repo:, state: "done" }, { "HTTP_ORIGIN" => "http://localhost" })
      expect(last_response.status).to eq(403)
      write "/items/anfs-skck", { repo:, state: "done" }, token: "x" * 84
      expect(last_response.status).to eq(403)
      token = csrf_token
      custom_request("PATCH", "/items/anfs-skck", { repo:, state: "done" },
                     { "HTTP_ORIGIN" => "http://evil.example", "HTTP_X_CSRF_TOKEN" => token })
      expect(last_response.status).to eq(403)
      ui.opts[:local_only] = false
      remote = { "HTTP_ORIGIN" => "http://localhost", "REMOTE_ADDR" => "192.168.1.20", "HTTP_X_CSRF_TOKEN" => token }
      custom_request("PATCH", "/items/anfs-skck", { repo:, state: "done" }, remote)
      expect(last_response.status).to eq(403)
      expect(plugin_jobs.started).to be_empty
    end

    it "has no POST /items/action any more" do
      write "/items/action", { verb: "state", subject: "anfs-skck", repo:, state: "done" }, method: :post
      expect(last_response.status).to eq(404)
    end
  end

  describe "ids" do
    it "takes an id of four characters or more (chorus's newer ids have five)" do
      expect(ChorusUi::ID).to match("anfs-skck").and match("anfs-m8dwu")
      expect(ChorusUi::ID).not_to match("anfs-abc")
      get "/items/anfs-m8dwu"
      expect(last_response).to be_ok
      get "/items/anfs-abc"
      expect(last_response.status).to eq(404)
    end
  end
end
