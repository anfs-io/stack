# chorus notify: an OS notification for the events that want the person, from any host on the bus
# (remote-agents/03). Read only by `chorus notify` (bin/chorus sources it).
#
# What: a durable pull consumer, chorus-notify-<host>, on the stream ANFS: this host's own when it
# is alone or the hub (the hub's ANFS gathers every leaf's), the hub's (its JetStream domain,
# ANFS_NATS_HUB_DOMAIN in core/nats's link.env) when it is a leaf. Its filter is the types of
# CHORUS_NOTIFY_EVENTS (a change of the setting makes the consumer again, from new events on). It
# connects as the bus's reader user (core/nats: subscribe anfs.>, its own consumers, no publish),
# the password in the environment of the nats CLI, never on its command line.
#
# Each event is checked again (type, CHORUS_NOTIFY_HOSTS: no host means the hub's own) and once only
# (its id in $CHORUS_STATE_HOME/notify.seen, the last 500), then notified: a title and one line
# naming the next command. The notifier is CHORUS_NOTIFY_CMD when set (sh -c, the text in
# CHORUS_NOTIFY_TITLE and CHORUS_NOTIFY_MESSAGE: never in the command line), else osascript
# (macOS) or notify-send (Linux).
#
# The service: chorus-notify (launchd io.anfs.chorus-notify, systemd chorus-notify.service, after
# anfs-nats.service), core's lib/anfs/service.sh; stack/chorus's post_install writes it when the bus
# (core/nats) is installed and CHORUS_NOTIFY is on.

NF_DEFAULT_EVENTS="report.filed report.closed site.failed"
NF_SEEN_MAX=500

# The service's spec (service.sh)
_nf_spec() {
  declare -gA NF_SVC=(
    [label]=io.anfs.chorus-notify [unit]=chorus-notify.service [by]=stack/chorus
    [desc]="chorus notify, the bus's notifications" [log]="$CHORUS_STATE_HOME/notify.log"
    [after]=anfs-nats.service
  )
}

_nf_service_lib() {
  [[ -f "$ANFS_LIB_DIR/service.sh" ]] || anfs_fail 69 "$ANFS_LIB_DIR/service.sh is missing: install core/anfs again"
  # shellcheck source=/dev/null
  source "$ANFS_LIB_DIR/service.sh"
  _nf_spec
}

# This host's name on the bus (the event's host extension: lib/anfs/events.sh), into REPLY
_nf_host() {
  if ! declare -F anfs_events_host >/dev/null; then
    # shellcheck source=/dev/null
    source "$ANFS_LIB_DIR/events.sh"
  fi
  anfs_events_host
}

