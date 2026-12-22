#!/usr/bin/env bats
# telemetry's bind and unbind hooks: the endpoints they print and the scrape job they write,
# with podman stubbed (no engine, no containers).
# Run: bats containers/telemetry/tests </dev/null

bats_require_minimum_version 1.5.0

DEF="$BATS_TEST_DIRNAME/.."

setup() {
  T=$(cd "$BATS_TEST_TMPDIR" && pwd -P)
  mkdir -p "$T/bin" "$T/vol"
  export OTLP_HTTP_PORT=4318 OTLP_GRPC_PORT=4317 VM_HTTP_PORT=8428 VL_HTTP_PORT=9428 SYSLOG_PORT=1514
  export PCM_VOLUMES_HOME="$T/vol" PCM_PROJECT=telemetry PCM_DEPENDENT=shop STUB_DIR="$T"
  unset STUB_NONE STUB_NETS PCM_SHARED_NETWORK
  JOB="$T/vol/telemetry/scrape.d/pcm-shop.yml"
  cat > "$T/bin/podman" <<'STUB'
#!/usr/bin/env bash
printf '%s ' "$@" >> "$STUB_DIR/calls"; echo >> "$STUB_DIR/calls"
case "$1" in
  ps)
    [[ -n "${STUB_NONE:-}" ]] && exit 0
    for a in "$@"; do
      case "$a" in label=com.docker.compose.service=*) echo "telemetry_${a#*service=}_1" ;; esac
    done ;;
  inspect) echo "${STUB_NETS-dev-net telemetry_default}" ;;
esac
STUB
  chmod +x "$T/bin/podman"
  export PATH="$T/bin:$PATH"
}

key() { printf '%s\n' "$output" | sed -n "s/^$1=//p"; }

