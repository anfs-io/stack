#!/usr/bin/env bats
# This machine's node_exporter in its own telemetry (TELEMETRY_SCRAPE_HOST): the two files
# compose.yml picks between, the schema's defaults (off; the target, the label) and host-label.
# Files only: no engine, no VictoriaMetrics.
# Run: bats containers/telemetry/tests/scrape-host.bats </dev/null

bats_require_minimum_version 1.5.0

DEF="$BATS_TEST_DIRNAME/.."

setup() { unset ANFS_HOST; }

default() { sed -n "s/^$1=//p" "$DEF/.env.schema"; }

@test "off by default; true and false are the only values, each with its file" {
  [ "$(default TELEMETRY_SCRAPE_HOST)" = false ]
  grep -B1 '^TELEMETRY_SCRAPE_HOST=' "$DEF/.env.schema" | grep -qF '@type=enum(true, false)'
  [ "$(yq -o=json -I=0 '.' "$DEF/scrape-host.false.yml")" = '[]' ]
  [ "$(yq -r 'length' "$DEF/scrape-host.true.yml")" = 1 ]
}

@test "compose mounts the file the setting names where vm-scrape.yml reads it, and passes its placeholders" {
  [ "$(yq -r '.services.victoriametrics.volumes[] | select(test("scrape-host"))' "$DEF/compose.yml")" = \
    './scrape-host.${TELEMETRY_SCRAPE_HOST}.yml:/etc/victoriametrics/scrape-host.yml:ro' ]
  yq -e '.scrape_config_files[] | select(. == "/etc/victoriametrics/scrape-host.yml")' "$DEF/vm-scrape.yml" >/dev/null
  [ "$(yq -r '.services.victoriametrics.environment.TELEMETRY_HOST_TARGET' "$DEF/compose.yml")" = '${TELEMETRY_HOST_TARGET}' ]
  [ "$(yq -r '.services.victoriametrics.environment.TELEMETRY_HOST_LABEL' "$DEF/compose.yml")" = '${TELEMETRY_HOST_LABEL}' ]
}

@test "the job: host-node, the host's loopback on node_exporter's port, labelled host" {
  [ "$(yq -r '.[0].job_name' "$DEF/scrape-host.true.yml")" = host-node ]
  [ "$(yq -r '.[0].static_configs[0].targets[0]' "$DEF/scrape-host.true.yml")" = '%{TELEMETRY_HOST_TARGET}' ]
  [ "$(yq -r '.[0].static_configs[0].labels.host' "$DEF/scrape-host.true.yml")" = '%{TELEMETRY_HOST_LABEL}' ]
  [ "$(default TELEMETRY_HOST_TARGET)" = host.containers.internal:9100 ]
  [ "$(default TELEMETRY_HOST_LABEL)" = "exec('./host-label')" ]
}

@test "host-label: ANFS_HOST when set, else the short host name; lower-cased, one word" {
  run env ANFS_HOST=Mac.Studio.local "$DEF/host-label"
  [ "$status" -eq 0 ]
  [ "$output" = mac ]
  run env ANFS_HOST='My_Mac 2' "$DEF/host-label"
  [ "$output" = my-mac-2 ]
  run "$DEF/host-label"
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]]
}
