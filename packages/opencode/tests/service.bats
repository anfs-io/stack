#!/usr/bin/env bats
# sh/10-lib/opencode.sh: opencode's background service is started under fnox's wrapper, so it has
# the keys (secrets/03-values, section 5). Each case runs a script under bash 5.2+ and `zsh -f`
# that sources this package's opencode.sh, then stack/fnox's fnox.sh (as the rc's bands do), with:
#   - a stub `fnox` serving ANTHROPIC_API_KEY from a file (no secret store);
#   - a stub `opencode` whose `service start|restart` runs a stand-in service (a sleep) and records
#     the key it was started with, writes service.json ({"pid":N}) as opencode does, and whose
#     other commands record the key the CLI got.
# Every stand-in service is killed in teardown. The person's opencode and its service are never run.
# Run: bats packages/opencode/tests </dev/null

# not <command> [args...]: succeeds when the command fails (a bare `! cmd` only counts last)
not() { ! "$@"; }

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  STACK="$(cd "$PKG/../.." && pwd)"
  OC_SH="$PKG/home/.config/sh/10-lib/opencode.sh"
  FNOX_SH="$STACK/packages/fnox/home/.config/sh/20-tools/fnox.sh"
  T="$BATS_TEST_TMPDIR/t"
  STUB="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$STUB" "$T/config/fnox" "$T/state/fnox" "$T/home" "$T/data" "$T/cache"
  echo '[daemon]' > "$T/config/fnox/config.toml"
  echo 'opencode ANTHROPIC_API_KEY' > "$T/state/fnox/wraps"
  export OC_LOG="$BATS_TEST_TMPDIR/oc.log" FNOX_VALUES="$BATS_TEST_TMPDIR/values"
  export OC_JSON="$T/state/opencode/service.json"
  echo 'ANTHROPIC_API_KEY=k1' > "$FNOX_VALUES"
  : > "$OC_LOG"
  cat > "$STUB/fnox" <<'EOF'
#!/bin/sh
while :; do case $1 in --if-missing) shift 2 ;; --no-color) shift ;; *) break ;; esac; done
case $1 in
  get) line=$(grep "^$2=" "$FNOX_VALUES" 2>/dev/null) || exit 1; printf '%s\n' "${line#*=}" ;;
  list) echo " Key  Type"; [ ! -s "$FNOX_VALUES" ] || echo " ANTHROPIC_API_KEY  provider (personal)" ;;
  *) exit 1 ;;
esac
EOF
  cat > "$STUB/opencode" <<'EOF'
#!/bin/sh
pid() { sed -n 's/.*"pid":\([0-9]*\).*/\1/p' "$OC_JSON" 2>/dev/null; }
up() { p=$(pid); [ -n "$p" ] && kill -0 "$p" 2>/dev/null; }
start() {
  echo "service $1 key=${ANTHROPIC_API_KEY-unset}" >> "$OC_LOG"
  sleep 300 </dev/null >/dev/null 2>&1 3>&- &
  mkdir -p "${OC_JSON%/*}"
  printf '{"id":"x","url":"http://127.0.0.1:1","pid":%s,"password":"p"}\n' "$!" > "$OC_JSON"
}
case "$1 $2" in
  "service status") if up; then echo http://127.0.0.1:1; else echo stopped; fi ;;
  "service start") up || start start ;;
  "service restart") ! up || kill "$(pid)"; start restart ;;
  "service stop") ! up || kill "$(pid)"; rm -f "$OC_JSON"; echo "service stop" >> "$OC_LOG" ;;
  *) echo "cli $* key=${ANTHROPIC_API_KEY-unset}" >> "$OC_LOG" ;;
esac
EOF
  chmod +x "$STUB/fnox" "$STUB/opencode"
  BASH5=bash
  [ -x "${HOMEBREW_PREFIX:-/nonexistent}/bin/bash" ] && BASH5="$HOMEBREW_PREFIX/bin/bash"
  "$BASH5" -c '[ "${BASH_VERSINFO[0]}${BASH_VERSINFO[1]}" -ge 52 ]' || skip "$BASH5 is older than 5.2"
}

teardown() {
  local p
  p=$(sed -n 's/.*"pid":\([0-9]*\).*/\1/p' "$OC_JSON" 2>/dev/null) || true
  [ -z "$p" ] || kill "$p" 2>/dev/null || true
}

# sh <bash|zsh> <commands>: run them after the rc's two files, in the temp HOME
in_shell() {
  local sh=$1
  shift
  local pre
  pre=$(printf 'export HOME=%q XDG_CONFIG_HOME=%q XDG_STATE_HOME=%q XDG_DATA_HOME=%q XDG_CACHE_HOME=%q PATH=%q\n. %q\n. %q\n' \
    "$T/home" "$T/config" "$T/state" "$T/data" "$T/cache" "$STUB:/usr/bin:/bin" "$OC_SH" "$FNOX_SH")
  if [ "$sh" = bash ]; then
    "$BASH5" --norc --noprofile -c "$pre"$'\n'"$*"
  else
    zsh -f -c "$pre"$'\n'"$*"
  fi
}

