#!/usr/bin/env bats
# fnox's daemon cache, as the real fnox (mise's, 1.52) does it (secrets/03-values, section 4): what
# vsm's cache settings (VSM_CACHE_TTL, an account's cache_ttl:) rely on, pinned so a fnox upgrade
# that changes it fails here.
#
# The real fnox under `env -i`: a temp HOME, every XDG_* and FNOX_CONFIG_DIR inside it, the daemon
# on (its sockets in the temp HOME). The provider is fnox's 1password type against a stub `op` that
# logs each call; the real op is never on PATH. Every daemon a test starts is stopped in teardown.
# Run: bats packages/fnox/tests/cache.bats

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  FNOX_SH="$PKG/home/.config/sh/20-tools/fnox.sh"
  FNOX_BIN=$(mise which fnox 2>/dev/null) || FNOX_BIN=$(command -v fnox) || skip "no fnox"
  case $("$FNOX_BIN" --version 2>/dev/null) in
    'fnox 1.'*) ;;
    *) skip "these pin fnox 1.x" ;;
  esac
  # a short path: the daemon's socket path has a length limit
  T=$(mktemp -d "${TMPDIR:-/tmp}/fxc.XXXXXX")
  CFG="$T/config/fnox"
  STATE="$T/state/fnox"
  STUB="$T/bin"
  LOG="$T/calls.log"
  mkdir -p "$CFG" "$STATE/imports.d" "$T/home" "$T/data" "$T/cache" "$T/runtime" "$T/proj" "$STUB"
  printf '[daemon]\nenabled = true\nidle_timeout = "10m"\n' > "$CFG/config.toml"
  printf '[secrets]\nK = { provider = "acct", value = "op://v/k/credential", env = "exec" }\n' > "$CFG/me.toml"
  cat > "$STUB/op" <<'EOF'
#!/bin/sh
echo "op $*" >> "$STUB_LOG"
for a; do case $a in op://*) printf 'op:%s' "$a"; exit 0 ;; esac; done
exit 1
EOF
  chmod +x "$STUB/op"
  : > "$LOG"
  provider ''
  fx bash --norc --noprofile -c '. "$1"' _ "$FNOX_SH"
}

teardown() {
  [ -n "${T-}" ] || return 0
  fx fnox daemon stop >/dev/null 2>&1 || true
  fx fnox --if-missing error daemon stop >/dev/null 2>&1 || true
  rm -rf "$T"
}

# fx [VAR=value...] <command...>: run <command> in the temp HOME
fx() {
  env -i PATH="$STUB:${FNOX_BIN%/*}:/usr/bin:/bin" HOME="$T/home" \
    XDG_CONFIG_HOME="$T/config" XDG_STATE_HOME="$T/state" XDG_DATA_HOME="$T/data" \
    XDG_CACHE_HOME="$T/cache" XDG_RUNTIME_DIR="$T/runtime" TMPDIR="$T/runtime" STUB_LOG="$LOG" \
    FNOX_CONFIG_DIR="$STATE" FNOX_DAEMON_SOCKET_DIR="$STATE/daemon" "$@"
}

# vsm's generated provider, with the lines given (cache_ttl = "...")
provider() {
  printf '[providers.acct]\ntype = "1password"\naccount = "ACC"\n%s' "$1" > "$STATE/imports.d/vsm.toml"
}

# What the wrapper runs (fnox.sh's _fnox_wrap_run)
get() { fx fnox --if-missing error get K >/dev/null; }
calls() { wc -l < "$LOG" | tr -d ' '; }

@test "no lifetime set: a value is fetched once and kept (until the daemon exits)" {
  get; get; get
  [ "$(calls)" = 1 ]
  run fx fnox --if-missing error daemon status --verbose
  [[ "$output" == *"cached_entries: 1"* ]]
  # no timer: IDLE LEFT and MAX LEFT are -
  [[ "$output" =~ K[[:space:]]+default[[:space:]]+get[[:space:]]+[0-9]+s[[:space:]]+-[[:space:]]+- ]]
}

@test "--if-missing (the wrapper's get) talks to another daemon than a plain fnox command" {
  get
  # `fnox daemon status` without the flag sees a daemon with nothing in it
  run fx fnox daemon status
  [[ "$output" != *"cached_entries: 1"* ]]
  run fx fnox --if-missing error daemon status
  [[ "$output" == *"cached_entries: 1"* ]]
}

@test "what fetches again: another directory's config set, a changed config, another FNOX_* variable" {
  get
  printf '[secrets]\nX = { provider = "acct", value = "op://v/x/credential", env = "exec" }\n' > "$T/proj/fnox.toml"
  (cd "$T/proj" && get)
  [ "$(calls)" = 2 ]
  (cd "$T/proj" && get)
  get
  [ "$(calls)" = 2 ]
  fx env FNOX_SHELL=zsh fnox --if-missing error get K >/dev/null
  [ "$(calls)" = 3 ]
  printf '# changed\n' >> "$CFG/me.toml"
  get
  [ "$(calls)" = 4 ]
}

@test "cache_ttl on the provider is sliding; max_cache_ttl is counted from the fetch" {
  provider $'cache_ttl = "3s"\nmax_cache_ttl = "6s"\n'
  get                       # t=0: fetched
  sleep 2; get              # t=2: read, the 3s restart
  sleep 2; get              # t=4: still cached (sliding)
  [ "$(calls)" = 1 ]
  sleep 3; get              # t=7: past max_cache_ttl
  [ "$(calls)" = 2 ]
  sleep 4; get              # 4s unread: past cache_ttl
  [ "$(calls)" = 3 ]
}

@test "a lifetime fnox does not take fails every call through the daemon" {
  local bad
  for bad in 0s 1w 30min; do
    provider "cache_ttl = \"$bad\""$'\n'
    run fx fnox --if-missing error get K
    [ "$status" -ne 0 ] || { echo "took $bad"; return 1; }
    [[ "$output" == *"invalid cache_ttl"* ]]
  done
}

@test "the shipped config: the daemon idles out after 8h, vsm's VSM_CACHE_TTL default, and fnox takes it" {
  local shipped="$PKG/home/.config/fnox/config.toml" vsm_env="$PKG/../vsm/home/.config/vsm/vsm.env" idle ttl
  idle=$(yq -p toml -r '.daemon.idle_timeout' "$shipped")
  [ "$idle" = 8h ]
  # the pair: a value's lifetime (vsm's, on the provider) decides, not the daemon exiting first
  ttl=$(sed -n 's/^#VSM_CACHE_TTL=//p' "$vsm_env")
  [ "$ttl" = "$idle" ]
  [ "$(yq -p toml -r '.daemon.enabled' "$shipped")" = true ]
  # the real fnox, through its daemon, with the shipped config as the person has it
  cp "$shipped" "$CFG/config.toml"
  provider 'cache_ttl = "8h"'
  get; get
  [ "$(calls)" = 1 ]
}
