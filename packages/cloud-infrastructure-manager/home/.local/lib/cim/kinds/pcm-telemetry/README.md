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
   from the container's own environment, never a command line).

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
