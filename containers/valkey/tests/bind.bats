#!/usr/bin/env bats
# valkey's bind hook prints a host every client accepts: `valkey`, its name on the shared
# network, never the container's name (valkey_valkey_1: underscores are not legal in a host name
# and the JVM's URI parser drops them; anfs-0hny). podman is stubbed: no engine, no valkey.
# Run: bats containers/valkey/tests/bind.bats </dev/null

bats_require_minimum_version 1.5.0

setup() {
  T=$(cd "$BATS_TEST_TMPDIR" && pwd -P)
  mkdir -p "$T/bin"
  cat > "$T/bin/podman" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  ps) echo valkey_valkey_1 ;;
  exec) echo "(integer) 3" ;;
esac
STUB
  chmod +x "$T/bin/podman"
  export PATH="$T/bin:$PATH" VALKEY_DATABASES=16 PCM_DEPENDENT=app PCM_PROJECT=valkey
}

@test "the host has no underscore, and the URL is on it" {
  run --separate-stderr "$BATS_TEST_DIRNAME/../bind"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nHOST=valkey\n'* ]]
  [[ "$output" == "URL=redis://valkey:6379/3"* ]]
  [[ "$output" != *valkey_valkey_1* ]]
}
