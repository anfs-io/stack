# cluster-service-manager (csm)

The services a site's cluster runs for its tenants (the router, VyOS; telemetry; later the
Tailscale routers), declared with OpenTofu against the cluster's API. One of the cm family, on
its library (stack/cluster-manager: the site, its paths, YAML, the agent, the published hosts):
chm builds the cluster and hands it over (`chm cluster verify`), csm runs its services, ctm its
tenants. The design: the site repo's `backplane/docs/csm.md`, `cm.md` and `cm-plan.md`.

## services.yml

A **service** is an entry in the site's `services.yml` (cm makes the file with the site), naming
its **kind**: a tofu module csm ships (`lib/csm/tofu/services/<kind>/`, whose `variables.tf` says
what an entry holds).

```yaml
services:
  router:
    kind: vyos
    image: {file_id: local:import/vyos-1.5-cloud-init.qcow2}
    members:
      vyos1: {node: node1}
      vyos2: {node: node2}
  telemetry:
    kind: telemetry
    receiver: bp1
```

- **The file's order** is the order `csm service ls` lists them and `csm status` picks the next
  one in. No file, or `services: {}`, is no services.
- **Each entry is fingerprinted on its own**: its rendered variables, the site's facts and the
  kind's and shared modules' files. Editing one entry changes only that service's STATUS.
- **invalid**: an entry that is not a map, names no kind or one csm does not make, or whose name
  is not `[a-z][a-z0-9-]*`. A `services.yml` that does not read stops `service` commands and is
  said by `csm status`.

csm makes the root module, the variables and the backend for every run, in
`~/.local/state/cm/<site>/csm/<service>/`; the providers are cached in `~/.local/share/cm/csm/plugins`.

## Commands

```sh
csm setup                         # OpenTofu (mise, pinned), the provider cache
csm service kinds                 # vyos, telemetry
csm service ls                    # SERVICE STATUS NEXT KIND DESCRIPTION
csm service show router           # STATUS, NEXT, services.yml's entry, the line to run it by hand
csm service plan router           # needs CSM_PROXMOX_API_TOKEN (fnox)
csm service apply router          # one member at a time, the backup first
csm service destroy router        # confirmed by typing its name
csm status [--json]               # counts by STATUS and the next thing: the layer cm status reads
```

An apply needs the API token, the site's key in its agent (`cm site agent`; csm only checks it,
through the library) and the handover (`chm cluster verify --site <site>`; warned about when chm
is not installed).

**Published hosts.** A kind declares the VMs it puts on the LAN with the tofu output `lan_hosts =
{<name> = {address, mac}}` (vyos: its members; telemetry has none). After an apply csm records
the service's in its run directory (`lan_hosts.yml`) and publishes the union over every service
as `~/.local/state/cm/<site>/hosts.d/csm.yml` (`cm_hosts_publish`), which chm's discovery reads;
after a destroy the service's hosts leave it.

**The layer.** `~/.local/lib/cm.d/cluster-service-manager/layer` registers csm with `cm status`
(order 20, `services`), which runs `csm status --json --site <site>`.

## Tests

```sh
bats packages/cluster-service-manager/tests </dev/null     # the command (tofu and chm stand-ins)
cd packages/cluster-service-manager/home/.local/lib/csm/tofu/services/vyos   # each kind, offline
mise x opentofu@1.13.9 -- tofu init -backend=false && mise x opentofu@1.13.9 -- tofu test
```

The bats run in a temp HOME with a link to anfs's libraries (`ANFS_TEST_LIB`, else
`~/.local/lib/anfs`), the cm library from the checkout beside this package (`CM_LIB_DIR`), the
site's agent in the test's `CM_RUNTIME_DIR`, and stand-ins for tofu and chm; the destroy test uses
`script(1)` for a terminal. The kinds' tests mock the provider (vyos 5 runs, telemetry 2); delete
the `.terraform*` they leave.
