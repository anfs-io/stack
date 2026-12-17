#!/usr/bin/env bats
# openbao-pcm, what the containers run, with bao stubbed (no engine, no OpenBao): the state made
# once and 0600, a refusal to make a new seal key for data that has one, the listener's
# certificate from the PKI's answer, a snapshot and the newest kept; never a value printed.
# The real thing, end to end, is README.md's "Checks" (up, restart, snapshot, drill).
# Run: bats containers/openbao/tests </dev/null

bats_require_minimum_version 1.5.0

DEF="$BATS_TEST_DIRNAME/.."

setup() {
  T=$(cd "$BATS_TEST_TMPDIR" && pwd -P)
  export OPENBAO_PCM_ROOT="$T/root" STUB_DIR="$T"
  mkdir -p "$T/bin" "$T/root/openbao/state/tls" "$T/root/openbao/snapshots" "$T/root/openbao/raft"
  # bao: records its arguments, and whether BAO_TOKEN was the state's token (never its value)
  cat > "$T/bin/bao" <<'STUB'
#!/bin/sh
echo "$*" >> "$STUB_DIR/calls"
for f in root-token snapshot-token; do
  [ -n "${BAO_TOKEN:-}" ] && [ "$BAO_TOKEN" = "$(cat "$OPENBAO_PCM_ROOT/openbao/state/$f" 2>/dev/null)" ] && echo "token $f" >> "$STUB_DIR/calls"
done
case "$1 $2" in
  "write -format=json")
    cat <<'JSON'
{
  "request_id": "x",
  "data": {
    "certificate": "-----BEGIN CERTIFICATE-----\nMIIBcert\n-----END CERTIFICATE-----",
    "expiration": 1900000000,
    "issuing_ca": "-----BEGIN CERTIFICATE-----\nMIIBca\n-----END CERTIFICATE-----",
    "private_key": "-----BEGIN EC PRIVATE KEY-----\nMHckey\n-----END EC PRIVATE KEY-----",
    "private_key_type": "ec",
    "serial_number": "01"
  }
}
JSON
    ;;
  "operator raft") echo snap > "$5" ;;
esac
STUB
  chmod +x "$T/bin/bao"
  export PATH="$T/bin:$PATH"
}

# Run shell code using openbao-pcm's functions (sourced), in sh
pcm_fn() {
  OPENBAO_PCM_SOURCED=1 sh -c '. "$1"; eval "$2"' sh "$DEF/openbao-pcm" "$*"
}

mode() {
  python3 -c 'import os, sys; print(format(os.stat(sys.argv[1]).st_mode & 0o777, "o"))' "$1"
}

@test "a secret is made once: 64 hex digits, 0600, kept on the next start, never printed" {
  run pcm_fn 'umask 077; make_secret "$STATE/seal.key"'
  [ "$status" -eq 0 ]
  key="$T/root/openbao/state/seal.key"
  [[ "$(cat "$key")" =~ ^[0-9a-f]{64}$ ]]
  [ "$(mode "$key")" = 600 ]
  [[ "$output" != *"$(cat "$key")"* ]]
  before=$(cat "$key")
  run pcm_fn make_secret "$key"
  [ "$(cat "$key")" = "$before" ]
}

@test "data without its seal key: refused, no new key made" {
  echo data > "$T/root/openbao/raft/raft.db"
  run pcm_fn server
  [ "$status" -eq 1 ]
  [[ "$output" == *"holds data but"*"seal.key is missing"* ]]
  [ ! -e "$T/root/openbao/state/seal.key" ]
  [ ! -e "$T/calls" ]
}

@test "the listener's names: localhost, 127.0.0.1 and OPENBAO_TLS_SANS" {
  run pcm_fn tls_sans
  [ "$output" = "localhost,127.0.0.1" ]
  OPENBAO_TLS_SANS="10.40.0.1, node2" run pcm_fn tls_sans
  [ "$output" = "localhost,127.0.0.1,10.40.0.1,node2" ]
}

