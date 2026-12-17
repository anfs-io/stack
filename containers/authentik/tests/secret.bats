#!/usr/bin/env bats
# authentik's ./secret (the schema's exec() for its @sensitive values) and ./upgrade_check, in a
# temp PCM_STATE_HOME: nothing of the machine's pcm is read or written.
# Run: bats containers/authentik/tests/secret.bats </dev/null

bats_require_minimum_version 1.5.0

DEF="$BATS_TEST_DIRNAME/.."

setup() {
  T=$(cd "$BATS_TEST_TMPDIR" && pwd -P)
  export PCM_STATE_HOME="$T/state"
  STATE="$T/state/containers/authentik/state.env"
}

@test "secret: made once, recorded 0600 in state.env, the same on every call" {
  run --separate-stderr "$DEF/secret" AUTHENTIK_SECRET_KEY
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^[0-9a-f]{96}$ ]]
  key="$output"
  [[ "$stderr" != *"$key"* ]]
  [ "$(stat -f %Lp "$STATE" 2>/dev/null || stat -c %a "$STATE")" = 600 ]
  [ "$(stat -f %Lp "${STATE%/*}" 2>/dev/null || stat -c %a "${STATE%/*}")" = 700 ]
  run --separate-stderr "$DEF/secret" AUTHENTIK_SECRET_KEY
  [ "$output" = "$key" ]
  run --separate-stderr "$DEF/secret" AUTHENTIK_BOOTSTRAP_PASSWORD
  [[ "$output" =~ ^[0-9a-f]{48}$ ]]
  [ "$(grep -c = "$STATE")" -eq 2 ]
  grep -qx "AUTHENTIK_SECRET_KEY=$key" "$STATE"
}

@test "secret: an unknown name is refused" {
  run "$DEF/secret" PCM_POSTGRES_PASSWORD
  [ "$status" -eq 1 ]; [ ! -e "$STATE" ]
}

@test "upgrade_check: a patch and the next line pass, a skipped line is refused" {
  run "$DEF/upgrade_check" 2026.11.0 2026.11.1
  [ "$status" -eq 0 ]; [[ "$output" == *"a patch within 2026.11"* ]]
  run "$DEF/upgrade_check" 2026.8.7 2026.11.1
  [ "$status" -eq 0 ]; [[ "$output" == *"releases/2026.11/"* ]]
  run "$DEF/upgrade_check" 2025.12.3 2026.2.0
  [ "$status" -eq 0 ]
  run "$DEF/upgrade_check" 2026.5.3 2026.11.1
  [ "$status" -eq 1 ]; [[ "$output" == *"skips a release line"* ]]
  run "$DEF/upgrade_check" latest 2026.11.1
  [ "$status" -eq 1 ]
}
