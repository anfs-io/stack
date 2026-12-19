# node-exporter

Prometheus node_exporter for this Mac: brew's `node_exporter`, run as a launchd agent of yours
(`io.anfs.node-exporter`, lib/anfs/service.sh) listening on `127.0.0.1:9100` alone. The local
telemetry scrapes it when you turn that on (stack/containers/telemetry, README "This machine").

```bash
ppm install stack/node-exporter
curl -s http://127.0.0.1:9100/metrics | head
# then, for telemetry: TELEMETRY_SCRAPE_HOST=true in ~/.config/pcm/containers/telemetry/local.env
pcm up telemetry
```

## What it puts where

- brew's `node_exporter` (package.yml), run from its link on PATH, so `ppm upgrade` brings a new
  one; `ppm install -r stack/node-exporter` (or `launchctl kickstart -k
  gui/$UID/io.anfs.node-exporter`) restarts it on it.
- `~/Library/LaunchAgents/io.anfs.node-exporter.plist`, written and loaded by the install,
  unloaded and removed by `ppm remove stack/node-exporter`.
- `~/.local/state/node-exporter/node-exporter.log`: its output (kept by a remove).

macOS only: a Linux host's node_exporter is cim's hosts layer (Debian's
prometheus-node-exporter on the host's target address), which this package leaves alone.
