# cluster-manager (cm)

What every layer of a site shares: the site itself, its SSH key and the agent that holds it, the
shared paths, and the site at a glance across the layers. chm (the hosts) and csm (the services)
depend on this package and source its library. The design is backplane's `docs/cm.md`, the
build plan `docs/cm-plan.md`.

## Commands

| Command | What |
|---|---|
| `cm site new <site>` | the whole site in `$CM_SITES_DIR`, from `~/.local/lib/cm/skel/site/`: cm.yml, inventory/, services.yml, ssh/authorized_keys; defaults from this machine's network and the other sites (`-n`, `-i`) |
| `cm site list` (`ls`) | SITE STATUS NAME LAN DIR |
| `cm site show [site]` | its files, state, discovery, key and agent |
| `cm site key [site] [--generate]` | where the key comes from (`CM_SSH_PRIVATE_KEY`, else `~/.local/share/cm/<site>/ssh/id_ed25519`), and whether `ssh/authorized_keys` allows it |
| `cm site agent [site] [--status\|--stop]` | the site key in the site's ssh-agent (`$XDG_RUNTIME_DIR/cm/<site>/`) for `CM_AGENT_LIFETIME` |
| `cm status [--site S]` | the key, the agent, each layer's `<tool> status --json`, and the one next thing |
| `cm config ...` | cm's settings (`~/.config/cm/cm.env`): `CM_SITES_DIR`, `CM_SITE`, `CM_AGENT_LIFETIME` |

`--json` everywhere.

## The library, for other tools

```bash
CM_LIB_DIR="${CM_LIB_DIR:-$HOME/.local/lib/cm}"     # a test points it at the checkout
[[ -f "$CM_LIB_DIR/sh/cm.sh" ]] || { echo "chm: stack/cluster-manager is not installed" >&2; exit 69; }
source "$CM_LIB_DIR/sh/cm.sh"
```

After anfs's `paths.sh log.sh cli.sh table.sh`. Functions only (`cm_site`, `cm_key_resolve`,
`cm_agent_ensure`, `cm_hosts_publish`, `cm_layers`, ...); `sh/cm.sh`'s header lists them, the
STATUS/NEXT conventions and the shape of `<tool> status --json` that `cm status` reads. cm's own
commands are in `sh/cmd/`, which the library does not source.

A layer registers with `~/.local/lib/cm.d/<package>/layer` (`CM_LAYER_TOOL=chm`,
`CM_LAYER_ORDER=10`, `CM_LAYER_TITLE=hosts`), linked by its own package.

## Tests

```
bats packages/cluster-manager/tests </dev/null
```

A temp HOME with a link to anfs's libraries (`ANFS_TEST_LIB`, else `~/.local/lib/anfs`), agents in
the test's `CM_RUNTIME_DIR` (the live one is refused under bats), layers as stand-ins.
