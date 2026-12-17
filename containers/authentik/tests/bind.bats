#!/usr/bin/env bats
# authentik's bind hook: its settings (slug, redirects, user=, password=, group=) and the
# blueprint it writes, with podman stubbed (no engine, no authentik): the stub answers the
# hook's `ak shell` checks and records every call, the seed's environment and its stdin.
# Run: bats containers/authentik/tests/bind.bats </dev/null

bats_require_minimum_version 1.5.0

DEF="$BATS_TEST_DIRNAME/.."

setup() {
  T=$(cd "$BATS_TEST_TMPDIR" && pwd -P)
  mkdir -p "$T/bin" "$T/vol"
  export AUTHENTIK_HTTP_PORT=9000 PCM_VOLUMES_HOME="$T/vol" PCM_PROJECT=authentik
  export PCM_DEPENDENT=test PCM_AUTHENTIK_WAIT=0 STUB_DIR="$T"
  unset STUB_NO_WORKER STUB_SEED_ERROR STUB_LINUX AUTHENTIK_BOOTSTRAP_PASSWORD AUTHENTIK_WEB__BASE_URL
  BP="$T/vol/authentik/blueprints/pcm-shop.yaml"
  cat > "$T/bin/podman" <<'STUB'
#!/usr/bin/env bash
# One line per call (the arguments, NUL-free, joined by spaces) in $STUB_DIR/calls
printf '%s ' "$@" >> "$STUB_DIR/calls"; echo >> "$STUB_DIR/calls"
case "$1" in
  ps) [[ -n "${STUB_NO_WORKER:-}" ]] || echo authentik-worker-1; exit 0 ;;
  # Rootless Linux: the blueprints dir is writable only inside the user namespace
  unshare) shift; d="$STUB_DIR/vol/authentik/blueprints"; [[ -d "$d" ]] && chmod u+w "$d"
    rc=0; "$@" || rc=$?; [[ -d "$d" ]] && chmod u-w "$d"; exit $rc ;;
  exec) ;;
  *) exit 0 ;;
esac
shift
env_users="" env_groups="" pw_stdin=""
while [[ "$1" == -* ]]; do
  case "$1" in
    -e) case "$2" in
          PCM_USERS=*) env_users="${2#*=}" ;;
          PCM_GROUPS=*) env_groups="${2#*=}" ;;
          PCM_PASSWORD_STDIN=*) pw_stdin="${2#*=}" ;;
        esac; shift 2 ;;
    *) shift ;;
  esac
done
shift # the container
if [[ "$1 $2" == "ak apply_blueprint" ]]; then echo "$3" >> "$STUB_DIR/applied"; exit 0; fi
code="$4"
case "$code" in
  *PCM_READY*) echo PCM_READY ;;
  *PCM_OK*) echo "$code" >> "$STUB_DIR/checks"; echo PCM_OK ;;
  *PCM_SEEDED*)
    printf '%s' "$env_users" > "$STUB_DIR/seed_users"
    printf '%s' "$env_groups" > "$STUB_DIR/seed_groups"
    printf '%s' "$pw_stdin" > "$STUB_DIR/seed_pw_flag"
    cat > "$STUB_DIR/seed_stdin"
    echo "authentik shell banner"
    if [[ -n "${STUB_SEED_ERROR:-}" ]]; then echo "PCM_ERROR no password: test"
    else echo "PCM_SEEDED users_created=1 users_updated=0 users_unchanged=0 groups_created=0 members_added=0"; fi ;;
esac
STUB
  chmod +x "$T/bin/podman"
  # uname says Linux when STUB_LINUX is set; chown records its arguments (BSD has no --reference)
  printf '#!/usr/bin/env bash\nif [[ -n "${STUB_LINUX:-}" ]]; then echo Linux; else /usr/bin/uname "$@"; fi\n' > "$T/bin/uname"
  printf '#!/usr/bin/env bash\necho "$*" >> "$STUB_DIR/chown"\n' > "$T/bin/chown"
  chmod +x "$T/bin/uname" "$T/bin/chown"
  export PATH="$T/bin:$PATH"
}

bind() { "$DEF/bind" "$@"; }

@test "the header advertises user= as cnfs's _seed_authentik_users greps for it" {
  grep -qE '^#[[:space:]]+user=' "$DEF/bind"
}