# The settings, checked, into NF_ON, NF_EVENTS (short types), NF_HOSTS (empty: all); 64 on a bad one
_nf_settings() {
  local t
  case "${CHORUS_NOTIFY:-on}" in
    on|off) NF_ON="${CHORUS_NOTIFY:-on}" ;;
    *) cli_usage_err "CHORUS_NOTIFY is on or off: ${CHORUS_NOTIFY}" ;;
  esac
  NF_EVENTS=()
  for t in ${CHORUS_NOTIFY_EVENTS-$NF_DEFAULT_EVENTS}; do
    t="${t#io.}"; t="${t#anfs.}"
    [[ "$t" =~ ^[a-z][a-z0-9-]*(\.[a-z][a-z0-9-]*)+$ ]] || cli_usage_err "CHORUS_NOTIFY_EVENTS: '$t' is not an event type (report.filed)"
    [[ " ${NF_EVENTS[*]} " == *" $t "* ]] || NF_EVENTS+=("$t")
  done
  NF_HOSTS=()
  for t in ${CHORUS_NOTIFY_HOSTS:-}; do
    [[ "$t" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || cli_usage_err "CHORUS_NOTIFY_HOSTS: '$t' is not a host's name (a-z, 0-9, -)"
    NF_HOSTS+=("$t")
  done
}

# A type's subject filter on ANFS (the spec, §5): anfs.<scope>.<type without io.>; anfs's own
# types are named short (report.filed: io.anfs.report.filed), another layer's by its namespace
# when it is one (cnfs.partitia.report.filed has three parts)
_nf_filter() {
  local t="$1" n="${1//[^.]/}"
  if [[ ${#n} -ge 2 && " ${ANFS_EVENT_NAMESPACES:-} " == *" ${t%%.*} "* ]]; then REPLY="anfs.*.$t"
  else REPLY="anfs.*.anfs.$t"
  fi
}

# Notify: <title> <message>
_nf_notify() {
  local title="$1" msg="$2"
  if [[ -n "${CHORUS_NOTIFY_CMD:-}" ]]; then
    CHORUS_NOTIFY_TITLE="$title" CHORUS_NOTIFY_MESSAGE="$msg" sh -c "$CHORUS_NOTIFY_CMD" </dev/null >/dev/null 2>&1 ||
      echo "chorus notify: CHORUS_NOTIFY_CMD failed ($?)" >&2
    return 0
  fi
  case "${CHORUS_TEST_OS:-$OSTYPE}" in
    darwin*|macos)
      command -v osascript >/dev/null 2>&1 || return 0
      # the text as arguments of a script, never in its source
      osascript -e 'on run argv' -e 'display notification (item 2 of argv) with title (item 1 of argv)' -e 'end run' \
        "$title" "$msg" >/dev/null 2>&1 || true ;;
    *)
      command -v notify-send >/dev/null 2>&1 || { echo "chorus notify: no notify-send (libnotify): $title: $msg" >&2; return 0; }
      notify-send --app-name=chorus "$title" "$msg" >/dev/null 2>&1 || true ;;
  esac
}

# Seen before (its id in notify.seen)? Else recorded; the file kept to its last NF_SEEN_MAX
_nf_seen() {
  local f="$CHORUS_STATE_HOME/notify.seen" id="$1" n
  mkdir -p -- "$CHORUS_STATE_HOME"
  [[ -f "$f" ]] && grep -qxF -- "$id" "$f" && return 0
  printf '%s\n' "$id" >> "$f"
  n=$(wc -l < "$f")
  if (( n > NF_SEEN_MAX + 100 )); then
    tail -n "$NF_SEEN_MAX" "$f" > "$f.tmp" && mv -f -- "$f.tmp" "$f"
  fi
  return 1
}

# One event (a line of JSON): notified when it is wanted and new. 0 notified, 1 not (why on
# stdout with -v), never an error: a line that is not an event is skipped
_nf_handle() {
  local line="$1" here="$2" id type subject host title t m
  # fields apart by US (a tab is whitespace to read: an empty field would vanish)
  IFS=$'\x1f' read -r id type subject host title < <(
    jq -r 'select(type == "object") | [.id // "", .type // "", .subject // "", .host // "",
      (.data.title // "" | gsub("[\t\n\r\u001f]"; " "))] | map(tostring) | join("\u001f")' <<< "$line" 2>/dev/null) || true
  [[ -n "$id" && -n "$type" ]] || { REPLY="not an event"; return 1; }
  t="${type#io.}"; t="${t#anfs.}"
  [[ -n "$host" ]] || host="$here"
  if [[ " ${NF_EVENTS[*]} " != *" $t "* ]]; then REPLY="$t is not in CHORUS_NOTIFY_EVENTS"; return 1; fi
  if [[ ${#NF_HOSTS[@]} -gt 0 && " ${NF_HOSTS[*]} " != *" $host "* ]]; then REPLY="$host is not in CHORUS_NOTIFY_HOSTS"; return 1; fi
  if _nf_seen "$id"; then REPLY="$id seen before"; return 1; fi
  case "$t" in
    report.filed)
      m="$subject${title:+: $title}"
      _nf_notify "chorus: a report filed on $host" "$m. Next: anfs report show $subject --host $host" ;;
    report.closed)
      _nf_notify "chorus: a report closed on $host" "$subject is closed. Next: anfs report show $subject --host $host" ;;
    site.failed)
      _nf_notify "chorus: a site failed on $host" "$subject failed to apply. Next, on $host: cim status" ;;
    *)
      _nf_notify "chorus: $t on $host" "${subject:-$id}. Next: anfs events ls --type $t" ;;
  esac
  REPLY="notified"
}

# The bus's connection for the nats CLI: NF_ENV (NATS_URL, NATS_USER, NATS_PASSWORD), NF_DOMAIN
# (a leaf's hub, else empty), NF_ROLE; 69 when the bus is not set up here
_nf_bus() {
  local port pw
  anfs_tool_paths nats
  port=$(cat "$NATS_STATE_HOME/port" 2>/dev/null) || anfs_fail 69 "the bus is not set up here (core/nats: anfs install chorus)"
  pw=$(cat "$NATS_STATE_HOME/users/reader" 2>/dev/null) || anfs_fail 69 "the bus has no reader user (core/nats: ppm install core/nats again)"
  NF_ENV=("NATS_URL=nats://127.0.0.1:$port" "NATS_USER=reader" "NATS_PASSWORD=$pw")
  NF_ROLE=alone NF_DOMAIN=""
  if [[ -f "$NATS_STATE_HOME/link.env" ]]; then
    NF_ROLE=$(sed -n 's/^ANFS_NATS_ROLE=//p' "$NATS_STATE_HOME/link.env")
    [[ "$NF_ROLE" != leaf ]] || NF_DOMAIN=$(sed -n 's/^ANFS_NATS_HUB_DOMAIN=//p' "$NATS_STATE_HOME/link.env")
  fi
  NF_NATS=$(command -v nats 2>/dev/null) || NF_NATS=""
  [[ -n "$NF_NATS" ]] || anfs_fail 69 "no nats CLI (core/nats)"
}

# The nats CLI as the reader, on the hub's domain on a leaf
_nf_nats() {
  local dom=()
  [[ -z "$NF_DOMAIN" ]] || dom=(--js-domain "$NF_DOMAIN")
  env "${NF_ENV[@]}" "$NF_NATS" "$@" ${dom[@]+"${dom[@]}"}
}

# The durable consumer, made (or made again when its filter is not the settings')
_nf_consumer() {
  local durable="$1" want have f
  local args=()
  for f in "${NF_EVENTS[@]}"; do _nf_filter "$f"; args+=(--filter "$REPLY"); want+="$REPLY"$'\n'; done
  want=$(sort <<< "$want" | sed '/^$/d' | paste -sd' ' -)
  have=$(_nf_nats consumer info ANFS "$durable" --json 2>/dev/null |
    jq -r '[(.config.filter_subjects // []), ([.config.filter_subject // empty])] | flatten | sort | join(" ")' 2>/dev/null) || have=""
  [[ "$have" != "$want" ]] || return 0
  [[ -z "$have" ]] || _nf_nats consumer rm -f ANFS "$durable" >/dev/null 2>&1 || true
  _nf_nats consumer add ANFS "$durable" --pull --deliver new --ack explicit --replay instant \
    --description "chorus notify on $NF_HOST" "${args[@]}" --defaults >/dev/null
}
