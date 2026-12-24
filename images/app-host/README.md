# app-host

`debian-13` with **Docker Engine**: a production-like host for [Kamal](https://kamal-deploy.org)
to deploy to over ssh. Production is a VM (EC2, a Proxmox VM), so the stand-in is one too: a real
dockerd under systemd, a real network stack, reboots and snapshots, which a container posing as a
host does not give. For cnfs/Partitia D7 and anfs-40le (a target for `kamal setup/deploy/rollback`),
anfs-ytez's staging host, and the first template anfs-cajq publishes to Proxmox. Decided in
anfs-whxu (question 4: Docker Engine, inside this VM only); built by anfs-470l.

| File | What it is |
| --- | --- |
| `image.yml` | `from: debian-13` (its user `pmm`, ssh key, guest agent, DHCP); `build: {cpus: 2, memory: 2048, disk: 20G}`; `machine: {size: medium}` |
| `provision/50-docker.sh` | Docker's apt repo (its signing key checked against the published fingerprint), `docker-ce`, `docker-ce-cli`, `containerd.io`, `docker-buildx-plugin`; docker and containerd enabled; the image's user in `docker` |
| `test.sh` | debian-13's checks (ssh, sudo), then dockerd enabled and up, the user runs docker without sudo, buildx, a container runs (offline: an image imported from the guest's own `/usr/bin/true`, no registry), no input filter |

What Kamal needs of a host, and where it comes from:

- **ssh**: debian-13's, with the image's key. Kamal's ssh user defaults to `root`: set
  `ssh: {user: pmm}` in `config/deploy.yml` (the user is in `docker`, so needs no sudo).
- **Docker**: present, so `kamal setup` does not install it (it would run get.docker.com as root).
- **80 and 443 open**: the image sets no firewall (debian's cloud image has none), so kamal-proxy's
  ports are reachable on the machine's address. Docker's own iptables rules handle published ports.
- **buildx**: for Kamal's remote builder (`builder: {remote: ssh://pmm@<host>}`), which builds on
  the host instead of the laptop. No compose plugin: Kamal does not use it.

Left out on purpose, each its own item when wanted: a firewall (nftables with a default drop
fights Docker's rules, and a lab target needs none), unattended-upgrades, an OTel collector
(the research's fuller app-host; it wants stack's telemetry endpoint per machine, a `user_data:`
job).

    pmm validate image app-host
    pmm image build --test app-host

## What a machine gets

    pmm run app-host --name staging
    pmm show staging                     # its address
    kamal setup                          # with servers: [<address>], ssh: {user: pmm}

## Rebuilding

Docker is Docker's current stable at build time; the build key is the step file, not the
version. A newer Docker is `pmm image build -f app-host`, and a machine moves onto it with
`pmm reset <machine>`.
