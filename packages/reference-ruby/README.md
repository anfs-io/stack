# anfs/reference-ruby

The anfs reference config (anfs-k0ski): the anfs author's own working setup, published to start from
and to show what can be customised and how. Layer `person`: it depends on its framework package.
Over anfs/ruby (Ruby with its build dependencies, mise's ruby and its LSP). gem, pry and RuboCop
each read one file and no folder, so this package owns the three whole.

- `~/.gemrc`: `gem: --no-document` (no ri or rdoc for installed gems).
- `~/.config/pry/pryrc`: `ke`, `Kernel.exit`.
- `~/.config/rubocop/config.yml`, RuboCop's for a project with none of its own: the new cops, double
  quotes, and the target Ruby from `RUBOCOP_TARGET_VERSION` (anfs/ruby's mise settings set it).

## Making it yours

These are whole files: start from a copy in a package of your own organisation (`<org>/ruby`,
which layers over anfs/ruby by name) and leave this package out. A project's own `.rubocop.yml`
wins over the global one anyway. Removing it gives gem's, pry's and RuboCop's defaults back
(anfs-k0ski).
