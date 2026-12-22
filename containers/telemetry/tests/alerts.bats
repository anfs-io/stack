#!/usr/bin/env bats
# The alerts (README.md, "Alerts"): the override pick, the webhook's default, the rule files.
# Run: bats containers/telemetry/tests </dev/null

DEF="$BATS_TEST_DIRNAME/.."

setup() {
  T=$(cd "$BATS_TEST_TMPDIR" && pwd -P)
  mkdir -p "$T/bin"
  export PATH="$T/bin:/usr/bin:/bin:$(dirname "$(command -v yq)")"
  unset TELEMETRY_ALERT_WEBHOOK
}

@test "compose.yml picks grafana-alerts.<TELEMETRY_ALERTS>.yml; both exist; the true one mounts the rules" {
  [ "$(yq -r '.["x-pcm"].overrides[1]' "$DEF/compose.yml")" = 'grafana-alerts.${TELEMETRY_ALERTS}.yml' ]
  [ -f "$DEF/grafana-alerts.false.yml" ]
  yq -r '.services.grafana.volumes[]' "$DEF/grafana-alerts.true.yml" | grep -q 'grafana-alerting-rules.yaml:/etc/grafana/provisioning/alerting/'
  [ "$(yq -r '.groups[0].rules | map(.uid) | join(",")' "$DEF/grafana-alerting-rules.yaml")" = "anfs-slow-route,anfs-server-error" ]
  [ "$(yq -r '.policies[0].receiver' "$DEF/grafana-alerting-contact.yaml")" = anfs ]
}

@test "alert-webhook: no anfsd, or its receiver off: no URL, alerts off, exit 0" {
  run "$DEF/alert-webhook" url
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run "$DEF/alert-webhook" enabled
  [ "$output" = false ]
  printf '#!/bin/sh\nexit 1\n' > "$T/bin/anfsd"; chmod +x "$T/bin/anfsd"
  run "$DEF/alert-webhook" enabled
  [ "$status" -eq 0 ] && [ "$output" = false ]
}

@test "alert-webhook: anfsd's grafana address for a container; a set TELEMETRY_ALERT_WEBHOOK wins" {
  printf '#!/bin/sh\necho "http://$5:4319/hooks/$3/tok"\n' > "$T/bin/anfsd"; chmod +x "$T/bin/anfsd"
  run "$DEF/alert-webhook" url
  [ "$output" = "http://host.containers.internal:4319/hooks/grafana/tok" ]
  run "$DEF/alert-webhook" enabled
  [ "$output" = true ]
  TELEMETRY_ALERT_WEBHOOK=http://elsewhere/x run "$DEF/alert-webhook" url
  [ "$output" = http://elsewhere/x ]
}