@test "the default: the containers' names and their own ports" {
  run --separate-stderr "$DEF/bind"
  [ "$status" -eq 0 ]
  [ "$(key OTLP_HTTP)" = http://telemetry_otel-collector_1:4318 ]
  [ "$(key OTLP_GRPC)" = telemetry_otel-collector_1:4317 ]
  [ "$(key OTLP_TRACES)" = http://telemetry_otel-collector_1:4318/v1/traces ]
  [ "$(key OTLP_METRICS)" = http://telemetry_otel-collector_1:4318/v1/metrics ]
  [ "$(key PROMETHEUS_REMOTE_WRITE)" = http://telemetry_victoriametrics_1:8428/api/v1/write ]
  [ "$(key OTLP_LOGS)" = http://telemetry_otel-collector_1:4318/v1/logs ]
  [ "$(key SYSLOG)" = telemetry_victorialogs_1:1514 ]
  [ "$(key JOURNALD)" = http://telemetry_victorialogs_1:9428/insert/journald ]
  [ -z "$stderr" ]
  [ ! -e "$T/vol/telemetry/scrape.d" ]
}

@test "stdout holds KEY=VALUE lines and nothing else" {
  run --separate-stderr "$DEF/bind" host=localhost
  [ "$status" -eq 0 ]
  ! printf '%s\n' "$output" | grep -qvE '^[A-Z_]+=[^[:space:]]+$'
}

@test "host= uses the published ports and never asks podman" {
  export OTLP_HTTP_PORT=14318 VM_HTTP_PORT=18428 VL_HTTP_PORT=19428 SYSLOG_PORT=11514
  run --separate-stderr "$DEF/bind" host=10.40.0.1
  [ "$status" -eq 0 ]
  [ "$(key OTLP_HTTP)" = http://10.40.0.1:14318 ]
  [ "$(key OTLP_GRPC)" = 10.40.0.1:4317 ]
  [ "$(key PROMETHEUS_REMOTE_WRITE)" = http://10.40.0.1:18428/api/v1/write ]
  [ "$(key SYSLOG)" = 10.40.0.1:11514 ]
  [ "$(key JOURNALD)" = http://10.40.0.1:19428/insert/journald ]
  [ ! -e "$T/calls" ]
}

@test "not on the shared network: a warning on stderr, the keys still printed" {
  export STUB_NETS=telemetry_default
  run --separate-stderr "$DEF/bind"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"PCM_ATTACHED_SERVICES"* ]]
  [ -n "$(key OTLP_HTTP)" ]
}

@test "containers not running: exit 1" {
  export STUB_NONE=1
  run --separate-stderr "$DEF/bind"
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"not running"* ]]
  [ -z "$output" ]
}

@test "unknown and invalid settings are refused" {
  run "$DEF/bind" database=x
  [ "$status" -eq 1 ]
  run "$DEF/bind" host=http://x
  [ "$status" -eq 1 ]
  run "$DEF/bind" scrape=no-port
  [ "$status" -eq 1 ]
  run "$DEF/bind" scrape=a:1 metrics_path=metrics
  [ "$status" -eq 1 ]
  run "$DEF/bind" scrape=a:1 interval=1h
  [ "$status" -eq 1 ]
  run "$DEF/bind" interval=30s
  [ "$status" -eq 1 ]
  [ ! -e "$JOB" ]
}

@test "scrape= writes the dependent's job, idempotently; unbind removes it" {
  run --separate-stderr "$DEF/bind" host=localhost scrape=shop-web-1:9394,shop-worker-1:9394 metrics_path=/prom interval=15s
  [ "$status" -eq 0 ]
  grep -qx -- '- job_name: pcm-shop' "$JOB"
  grep -qx '  metrics_path: /prom' "$JOB"
  grep -qx '  scrape_interval: 15s' "$JOB"
  grep -qx '        - "shop-worker-1:9394"' "$JOB"
  before=$(cat "$JOB")
  run --separate-stderr "$DEF/bind" host=localhost scrape=shop-web-1:9394,shop-worker-1:9394 metrics_path=/prom interval=15s
  [[ "$stderr" == *unchanged* ]]
  [ "$(cat "$JOB")" = "$before" ]
  [ -z "$(find "$T/vol/telemetry/scrape.d" -name '.*')" ]
  run --separate-stderr "$DEF/unbind" scrape=shop-web-1:9394
  [ "$status" -eq 0 ]
  [ ! -e "$JOB" ]
  [ -z "$output" ]
  run --separate-stderr "$DEF/unbind"
  [ "$status" -eq 0 ]
}

@test "the job file parses as a list of scrape configs" {
  command -v yq >/dev/null || skip "no yq"
  "$DEF/bind" host=localhost scrape=a:1 >/dev/null 2>&1
  [ "$(yq eval '.[0].static_configs[0].targets[0]' "$JOB")" = a:1 ]
}

@test "token=: only read; read with Grafana on a socket is refused" {
  run "$DEF/bind" host=localhost token=write
  [ "$status" -eq 1 ]
  [[ "$output" == *"token= is read"* ]]
  GRAFANA_PORT=8080 GRAFANA_SOCKET=true run "$DEF/bind" host=localhost token=read
  [ "$status" -eq 1 ]
  [[ "$output" == *"on a socket"* ]]
}

@test "token=read: a token kept and still taken is given again with Grafana's URL" {
  mkdir -p "$T/state/containers/telemetry"
  printf 'kept-token' > "$T/state/containers/telemetry/grafana-shop.token"
  cat > "$T/bin/podman" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  ps) echo telemetry_grafana_1 ;;
  exec) cat >/dev/null; echo "SUB=/grafana"; echo "TOKEN=$KEPT" ;;
esac
STUB
  PCM_STATE_HOME="$T/state" GRAFANA_PORT=8080 run --separate-stderr "$DEF/bind" host=localhost token=read
  [ "$status" -eq 0 ]
  [[ "$output" == *"GRAFANA_URL=http://localhost:8080/grafana"* ]]
  [[ "$output" == *"GRAFANA_TOKEN=kept-token"* ]]
}
