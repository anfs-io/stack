#!/usr/bin/env bats
# grafana-start, Grafana's entrypoint: off by default (the image's /run.sh, nothing changed);
# GRAFANA_AUTH_PROXY=true turns password login off, checks CSRF on every request, fills in the
# whitelist's `self` and makes the operators Admins; GF_SERVER_PROTOCOL=socket (GRAFANA_SOCKET)
# makes the socket's dir 0700 and syncs over the socket. curl, hostname and /run.sh are stand-ins.
# Run: bats containers/telemetry/tests/grafana-start.bats </dev/null

bats_require_minimum_version 1.5.0

DEF="$BATS_TEST_DIRNAME/.."

setup() {
  T=$(cd "$BATS_TEST_TMPDIR" && pwd -P)
  mkdir -p "$T/bin"
  export STUB_DIR="$T" ANFS_GRAFANA_RUN="$T/run.sh"
  # /run.sh's stand-in: the environment Grafana would start with
  cat > "$T/run.sh" <<'STUB'
#!/bin/sh
env | grep -E '^(GF_|ANFS_SUB)' | sort > "$STUB_DIR/env"
echo "args: $*" >> "$STUB_DIR/env"
STUB
  cat > "$T/bin/hostname" <<'STUB'
#!/bin/sh
echo 10.89.6.6
STUB
  # Grafana's API: health answers; a login lookup finds "known" (id 7), not the others; creating
  # a user gives id 8. Every call is recorded with its method and URL
  cat > "$T/bin/curl" <<'STUB'
#!/bin/sh
method=GET url="" hdr=""
while [ $# -gt 0 ]; do
  case "$1" in
    -X) method="$2"; shift ;;
    -H) case "$2" in Tailscale-User-Login:*) hdr="$2" ;; esac; shift ;;
    -d|-o) shift ;;
    --unix-socket) echo "$2" > "$STUB_DIR/socket"; shift ;;
    -*) ;;
    *) url="$1" ;;
  esac
  shift
done
echo "$method $url [$hdr]" >> "$STUB_DIR/calls"
case "$method $url" in
  *"/api/health") exit 0 ;;
  *"lookup?loginOrEmail=known") echo '{"id":7,"login":"known"}' ;;
  *"/api/users/lookup"*) exit 22 ;;
  "POST "*"/api/admin/users") echo '{"id":8,"message":"User created"}' ;;
esac
exit 0
STUB
  chmod +x "$T/run.sh" "$T/bin/hostname" "$T/bin/curl"
  export PATH="$T/bin:$PATH"
  unset ANFS_AUTH_PROXY ANFS_OPERATORS GF_SERVER_ROOT_URL GF_SERVER_SERVE_FROM_SUB_PATH \
    GF_AUTH_PROXY_WHITELIST GF_AUTH_PROXY_HEADER_NAME GF_SECURITY_ADMIN_USER \
    GF_SERVER_PROTOCOL GF_SERVER_SOCKET GF_SERVER_SOCKET_MODE
}

proxy_on() {
  export ANFS_AUTH_PROXY=true GF_AUTH_PROXY_HEADER_NAME=Tailscale-User-Login GF_SECURITY_ADMIN_USER=admin
  export GF_SERVER_ROOT_URL=https://mac.tail1.ts.net/grafana/ GF_SERVER_SERVE_FROM_SUB_PATH=true
  export GF_AUTH_PROXY_WHITELIST=127.0.0.1,self
}

