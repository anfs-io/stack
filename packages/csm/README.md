# csm: Cluster Services Manager

The services a site's cluster runs for its tenants (the router, VyOS; telemetry; later the
Tailscale routers), declared with OpenTofu against the cluster's API. One of the cm family:
cim builds the cluster and hands it over (`cim cluster verify`), csm runs its services, ctm its
tenants. The design: the site repo's `backplane/docs/csm.md` and `cm.md`.

A **service** is a file in the site, `services/<name>.yml`, naming its **kind**: a tofu module
csm ships (`lib/csm/tofu/services/<kind>/`, whose `variables.tf` says what a definition holds).
csm makes the root module, the variables and the backend for every run, in
`~/.local/state/cm/<site>/csm/<service>/`.

```sh
csm setup                         # OpenTofu (mise, pinned), the provider cache
csm service kinds                 # vyos, telemetry
csm service ls                    # SERVICE STATUS NEXT KIND DESCRIPTION
csm service show router           # STATUS, NEXT, and the line to run it by hand
csm service plan router           # needs CSM_PROXMOX_API_TOKEN (fnox)
csm service apply router          # one member at a time, the backup first
```

## Tests

```sh
bats packages/csm/tests </dev/null                       # the command (tofu and cim stand-ins)
cd packages/csm/home/.local/lib/csm/tofu/services/vyos   # each kind, offline (provider mocked)
mise x opentofu@1.13.9 -- tofu init -backend=false && mise x opentofu@1.13.9 -- tofu test
```
