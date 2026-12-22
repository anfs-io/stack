# frozen_string_literal: true

# chorus in anfs-ui: the workflow's part of a space's page (anfs-hgiui). The records pages (Items,
# Documents, the Register, a unit's and an item's pages, the space's docs store) are dsm's, core's
# ui plugin (core/packages/dsm/ui); chorus adds what is its own: the guard in effect on the space's
# docs store and the repos it covers, read with `chorus store show --space <space> --json` through
# anfs rpc (chorus's package.yml opens it, meta: {rpc: true}; store show is a cli_cmd --grant read). It
# has no pages of its own and no rail entry.
require_relative "lib/chorus_ui"

Anfs::Plugin.define("chorus", label: "Chorus") do
  # The guard on a space's page (anfs/ui 0.33's space_section, anfs-qen3r; an older ui has none):
  # its level, where it is set (the space's guard: in space.yml, or this machine's CHORUS_LEVEL),
  # and the repos it covers. None for a space with no docs store, here or above.
  if respond_to?(:space_section)
    space_section("Guard") do |space|
      facts = ChorusUi::Guard.facts(self, space)
      Views::Chorus::GuardSection.new(facts:) if facts
    end
  end
end