@test "a client without user= has no sub_mode, prints its keys and seeds nobody" {
  run bind slug=shop redirect=http://localhost:3000/cb
  [ "$status" -eq 0 ]
  [[ "$output" == *"ISSUER=http://localhost:9000/application/o/shop/"* ]]
  [[ "$output" == *"CLIENT_ID=shop"* ]]
  ! grep -q sub_mode "$BP"
  grep -q 'url: "http://localhost:3000/cb"' "$BP"
  [ "$(cat "$T/applied")" = custom/pcm-shop.yaml ]
  [ ! -e "$T/seed_users" ]
  ! grep -q sub_mode "$T/checks"
}

@test "user= on a client: sub_mode user_email after client_type, users and groups seeded" {
  run bind slug=shop redirect=http://localhost:3000/cb user=a@x.test,b@x.test user=c@localhost \
    group=acme group="Big, Co"
  [ "$status" -eq 0 ]
  grep -A1 '^      client_type: public$' "$BP" | grep -qx '      sub_mode: user_email'
  [ "$(cat "$T/seed_users")" = $'a@x.test\nb@x.test\nc@localhost' ]
  [ "$(cat "$T/seed_groups")" = $'acme\nBig, Co' ]
  [ "$(cat "$T/seed_pw_flag")" = "" ]
  grep -q "sub_mode='user_email'" "$T/checks"
  [[ "$output" == *"CLIENT_ID=shop"* ]]
}

@test "cnfs's call (slug= user=, no redirect) adds sub_mode, keeps the redirects, prints nothing" {
  bind slug=shop redirect=http://localhost:3000/cb 'redirect_regex=http://[a-z]+\.localhost:3000/cb' >/dev/null
  before=$(grep -v sub_mode "$BP")
  run --separate-stderr bind slug=shop user=a@x.test,b@x.test
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  grep -qx '      sub_mode: user_email' "$BP"
  [ "$(grep -v sub_mode "$BP")" = "$before" ]
  [ "$(cat "$T/seed_users")" = $'a@x.test\nb@x.test' ]
  # Again: the file is left as it is
  run --separate-stderr bind slug=shop user=a@x.test,b@x.test
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"wrote blueprint"* ]]
  [ "$(grep -c sub_mode "$BP")" -eq 1 ]
}

@test "sub_mode stays on a client re-bound without user=" {
  bind slug=shop redirect=http://localhost:3000/cb user=a@x.test >/dev/null
  run bind slug=shop redirect=http://localhost:3000/cb
  [ "$status" -eq 0 ]
  grep -qx '      sub_mode: user_email' "$BP"
}

@test "users with no client bound yet: seeded, no blueprint written" {
  run --separate-stderr bind slug=shop user=a@x.test group=acme
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$BP" ]
  [[ "$stderr" == *"no client 'shop' bound yet"* ]]
  [ "$(cat "$T/seed_groups")" = acme ]
}

@test "group= alone seeds the group, no users" {
  run bind slug=shop group=acme
  [ "$status" -eq 0 ]
  [ "$(cat "$T/seed_users")" = "" ]
  [ "$(cat "$T/seed_groups")" = acme ]
  [ ! -e "$BP" ]
}

@test "password= goes on stdin only, never on a command line or in the output" {
  run bind slug=shop user=a@x.test password=s3cret-Value
  [ "$status" -eq 0 ]
  [ "$(cat "$T/seed_stdin")" = s3cret-Value ]
  [ "$(cat "$T/seed_pw_flag")" = 1 ]
  ! grep -q s3cret "$T/calls"
  [[ "$output" != *s3cret* ]]
}

@test "without password= the worker's bootstrap password is used (nothing sent)" {
  run bind slug=shop user=a@x.test
  [ "$status" -eq 0 ]
  [ "$(cat "$T/seed_pw_flag")" = "" ]
  [ "$(cat "$T/seed_stdin")" = "" ]
}

@test "a seed that does not finish fails the bind" {
  STUB_SEED_ERROR=1 run bind slug=shop user=a@x.test
  [ "$status" -eq 1 ]
  [[ "$output" == *"bind: no password: test"* ]]
}

