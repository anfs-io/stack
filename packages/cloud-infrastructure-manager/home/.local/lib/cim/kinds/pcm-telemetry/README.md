# pcm-telemetry (a service kind)

pcm's telemetry (`stack/containers/telemetry`, 0.4.0 or later: OTLP collector, Tempo,
VictoriaMetrics, VictoriaLogs, Grafana) on a host of the site, the site host (node2 in the lab),
brought up by cim through Ansible, and the receiver every layer of the site sends to. A kind that
is a playbook (`playbook.yml`; cim's `sh/play.sh`).

```yaml
# services.yml
telemetry:
  kind: pcm-telemetry
  host: node2                      # a host in hosts.yml, os debian, that runs pcm
  listen: 10.40.0.1                # what its ports bind; default: the host's target_ip (compute)
  retention: {traces: 168h, metrics: 90d, logs: 30d}   # the defaults
  grafana_anonymous: false         # the default
  grafana:                         # optional (cim 0.14.0, telemetry 0.8.0): "Grafana on its socket"
    socket: true                   # Grafana on its unix socket behind tailscale serve; no port
    serve_path: /grafana           # the default
    # root_url: https://node2.<tailnet>.ts.net/grafana/   # the default: the host's tailnet name
```

| Layer | What it sends | Where |
|---|---|---|
| hosts | each Debian host (`debian`, `proxmox`): Debian's `prometheus-node-exporter` on `<target_ip>:9100`, `systemd-journal-upload` (`/etc/systemd/journal-upload.conf.d/cim.conf`) | VictoriaMetrics scrapes node_exporter; the journal to VictoriaLogs' `/insert/journald` (9428) |
| cluster | Proxmox's metric server `cim-otlp` (OpenTelemetry, OTLP/HTTP JSON, gzip; `cim.site`, `deployment.environment`); notification webhook `cim-events` and its matcher `cim-events-all` (backups, fencing, replication, updates) | the collector's 4318; VictoriaLogs' `/insert/jsonline` (one line per notification, stream `source=proxmox`, `fields.hostname`) |
| services | the NAS's Graphite exporter `cim` (truenas kind) | VictoriaMetrics' Graphite listener, 2003 |

**On the host**, as the account cim reaches it as (the site's `automation_user`; on the backplane,
which cim configures locally, the account cim runs as), with that account's pcm and stack source:

1. lingering for the account (`loginctl enable-linger`, with sudo), so its containers outlive its
   sessions;
2. `~/.config/pcm/containers/telemetry/local.env` (0600): `TELEMETRY_LISTEN`, `GRAFANA_ANONYMOUS`,
   `GRAFANA_ADMIN_PASSWORD` (cim's, made once in `~/.local/state/cim/sites/<site>/secrets/services/<entry>/grafana-admin-password`, 0600),
   `TEMPO_RETENTION`, `VM_RETENTION`, `VL_RETENTION`; a line of the person's is kept;
3. `$PCM_VOLUMES_HOME/telemetry/scrape.d/cim-<site>.yml`: node_exporter on every Debian host,
   job `cim-node`, labelled `host=<name>` (the file the container documents; VictoriaMetrics reads
   it within 30 s);
4. `pcm up telemetry` when local.env changed or a compose service is not running;
5. Grafana's admin logs in with cim's password, else it is reset to it (`grafana cli`, the password
   from the container's own environment, never a command line); with `grafana.socket`, the
   socket, serve and cim's token instead (below).

## Grafana on its socket

`grafana: {socket: true}` puts the site's Grafana on its unix socket behind `tailscale serve`
(telemetry's `GRAFANA_SOCKET`, its README "On a unix socket"; the spike anfs-cbis5): no published
port, signed in by the tailnet identity (`Tailscale-User-Login`, auth.proxy), so no password login
and nothing on loopback to forge a header to (anfs-sakp8). It needs telemetry 0.8.0 and pcm 0.18
(`x-pcm.overrides`), tsm 0.6.0 (stack/tailscale: `unix:` targets) and tailscale 1.104.4 on the
host, and sudo there without a password (a `unix:` serve target needs root). Not on a Mac (tsm
refuses: serve cannot reach a socket inside podman machine). What changes, on the host:

- **local.env**: `GRAFANA_SOCKET=true`, `GRAFANA_ROOT_URL` (`https://<the host's tailnet name,
  tailscale status><serve_path>/`, or `root_url:`), `GRAFANA_AUTH_PROXY=true`: cim's keys, as
  the others. `ANFS_UI_OPERATORS` (who is a Grafana Admin) stays the person's line.
  `socket: false` writes `GRAFANA_SOCKET=false` alone (back to the port); without the key cim
  writes none of the three.
- **Before anything**: no root HTTP API socket on the host (`/run/podman/podman.sock`,
  `/var/run/docker.sock`): tailscaled follows a symlink at the socket's path and Grafana's
  container owns its dir, so with one a compromised Grafana could point serve at it. Plan, apply
  and verify refuse, naming it.
- **The socket, as root sees it** (become; tailscaled's view): `curl --unix-socket <socket>
  http://localhost/api/health` is 200; the socket is a socket (not a symlink), 0600, owned by
  Grafana's uid on the host (472 in its image: the account's `/etc/subuid` start + 471), its
  group the account's; its dir `grafana-run/` 0700, not a symlink, Grafana's.
- **serve.yml** (`~/.config/tailscale/serve.yml`, tsm's): cim sets `443: {<serve_path>:
  unix:<socket>}` and leaves the rest of the file (another path, a comment) as it is; then `tsm
  serve apply`, which runs `sudo tailscale serve` and names it. `tsm serve list` must show the
  route. tsm never removes a route: `socket: false` leaves it for the person
  (`sudo tailscale serve --https=443 --set-path=/grafana off`).
- **No password login, no reset**: the admin login on `/api/user` and the `grafana cli` reset
  are not run or planned. Instead cim keeps a service-account token of Grafana's: the account
  `cim` (Viewer), made through the socket inside the container (`pcm exec telemetry -s grafana`,
  curl over `GF_SERVER_SOCKET` as `GF_SECURITY_ADMIN_USER` by the proxy header), its token in
  `~/.local/state/cim/sites/<site>/secrets/services/<entry>/grafana-token` (0600, never
  printed: no_log, curl takes it on stdin, and every run of the kind masks the entry's secrets,
  `<CIM_SECRET_GRAFANA_TOKEN>`). Verify signs in with it over the socket (`/api/search`, the
  dashboards). Grafana's database is not kept across a recreate, so after a `pcm up` that
  recreates Grafana the token is refused: verify says so, and the next apply makes another (the
  old account taken away first).

`dashboards/check` over the socket with that token (telemetry 0.8.1), as the account:

```sh
podman unshare python3 "$(pcm path telemetry)/dashboards/check" --quiet \
  --socket ~/.local/share/pcm/volumes/telemetry/grafana-run/grafana.sock \
  --token-file ~/.local/state/cim/sites/<site>/secrets/services/telemetry/grafana-token
```

`cim service show telemetry --json` publishes `grafana` (the root URL), `grafana_socket` and
`grafana_token_file`.

`cim service plan telemetry` is the check run (a line per step); `apply` takes them; `verify`
fails on any step not so, and on missing data: `proxmox_node_*` from every Proxmox node and
`node_uname_info{job="cim-node"}` from every Debian host and every VM a network entry put on the
LAN with node_exporter (a router's members, `lan_agents`) in the last 5 minutes (VictoriaMetrics),
journald logs from each of them in the last 15 (VictoriaLogs, by `_HOSTNAME`).

**Dashboards**: telemetry 0.5.0 ships the site's in Grafana's Site folder (Site overview, Proxmox
VE, TrueNAS, Node Exporter Full) and its own in Telemetry; `dashboards/check` in the definition
asks Grafana's API whether their panels return data (the container's README, Dashboards).
`cim service show telemetry --json` publishes the endpoints. Destroy is refused (it holds data).

**The telemetry kind** (OpenTofu) is the other receiver: a collector elsewhere, at an address
(`receiver:`), Proxmox's metric server through the API and nothing else of the cluster's. A site
declares one of the two; a pcm-telemetry entry wins.

**Not proven on the lab yet**: Proxmox's API for the webhook (body and header values in base64,
a matcher with no rules matching every notification) and TrueNAS's `reporting.exporters` are
their documentation's, run here only against fakes (`tests/fake-pvesh.py`,
`tests/fake-truenas.py`, `tests/fake-telemetry.py`).
