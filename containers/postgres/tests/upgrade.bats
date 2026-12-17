#!/usr/bin/env bats
# postgres's upgrade and upgrade_check hooks (pcm upgrade, anfs-hsf3), against throwaway
# containers: a PostgreSQL 17 cluster made in the test's temp dir (pcm's 17 layout, pgdata/, with
# a database and its tables owned by the superuser, as before roles), upgraded to 18 by the hook
# as pcm runs it, then read by an 18 container mounted as compose mounts the volume. Every
# container is named for the test (pcm-upgrade-<name>-..., pgtest-<name>-...) and removed; pcm's
# own volumes are never touched. Under bash 5 and macOS's bash 3.2 (the hooks run under whatever
# bash is first on PATH). Needs podman and the 17-alpine and 18-alpine images (pulled if missing).
# Run: bats containers/postgres/tests/upgrade.bats </dev/null

DEF="$BATS_TEST_DIRNAME/.."
OLD_IMAGE=docker.io/library/postgres:17-alpine
NEW_IMAGE=docker.io/library/postgres:18-alpine

setup_file() {
  podman info >/dev/null 2>&1 || skip "no podman engine"
  local i
  for i in "$OLD_IMAGE" "$NEW_IMAGE"; do
    podman image exists "$i" || podman pull -q "$i" >/dev/null
  done
}

setup() {
  T=$(cd "$BATS_TEST_TMPDIR" && pwd -P)
  NAME="pgtest$$${BATS_TEST_NUMBER}"
  DATA="$T/vol"
  mkdir -p "$DATA" "$T/backup" "$T/state"
  export POSTGRES_USER=postgres POSTGRES_PASSWORD=pw-test POSTGRES_DB=postgres
  export PCM_SERVICE="$NAME" PCM_PROJECT="$NAME" PCM_STATE_HOME="$T/state"
  export PCM_UPGRADE_DATA="$DATA" PCM_UPGRADE_BACKUP="$T/backup" PCM_UPGRADE_SOURCE=""
  export PCM_UPGRADE_FROM_IMAGE="$OLD_IMAGE" PCM_UPGRADE_TO_IMAGE="$NEW_IMAGE"
  unset PCM_POSTGRES_CONTAINER
}

teardown() {
  local c
  for c in $(podman ps -a --format '{{.Names}}' | grep -E "^(pgtest-|pcm-upgrade-)$NAME" || true); do
    podman rm -f -t 5 "$c" >/dev/null 2>&1 || true
  done
  if [[ "$(uname -s)" == Linux ]]; then podman unshare rm -rf "$T/vol" "$T/moved" 2>/dev/null || true; fi
}

# bash <3|5>: a PATH whose first bash is that one (the hooks' #!/usr/bin/env bash, bind's too)
use_bash() {
  mkdir -p "$T/bin"
  if [[ "$1" == 3 ]]; then
    [[ -x /bin/bash && "$(/bin/bash -c 'echo ${BASH_VERSINFO[0]}')" == 3 ]] || skip "no bash 3.2 here (macOS's /bin/bash)"
    ln -sf /bin/bash "$T/bin/bash"
  else
    local b
    b=$(command -v bash)
    [[ "$("$b" -c 'echo ${BASH_VERSINFO[0]}')" -ge 5 ]] || skip "no bash 5 on PATH"
    ln -sf "$b" "$T/bin/bash"
  fi
  export PATH="$T/bin:$PATH"
}

# psql <container> <db> <sql>: one value
q() { podman exec "$1" psql -U postgres -d "$2" -tAXc "$3"; }

# wait_up <container>: initialised (when it was) and answering
wait_up() {
  local i
  for i in $(seq 1 120); do
    podman exec "$1" psql -U postgres -d postgres -tAXc 'SELECT 1' >/dev/null 2>&1 &&
      ! podman logs "$1" 2>&1 | tail -n 3 | grep -q 'shutting down\|database system is shut down' && return 0
    sleep 1
  done
  podman logs --tail 30 "$1" >&2
  return 1
}

# A PostgreSQL 17 cluster at <dir> (as pcm's 17 kept it: PGDATA <volume>/pgdata), with the
# database shop (two rows) and its table owned by the superuser, as every dependent had before
# roles
seed17() {
  local dir="$1" c="pgtest-$NAME-seed"
  mkdir -p "$dir"
  podman run -d --name "$c" --network none -e POSTGRES_PASSWORD=pw-test \
    -e PGDATA=/var/lib/postgresql/data/pgdata -v "$dir:/var/lib/postgresql/data" "$OLD_IMAGE" >/dev/null
  local i
  for i in $(seq 1 120); do
    podman logs "$c" 2>&1 | grep -q 'init process complete' && break
    sleep 1
  done
  wait_up "$c"
  q "$c" postgres "CREATE DATABASE shop" >/dev/null
  q "$c" shop "CREATE TABLE items (id serial PRIMARY KEY, name text); INSERT INTO items (name) VALUES ('a'), ('b')" >/dev/null
  podman stop -t 30 "$c" >/dev/null
  podman rm -f "$c" >/dev/null
}

