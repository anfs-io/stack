#!/usr/bin/env bats
# postgres's bind hook prints a host every client accepts: `postgres`, its name on the shared
# network, never the container's name (postgres_postgres_1: underscores are not legal in a host
# name and strict URL parsers drop them; anfs-0hny). podman is stubbed: no engine, no postgres.
# Run: bats containers/postgres/tests/bind.bats </dev/null

bats_require_minimum_version 1.5.0

setup() {
  T=$(cd "$BATS_TEST_TMPDIR" && pwd -P)
  mkdir -p "$T/bin" "$T/state"
  cat > "$T/bin/podman" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  ps) echo postgres_postgres_1 ;;
  exec) cat >/dev/null 2>&1 </dev/stdin || true; echo 1 ;;
esac
exit 0
STUB
  chmod +x "$T/bin/podman"
  export PATH="$T/bin:$PATH" POSTGRES_PASSWORD=x POSTGRES_USER=postgres POSTGRES_DB=postgres
  export PCM_STATE_HOME="$T/state" PCM_DEPENDENT=app PCM_PROJECT=postgres
}

@test "the host has no underscore, and the URL is on it" {
  run --separate-stderr "$BATS_TEST_DIRNAME/../bind" database=app
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nHOST=postgres\n'* ]]
  [[ "$output" == "URL=postgres://app:"*"@postgres:5432/app"* ]]
  [[ "$output" != *postgres_postgres_1* ]]
}
