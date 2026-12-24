# pim, the Personal Infrastructure Manager

Infrastructure made outside this machine by OpenTofu, from blueprints (the design: anfs-io/docs
anfs-mnbg; the first build: anfs-w6lbp; the unit: units/deploy.md). cim builds a site's cluster;
pim provisions into it, and into clouds.

| Noun | Is | Lives |
| --- | --- | --- |
| Blueprint | a contract (`blueprint.yml`) beside one implementation folder per provider | `blueprints/<name>/` in a source: a kind of the kinds register (package.yml meta: kinds), `<org>/<name>` |
| Target | a place and how to reach it: provider, account, config, inputs, credential references | `targets/<name>/target.yml`: a kind of the kinds register (package.yml meta: kinds) |
| Deployment | a blueprint applied to a target with values | `deployments/<name>.yml` in a space's repository (wsm), `<space>/<name>` |

Writing a blueprint: the `pim-blueprints` skill (anfs/extensions' skills/).

## Commands

| Command | Does |
| --- | --- |
| `pim blueprint list\|show` | the blueprints, each with its implementations; one's contract |
| `pim validate blueprint [<blueprint>\|<dir>...]` | each implementation against its contract (read by `tofu show -json -module`: static, no init, no network; the pinned OpenTofu only when installed, else a skip row), in the validate group's rows (THING RULE STATUS DETAIL), exit 1 on a fail, `--strict` on a warn; `--staged` the blueprints git's index changes (the pre-commit hook's) |
| `pim target list\|show` | the targets; credentials by name only |
| `pim deployment list\|show` | the deployments in the spaces' repositories; STATUS `validated`, `waiting`, `planned`, `applied`, `failed` |
| `pim plan [<deployment>...]` | dependencies first: root module and `terraform.tfvars.json`, `tofu init`, `tofu validate`, then `tofu plan -out` when the target's credentials resolve. A deployment whose reference has no outputs yet waits (no placeholder). Exit 75 when one stopped or waits |
| `pim apply [-y] [<deployment>...]` | the saved plan as it is; refused when the blueprint or a reference's outputs moved since |

## Where things are

| What | Where |
| --- | --- |
| A deployment's state and runs | `~/.local/state/pim/<org>/<space path>/<name>/`: `main.tf`, `terraform.tfvars.json`, `record.yml`, `plan.tfplan`, `terraform.tfstate`, `outputs.json` (0600), `logs/` (folder 0700) |
| The run lock (the machine's) | `~/.local/state/pim/run.lock` |
| Providers | `~/.cache/pim/plugins` (`TF_PLUGIN_CACHE_DIR`) |
| OpenTofu | `mise x opentofu@1.13.9` (`lib/pim/tofu.sh`'s pin, cim's) |
| Settings | `~/.config/pim/pim.env`: `PIM_RESOLVER` |

**Credentials** are the target's: references, resolved by `PIM_RESOLVER` (a command given one
reference, printing its value) for the one tofu process, exported in its subshell alone and
masked in its log. Empty, the default, is fnox's, which cannot resolve one reference for one
process yet: `pim plan` then writes and validates, and says it stopped before planning.

## The resource standard

1 one folder per resource (blueprints, targets); 2 source priority (core's catalog); 3 `from:`
none; 4 install by address: none (read in place); 5 live links: read in place, never copied; 6 a
skill: `pim-blueprints`.

## Tests

`ANFS_TEST_LIB=<kernel checkout>/distro/lib/anfs timeout 900 bats tests/pim.bats </dev/null`:
a temp HOME, a fake wsm and a fake resolver; OpenTofu for real (the registry for init).