# What an 18 container on the volume, mounted as compose mounts it, finds: "<rows> <db owner>
# <table owner>"; and the role logs in with the password bind recorded
check18() {
  local c="pgtest-$NAME-check" pw
  podman run -d --name "$c" --network none -e POSTGRES_PASSWORD=pw-test \
    -v "$DATA:/var/lib/postgresql" "$NEW_IMAGE" >/dev/null
  wait_up "$c"
  pw=$(sed -n 's/^ROLE_PASSWORD_shop=//p' "$T/state/containers/$NAME/state.env")
  [[ -n "$pw" ]]
  podman exec -e PGPASSWORD="$pw" "$c" psql -h 127.0.0.1 -U shop -d shop -tAXc 'SELECT 1' >/dev/null
  echo "$(q "$c" shop 'SELECT count(*) FROM items') $(q "$c" postgres "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = 'shop'") $(q "$c" shop "SELECT tableowner FROM pg_tables WHERE tablename = 'items'")"
  podman rm -f -t 10 "$c" >/dev/null
}

upgrade_in_volume() {
  use_bash "$1"
  seed17 "$DATA/pgdata-seed"
  mv "$DATA/pgdata-seed/pgdata" "$DATA/pgdata"
  rmdir "$DATA/pgdata-seed"

  run "$DEF/upgrade_check" 17-alpine 18-alpine </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"PostgreSQL 17 cluster at $DATA/pgdata"* ]]
  [[ "$output" == *"move the old cluster aside to $DATA/pgdata-17.old"* ]]

  run "$DEF/upgrade" 17-alpine 18-alpine </dev/null
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(cat "$DATA/18/docker/PG_VERSION")" == 18 ]
  [ "$(cat "$DATA/pgdata-17.old/PG_VERSION")" == 17 ]
  [ ! -e "$DATA/pgdata" ]
  [ -s "$T/backup/dumpall-17.sql" ]
  [ ! -e "$T/backup/work" ]
  [ "$(check18)" == "2 shop shop" ]
  [ -z "$(podman ps -a --format '{{.Names}}' | grep "^pcm-upgrade-$NAME" || true)" ]

  # once done, the check refuses: the 18 cluster is there, and no 17 one is in the volume
  run "$DEF/upgrade_check" 17-alpine 18-alpine </dev/null
  [ "$status" -eq 1 ]
}

@test "upgrade 17 -> 18, the cluster in the volume (pcm's pgdata/), bash 5" {
  upgrade_in_volume 5
}

@test "upgrade 17 -> 18, the cluster in the volume (pcm's pgdata/), bash 3.2" {
  upgrade_in_volume 3
}

@test "upgrade 17 -> 18 from a cluster moved aside (PCM_UPGRADE_SOURCE): it is left as it was" {
  use_bash 5
  seed17 "$T/moved"
  export PCM_UPGRADE_SOURCE="$T/moved/pgdata"
  local before
  before=$(cd "$T/moved/pgdata" && find . -type f | sort | wc -l)
  run "$DEF/upgrade_check" 17-alpine 18-alpine </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"leave $T/moved/pgdata as it is"* ]]
  run "$DEF/upgrade" 17-alpine 18-alpine </dev/null
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(check18)" == "2 shop shop" ]
  [ "$(cat "$T/moved/pgdata/PG_VERSION")" == 17 ]
  [ "$(cd "$T/moved/pgdata" && find . -type f | sort | wc -l)" == "$before" ]
  [ ! -e "$T/moved/pgdata/postmaster.pid" ]
}

@test "upgrade: the same major is nothing; no old cluster, or one of another major, is refused" {
  use_bash 5
  run "$DEF/upgrade" 18-alpine 18.7-alpine </dev/null
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$DATA")" ]
  run "$DEF/upgrade_check" 17-alpine 18-alpine </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"no PostgreSQL 17 cluster in $DATA"*"--from"* ]]
  mkdir -p "$DATA/pgdata"; echo 16 > "$DATA/pgdata/PG_VERSION"
  run "$DEF/upgrade" 17-alpine 18-alpine </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"is PostgreSQL 16, not 17"* ]]
}