# A service started elsewhere: no key in its environment, no record
foreign_service() { env -u ANTHROPIC_API_KEY "$STUB/opencode" service start; }

marker() { cat "$T/state/opencode/fnox-service.pid" 2>/dev/null; }
svc_pid() { sed -n 's/.*"pid":\([0-9]*\).*/\1/p' "$OC_JSON" 2>/dev/null || true; }
reset() { teardown; rm -rf "$T/state/opencode"; : > "$OC_LOG"; }

@test "not running: the wrapped CLI starts the service with the key, and records it" {
  local sh
  for sh in bash zsh; do
    reset
    run in_shell "$sh" 'opencode models'
    [ "$status" -eq 0 ]
    [ "$(cat "$OC_LOG")" = "service start key=k1
cli models key=k1" ]
    [ "$(marker)" = "$(svc_pid)" ]
    # the next run uses it as it is
    run in_shell "$sh" 'opencode run hi'
    [ "$(tail -n 1 "$OC_LOG")" = "cli run hi key=k1" ]
    [ "$(grep -c '^service' "$OC_LOG")" = 1 ]
  done
}

@test "started elsewhere: restarted under the wrapper, said once; then left alone" {
  local sh old
  for sh in bash zsh; do
    reset
    foreign_service
    old=$(svc_pid)
    run in_shell "$sh" 'opencode; opencode models'
    [ "$status" -eq 0 ]
    [ "$(grep -c 'not started here' <<< "$output")" = 1 ]
    [[ "$output" == *"pid $old"*"restarting it under fnox"*"interrupted"* ]]
    [ "$(cat "$OC_LOG")" = "service start key=unset
service restart key=k1
cli  key=k1
cli models key=k1" ]
    [ "$(svc_pid)" != "$old" ]
    [ "$(marker)" = "$(svc_pid)" ]
    not kill -0 "$old" 2>/dev/null
  done
}

@test "started elsewhere after the wrapper's (the desktop app, a reboot): restarted again" {
  in_shell bash 'opencode models'
  env -u ANTHROPIC_API_KEY "$STUB/opencode" service restart
  : > "$OC_LOG"
  run in_shell zsh 'opencode models'
  [ "$(cat "$OC_LOG")" = "service restart key=k1
cli models key=k1" ]
}

@test "service restart through the wrapper records it; service stop drops the record; start of a running one does not record it" {
  local sh
  for sh in bash zsh; do
    reset
    run in_shell "$sh" 'opencode service restart'
    [ "$(cat "$OC_LOG")" = "service restart key=k1" ]
    [ "$(marker)" = "$(svc_pid)" ]
    run in_shell "$sh" 'opencode service stop'
    [ -z "$(marker)" ]
    reset
    foreign_service
    run in_shell "$sh" 'opencode service start'
    [ -z "$(marker)" ]
    [ "$(cat "$OC_LOG")" = "service start key=unset" ]
  done
}

@test "runs that do not use the service start nothing: --standalone, --server, help, version, serve, auth" {
  local sh
  for sh in bash zsh; do
    reset
    run in_shell "$sh" 'opencode --standalone; opencode run --server http://x hi; opencode --help; opencode -v; opencode serve --port 1; opencode auth list'
    not grep -q '^service' "$OC_LOG"
    [ "$(grep -c '^cli .* key=k1$' "$OC_LOG")" = 6 ]
  done
}

@test "no key resolved (none declared, or 1Password locked): command opencode, nothing started or recorded" {
  : > "$FNOX_VALUES"
  run in_shell bash 'opencode models'
  [ "$(cat "$OC_LOG")" = "cli models key=unset" ]
  [ -z "$(marker)" ]
  # without fnox on PATH either
  echo 'ANTHROPIC_API_KEY=k1' > "$FNOX_VALUES"
  rm "$STUB/fnox"
  : > "$OC_LOG"
  run in_shell zsh 'opencode models'
  [ "$(cat "$OC_LOG")" = "cli models key=unset" ]
  [ ! -e "$OC_JSON" ]
}

@test "unwrapped: command opencode and a plain call of the function start nothing" {
  run in_shell bash 'command opencode models; unset -f opencode; . "'"$OC_SH"'"; opencode models'
  [ "$(cat "$OC_LOG")" = "cli models key=unset
cli models key=unset" ]
}

@test "the order: fnox's wrapper chains to this function (it is defined in a band before fnox.sh)" {
  run in_shell bash 'typeset -f opencode | head -3; typeset -f _fnox_next_opencode'
  [[ "$output" == *"_fnox_wrap_run opencode OPENCODE ANTHROPIC_API_KEY --"* ]]
  [[ "$output" == *"_fnox_wrapping"* ]]
  [[ "$OC_SH" == */sh/10-lib/* && "$FNOX_SH" == */sh/20-tools/* ]]
}
