#!/usr/bin/env bats
# chorus notify: the bus's events from every host as OS notifications (remote-agents/03). The
# notifier is CHORUS_NOTIFY_CMD, a stub that logs its title and message; nats is a stub that logs
# its argv (never the password: that is in its environment) and prints the events of
# $BATS_TEST_TMPDIR/batch; launchctl and systemctl log theirs. Never a real bus or service.
# Run: ANFS_TEST_LIB=<core>/packages/anfs/home/.local/lib/anfs bats packages/chorus/tests/notify.bats </dev/null

load helper

setup() {
  chorus_setup
  B="$BATS_TEST_TMPDIR"
  export ANFS_HOST=mini CHORUS_NOTIFY_CMD='printf "%s | %s\n" "$CHORUS_NOTIFY_TITLE" "$CHORUS_NOTIFY_MESSAGE" >> "$NOTES"'
  export NOTES="$B/notes"
  for t in launchctl systemctl; do
    printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\ncase "$1" in print) exit 113 ;; esac\nexit 0\n' "$t" "$B" > "$B/bin/$t"
  done
  cat > "$B/bin/nats" <<STUB
#!/usr/bin/env bash
echo "nats \$* user=\$NATS_USER url=\$NATS_URL pw=\${#NATS_PASSWORD}" >> "$B/calls"
case "\$1 \$2" in
  "consumer info") [[ -f "$B/consumer.json" ]] && cat "$B/consumer.json" || exit 1 ;;
  "consumer add") exit 0 ;;
  "consumer rm") exit 0 ;;
  "consumer next") [[ -f "$B/batch" ]] && cat "$B/batch"; echo "nats: error: no message received: nats: timeout" >&2; exit 1 ;;
esac
STUB
  chmod +x "$B/bin/"*
}

# An event line: <id> <type> <subject> <host or ""> [title]
ev() {
  jq -cn --arg id "$1" --arg t "io.anfs.$2" --arg s "$3" --arg h "$4" --arg title "${5:-}" \
    '{specversion: "1.0", id: $id, source: "anfs://x", type: $t, subject: $s, time: "2026-12-15T10:00:00Z"}
     + (if $h == "" then {} else {host: $h} end) + {data: ({title: $title} | with_entries(select(.value != "")))}'
}

# The bus as core/nats leaves it: a port, the reader's password, link.env
bus() {
  mkdir -p "$HOME/.local/state/nats/users"
  echo 47222 > "$HOME/.local/state/nats/port"
  echo s3cretreaderpw > "$HOME/.local/state/nats/users/reader"
  printf '%b' "$1" > "$HOME/.local/state/nats/link.env"
}

@test "handle: the wanted types, once each, a title and the next command; another type, a host left out, a repeat, a non-event: nothing" {
  {
    ev e1 report.filed r-20261215-1 mbp2 "the build is red"
    ev e2 report.closed r-20261215-1 mbp2
    ev e3 site.failed home/hosts/mini ""
    ev e4 run.started x mbp2
    ev e1 report.filed r-20261215-1 mbp2 "the build is red"
    echo 'not json'
  } > "$B/in"
  run chorus notify handle -v < "$B/in"
  [ "$status" -eq 0 ]
  [ "$output" = $'notified\nnotified\nnotified\nrun.started is not in CHORUS_NOTIFY_EVENTS\ne1 seen before\nnot an event' ]
  [ "$(sed -n 1p "$NOTES")" = "chorus: a report filed on mbp2 | r-20261215-1: the build is red. Next: anfs report show r-20261215-1 --host mbp2" ]
  [ "$(sed -n 2p "$NOTES")" = "chorus: a report closed on mbp2 | r-20261215-1 is closed. Next: anfs report show r-20261215-1 --host mbp2" ]
  # no host: the reading host's (ANFS_HOST)
  [ "$(sed -n 3p "$NOTES")" = "chorus: a site failed on mini | home/hosts/mini failed to apply. Next, on mini: cim status" ]
  [ "$(wc -l < "$NOTES")" -eq 3 ]
}

