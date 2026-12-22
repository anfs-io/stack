#!/usr/bin/env bats
# glitchtip's ./secret (the schema's exec() for its @sensitive values), in a temp PCM_STATE_HOME:
# nothing of the machine's pcm is read or written. bind's output keys, from its source.
# Run: bats containers/glitchtip/tests/secret.bats </dev/null

bats_require_minimum_version 1.5.0

DEF="$BATS_TEST_DIRNAME/.."

setup() {
  T=$(cd "$BATS_TEST_TMPDIR" && pwd -P)
  export PCM_STATE_HOME="$T/state"
  STATE="$T/state/containers/glitchtip/state.env"
}

@test "secret: made once, recorded 0600 in state.env, the same on every call" {
  run --separate-stderr "$DEF/secret" GLITCHTIP_SECRET_KEY
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^[0-9a-f]{96}$ ]]
  key="$output"
  [[ "$stderr" != *"$key"* ]]
  [ "$(stat -f %Lp "$STATE" 2>/dev/null || stat -c %a "$STATE")" = 600 ]
  [ "$(stat -f %Lp "${STATE%/*}" 2>/dev/null || stat -c %a "${STATE%/*}")" = 700 ]
  run --separate-stderr "$DEF/secret" GLITCHTIP_SECRET_KEY
  [ "$output" = "$key" ]
  run --separate-stderr "$DEF/secret" GLITCHTIP_ADMIN_PASSWORD
  [[ "$output" =~ ^[0-9a-f]{48}$ ]]
  [ "$(grep -c = "$STATE")" -eq 2 ]
  grep -qx "GLITCHTIP_SECRET_KEY=$key" "$STATE"
}

@test "secret: an unknown name is refused" {
  run "$DEF/secret" PCM_POSTGRES_URL
  [ "$status" -eq 1 ]; [ ! -e "$STATE" ]
}

@test "schema: the secrets come from ./secret, no fixed default" {
  grep -qx "GLITCHTIP_SECRET_KEY=exec('./secret GLITCHTIP_SECRET_KEY')" "$DEF/.env.schema"
  grep -qx "GLITCHTIP_ADMIN_PASSWORD=exec('./secret GLITCHTIP_ADMIN_PASSWORD')" "$DEF/.env.schema"
  ! grep -q '=dev-insecure-change-me$' "$DEF/.env.schema"
}

@test "bind: prints CONTAINER_DSN, on host.containers.internal and the published port" {
  grep -q 'PCM-OUT CONTAINER_DSN=http://{key.public_key_hex}@host.containers.internal:{port}/{project.id}' "$DEF/bind"
}

@test "bind: refuses a token other than read, and a webhook that is not an http(s) URL" {
  export GLITCHTIP_ADMIN_EMAIL=a@b GLITCHTIP_ADMIN_PASSWORD=x GLITCHTIP_PORT=8000
  run "$DEF/bind" project=p token=write
  [ "$status" -eq 1 ]; [[ "$output" == *"token=read"* ]]
  run "$DEF/bind" project=p webhook=file:///etc/passwd
  [ "$status" -eq 1 ]; [[ "$output" == *"http(s) URL"* ]]
}