@test "confidential: a 512-bit secret in the provider and printed, the same on every bind" {
  run --separate-stderr bind slug=shop redirect=http://localhost:3000/cb client_type=confidential
  [ "$status" -eq 0 ]
  [[ "$output" == *"CLIENT_TYPE=confidential"* ]]
  secret=$(sed -n 's/^CLIENT_SECRET=//p' <<< "$output")
  [[ "$secret" =~ ^[0-9a-f]{128}$ ]]
  grep -qx "      client_secret: \"$secret\"" "$BP"
  grep -qx '      client_type: confidential' "$BP"
  grep -q "client_type='confidential'" "$T/checks"
  # Compared inside authentik from the environment: never on a command line or in stderr
  ! grep -q "$secret" "$T/calls"
  [[ "$stderr" != *"$secret"* ]]
  run --separate-stderr bind slug=shop redirect=http://localhost:3000/cb client_type=confidential user=a@x.test
  [ "$status" -eq 0 ]
  [ "$(sed -n 's/^CLIENT_SECRET=//p' <<< "$output")" = "$secret" ]
  # cnfs's directory-only call keeps it
  bind slug=shop user=a@x.test >/dev/null
  grep -qx "      client_secret: \"$secret\"" "$BP"
  run bind slug=shop redirect=http://localhost:3000/cb client_type=confidential
  [ "$(sed -n 's/^CLIENT_SECRET=//p' <<< "$output")" = "$secret" ]
}

@test "back to public: no secret printed or kept" {
  bind slug=shop redirect=http://localhost:3000/cb client_type=confidential >/dev/null
  run bind slug=shop redirect=http://localhost:3000/cb
  [ "$status" -eq 0 ]
  [[ "$output" == *"CLIENT_TYPE=public"* && "$output" != *CLIENT_SECRET* ]]
  ! grep -q client_secret "$BP"
}

@test "rootless Linux: the blueprint is read and written only through podman unshare, 0600" {
  mkdir -p "$T/vol/authentik/blueprints"
  chmod 555 "$T/vol/authentik/blueprints"   # a subuid's directory: the host user can't write
  export STUB_LINUX=1
  run --separate-stderr bind slug=shop redirect=http://localhost:3000/cb client_type=confidential
  [ "$status" -eq 0 ]
  secret=$(sed -n 's/^CLIENT_SECRET=//p' <<< "$output")
  [[ "$secret" =~ ^[0-9a-f]{128}$ ]]
  [ "$(stat -f %Lp "$BP" 2>/dev/null || stat -c %a "$BP")" = 600 ]
  grep -q -- "--reference=$T/vol/authentik/blueprints" "$T/chown"
  grep -q '^unshare sh -c' "$T/calls"
  # Again: read back through the namespace, the same secret, the file left as it is
  run --separate-stderr bind slug=shop redirect=http://localhost:3000/cb client_type=confidential
  [ "$status" -eq 0 ]
  [ "$(sed -n 's/^CLIENT_SECRET=//p' <<< "$output")" = "$secret" ]
  [[ "$stderr" == *"blueprint pcm-shop.yaml unchanged"* ]]
  # cnfs's directory-only call adds sub_mode the same way
  run bind slug=shop user=a@x.test
  [ "$status" -eq 0 ]
  grep -qx '      sub_mode: user_email' "$BP"
  # unbind writes its removal blueprint and deletes it through the namespace too
  printf '#!/usr/bin/env bash\nprintf "%%s " "$@" >> "$STUB_DIR/calls"; echo >> "$STUB_DIR/calls"\ncase "$1" in ps) echo w ;; unshare) shift; d="$STUB_DIR/vol/authentik/blueprints"; chmod u+w "$d"; "$@"; rc=$?; chmod u-w "$d"; exit $rc ;; exec) [[ "$*" == *PCM_GONE* ]] && echo PCM_GONE ;; esac; exit 0\n' > "$T/bin/podman"
  run "$DEF/unbind" slug=shop
  [ "$status" -eq 0 ]
  [ ! -e "$BP" ]
  chmod 755 "$T/vol/authentik/blueprints"
}

