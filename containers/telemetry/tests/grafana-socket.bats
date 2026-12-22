#!/usr/bin/env bats
# Grafana on a unix socket (GRAFANA_SOCKET): the two files compose.yml's x-pcm.overrides picks
# between. False (the default) is Grafana's published port and TCP healthcheck, as before; true
# a 0600 socket in grafana-run/, no port. Files only (yq; podman-compose's merge where it is
# installed): no engine, no Grafana.
# Run: bats containers/telemetry/tests/grafana-socket.bats </dev/null

bats_require_minimum_version 1.5.0

DEF="$BATS_TEST_DIRNAME/.."
F="$DEF/grafana-socket.false.yml"
S="$DEF/grafana-socket.true.yml"

default() { sed -n "s/^$1=//p" "$DEF/.env.schema"; }

@test "off by default; true and false are the only values, each with its file, picked by compose.yml" {
  [ "$(default GRAFANA_SOCKET)" = false ]
  grep -B1 '^GRAFANA_SOCKET=' "$DEF/.env.schema" | grep -qF '@type=enum(true, false)'
  [ "$(yq -r '.["x-pcm"].overrides[0]' "$DEF/compose.yml")" = 'grafana-socket.${GRAFANA_SOCKET}.yml' ]
  [ -f "$F" ] && [ -f "$S" ]
}

@test "compose.yml's grafana has no port and no healthcheck of its own: the picked file has them" {
  [ "$(yq -r '.services.grafana | has("ports")' "$DEF/compose.yml")" = false ]
  [ "$(yq -r '.services.grafana | has("healthcheck")' "$DEF/compose.yml")" = false ]
  [ "$(yq -r '.services | keys | join(" ")' "$F")" = grafana ]
  [ "$(yq -r '.services | keys | join(" ")' "$S")" = grafana ]
}

@test "false: the port on TELEMETRY_LISTEN and the TCP healthcheck, as before" {
  [ "$(yq -r '.services.grafana.ports | join(" ")' "$F")" = '${TELEMETRY_LISTEN}:${GRAFANA_PORT}:3000' ]
  [ "$(yq -r '.services.grafana.healthcheck.test[1]' "$F")" = 'wget -qO- http://127.0.0.1:3000/api/health' ]
  [ "$(yq -r '.services.grafana | keys | join(" ")' "$F")" = 'ports healthcheck' ]
}

@test "true: a 0600 socket in grafana-run/ (:U), no port, no sub path, an empty whitelist, health over the socket" {
  [ "$(yq -r '.services.grafana | has("ports")' "$S")" = false ]
  [ "$(yq -r '.services.grafana.environment.GF_SERVER_PROTOCOL' "$S")" = socket ]
  [ "$(yq -r '.services.grafana.environment.GF_SERVER_SOCKET' "$S")" = /run/grafana/grafana.sock ]
  [ "$(yq -r '.services.grafana.environment.GF_SERVER_SOCKET_MODE' "$S")" = 0600 ]
  [ "$(yq -r '.services.grafana.environment.GF_SERVER_SERVE_FROM_SUB_PATH' "$S")" = false ]
  [ "$(yq -r '.services.grafana.environment.GF_AUTH_PROXY_WHITELIST' "$S")" = '' ]
  [ "$(yq -r '.services.grafana.volumes | join(" ")' "$S")" = '${PCM_VOLUMES_HOME}/telemetry/grafana-run:/run/grafana:U' ]
  [[ "$(yq -r '.services.grafana.healthcheck.test[1]' "$S")" == *"--unix-socket /run/grafana/grafana.sock http://localhost/api/health" ]]
}

# podman-compose's merge: grafana's ports in the default, none with true
merged() {
  (cd "$DEF" && env -i PATH="$PATH" HOME="$BATS_TEST_TMPDIR" PCM_VOLUMES_HOME=/vol TELEMETRY_LISTEN=127.0.0.1 \
    GRAFANA_PORT=8080 podman-compose -p telemetry -f compose.yml -f "grafana-socket.$1.yml" config 2>/dev/null)
}

@test "merged (podman-compose): the default publishes 127.0.0.1:8080; true publishes nothing for grafana" {
  command -v podman-compose >/dev/null 2>&1 || skip "podman-compose is not installed"
  run merged false
  [ "$(yq -r '.services.grafana.ports | join(" ")' <<< "$output")" = 127.0.0.1:8080:3000 ]
  run merged true
  [ "$(yq -r '.services.grafana | has("ports")' <<< "$output")" = false ]
  [ "$(yq -r '.services.grafana.environment.GF_SERVER_PROTOCOL' <<< "$output")" = socket ]
}