@test "the certificate: issued from the PKI as pcm-root, names and addresses apart, the files 0600 (the CA 0644); due when missing, renamed or near its end" {
  echo roottoken > "$T/root/openbao/state/root-token"
  run pcm_fn cert_due
  [ "$status" -eq 0 ]
  OPENBAO_TLS_SANS=10.40.0.1,node2 run pcm_fn 'umask 077; issue_cert'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'write -format=json pki/issue/listener common_name=openbao alt_names=localhost,node2 ip_sans=127.0.0.1,10.40.0.1 ttl=8760h' "$T/calls"
  grep -qx 'token root-token' "$T/calls"
  tls="$T/root/openbao/state/tls"
  [ "$(cat "$tls/server.pem")" = $'-----BEGIN CERTIFICATE-----\nMIIBcert\n-----END CERTIFICATE-----' ]
  [ "$(cat "$tls/server-key.pem")" = $'-----BEGIN EC PRIVATE KEY-----\nMHckey\n-----END EC PRIVATE KEY-----' ]
  [ "$(cat "$tls/ca.pem")" = $'-----BEGIN CERTIFICATE-----\nMIIBca\n-----END CERTIFICATE-----' ]
  [ "$(mode "$tls/server-key.pem")" = 600 ] && [ "$(mode "$tls/ca.pem")" = 644 ]
  [ "$(cat "$tls/expires")" = 1900000000 ] && [ "$(cat "$tls/sans")" = localhost,127.0.0.1,10.40.0.1,node2 ]
  [[ "$output" != *MHckey* && "$output" != *roottoken* ]]
  OPENBAO_TLS_SANS=10.40.0.1,node2 run pcm_fn cert_due
  [ "$status" -eq 1 ]
  OPENBAO_TLS_SANS=10.40.0.1 run pcm_fn cert_due
  [ "$status" -eq 0 ]
  echo $(( $(date +%s) + 86400 )) > "$tls/expires"
  OPENBAO_TLS_SANS=10.40.0.1,node2 run pcm_fn cert_due
  [ "$status" -eq 0 ]
}

@test "an answer without a certificate: nothing replaced" {
  echo roottoken > "$T/root/openbao/state/root-token"
  printf '#!/bin/sh\necho "{}"\n' > "$T/bin/bao"
  echo old > "$T/root/openbao/state/tls/server.pem"
  run pcm_fn issue_cert
  [ "$status" -ne 0 ]
  [ "$(cat "$T/root/openbao/state/tls/server.pem")" = old ]
  [ -z "$(ls "$T/root/openbao/state/tls" | grep part)" ]
}

@test "a snapshot: as the sidecar's token, renamed when whole; the newest OPENBAO_SNAPSHOT_KEEP kept" {
  echo snaptoken > "$T/root/openbao/state/snapshot-token"
  for d in 20261201T000000Z 20261202T000000Z 20261203T000000Z; do echo old > "$T/root/openbao/snapshots/openbao-$d.snap"; done
  OPENBAO_SNAPSHOT_KEEP=2 run pcm_fn snapshot
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q '^operator raft snapshot save .*/openbao-[0-9TZ]*\.snap\.part$' "$T/calls"
  grep -qx 'token snapshot-token' "$T/calls"
  [ "$(ls "$T/root/openbao/snapshots" | wc -l | tr -d ' ')" = 2 ]
  [ -e "$T/root/openbao/snapshots/openbao-20261203T000000Z.snap" ]
  ls "$T/root/openbao/snapshots" | grep -v 2026120 | grep -q '^openbao-.*\.snap$'
  [[ "$output" != *snaptoken* ]]
}

@test "a snapshot without its token, or nowhere to write: refused" {
  run pcm_fn snapshot
  [ "$status" -eq 1 ]
  [[ "$output" == *"snapshot-token is missing"* ]]
  echo snaptoken > "$T/root/openbao/state/snapshot-token"
  rmdir "$T/root/openbao/snapshots"
  run pcm_fn snapshot
  [ "$status" -eq 1 ]
  [[ "$output" == *"is not a writable directory (OPENBAO_SNAPSHOT_DIR)"* ]]
}
