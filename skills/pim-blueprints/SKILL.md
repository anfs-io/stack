---
name: pim-blueprints
description: "Create or edit pim blueprints — a blueprint's contract (blueprints/<name>/blueprint.yml: description, categories, inputs, outputs) and its implementations (one OpenTofu folder per provider beside it), the source's blueprints/categories.yml, and the targets and deployments that use them. Use when the user wants infrastructure made outside this machine by OpenTofu as a reusable recipe (a DNS zone or record, a static site, later VMs and clouds), a new provider for an existing blueprint, a deployment's inputs wired to another's outputs, or to make `pim validate blueprint` pass."
---

# pim blueprints

pim, the Personal Infrastructure Manager, provisions infrastructure outside this machine with
OpenTofu. Three nouns:

| Noun | Is | Lives |
| --- | --- | --- |
| Blueprint | a kind of infrastructure worth naming: a contract and its implementations | `blueprints/<name>/` in a source (catalog: `<org>/<name>`) |
| Target | a place (an account) and how to reach it | `targets/<name>/target.yml` in an organisation's source |
| Deployment | a blueprint applied to a target with values | `deployments/<name>.yml` in a repository of a space |

## A blueprint

```
blueprints/
  categories.yml           # the source's categories: name -> what it holds
  static-site/
    blueprint.yml          # the contract
    cloudflare/main.tf     # an implementation: ordinary OpenTofu, one folder per provider
    digitalocean/main.tf
```

Name the blueprint for the kind of thing (`static-site`, `dns-record`), never for a provider: the
provider is the folder. Keep blueprints small and composable (a zone, a record, a site), our own
thin compositions of the official providers; use a published module inside one only where it
carries real weight.

### The contract: blueprint.yml

```yaml
description: "A static site: a directory of built files served at a hostname over HTTPS"
categories: [web]                    # each on blueprints/categories.yml
inputs:
  hostname:
    description: "The site's hostname"
    required: true                   # every implementation accepts it, every deployment gives it
  assets:
    description: "The built files, relative to the deployment's file"
    required: true
    path: true                       # pim makes a relative value absolute (the deployment's dir)
  ttl:
    description: "Seconds"           # optional: every implementation has it, with a default
  token:
    description: "An API key"
    sensitive: true                  # the deployment gives a vault reference; never in a file
outputs:
  url: {description: "https://<hostname>"}
  origin: {description: "What the hostname's CNAME points at"}
```

No other keys. Providers, variables and outputs are **read from the HCL**, never written twice:
do not list them in blueprint.yml beyond the contract.

Input tiers: **required** (in every implementation, no default needed), **optional** (in every
implementation, with a default: portable), and an implementation's **extras** (its own variables,
not in the contract; a deployment that sets one is tied to that provider). Give every extra a
default where you can; one without a default is a warning (a target's `inputs:` may give it:
Cloudflare's `account_id`). Outputs the contract lists are guaranteed; an implementation may give
more.

### An implementation

Ordinary OpenTofu in `<blueprint>/<provider>/`, the folder named for the provider's local name in
`required_providers`:

```hcl
terraform {
  required_providers {
    cloudflare = { source = "cloudflare/cloudflare", version = "~> 5.0" }
  }
}
variable "hostname" { type = string }
variable "ttl" {
  type    = number
  default = 1                        # optional in the contract: a default
}
# ...resources...
output "url" { value = "https://${var.hostname}" }
```

- **No `provider` block, no backend, no credentials**: pim's generated root module configures the
  provider from the target (its `config:`), and the target's credentials reach tofu as its
  environment (`CLOUDFLARE_API_TOKEN`).
- A sensitive contract input is `sensitive = true` here too.
- An implementation spanning two providers is named for both (`digitalocean-cloudflare-dns/`) and
  chosen by a deployment's `implementation:`.

### Validate it

```
pim validate blueprint <org>/<name>   # every implementation against the contract
pim validate blueprint ./blueprints/x # one in a checkout, by its directory
pim validate                          # every blueprint (the default subject)
```

It reads each folder with `tofu show -json -module=<dir>` (no init, no network) and fails on: an
input with no variable, an optional input whose variable has no default, a sensitive input not
sensitive, a missing output, no `required_providers`, HCL that does not parse, a category not on
the list (with "did you mean"), a contract with no implementation or no outputs, a key pim does
not read. Each finding is a row, THING RULE STATUS DETAIL (the blueprint for its contract,
`<blueprint>/<impl>` for an implementation; `--json` adds the file and field); exit 1 on a
fail, `--strict` on a warn too. Fix every `fail`; read every `warn`. Then `tofu init -backend=false && tofu validate`
in a copy of each implementation folder proves the provider's schema accepts it (the source's
bats suite does this for every shipped one).

## Targets and deployments

```yaml
# targets/cloudflare/target.yml (an organisation's source)
description: "lgat's Cloudflare account"
provider: cloudflare                 # picks the implementation folder
account: "<account id>"              # for a person
config: {}                           # provider block arguments, never a secret
inputs: {account_id: "<account id>"} # for every deployment whose implementation has the variable
credentials:
  CLOUDFLARE_API_TOKEN: "op://lgat/cloudflare/token"   # a reference, safe in git
```

```yaml
# deployments/www.yml (a space's repository)
blueprint: anfs/dns-record
target: lgat/cloudflare
inputs:
  zone_id: "<zone id>"
  name: www
  type: CNAME
  content: site.origin               # the deployment site's output origin
```

A value that is exactly `<deployment>.<output>` (a deployment of the same space, or
`<space>/<name>.<output>`) is a reference: pim plans the dependency first and passes its applied
output. Until it is applied the referring deployment is `waiting` (its root module written and
validated, nothing planned). Two providers in one site are two deployments wired this way.

Then: `pim plan <deployment>...` (root module and `terraform.tfvars.json` in
`~/.local/state/pim/<org>/<space path>/<name>/`, init, validate, `plan -out` once the target's
credentials resolve) and `pim apply <deployment>...` (the saved plan, as it is).
