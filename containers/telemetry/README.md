# Telemetry

The machine's traces, metrics and logs: a dev machine's by default, an RWS site's operator telemetry
with a site's settings ("A site", below; anfs-9rxb). Signals flow:

    app, Proxmox VE 9 --OTLP--> otel-collector --traces-->  tempo           <--query-- grafana
                                               --metrics--> victoriametrics <--query--/
                                               --logs-->    victorialogs    <--query--/
    TrueNAS --Graphite-->  victoriametrics
    Proxmox --Influx-->    victoriametrics
    exporters <--scrape--  victoriametrics   (vm-scrape.yml + scrape.d/*.yml)
    hosts --journald upload--> victorialogs  (systemd-journal-upload)
    devices --syslog 1514-->   victorialogs

Any process that speaks OTLP can export to it. It ships the site's dashboards and its own
("Dashboards", below), no project's and no project paths. Images, ports, data and env names:
`pcm show telemetry`.

## Run

```sh
pcm up telemetry
pcm ps telemetry
pcm logs telemetry -s victoriametrics --tail 50
pcm down telemetry
```

Grafana (<http://localhost:8080>) has the Tempo, VictoriaMetrics and VictoriaLogs datasources
pre-wired, and the dashboards below in its Site and Telemetry folders.

## Ports

Every published port binds `TELEMETRY_LISTEN`: `127.0.0.1` by default (this machine only), a
site's management address on a site. None of them takes auth.

| Port | Service | Protocol | For |
|---|---|---|---|
| 4317 | otel-collector | OTLP/gRPC | apps |
| 4318 | otel-collector | OTLP/HTTP | apps; Proxmox VE 9's OpenTelemetry metric server (`/v1/metrics`, JSON) |
| 8080 | grafana | HTTP | the UI; none with `GRAFANA_SOCKET=true` (a unix socket instead: "On a unix socket") |
| 8428 | victoriametrics | HTTP | PromQL query API, Prometheus remote write (`/api/v1/write`), Influx over HTTP (`/write`, `/api/v2/write`) |
| 2003 | victoriametrics | Graphite plaintext, TCP and UDP | TrueNAS's reporting exporter |
| 8089 | victoriametrics | Influx line protocol, TCP and UDP | Proxmox's InfluxDB metric server (UDP) |
| 9428 | victorialogs | HTTP | LogsQL query API, journald upload (`/insert/journald`), OTLP logs (`/insert/opentelemetry/v1/logs`) |
| 1514 | victorialogs | syslog, TCP and UDP (RFC 3164, 5424) | TrueNAS, the router, anything that speaks syslog |

New in 0.3.0: 8428, 2003, 8089; in 0.4.0: 9428, 1514. Each is a setting in `.env.schema`.
Syslog is on 1514, not 514: rootless podman cannot publish a port below 1024 (cim's telemetry
kind still says 514: its fix is cim's).

## Metrics (VictoriaMetrics)

VictoriaMetrics single-node (Apache-2.0) stores every metric; Grafana queries it as a
Prometheus datasource (PromQL; MetricsQL is a superset), so Prometheus dashboards work
unchanged. It takes:

- **OTLP**, through the collector's metrics pipeline: `otlp -> batch -> prometheusremotewrite`.
  Remote write translates the names the Prometheus way (`proxmox_vm_mem_bytes`,
  `..._total`), the names Proxmox dashboards (grafana.com 23855) query, and makes the resource
  attributes labels (`service_name`, `proxmox_node`, `cim_site`).
- **Influx line protocol**, on its own listener (8089, TCP and UDP) or over HTTP (8428).
- **Graphite**, on its own listener (2003, TCP and UDP): TrueNAS 27 exports Graphite only.
- **Prometheus scraping**: `vm-scrape.yml` holds the stack's own jobs (VictoriaMetrics, the
  collector's `:8888`), and every `*.yml` in `$PCM_VOLUMES_HOME/telemetry/scrape.d/` is added (a
  list of scrape configs, Prometheus's format, no top-level key), re-read every 30 s. The bind
  hook writes a dependent's there (`scrape=`); cim writes a site's (node_exporter on its hosts).

A scrape target must be reachable from the victoriametrics container: another pcm service by
its container name on the shared network (telemetry attached, below), a host by its address.

## This machine

A dev machine can show itself in its own Grafana: node_exporter on the host (macOS:
`ppm install anfs/node-exporter`, brew's node_exporter as a launchd agent on `127.0.0.1:9100`
alone), scraped as the job `host-node` with the label `host`. Off by default, and a site leaves
it off (cim scrapes its hosts). Turn it on in `~/.config/pcm/containers/telemetry/local.env`,
then `pcm up telemetry`:

```sh
TELEMETRY_SCRAPE_HOST=true
# TELEMETRY_HOST_LABEL=mac      # default: ANFS_HOST (anfs.env), else the short host name, lower-cased
# TELEMETRY_HOST_TARGET=host.containers.internal:9100   # the default: the host's loopback
```

compose mounts `scrape-host.true.yml` (or `scrape-host.false.yml`, an empty list) at
`/etc/victoriametrics/scrape-host.yml`; VictoriaMetrics fills its `%{TELEMETRY_HOST_*}` from its
environment. Site / Node Exporter Full shows it: job `host-node`, the host's name as `nodename`.
Check it without Grafana: `curl -s 'http://127.0.0.1:8428/api/v1/query?query=up{job="host-node"}'`.

## Logs (VictoriaLogs)

VictoriaLogs single-node (Apache-2.0) stores every log; Grafana queries it (LogsQL) through the
VictoriaLogs plugin, `victoriametrics-logs-datasource` (Apache-2.0, its LICENSE checked; signed
by Grafana, so no unsigned-plugin setting), pinned by `VL_PLUGIN_VERSION` (0.36.1) and installed
from grafana.com at Grafana's first start (`GF_PLUGINS_PREINSTALL`, synchronously, kept in
`$PCM_VOLUMES_HOME/telemetry/grafana-plugins`). It takes:

- **OTLP logs**, through the collector's logs pipeline: `otlp -> batch -> otlphttp` to
  `/insert/opentelemetry/v1/logs`.
- **Syslog** on its own listener (1514, TCP and UDP, RFC 3164 and 5424 told apart by itself),
  with the sender's address as a field (`remote_ip`).
- **journald**, from a host's `systemd-journal-upload` (Debian's `systemd-journal-remote`
  package), in `/etc/systemd/journal-upload.conf`:

  ```ini
  [Upload]
  URL=http://10.40.0.1:9428/insert/journald
  ```

  Streams are `(_MACHINE_ID, _HOSTNAME, _SYSTEMD_UNIT)`. Plain HTTP: the management network only.

## Retention

Settings in `.env.schema`, short for dev; a site sets longer ones in `local.env`:

| Setting | Dev default | A site (suggested) |
|---|---|---|
| `TEMPO_RETENTION` | `1h` | `168h` |
| `VM_RETENTION` | `1d` (VictoriaMetrics' least) | `90d` |
| `VL_RETENTION` | `1d` (VictoriaLogs' least) | `30d` |

## Memory

`container.yml`'s `memory: 1536m` is an estimate for a dev machine or a small site (10-30k
active series, a few GB of logs a week), not yet measured: Tempo ~300 MB, VictoriaMetrics
~300 MB, VictoriaLogs ~200 MB, the collector ~150 MB, Grafana ~250 MB, and headroom. pcm makes
it every compose service's limit as well. VictoriaMetrics and VictoriaLogs would size their
caches from that limit (60%); `VM_MEMORY_ALLOWED` (256 MiB) and `VL_MEMORY_ALLOWED` (128 MiB) cap
them. node2's run measures it (`podman stats`); raise it there if it is short.

## Grafana access

`GRAFANA_ANONYMOUS=true` (dev): anonymous visitors are Viewers who can also use Explore, never
admins, and only from this machine (`TELEMETRY_LISTEN=127.0.0.1`). Sign in as
`GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD` (`.env.schema`, insecure dev default) to edit
dashboards. A site turns anonymous access off and sets a real password.
A host that serves Grafana on its tailnet signs people in by their tailnet identity instead
("On the tailnet", below).

## On the tailnet

Grafana can be served at `/grafana` beside the anfs ui on the host's tailnet name
(`https://<host>.<tailnet>.ts.net/grafana/`), signed in by the tailnet identity: no password, no
anonymous access. Everything is off by default; a host turns it on in its `local.env`:

```sh
# ~/.config/pcm/containers/telemetry/local.env
GRAFANA_ANONYMOUS=false
GRAFANA_ROOT_URL=https://<host>.<tailnet>.ts.net/grafana/
GRAFANA_SERVE_FROM_SUB_PATH=true
GRAFANA_AUTH_PROXY=true
ANFS_UI_OPERATORS=you@example.com       # tailnet logins, comma-separated: Grafana Admins
```

and declares the serve entry in `~/.config/tailscale/serve.yml` (anfs/tsm's README,
"What this machine serves"), then `pcm up telemetry` and `tsm serve apply`:

```yaml
443:
  /grafana: http://127.0.0.1:8080/grafana   # GRAFANA_PORT; the path is kept (serve from sub path)
```

core's docs/guides/grafana-on-the-tailnet.md is the walk-through. What it does:

- `GRAFANA_AUTH_PROXY=true`: auth.proxy on the header `GRAFANA_AUTH_PROXY_HEADER`
  (`Tailscale-User-Login`, which serve sets for a user's device), `auto_sign_up`, the user's
  login as the Grafana login. Everyone signs up as a Viewer.
- `grafana-start` (the entrypoint in front of the image's `/run.sh`; with the proxy off it only
  runs `/run.sh`) turns password login off (no login form, no basic auth: the admin password is
  no way in), checks CSRF on every request (`csrf_always_check`, trusting the root URL's host),
  and once Grafana answers makes each `ANFS_UI_OPERATORS` login a user, an Admin of the main org
  and a server admin, through the API on 127.0.0.1 inside the container.
- `ANFS_UI_OPERATORS` is the ui's operators list (anfs-3u87v), under the same name: set the same
  value in the ui's `local.env`. Grafana's database is not kept: each recreate applies the list
  to a fresh one, so a login taken off the list is no longer an Admin after the next `pcm up`.
- `GRAFANA_AUTH_PROXY_WHITELIST` (`127.0.0.1,self`): where the header is believed from. Rootless
  podman's port forwarder connects from inside the container's network namespace, so a request
  on the published port comes from the container's own address; `self` is that address,
  filled in at every start. A request from another container is refused.

### On a unix socket (a site host)

`GRAFANA_SOCKET=true` puts Grafana on a unix socket, `grafana-run/grafana.sock` under
`${PCM_VOLUMES_HOME}/telemetry`, and publishes no port: nothing on loopback to forge a header to
(anfs-sakp8). tailscaled (root) dials the socket. Off by default; a site host's `local.env`:

```sh
GRAFANA_SOCKET=true
GRAFANA_ANONYMOUS=false
GRAFANA_ROOT_URL=https://<host>.<tailnet>.ts.net/grafana/
GRAFANA_AUTH_PROXY=true
ANFS_UI_OPERATORS=you@example.com
```

with the serve entry `/grafana: unix:<PCM_VOLUMES_HOME>/telemetry/grafana-run/grafana.sock`
(tailscale 1.94.1 or later has `unix:` targets, 1.104.4 their security fixes; the research for
anfs-cbis5). What `GRAFANA_SOCKET=true` changes (`grafana-socket.true.yml`, which compose.yml's
`x-pcm.overrides` merges in place of `grafana-socket.false.yml`, the port; pcm 0.18 or later):

- `[server] protocol = socket`, the socket mode 0600; `grafana-start` makes its dir 0700 before
  Grafana starts (the mount is `:U`: Grafana's uid owns it). No TCP listener, no `ports:`.
- `serve_from_sub_path` off, whatever `GRAFANA_SERVE_FROM_SUB_PATH` says: serve strips the mount
  path and a socket target has none, so `/grafana/api/x` arrives as `/api/x`. `GRAFANA_ROOT_URL`
  keeps `/grafana/`, for links and CSRF's trusted origin.
- The auth.proxy whitelist is empty, whatever `GRAFANA_AUTH_PROXY_WHITELIST` says: a socket
  request has no address, so any whitelist refuses all of them. The socket is the only way in.
- The healthcheck and the operator sync call `/api/health` and the API over the socket.

Grafana still reaches its datasources by name on the compose network: only its listener moves.

### Who can sign in as whom (checked 2026-12-19 on a Mac, podman machine)

| Request | Result |
|---|---|
| Through serve, from a tailnet user's device | Signed in as that user's login |
| Through serve with a forged `Tailscale-User-Login` | Serve replaces it: still the real user |
| Through serve, another site's page posting (`Origin` not the host) | `403 origin not allowed` |
| `127.0.0.1:8080` with no header | `401` (anonymous off, no login form) |
| `127.0.0.1:8080` with admin's password (basic auth or `/login`) | `401` / `400`: password login is off |
| The tailnet or LAN address, port 8080 | No answer: published on 127.0.0.1 only |
| Another container on telemetry's network, `grafana:3000` with the header | `401 auth-proxy.invalid-ip` |
| A process on this host, `127.0.0.1:8080` with a forged header | **Signed in as that login** |
| Any container on this host, `host.containers.internal:8080` with a forged header | **Signed in as that login** |

With `GRAFANA_SOCKET=true` (checked on Linux, rootless podman, for anfs-cbis5 and again for
anfs-v7yph), the mount is the gate: root and a container of telemetry's account that mounts
`grafana-run` can open the socket; only telemetry mounts it, and a foreign resource would need
it in its `x-pcm.allow_mounts`.

| Request (socket on) | Result |
|---|---|
| Through serve, from a tailnet user's device | Signed in as that user's login |
| Root on the host (tailscaled's part), with the header / without | Signed in as that login / `401` |
| Another local user | Cannot list the 0700 dir or open the socket |
| The account itself, from the host | Cannot open it (the dir is Grafana's subuid's); `podman unshare` can, as it owns the containers anyway |
| Another container on telemetry's network, `grafana:3000` | No listener: connection refused |
| Any container, `host.containers.internal:8080` | Nothing of Grafana's there: no published port |
| A container that does not mount `grafana-run` | The socket is not in it |
| A container of the account that mounts `grafana-run` | **Signed in as any login**: the mount is the gate |

The last two of the table above are the limit of a header on loopback: the port forwarder presents every request on
the published port the same way, serve's or not, so nothing in Grafana tells them apart. A process
of the host's user already holds more than Grafana gives; a container reaching the host's
loopback through podman machine's `host.containers.internal` is the open gap (anfs-sakp8). Check
it again after a change:

```sh
U=https://<host>.<tailnet>.ts.net/grafana
curl -s $U/api/user                                                   # you
curl -s -H 'Tailscale-User-Login: admin' $U/api/user                  # still you
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/grafana/api/user        # 401
podman run --rm --network telemetry_default --entrypoint curl docker.io/grafana/grafana:11.6.16 \
  -s -H 'Tailscale-User-Login: x@y.z' http://grafana:3000/grafana/api/user            # 401 invalid-ip
```

## A site

On a site host (node2 in the lab) cim writes `~/.config/pcm/containers/telemetry/local.env`:

```sh
TELEMETRY_LISTEN=10.40.0.1          # the management address; never 0.0.0.0
GRAFANA_ANONYMOUS=false
GRAFANA_ADMIN_PASSWORD=<a real one>
TEMPO_RETENTION=168h
VM_RETENTION=90d
VL_RETENTION=30d
```

## Connecting an app: bind

```sh
pcm bind telemetry --as myapp host=localhost    # an app on this host
```

A pcm resource depends on it (`x-pcm.depends_on: {telemetry: {}}`) and gets
`PCM_TELEMETRY_<KEY>`:

| Key | Value (default: the containers' names; `host=`: that host and the published ports) |
|---|---|
| `OTLP_HTTP` | `http://<collector>:4318`, for `OTEL_EXPORTER_OTLP_ENDPOINT` |
| `OTLP_GRPC` | `<collector>:4317` |
| `OTLP_TRACES` | `http://<collector>:4318/v1/traces` |
| `OTLP_METRICS` | `http://<collector>:4318/v1/metrics` |
| `OTLP_LOGS` | `http://<collector>:4318/v1/logs` |
| `PROMETHEUS_REMOTE_WRITE` | `http://<victoriametrics>:8428/api/v1/write` |
| `SYSLOG` | `<victorialogs>:1514` (TCP and UDP) |
| `JOURNALD` | `http://<victorialogs>:9428/insert/journald`, systemd-journal-upload's `URL=` |

With `token=read` it also makes a Grafana service account of the dependent's, a Viewer
(`pcm-<dependent>-read`), and prints `GRAFANA_URL` and `GRAFANA_TOKEN` (its token, kept in
`$PCM_STATE_HOME/containers/telemetry/grafana-<dependent>.token`, 0600, and given again while
Grafana still takes it: its database is not kept across a recreate). `./mcp-grafana [--as
<dependent>]` runs Grafana's MCP server (`docker.io/grafana/mcp-grafana`, `--disable-write`) on stdio
with that token, for an agent harness (a space's `mcp:`, wsm).

Settings: `host=<host>`; `token=read`; `scrape=<host:port>[,...]` (VictoriaMetrics scrapes the dependent:
the job `pcm-<dependent>` in `scrape.d`, removed by unbind), `metrics_path=` (default
`/metrics`), `interval=` (default `30s`). The hook's header has the detail; its tests:
`bats containers/telemetry/tests </dev/null`.

A dependent reaches the containers by name only on the shared network, which telemetry joins
only when it is listed in `PCM_ATTACHED_SERVICES` (`~/.config/pcm/pcm.local.env`; the default
is `postgres valkey`); bind warns when it is not. An app outside pcm uses `host=localhost`.

For a Ruby app:

```ruby
gem "opentelemetry-sdk"
gem "opentelemetry-exporter-otlp"
# gem "opentelemetry-instrumentation-all"   # optional auto-instrumentation
```

## Alerts

The collector turns every server span into request metrics (its spanmetrics connector):
`traces_span_metrics_calls_total` and `traces_span_metrics_duration_milliseconds_bucket`, by
`service_name`, `http_route` (the route's pattern, as the app sets `http.route`: the anfs ui's
`GET /:org/items/:item_id`; never `url.path`, a series per page: anfs-l2ulj), `span_name`,
`http_request_method` and `http_response_status_code`; a span with no `http.route` is counted
with the label empty. The anfs UI dashboard (Dashboards) and two Grafana alert rules read them (`grafana-alerting-rules.yaml`, folder anfs, every 30 s):

| Rule | Fires when |
|---|---|
| Slow route | a route's p95 over the last 5 minutes is above 1 s |
| Server error | any 5xx answer in the last 5 minutes |

An alert's `url_path` label is its route's pattern (`label_replace` from `http_route`): the label
anfsd's receiver reads as the event's `route`.

Every alert goes to one webhook contact point, `anfs` (`grafana-alerting-contact.yaml`), at
`TELEMETRY_ALERT_WEBHOOK`: by default anfsd's receiver (`anfsd hooks url grafana`, when
`ANFSD_HOOKS_PORT` is set), which puts each on the bus as a `telemetry.alert` event (deduped by the
alert's fingerprint). Both files are provisioned on every start (`grafana-alerts.true.yml`, picked
by `TELEMETRY_ALERTS`, which is true by itself once there is a webhook): Grafana's database is not
kept, so the files are the configuration. To change the threshold, edit the rule's query (Grafana
does not interpolate the environment in a rule). No webhook: no rules (`grafana-alerts.false.yml`).

## Tempo (3.0)

Tempo runs in **monolithic mode** (`target: all`). The whole write path runs in-process
(distributor, block-builder, live-store) with **no Kafka**. Recent-data TraceQL metrics (`{ } |
rate()`) come from the live-store, with no Prometheus and no `local-blocks` processor. Retention
is a per-tenant override default, `TEMPO_RETENTION`.

## Configuration

Defaults live in [`.env.schema`](./.env.schema); this machine's values go in
`~/.config/pcm/containers/telemetry/local.env` (none is shipped).

## Dashboards

Two Grafana file providers (`grafana-dashboards.yaml`):

- **site**: the dashboards this resource ships, in `dashboards/`, mounted file by file (one
  `compose.yml` line each), read-only in the UI and put back on every start. Folder **Site**:

  | Dashboard | uid | Source, version | For |
  |---|---|---|---|
  | Site overview | `anfs-site-overview` | ours | hosts and the router (node_exporter, `job="cim-node"`; the router's members carry `cim_entry`), Proxmox nodes pushing, TrueNAS series, journald by host and its errors, Proxmox's notifications |
  | Proxmox VE (OpenTelemetry) | `anfs-proxmox-ve` | ours | PVE 9's metric server through the collector (`proxmox_node_*`, `proxmox_vm_*`, `proxmox_storage_*`, by `proxmox_node`); the notification webhook (`{source="proxmox"}`) and the PVE services' journal |
  | TrueNAS (Graphite) | `anfs-truenas` | ours | the NAS's Graphite exporter (`truenas.<namespace>.<chart>.<dimension>`), a panel per chart |
  | Node Exporter Full | `rYdddlPWk` | [rfmoz/grafana-dashboards](https://github.com/rfmoz/grafana-dashboards) `974cb9e` (version 105; grafana.com 1860), Apache-2.0 | one host or router in detail |

  Folder **Telemetry**: VictoriaMetrics' and VictoriaLogs' own (`wNf0q_kZk`, `OqPIZTX4z`), from
  their repos at `VM_TAG` and `VL_TAG` (v1.158.0, v1.56.0; grafana.com 10229, 22084), Apache-2.0,
  on the stack's own scrape jobs.

  Folder **anfs** (the alert rules' too): **anfs UI** (`anfs-ui`, ours, anfs-l2ulj), the anfs
  ui's requests from the span metrics ("Alerts"): requests per second, p50/p95/p99 by route,
  the 5xx rate, a table of the routes over the time range, and Tempo's slow recent traces
  (TraceQL, over the `slow` variable: 500 ms), each opening its trace. Variables: `service`
  (default `anfs-ui`; any service's spans), `route`. A series with no `http.route` shows as
  `(none)`.

- **dashboards**: a project's, any JSON (folders from the directory structure) in
  `GRAFANA_DASHBOARDS_DIR`, the seam for an app. It defaults to
  `$PCM_VOLUMES_HOME/telemetry/dashboards`, which pcm creates empty. To load a project's, set it
  to that project's store as an absolute path in `local.env`, e.g.
  `GRAFANA_DASHBOARDS_DIR=/Users/you/spikes/chorus/storage/telemetry/dashboards`. The directory
  must exist before `pcm up` (pcm only creates dirs under its own volumes); it is in
  `x-pcm.allow_mounts`.

Every dashboard names its datasource by the provisioned uid (`victoriametrics`,
`victorialogs`): no `__inputs`, no datasource variable, no prompt on load.

**Vendored, pinned**: `dashboards/sources.json` holds each upstream file's URL at a commit or tag,
its sha256 and licence. `dashboards/vendor` (a maintainer's, never at provision time) fetches
each, refuses one whose sha256 differs, makes its datasource references the provisioned uid and
writes it. Moving a pin: change `url`, `ref`, `version` and `sha256` together, run it, review
the diff; VictoriaMetrics' and VictoriaLogs' follow `VM_TAG` and `VL_TAG` (`pcm upgrade`
moves those: move the pins with them). grafana.com's Proxmox dashboards (23855 and others) state
no licence: not vendored (anfs-9rxb). Ours is written from the push's names (23855 a reference),
by `proxmox_node`, the resource attribute's label that cim's verify reads (23855 filters a `node`).

**Checking without a browser**: `dashboards/check` asks Grafana's API whether each shipped
dashboard is there (provisioned, in its folder) and runs every panel's queries through
`/api/ds/query`, with the dashboard's variables resolved, a line per panel (`ok`, `empty`,
`FAIL`) and a total per dashboard:

```sh
GRAFANA_PASSWORD=... "$(pcm path telemetry)/dashboards/check" --url http://10.40.0.1:8080 --quiet
```

With `GRAFANA_SOCKET=true` there is no port and no password login (auth.proxy): `--socket` takes
the socket, `--token-file` a file holding a service-account token (a bearer token, read from the
file, never printed). The socket opens to root and to the account's own user namespace, so it
runs under `podman unshare` (or sudo). On a cim site, cim keeps the token
(`kinds/pcm-telemetry`'s README, "Grafana on its socket"):

```sh
podman unshare python3 "$(pcm path telemetry)/dashboards/check" --quiet \
  --socket ~/.local/share/pcm/volumes/telemetry/grafana-run/grafana.sock \
  --token-file ~/.local/state/cim/sites/<site>/secrets/services/telemetry/grafana-token
```

`FAIL` is a query Grafana or a store refused (exit 1); `empty` is no data in the range
(`--since`, default 1h): a source not sending yet, or a name the source does not use (exit 1
with `--strict`). Its tests and the static checks: `bats containers/telemetry/tests </dev/null`.

## Verifying ingest without an app

A synthetic span, straight to the collector (HTTP 200 on accept):

```bash
curl -sS -X POST http://localhost:4318/v1/traces -H 'Content-Type: application/json' \
  -d '{"resourceSpans":[{"scopeSpans":[{"scope":{"name":"demo"},"spans":[
       {"traceId":"0000000000000000043d11c6ffc67d15","spanId":"0123456789abcdef",
        "name":"demo.smoke.test","kind":1,
        "startTimeUnixNano":"1","endTimeUnixNano":"2"}]}]}]}'
pcm exec telemetry -s grafana -- \
  wget -qO- http://tempo:3200/api/traces/0000000000000000043d11c6ffc67d15
```

A synthetic metric, as Proxmox sends it (OTLP/HTTP JSON), read back from VictoriaMetrics:

```bash
now=$(date +%s)000000000
curl -sS -X POST http://localhost:4318/v1/metrics -H 'Content-Type: application/json' \
  -d '{"resourceMetrics":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"smoke"}}]},
       "scopeMetrics":[{"scope":{"name":"demo"},"metrics":[{"name":"smoke_test",
       "gauge":{"dataPoints":[{"asDouble":42,"timeUnixNano":"'"$now"'"}]}}]}]}]}'
sleep 3
curl -gsS 'http://localhost:8428/api/v1/export?match[]=smoke_test'
```

A line with `"service_name":"smoke"` and `"values":[42]` proves the metrics pipeline (no unit,
so the name has no suffix). `/api/v1/export` returns the raw samples; a PromQL query hides the
last 30 s (`-search.latencyOffset`).

A synthetic log, through the collector, read back from VictoriaLogs; and one by syslog:

```bash
curl -sS -X POST http://localhost:4318/v1/logs -H 'Content-Type: application/json' \
  -d '{"resourceLogs":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"smoke"}}]},
       "scopeLogs":[{"scope":{"name":"demo"},"logRecords":[{"timeUnixNano":"'"$(date +%s)000000000"'",
       "severityText":"INFO","body":{"stringValue":"smoke log test"}}]}]}]}'
printf '<14>1 %s smokehost smoke - - - smoke syslog test\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" |
  nc -w1 -u 127.0.0.1 1514
sleep 3
curl -sS http://localhost:9428/select/logsql/query --data-urlencode 'query=smoke _time:5m'
```

Two lines, `"_msg":"smoke log test"` and `"_msg":"smoke syslog test"`, prove the logs pipeline
and the syslog listener.

## Files

| File | Role |
|------|------|
| `compose.yml` | The services: collector, Tempo, VictoriaMetrics, VictoriaLogs, Grafana. |
| `otel-collector-config.yaml` | OTLP in; traces to Tempo (and, as request metrics, to VictoriaMetrics), metrics to VictoriaMetrics (remote write), logs to VictoriaLogs. |
| `tempo.yaml` | Monolithic Tempo 3.0: filesystem storage, `TEMPO_RETENTION`, live-store metrics. |
| `vm-scrape.yml` | VictoriaMetrics' scrape config: its own jobs, `scrape.d/*.yml` added. |
| `scrape-host.{true,false}.yml`, `host-label`, `tests/scrape-host.bats` | This machine's node_exporter, or nothing (`TELEMETRY_SCRAPE_HOST`); its `host` label's default ("This machine"). |
| `grafana-datasource-{tempo,victoriametrics,victorialogs}.yaml` | The datasources, wired on boot. |
| `grafana-dashboards.yaml` | The providers: site (`dashboards/`) and a project's (`GRAFANA_DASHBOARDS_DIR`). |
| `dashboards/` | The shipped dashboards (`site/`, `telemetry/`), `sources.json` (the pins), `vendor`, `check`; `tests/dashboards.bats`. |
| `bind`, `unbind`, `tests/bind.bats` | The endpoints for a dependent; its scrape job. |
| `grafana-start`, `tests/grafana-start.bats` | Grafana's entrypoint: with `GRAFANA_AUTH_PROXY=true`, password login off, CSRF, the whitelist's `self`, the operators ("On the tailnet"); with the socket, its dir 0700 and the sync over it. |
| `grafana-alerting-rules.yaml`, `grafana-alerting-contact.yaml`, `grafana-alerts.{true,false}.yml`, `alert-webhook` | The alert rules, their webhook and policy, on or off (`TELEMETRY_ALERTS`, "Alerts"). |
| `grafana-token`, `mcp-grafana` | bind's `token=read` inside Grafana; Grafana's MCP server for an agent. |
| `grafana-socket.{false,true}.yml`, `tests/grafana-socket.bats` | Grafana's listener, picked by `GRAFANA_SOCKET` (`x-pcm.overrides`): its published port and TCP healthcheck, or the unix socket ("On a unix socket"). |

Config is mounted file by file: ppm stows files as relative symlinks, and a directory mount
would pass those into the container unresolved.

Not yet: TLS and auth on ingest (a site keeps it on the management network), alerts beyond the two request rules (vmalert and
Alertmanager, anfs-9rxb), Ceph's dashboards (ceph-mixin, with Ceph: anfs-7rg7).