@test "handle: CHORUS_NOTIFY_EVENTS and CHORUS_NOTIFY_HOSTS are settings; a bad one is 64" {
  file .config/chorus/chorus.local.env 'CHORUS_NOTIFY_EVENTS=report.filed\nCHORUS_NOTIFY_HOSTS=mbp2\n'
  ln -sf "$PKG/home/.config/chorus/chorus.env" "$HOME/.config/chorus/chorus.env"
  { ev a1 report.filed r-1 mbp2 t; ev a2 report.filed r-2 air t; ev a3 report.closed r-1 mbp2; } > "$B/in"
  run chorus notify handle -v < "$B/in"
  [ "$output" = $'notified\nair is not in CHORUS_NOTIFY_HOSTS\nreport.closed is not in CHORUS_NOTIFY_EVENTS' ]
  CHORUS_NOTIFY_HOSTS='Not_A_Host' run chorus notify handle < /dev/null
  [ "$status" -eq 64 ]
  CHORUS_NOTIFY_EVENTS='report' run chorus notify handle < /dev/null
  [ "$status" -eq 64 ]
}

@test "run on a leaf: the consumer made on the hub's domain, filtered by type, as reader (no password on argv); the batch notified" {
  bus 'ANFS_NATS_ROLE=leaf\nANFS_NATS_DOMAIN=mini\nANFS_NATS_HUB_DOMAIN=studio\n'
  ev b1 report.filed r-9 mini "from the leaf" > "$B/batch"
  _NF_ONCE=1 _NF_RETRY=0 run chorus notify run
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"mini (leaf), consumer chorus-notify-mini on ANFS in the domain studio: report.filed report.closed site.failed"* ]]
  grep -q '^nats consumer add ANFS chorus-notify-mini --pull --deliver new --ack explicit --replay instant --description chorus notify on mini --filter anfs.\*.anfs.report.filed --filter anfs.\*.anfs.report.closed --filter anfs.\*.anfs.site.failed --defaults --js-domain studio user=reader url=nats://127.0.0.1:47222 pw=14$' "$B/calls"
  grep -q '^nats consumer next ANFS chorus-notify-mini --count 1 --wait 30s --raw --ack --js-domain studio ' "$B/calls"
  not grep -q s3cretreaderpw "$B/calls"
  grep -q '^chorus: a report filed on mini | r-9: from the leaf' "$NOTES"
}

@test "run on a hub (or alone): its own ANFS; a consumer whose filter is the settings' is kept, another made again" {
  bus 'ANFS_NATS_ROLE=hub\nANFS_NATS_DOMAIN=mini\nANFS_NATS_SOURCES=mbp2\n'
  echo '{"config":{"filter_subjects":["anfs.*.anfs.report.filed","anfs.*.anfs.report.closed","anfs.*.anfs.site.failed"]}}' > "$B/consumer.json"
  _NF_ONCE=1 _NF_RETRY=0 run chorus notify run
  [ "$status" -eq 0 ]
  not grep -q 'consumer add\|consumer rm\|js-domain' "$B/calls"
  echo '{"config":{"filter_subject":"anfs.>"}}' > "$B/consumer.json"
  _NF_ONCE=1 _NF_RETRY=0 run chorus notify run
  grep -q '^nats consumer rm -f ANFS chorus-notify-mini' "$B/calls"
  grep -q '^nats consumer add ANFS chorus-notify-mini' "$B/calls"
  # off: it says so and stops
  CHORUS_NOTIFY=off run chorus notify run
  [ "$status" -eq 0 ] && [[ "$output" == *"CHORUS_NOTIFY=off"* ]]
  # no bus: 69
  rm -r "$HOME/.local/state/nats"
  run chorus notify run
  [ "$status" -eq 69 ]
}

@test "install, status, remove: the user service (launchd), after the bus; off writes nothing" {
  export ANFS_SERVICE_OS=macos CHORUS_TEST_OS=macos
  bus 'ANFS_NATS_ROLE=leaf\nANFS_NATS_DOMAIN=mini\nANFS_NATS_HUB_DOMAIN=studio\n'
  P="$HOME/Library/LaunchAgents/io.anfs.chorus-notify.plist"
  run chorus notify install
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -f "$P" ]
  grep -q "<string>$HOME/.local/bin/chorus</string>" "$P" && grep -q '<string>notify</string>' "$P" && grep -q '<string>run</string>' "$P"
  grep -q "launchctl bootstrap gui/$(id -u) $P" "$B/calls"
  run chorus notify status
  [[ "$output" == *"leaf of studio (its ANFS)"* && "$output" == *"chorus-notify-mini"* && "$output" == *"every host"* && "$output" == *CHORUS_NOTIFY_CMD* ]]
  run chorus notify remove
  [ ! -f "$P" ]
  CHORUS_NOTIFY=off run chorus notify install
  [ ! -f "$P" ] && [[ "$output" == *"nothing written"* ]]
}
