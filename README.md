# stack

The packages, containers and skills of [anfs](https://github.com/anfs-io/system), in one source.
It is in anfs's own list of organisations (`organizations.yml`, in the kernel): the source
`anfs/extensions` (repository anfs-io/stack) of the organisation anfs, beside the kernel itself
(`anfs/kernel`); its resources are `anfs/<name>`.

```
packages/<name>/     ppm
containers/<name>/   pcm
skills/<name>/       psm
stacks/<name>/       anfs (stack.yml: resources installed together)
```

**The `chorus` stack** (`stacks/chorus`) is how you scale up from the base install: when you want
more than one machine, or agents run for you. `anfs install chorus` adds the bus (NATS and anfsd,
as services of yours, carrying every space's events), the dashboard running at
http://localhost:9292 and chorus (it manages your agent harnesses), with chorus's skill and core's
`anfs-ui-page` (how to build a page of that dashboard); `anfs remove chorus` takes them
away and leaves the toolkit. Your events are in the log files with or without it; installed later,
the bus picks up their history.

Packages are grouped by the `categories:` they declare in their package.yml. A category is only
metadata: `ppm install git` finds `packages/git`, and your own repo's `git` package still layers
over it.

```bash
ppm category list          # the categories
ppm list --categories=ai   # the packages in one
ppm install @ai            # all of them (skipping what this platform can't run)
ppm install git            # one package; every layer of git in source order
pcm install postgres
```

| Category | Holds |
| --- | --- |
| [ai](docs/ai.md) | agent harnesses and local model runners; their skills are in `skills/` |
| [pde](docs/pde.md) | Personal Development Environment: shells, editor, git, languages |
| [pdt](docs/pdt.md) | Product Development Toolkit: infrastructure and product tooling |
| [utils](docs/utils.md) | networking, storage, putting an OS onto hardware |

This repo merges the former `ai`, `pde`, `pdt`, `utils` and `core-pcm` repos, with their history.
