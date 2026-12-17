# rails-dev

`debian-13` with what a Rails app's machine needs: **stack/ruby** (Ruby by mise, its build
dependencies, bundler and ruby-lsp), **stack/rails** (rails, pg, rspec-rails, rubocop-rails and
the rest of its gems; libpq-dev and postgresql-client, which pg builds against and `rails
dbconsole` runs) and **core/node** (Node by mise, for jsbundling and the like). No database
server: a machine's PostgreSQL is a container (pcm) or another machine.

| File | What it is |
| --- | --- |
| `image.yml` | `from: debian-13` (its user `pmm`, ssh key and guest agent); `build: {cpus: 4, memory: 8192, disk: 40G}`: Ruby is compiled; `machine: {size: large}` |
| `provision/50-rails.anfs` | `sources: pushed`, `packages: [stack/ruby, stack/rails, core/node]`: the toolkit from core and stack, then the packages |
| `test.sh` | debian-13's checks, then ruby, rails, the pg gem (it loads, against libpq), psql and node, as the user in a login shell; the image's sources are core and stack only |

The image carries **core and stack**, no user source: the organization whose machine runs on it
brings its own (anfs-j9p7: a machine from a source installs that source).

    pmm image validate rails-dev
    pmm image build --test rails-dev

## What a machine gets

An organization's source ships the machine (`cnfs/machines/rails/machine.yml`):

```yaml
image: rails-dev
volumes: ["./work:/workspace"]
ports: ["3000:3000"]
```

`pmm up cnfs/rails` makes `cnfs-rails`: `ruby`, `rails`, `bundle`, `psql` and `node` on its
user's login PATH.

## Rebuilding

The build key is the step file, not the packages' versions: a new Ruby or gem set is
`pmm image build -f rails-dev`, and a machine moves onto it with `pmm reset <machine>`.