# Wait (5s at most) until the background sync has made $1 calls
calls() {
  local i=0
  while [ "$(wc -l < "$T/calls" 2>/dev/null || echo 0)" -lt "$1" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
}

@test "off (the default): the image's entrypoint, its arguments, nothing set and no API call" {
  run --separate-stderr sh "$DEF/grafana-start" --flag
  [ "$status" -eq 0 ]
  ! grep -q '^GF_' "$T/env"
  grep -qx 'args: --flag' "$T/env"
  sleep 0.3
  [ ! -e "$T/calls" ]
}

@test "on: password login off, CSRF always checked and trusting the root URL's host, self filled in" {
  proxy_on
  run --separate-stderr sh "$DEF/grafana-start"
  [ "$status" -eq 0 ]
  grep -qx 'GF_AUTH_BASIC_ENABLED=false' "$T/env"
  grep -qx 'GF_AUTH_DISABLE_LOGIN_FORM=true' "$T/env"
  grep -qx 'GF_SECURITY_CSRF_ALWAYS_CHECK=true' "$T/env"
  grep -qx 'GF_SECURITY_CSRF_TRUSTED_ORIGINS=mac.tail1.ts.net' "$T/env"
  grep -qx 'GF_AUTH_PROXY_WHITELIST=127.0.0.1,10.89.6.6' "$T/env"
  [[ "$stderr" == *"header believed from 127.0.0.1,10.89.6.6"* ]]
}

@test "on, a whitelist without self is left as it is" {
  proxy_on
  export GF_AUTH_PROXY_WHITELIST=127.0.0.1,10.0.0.0/8
  run --separate-stderr sh "$DEF/grafana-start"
  grep -qx 'GF_AUTH_PROXY_WHITELIST=127.0.0.1,10.0.0.0/8' "$T/env"
}

@test "on: each operator made an Admin and server admin, through the header as admin, under the sub path" {
  proxy_on
  export ANFS_OPERATORS="known, new@example.com"
  run --separate-stderr sh "$DEF/grafana-start"
  [ "$status" -eq 0 ]
  calls 8
  run cat "$T/calls"
  [[ "${lines[0]}" == "GET http://127.0.0.1:3000/grafana/api/health"* ]]
  # every API call but the health check is signed in as admin through the proxy header
  [ "$(grep -v /api/health "$T/calls" | grep -c '/api/')" -eq "$(grep -c '\[Tailscale-User-Login: admin\]' "$T/calls")" ]
  grep -q '^PATCH http://127.0.0.1:3000/grafana/api/org/users/7 ' "$T/calls"
  grep -q '^PUT http://127.0.0.1:3000/grafana/api/admin/users/7/permissions ' "$T/calls"
  grep -q '^POST http://127.0.0.1:3000/grafana/api/admin/users ' "$T/calls"
  grep -q '^PATCH http://127.0.0.1:3000/grafana/api/org/users/8 ' "$T/calls"
  grep -q '^PUT http://127.0.0.1:3000/grafana/api/admin/users/8/permissions ' "$T/calls"
}

@test "on, no sub path: the API at the root" {
  proxy_on
  export GF_SERVER_SERVE_FROM_SUB_PATH=false ANFS_OPERATORS=known
  run --separate-stderr sh "$DEF/grafana-start"
  calls 3
  grep -q '^PATCH http://127.0.0.1:3000/api/org/users/7 ' "$T/calls"
}

# GRAFANA_SOCKET=true's environment (grafana-socket.true.yml), the socket's dir in the temp dir
socket_on() {
  mkdir -p "$T/run"
  chmod 0755 "$T/run"
  export GF_SERVER_PROTOCOL=socket GF_SERVER_SOCKET="$T/run/grafana.sock" GF_SERVER_SOCKET_MODE=0600
  export GF_SERVER_SERVE_FROM_SUB_PATH=false GF_AUTH_PROXY_WHITELIST=
}

@test "socket: its dir made 0700 before Grafana starts, the proxy off" {
  socket_on
  run --separate-stderr sh "$DEF/grafana-start"
  [ "$status" -eq 0 ]
  [ "$(ls -ld "$T/run" | cut -c1-10)" = drwx------ ]
  [[ "$stderr" == *"listening on the socket $T/run/grafana.sock (mode 0600)"* ]]
  grep -qx 'GF_SERVER_PROTOCOL=socket' "$T/env"
  sleep 0.3
  [ ! -e "$T/calls" ]
}

@test "socket: a dir it cannot chmod stops it before Grafana" {
  socket_on
  export GF_SERVER_SOCKET="$T/none/grafana.sock"
  run --separate-stderr sh "$DEF/grafana-start"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"could not make $T/none 0700: not starting"* ]]
  [ ! -e "$T/env" ]
}

@test "socket, proxy on: the whitelist stays empty, the operators synced over the socket at the root" {
  proxy_on
  socket_on
  export ANFS_OPERATORS=known
  run --separate-stderr sh "$DEF/grafana-start"
  [ "$status" -eq 0 ]
  grep -qx 'GF_AUTH_PROXY_WHITELIST=' "$T/env"
  [[ "$stderr" != *"header believed from"* ]]
  calls 3
  grep -q '^GET http://localhost/api/health' "$T/calls"
  grep -q '^PATCH http://localhost/api/org/users/7 \[Tailscale-User-Login: admin\]' "$T/calls"
  [ "$(cat "$T/socket")" = "$T/run/grafana.sock" ]
}