@test "ISSUER: the Base URL's without host=, host='s with it" {
  run --separate-stderr env AUTHENTIK_WEB__BASE_URL=http://10.40.0.1:9000/ "$DEF/bind" slug=shop redirect=http://10.40.0.1:3000/cb
  [ "$status" -eq 0 ]
  [[ "$output" == *"ISSUER=http://10.40.0.1:9000/application/o/shop/"* ]]
  run --separate-stderr env AUTHENTIK_WEB__BASE_URL=https://id.example.test "$DEF/bind" slug=shop redirect=https://app.example.test/cb host=172.31.16.185
  [[ "$output" == *"ISSUER=http://172.31.16.185:9000/application/o/shop/"* ]]
  run --separate-stderr bind slug=shop redirect=http://localhost:3000/cb
  [[ "$output" == *"ISSUER=http://localhost:9000/application/o/shop/"* ]]
}

@test "unbind keeps the seeded users and says so" {
  printf '#!/usr/bin/env bash\ncase "$1" in ps) echo w ;; exec) [[ "$*" == *PCM_GONE* ]] && echo PCM_GONE ;; esac; exit 0\n' > "$T/bin/podman"
  run --separate-stderr "$DEF/unbind" slug=shop user=ada@x.test,bo@x.test group=acme
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"user ada@x.test kept"* && "$stderr" == *"user bo@x.test kept"* ]]
  run --separate-stderr "$DEF/unbind" slug=shop
  [[ "$stderr" == *"users and groups bind seeded, if any, kept"* ]]
}

@test "settings are checked" {
  run bind slug=shop redirect=http://localhost:3000/cb client_type=secret
  [ "$status" -eq 1 ]; [[ "$output" == *"invalid client_type 'secret'"* ]]
  run bind slug=shop user=a@x.test client_type=confidential
  [ "$status" -eq 1 ]; [[ "$output" == *"client_type=confidential needs redirect="* ]]
  run bind slug=shop
  [ "$status" -eq 1 ]; [[ "$output" == *"or user=/group= alone"* ]]
  run bind slug=shop user=not-an-email
  [ "$status" -eq 1 ]; [[ "$output" == *"invalid user 'not-an-email'"* ]]
  run bind slug=shop 'user=a@x.test b@x.test'
  [ "$status" -eq 1 ]
  run bind slug=shop group=
  [ "$status" -eq 1 ]; [[ "$output" == *"group= needs a name"* ]]
  run bind slug=shop user=a@x.test $'group=a\nb'
  [ "$status" -eq 1 ]
  run bind slug=shop redirect=http://localhost:3000/cb password=pw
  [ "$status" -eq 1 ]; [[ "$output" == *"password= needs user="* ]]
  run bind user=a@x.test
  [ "$status" -eq 1 ]; [[ "$output" == *"slug '' is required"* ]]
  run bind slug=shop user=a@x.test secret=hush
  [ "$status" -eq 1 ]; [[ "$output" == *"unknown setting 'secret'"* && "$output" != *hush* ]]
  [ ! -e "$T/calls" ]
}

@test "no worker running: fails before writing anything" {
  STUB_NO_WORKER=1 run bind slug=shop user=a@x.test
  [ "$status" -eq 1 ]; [[ "$output" == *"worker container is not running"* ]]
  [ ! -e "$T/seed_users" ]
}

@test "under macOS's bash 3.2 (empty arrays under set -u)" {
  [[ -x /bin/bash && "$(/bin/bash -c 'echo ${BASH_VERSINFO[0]}')" == 3 ]] || skip "no bash 3.2 here"
  run /bin/bash "$DEF/bind" slug=shop user=a@x.test
  [ "$status" -eq 0 ]
  run /bin/bash "$DEF/bind" slug=shop 'redirect_regex=http://[a-z]+\.localhost:3000/cb' user=a@x.test group=acme
  [ "$status" -eq 0 ]
  grep -qx '      sub_mode: user_email' "$BP"
  run /bin/bash "$DEF/bind" slug=shop redirect=http://localhost:3000/cb client_type=confidential
  [ "$status" -eq 0 ]; [[ "$output" =~ CLIENT_SECRET=[0-9a-f]{128} ]]
}

@test "unbind takes bind's seeding keys (a depends_on map with user: is removable)" {
  printf '#!/usr/bin/env bash\ncase "$1" in ps) echo w ;; exec) [[ "$*" == *PCM_GONE* ]] && echo PCM_GONE ;; esac; exit 0\n' > "$T/bin/podman"
  run "$DEF/unbind" slug=shop user=a@x.test password=pw group=acme
  [ "$status" -eq 0 ]
}
