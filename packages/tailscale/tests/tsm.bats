#!/usr/bin/env bats
# tsm — offline tests. Nothing here touches a tailnet, 1Password or the network:
# `tailscale` and `fnox` are stubs on PATH, and every run is sandboxed to a temp HOME.
#
#   bats packages/tailscale/tests/tsm.bats

unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TSM="$PKG/home/.local/bin/tsm"

  export TMP="$BATS_TEST_TMPDIR"
  # anfs's libraries: ANFS_TEST_LIB's (stack's convention: a core checkout's distro/lib/anfs), else the
  # installed ones, linked into a temp HOME
  local lib="${ANFS_TEST_LIB:-${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}}"
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" ]] || skip "anfs's libraries are not installed at $lib"
  mkdir -p "$TMP/home/.local/lib"
  ln -s "$(cd "$lib" && pwd -P)" "$TMP/home/.local/lib/anfs"
  export ANFS_LIB="$(cd -P "$TMP/home/.local/lib/anfs" && pwd)"
  export HOME=$(cd "$TMP/home" && pwd -P)
  export XDG_CONFIG_HOME="$TMP/config"
  export XDG_CACHE_HOME="$TMP/cache"
  unset TSM_CONFIG_HOME TSM_DATA_HOME TSM_STATE_HOME TSM_CACHE_HOME TSM_TAILSCALE_HOME TSM_CONFIG TSM_CACHE
  unset TSM_AUTHKEY_MODE TSM_AUTOJOIN TSM_IN_FNOX
  export TSM_LIB="$PKG/home/.local/lib/tsm"
  export ANFS_LOG=off   # no log file from tests (lib/anfs/log.sh)
  mkdir -p "$XDG_CONFIG_HOME/tailscale" "$TMP/bin"

  export PATH="$TMP/bin:$PATH"
  export TAILSCALE_BIN="$TMP/bin/tailscale"
  export TS_AUTHKEY="tskey-client-TESTSECRET"

  stub_tailscale NeedsLogin
  write_config
}

# A stub that records its argv so tests can assert on what tsm actually ran.
stub_tailscale() {
  local state="${1:-NeedsLogin}"
  cat > "$TMP/bin/tailscale" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$TMP/argv.log"
case "\$1 \$2" in "status --json") echo '{"BackendState":"$state"}'; exit 0 ;; esac
case "\$1" in
  version) echo "1.80.0"; exit 0 ;;
  status)  if [ "$state" = NeedsLogin ]; then echo "Logged out."; exit 1; else echo "100.1.2.3 box"; exit 0; fi ;;
  debug)   exit 1 ;;
  up)      [ "\$2" = --help ] && { echo "--auth-key string   value, or file: path"; exit 0; }; exit 0 ;;
  set)     exit 0 ;;
esac
exit 0
EOF
  chmod +x "$TMP/bin/tailscale"
}

write_config() {
  cat > "$XDG_CONFIG_HOME/tailscale/config.yml" <<EOF
hostname: ${1:-testbox}
tags: [${2-tag:server}]
ssh: true
accept_dns: true
accept_routes: ${3:-false}
exit_node: "${4:-}"
EOF
}

ack() { "$TSM" join --yes </dev/null >/dev/null 2>&1 || true; }

# A path as the text shows it: ~ for $HOME (lib/anfs/detail.sh)
disp() { case "$1" in "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;; *) printf '%s' "$1" ;; esac; }

# --- flag translation ------------------------------------------------------

@test "show: Name: first, the commands, the ownership; --json the flags as lists" {
  run "$TSM" show
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Name: testbox" ]
  [ "${lines[1]}" = "Config: $(disp "$XDG_CONFIG_HOME")/tailscale/config.yml" ]
  [[ "${lines[2]}" == "Join: tailscale up --auth-key=<TS_AUTHKEY> "*"--hostname=testbox"* ]]
  [[ "${lines[3]}" == "Set: tailscale set "* ]]
  [[ "${lines[4]}" == "Ownership: tagged (tag:server: owned by the tailnet, key expiry disabled)" ]]
  run "$TSM" show --json
  [ "$(yq -p json -r '.hostname' <<< "$output")" = testbox ]
  [ "$(yq -p json -r '.ownership' <<< "$output")" = tagged ]
  [ "$(yq -p json -r '.tags | join(",")' <<< "$output")" = "tag:server" ]
  [ "$(yq -p json -r '.join_flags[] | select(. == "--hostname=testbox")' <<< "$output")" = "--hostname=testbox" ]
  [ "$(yq -p json -r '.set_flags[] | select(test("advertise-tags"))' <<< "$output")" = "" ]
}


@test "config keys become tailscale flags" {
  run "$TSM" show
  [ "$status" -eq 0 ]
  [[ "$output" == *"--hostname=testbox"* ]]
  [[ "$output" == *"--advertise-tags=tag:server"* ]]
  [[ "$output" == *"--ssh=true"* ]]
}

@test "booleans are emitted explicitly, since tailscale up does not persist flags" {
  run "$TSM" show
  [[ "$output" == *"--accept-routes=false"* ]]
}

@test "tags are join-only and never reach tailscale set" {
  run "$TSM" show
  local setline; setline="$(echo "$output" | grep '^Set:')"
  [[ "$setline" != *"advertise-tags"* ]]
}

@test "an unset key is not passed at all" {
  printf 'hostname: bare\n' > "$XDG_CONFIG_HOME/tailscale/config.yml"
  run "$TSM" show
  [[ "$output" != *"--ssh"* ]]
  [[ "$output" != *"--accept-routes"* ]]
}

@test "a misspelled key is reported rather than silently ignored" {
  printf 'hostname: x\naccept-routes: true\n' > "$XDG_CONFIG_HOME/tailscale/config.yml"
  run "$TSM" show
  [[ "$output" == *"unknown key(s)"* ]]
  [[ "$output" == *"accept-routes"* ]]
}

# --- the credential --------------------------------------------------------

@test "the key never appears in argv when the CLI accepts file:" {
  ack
  rm -f "$TMP/argv.log"
  run "$TSM" join --yes
  [ "$status" -eq 0 ]
  run grep -c TESTSECRET "$TMP/argv.log"
  [ "$output" = "0" ]
}

@test "an OAuth secret with no tags is refused, because it can only tag" {
  write_config testbox "" false
  run "$TSM" join --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"only create a tagged node"* ]]
}

@test "a plain auth key warns about the 90-day cap" {
  export TS_AUTHKEY="tskey-auth-SOMETHING"
  ack
  run "$TSM" join --yes
  [[ "$output" == *"90 days"* ]]
}

@test "an unrecognised credential is rejected" {
  export TS_AUTHKEY="hunter2"
  ack
  run "$TSM" join --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"not a Tailscale key"* ]]
}

# --- the key handoff, access denied and the mask (r-20261219-1) ------------

# A tailscale whose `up` is STUB_UP: ok, denied (tailscaled's checkprefs refusal and its hint,
# which quotes the command line), fail, or echo (prints the key it was given, on stdout and
# stderr); `up --help` names file: unless STUB_HELP=nofile; `debug prefs` has STUB_OPERATOR as
# OperatorUser. sudo is a stub that records and fails: no test reaches a real one.
stub_up() {
  cat > "$TMP/bin/tailscale" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$TMP/argv.log"
case "\$1 \$2" in
  "status --json") echo '{"BackendState":"NeedsLogin"}'; exit 0 ;;
  "debug prefs")   echo "{\"OperatorUser\":\"\${STUB_OPERATOR:-}\"}"; exit 0 ;;
  "up --help")     [ "\${STUB_HELP:-file}" = file ] && echo "--auth-key string   value, or file: path" || echo "--auth-key string"; exit 0 ;;
esac
case "\$1" in
  version) echo "1.80.0"; exit 0 ;;
  status)  echo "Logged out."; exit 1 ;;
  up)
    k="\${2#--auth-key=}"
    [ "\$k" = file:/dev/fd/3 ] && k="\$(cat /dev/fd/3)"
    case "\${STUB_UP:-ok}" in
      denied) echo "Access denied: checkprefs access denied" >&2
              echo "Use 'sudo tailscale \$*'." >&2; exit 1 ;;
      fail)   echo "backend error: invalid key" >&2; exit 1 ;;
      echo)   echo "got \$k"; echo "err \$k" >&2; exit 0 ;;
    esac
    exit 0 ;;
esac
exit 0
EOF
  chmod +x "$TMP/bin/tailscale"
  printf '#!/bin/sh\necho "sudo $*" >> "%s/argv.log"\nexit 1\n' "$TMP" > "$TMP/bin/sudo"
  chmod +x "$TMP/bin/sudo"
}

@test "access denied: stops with the operator fix, never retries with the key in argv" {
  stub_up
  ack
  rm -f "$TMP/argv.log"
  STUB_UP=denied run "$TSM" join --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"neither root nor tailscale's operator"* ]]
  [[ "$output" == *"sudo tailscale set --operator=$(id -un)"* ]]
  [[ "$output" != *TESTSECRET* ]]
  [[ "$output" != *"falling back"* ]]
  [ "$(grep -c '^up --auth-key' "$TMP/argv.log")" = 1 ]
  grep -q '^up --auth-key=file:/dev/fd/3' "$TMP/argv.log"
  run grep -c TESTSECRET "$TMP/argv.log"
  [ "$output" = 0 ]
}

@test "access denied with the key in argv: tailscale's hint is relayed with the key masked" {
  stub_up
  ack
  STUB_UP=denied STUB_HELP=nofile run "$TSM" join --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"--auth-key=<TS_AUTHKEY>"* ]]
  [[ "$output" != *TESTSECRET* ]]
  [[ "$output" == *"sudo tailscale set --operator="* ]]
}

@test "a CLI without file: gets the key in argv (decided once, from its help)" {
  stub_up
  ack
  rm -f "$TMP/argv.log"
  STUB_HELP=nofile run "$TSM" join --yes
  [ "$status" -eq 0 ]
  grep -q '^up --auth-key=tskey-client-TESTSECRET ' "$TMP/argv.log"
  [ "$(grep -c '^up --auth-key' "$TMP/argv.log")" = 1 ]
  [[ "$output" != *TESTSECRET* ]]
}

@test "any other failure of the file: handoff is not retried in argv" {
  stub_up
  ack
  rm -f "$TMP/argv.log"
  STUB_UP=fail run "$TSM" join --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"does not retry"* ]]
  [ "$(grep -c '^up --auth-key' "$TMP/argv.log")" = 1 ]
  run grep -c TESTSECRET "$TMP/argv.log"
  [ "$output" = 0 ]
}

@test "the key is masked in what tailscale prints, stdout and stderr, in both handoffs" {
  stub_up
  ack
  STUB_UP=echo run "$TSM" join --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"got <TS_AUTHKEY>"* && "$output" == *"err <TS_AUTHKEY>"* ]]
  [[ "$output" != *TESTSECRET* ]]
  STUB_UP=echo run "$TSM" join --yes 2>/dev/null
  [[ "$output" == *"got <TS_AUTHKEY>"* ]]
  STUB_UP=echo STUB_HELP=nofile run "$TSM" join --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"got <TS_AUTHKEY>"* && "$output" == *"err <TS_AUTHKEY>"* ]]
  [[ "$output" != *TESTSECRET* ]]
}

@test "linux, not root, no operator: join, prereqs and info say so up front" {
  stub_up
  export TSM_PLATFORM=linux
  ack
  rm -f "$TMP/argv.log"
  run "$TSM" join --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"neither root nor tailscale's operator"* ]]
  [[ "$output" == *"sudo tailscale set --operator=$(id -un)"* ]]
  [[ "$output" == *"operator: $(id -un)"* ]]
  [[ "$output" != *TESTSECRET* ]]
  run grep -c -e '^up --auth-key' -e '^sudo' "$TMP/argv.log"
  [ "$output" = 0 ]
  run "$TSM" prereqs
  [[ "$output" == *"tsm join will be refused"* ]]
  run "$TSM" info --json
  [ "$(yq -p json -r '.operator' <<< "$output")" = none ]
  run "$TSM" info
  [[ "$output" == *"Operator: none"* ]]
}

@test "linux, the daemon's operator: join goes ahead with no sudo, the key over the fd" {
  stub_up
  export TSM_PLATFORM=linux STUB_OPERATOR="$(id -un)"
  ack
  rm -f "$TMP/argv.log"
  run "$TSM" join --yes
  [ "$status" -eq 0 ]
  grep -q '^up --auth-key=file:/dev/fd/3' "$TMP/argv.log"
  run grep -c '^sudo' "$TMP/argv.log"
  [ "$output" = 0 ]
  run "$TSM" info --json
  [ "$(yq -p json -r '.operator' <<< "$output")" = operator ]
}

# --- the prerequisite gate -------------------------------------------------

@test "the first join is blocked until the prerequisites are acknowledged" {
  run "$TSM" join </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"prerequisites"* ]]
}

@test "no tty means fail with guidance, never block on a prompt" {
  # macOS has no timeout(1); coreutils installs it as gtimeout. Without either, the
  # assertion still holds — tsm checks [[ -t 0 ]] before any read, so it cannot hang —
  # the wrapper just turns a regression into a failure instead of a stuck suite.
  local t=""
  command -v timeout  >/dev/null && t=timeout
  [ -n "$t" ] || { command -v gtimeout >/dev/null && t=gtimeout; }

  if [ -n "$t" ]; then
    run "$t" 10 "$TSM" join </dev/null
    [ "$status" -ne 124 ]    # 124 means it blocked on read
  else
    run "$TSM" join </dev/null
  fi
  [ "$status" -eq 1 ]
  [[ "$output" == *"no terminal to ask on"* ]]
}

@test "--yes writes the ack and a second run does not ask" {
  ack
  [ -f "$XDG_CACHE_HOME/tsm/prereqs-ack" ]
  run "$TSM" join
  [ "$status" -eq 0 ]
  [[ "$output" != *"prerequisites"* ]]
}

@test "--dry-run writes no ack, because it promises to touch nothing" {
  run "$TSM" join --yes --dry-run
  [ ! -f "$XDG_CACHE_HOME/tsm/prereqs-ack" ]
}

@test "changing tailnet re-asks, but an ordinary config edit does not" {
  ack
  write_config renamed tag:server      # same tags, new hostname
  run "$TSM" join </dev/null
  [ "$status" -eq 0 ]

  write_config renamed tag:other       # different tailnet identity
  run "$TSM" join </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"prerequisites"* ]]
}

# --- not cutting off the branch you are sitting on -------------------------

@test "accept_routes over ssh is refused by default" {
  ack
  write_config testbox tag:server true
  SSH_CONNECTION="10.0.0.5 1 172.31.16.26 22" run "$TSM" join --dry-run
  [ "$status" -ne 0 ]
  [[ "$output" == *"refusing"* ]]
}

@test "exit_node over ssh is refused by default" {
  ack
  write_config testbox tag:server false "100.9.9.9"
  SSH_CONNECTION="10.0.0.5 1 172.31.16.26 22" run "$TSM" join --dry-run
  [ "$status" -ne 0 ]
  [[ "$output" == *"refusing"* ]]
}

@test "--yes overrides the guard but says so" {
  ack
  write_config testbox tag:server true
  SSH_CONNECTION="10.0.0.5 1 172.31.16.26 22" run "$TSM" join --yes --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"console access"* ]]
}

@test "the guard is silent when not connected over ssh" {
  ack
  write_config testbox tag:server true
  run env -u SSH_CONNECTION "$TSM" join --dry-run
  [ "$status" -eq 0 ]
}

# --- idempotency -----------------------------------------------------------

@test "an already-joined node reconciles instead of re-authenticating" {
  ack
  stub_tailscale Running
  rm -f "$TMP/argv.log"
  run "$TSM" join --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"already joined"* ]]
  run grep -c '^up ' "$TMP/argv.log"
  [ "$output" = "0" ]
  run grep -c '^set ' "$TMP/argv.log"
  [ "$output" != "0" ]
}

@test "a logged-out daemon is treated as reachable, not dead" {
  # `tailscale status` exits non-zero when logged out; under pipefail that once read
  # as a dead daemon, which would block the very first join.
  run "$TSM" info
  [[ "$output" == *"Daemon: responding"* ]]
  run "$TSM" info --json
  [ "$(yq -p json -r '.daemon' <<< "$output")" = responding ]
  [ "$(yq -p json -r '.key_handoff_forced' <<< "$output")" = false ]
  [ "$(yq -p json -r '.config' <<< "$output")" = "$XDG_CONFIG_HOME/tailscale/config.yml" ]
}

# --- misc ------------------------------------------------------------------

@test "a missing config is an error that says how to fix it" {
  rm -f "$XDG_CONFIG_HOME/tailscale/config.yml"
  run "$TSM" show
  [ "$status" -ne 0 ]
  [[ "$output" == *"config.example.yml"* ]]
}

@test "prereqs runs without a config and without a tailnet" {
  rm -f "$XDG_CONFIG_HOME/tailscale/config.yml"
  run "$TSM" prereqs
  [ "$status" -eq 0 ]
  [[ "$output" == *"tagOwners"* ]]
}

@test "prereqs names the ssh ACL only when ssh is on" {
  run "$TSM" prereqs
  [[ "$output" == *"Grant SSH access"* ]]
  printf 'hostname: x\ntags: [tag:server]\nssh: false\n' > "$XDG_CONFIG_HOME/tailscale/config.yml"
  run "$TSM" prereqs
  [[ "$output" != *"Grant SSH access"* ]]
}

@test "an unknown command fails rather than doing something surprising" {
  run "$TSM" frobnicate
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown command"* ]]
}

# --- the command line (lib/anfs/cli.sh) ------------------------------------

@test "an option the command does not take is a usage error" {
  run "$TSM" show --dry-run
  [ "$status" -eq 64 ]
  [[ "$output" == *"usage: tsm show"* ]]
  run "$TSM" frobnicate
  [ "$status" -eq 64 ]
}

@test "-y/--yes is taken after any command (core's cli.sh), show's too" {
  run "$TSM" show --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"--hostname=testbox"* ]]
  run "$TSM" show -y
  [ "$status" -eq 0 ]
}

@test "status hands what follows a -- on to tailscale" {
  stub_tailscale Running
  run "$TSM" status -- --json
  [ "$status" -eq 0 ]
  grep -qx "status --json" "$TMP/argv.log"
}

# --- settings and directories ----------------------------------------------

@test "the tailnet config is under TSM_TAILSCALE_HOME; tsm's own cache under ~/.cache/tsm" {
  run "$TSM" info
  [[ "$output" == *"Config: $(disp "$XDG_CONFIG_HOME")/tailscale/config.yml"* ]]
  [[ "$output" == *"Cache: $(disp "$XDG_CACHE_HOME")/tsm"* ]]
  mkdir -p "$TMP/elsewhere"
  write_config other
  mv "$XDG_CONFIG_HOME/tailscale/config.yml" "$TMP/elsewhere/config.yml"
  TSM_TAILSCALE_HOME="$TMP/elsewhere" run "$TSM" show
  [ "$status" -eq 0 ]
  [[ "$output" == *"other"* ]]
}

@test "TSM_CONFIG_HOME is tsm's own: tsm.local.env there sets TSM_AUTHKEY_MODE" {
  mkdir -p "$XDG_CONFIG_HOME/tsm"
  printf 'TSM_AUTHKEY_MODE=argv\n' > "$XDG_CONFIG_HOME/tsm/tsm.local.env"
  run "$TSM" info
  [[ "$output" == *"Key handoff: argv (forced by TSM_AUTHKEY_MODE)"* ]]
  rm "$XDG_CONFIG_HOME/tsm/tsm.local.env"
  run "$TSM" info
  [[ "$output" == *"(probed)"* ]]
}

# The package's post_install, sourced as ppm sources a hook: paths.sh loaded, ppm's two helpers
hook() {
  "$BASH" -c 'set -euo pipefail
    source "$HOME/.local/lib/anfs/paths.sh"
    user_message() { printf "MSG %b\n" "$*"; }
    ppm_fail() { echo "FAIL $*"; }
    source "$1"
    post_install' _ "$PKG/install.sh"
}

@test "the install hook joins only when tsm.local.env says TSM_AUTOJOIN" {
  mkdir -p "$HOME/.local/bin" "$XDG_CONFIG_HOME/tsm"
  printf '#!/bin/sh\necho "tsm $*" >> "%s/tsm.log"\n' "$TMP" > "$HOME/.local/bin/tsm"
  chmod +x "$HOME/.local/bin/tsm"
  run hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"add to ~/.config/tsm/tsm.local.env"* ]]
  [ ! -e "$TMP/tsm.log" ]
  printf 'TSM_AUTOJOIN=true\n' > "$XDG_CONFIG_HOME/tsm/tsm.local.env"
  run hook
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP/tsm.log")" = "tsm join --yes" ]
}

@test "tsm config: list, set and get on a temp home (core's lib/anfs/config.sh)" {
  [[ -f "$HOME/.local/lib/anfs/config.sh" ]] || skip "this core's lib/anfs has no config.sh"
  mkdir -p "$XDG_CONFIG_HOME/tsm"
  cp "$BATS_TEST_DIRNAME/../home/.config/tsm/tsm.env" "$XDG_CONFIG_HOME/tsm/"
  run "$TSM" config list
  [ "$status" -eq 0 ]
  [[ "$output" == *"TSM_AUTHKEY_MODE"$'\t'"-"$'\t'"default"* ]]
  run "$TSM" config set TSM_AUTHKEY_MODE=argv
  [ "$status" -eq 0 ]
  grep -qx "TSM_AUTHKEY_MODE=argv" "$XDG_CONFIG_HOME/tsm/tsm.local.env"
  run "$TSM" config get TSM_AUTHKEY_MODE
  [ "$output" = "argv" ]
}

# --- serve list: what this host serves on the tailnet ------------------------

# A tailscale whose `serve status --json` and `status --json` are the named files
stub_serve() {
  cat > "$TMP/bin/tailscale" <<EOF2
#!/usr/bin/env bash
echo "\$*" >> "$TMP/argv.log"
case "\$1 \$2" in
  "serve status") [ -f "$TMP/serve.json" ] || exit 1; cat "$TMP/serve.json" ;;
  "status --json") [ -f "$TMP/status.json" ] || exit 1; cat "$TMP/status.json" ;;
  *) exit 1 ;;
esac
EOF2
  chmod +x "$TMP/bin/tailscale"
  printf '{"BackendState":"Running","Self":{"DNSName":"box.tail.ts.net."}}\n' > "$TMP/status.json"
}

@test "serve list: each served URL, its target and local port; 443 and / as a URL writes them" {
  stub_serve
  cat > "$TMP/serve.json" <<'JSON'
{"TCP":{"443":{"HTTPS":true},"8443":{"HTTPS":true},"80":{"HTTP":true},"5432":{"TCPForward":"127.0.0.1:5432"}},
 "Web":{"box.tail.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:9292"}}},
        "box.tail.ts.net:8443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:19292"}}},
        "box.tail.ts.net:80":{"Handlers":{"/docs":{"Path":"/srv/docs"}}}},
 "AllowFunnel":{"box.tail.ts.net:80":true}}
JSON
  run "$TSM" serve list --json </dev/null
  [ "$status" -eq 0 ]
  [ "$(yq -p json -r 'length' <<< "$output")" = 4 ]
  [ "$(yq -p json -r '.[] | select(.port == 9292) | .url' <<< "$output")" = "https://box.tail.ts.net/" ]
  [ "$(yq -p json -r '.[] | select(.port == 19292) | .url' <<< "$output")" = "https://box.tail.ts.net:8443/" ]
  [ "$(yq -p json -r '.[] | select(.kind == "path") | .url' <<< "$output")" = "http://box.tail.ts.net/docs" ]
  [ "$(yq -p json -r '.[] | select(.kind == "path") | .funnel' <<< "$output")" = true ]
  [ "$(yq -p json -r '.[] | select(.kind == "tcp") | .url' <<< "$output")" = "tcp://box.tail.ts.net:5432" ]
  [ "$(yq -p json -r '.[0].online' <<< "$output")" = true ]
  run "$TSM" serve ls </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"https://box.tail.ts.net/"*"http://127.0.0.1:9292"* ]]
}

@test "serve list: stopped is online false; nothing served, no daemon or bad JSON is an empty list" {
  stub_serve
  printf '{"BackendState":"Stopped","Self":{"DNSName":"box.tail.ts.net."}}\n' > "$TMP/status.json"
  printf '{"Web":{"box.tail.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:9292"}}}}}\n' > "$TMP/serve.json"
  run "$TSM" serve list --json </dev/null
  [ "$(yq -p json -r '.[0].online' <<< "$output")" = false ]
  printf '{}\n' > "$TMP/serve.json"
  run "$TSM" serve list --json </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
  rm -f "$TMP/serve.json" "$TMP/status.json"
  run "$TSM" serve list --json </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
  printf 'not json\n' > "$TMP/serve.json"
  run "$TSM" serve list --json </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
}

# --- serve apply: what this host declares it serves ---------------------------

# A tailscale that answers status, `serve status --json` from serve.json, and records `serve --bg`
# (failing it when STUB_SERVE_FAIL is set)
stub_apply() {
  cat > "$TMP/bin/tailscale" <<EOF2
#!/usr/bin/env bash
echo "\$*" >> "$TMP/argv.log"
case "\$1 \$2" in
  "serve status") cat "$TMP/serve.json" ;;
  "serve --bg") [ -z "\${STUB_SERVE_FAIL:-}" ] || { echo "serve: refused" >&2; exit 1; } ;;
  "status "*|"status") echo "100.1.2.3 box" ;;
  *) exit 1 ;;
esac
EOF2
  chmod +x "$TMP/bin/tailscale"
  cat > "$TMP/serve.json" <<'JSON'
{"Web":{"box.tail.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:9292"}}},
        "box.tail.ts.net:8443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:19292"}}}}}
JSON
  cat > "$XDG_CONFIG_HOME/tailscale/serve.yml" <<'YAML'
443:
  /: http://127.0.0.1:9292
  /grafana: http://127.0.0.1:8080/grafana
YAML
  : > "$TMP/argv.log"
}

@test "serve apply: sets what is declared and not served, leaves what matches and what is not declared" {
  stub_apply
  run "$TSM" serve apply </dev/null
  [ "$status" -eq 0 ]
  [ "$(grep -c '^serve --bg' "$TMP/argv.log")" = 1 ]
  grep -qx 'serve --bg --https=443 --set-path=/grafana http://127.0.0.1:8080/grafana' "$TMP/argv.log"
  [[ "$output" == *":443/ "*"ok"*"http://127.0.0.1:9292"* ]]
  [[ "$output" == *":443/grafana"*"set"*"http://127.0.0.1:8080/grafana"* ]]
  [[ "$output" == *":8443/"*"kept"*"not in"*"left as is"* ]]
}

@test "serve apply: a changed target is set again; -n only says what it would run" {
  stub_apply
  printf '443:\n  /: http://127.0.0.1:9393\n' > "$XDG_CONFIG_HOME/tailscale/serve.yml"
  run "$TSM" serve apply -n </dev/null
  [ "$status" -eq 0 ]
  ! grep -q '^serve --bg' "$TMP/argv.log"
  [[ "$output" == *"would run: tailscale serve --bg --https=443 --set-path=/ http://127.0.0.1:9393"* ]]
  run "$TSM" serve apply </dev/null
  [ "$status" -eq 0 ]
  grep -qx 'serve --bg --https=443 --set-path=/ http://127.0.0.1:9393' "$TMP/argv.log"
  [[ "$output" == *"(was http://127.0.0.1:9292)"* ]]
}

@test "serve apply: a target off this host, a bad port or path refuses the whole file" {
  stub_apply
  printf '443:\n  /a: http://10.0.0.5:80\n  b: http://127.0.0.1:1\n  /c: http://127.0.0.1:2\nhttps:\n  /: http://127.0.0.1:3\n' \
    > "$XDG_CONFIG_HOME/tailscale/serve.yml"
  run "$TSM" serve apply </dev/null
  [ "$status" -ne 0 ]
  ! grep -q '^serve --bg' "$TMP/argv.log"
  [[ "$output" == *"10.0.0.5"* && "$output" == *"path b"* && "$output" == *"port https"* ]]
}

@test "serve apply: nothing declared is nothing done; a failed serve fails the run" {
  stub_apply
  rm "$XDG_CONFIG_HOME/tailscale/serve.yml"
  run "$TSM" serve apply </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing declared"* ]]
  [ ! -s "$TMP/argv.log" ]
  stub_apply
  STUB_SERVE_FAIL=1 run "$TSM" serve apply </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *":443/grafana"*"failed"* ]]
}

@test "serve apply: a declared port on funnel is warned about, never turned on" {
  stub_apply
  printf '{"Web":{"box.tail.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:9292"}}}},"AllowFunnel":{"box.tail.ts.net:443":true}}\n' > "$TMP/serve.json"
  run "$TSM" serve apply </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *":443 is on funnel"* ]]
  ! grep -q funnel "$TMP/argv.log"
}

# --- serve apply: unix: targets (anfs-1gpkt) ---------------------------------

# stub_apply, plus: `tailscale version` is STUB_VERSION; stat answers `-c %F -- <path>` from
# stat.map (<path><TAB><type>), and only for root when the path is marked root-only (it fails
# for this user, as a 0700 socket dir does); sudo records itself, then runs what follows its --
# as root (SUDO_AS_ROOT=1) unless STUB_SUDO=fail.
stub_unix() {
  stub_apply
  cat > "$TMP/bin/tailscale" <<EOF2
#!/usr/bin/env bash
echo "\$*" >> "$TMP/argv.log"
case "\$1 \$2" in
  "serve status") cat "$TMP/serve.json" ;;
  "serve --bg") [ -z "\${STUB_SERVE_FAIL:-}" ] || { echo "serve: refused" >&2; exit 1; } ;;
  "status "*|"status") echo "100.1.2.3 box" ;;
  "version ") echo "\${STUB_VERSION:-1.106.5}"; echo "  tailscale commit: abc" ;;
  *) exit 1 ;;
esac
EOF2
  cat > "$TMP/bin/stat" <<EOF2
#!/usr/bin/env bash
echo "stat \$*" >> "$TMP/argv.log"
[ "\$1 \$2 \$3" = "-c %F --" ] || exit 2
while IFS=\$'\t' read -r p t who; do
  [ "\$p" = "\$4" ] || continue
  [ "\$who" != root ] || [ -n "\${SUDO_AS_ROOT:-}" ] || { echo "stat: Permission denied" >&2; exit 1; }
  echo "\$t"; exit 0
done < "$TMP/stat.map"
echo "stat: No such file or directory" >&2; exit 1
EOF2
  cat > "$TMP/bin/sudo" <<EOF2
#!/usr/bin/env bash
echo "sudo \$*" >> "$TMP/argv.log"
[ "\${STUB_SUDO:-ok}" = ok ] || exit 1
[ "\$1" = -- ] && shift
SUDO_AS_ROOT=1 exec "\$@"
EOF2
  chmod +x "$TMP/bin/stat" "$TMP/bin/sudo"
  printf '/run/grafana/grafana.sock\tsocket\troot\n/run/open.sock\tsocket\n/run/link.sock\tsymbolic link\n/run/file\tregular file\n' > "$TMP/stat.map"
  printf '443:\n  /: http://127.0.0.1:9292\n  /grafana: unix:/run/grafana/grafana.sock\n' > "$XDG_CONFIG_HOME/tailscale/serve.yml"
  export TSM_PLATFORM=linux
}

@test "serve apply, linux: a unix: socket is checked as root and served with sudo, named" {
  stub_unix
  run "$TSM" serve apply -n </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"would run: sudo tailscale serve --bg --https=443 --set-path=/grafana unix:/run/grafana/grafana.sock"* ]]
  ! grep -q '^serve --bg' "$TMP/argv.log"
  # this user could not stat it (a 0700 dir): root did
  grep -qx 'sudo -- stat -c %F -- /run/grafana/grafana.sock' "$TMP/argv.log"
  : > "$TMP/argv.log"
  run "$TSM" serve apply </dev/null
  [ "$status" -eq 0 ]
  grep -qx "sudo -- $TAILSCALE_BIN serve --bg --https=443 --set-path=/grafana unix:/run/grafana/grafana.sock" "$TMP/argv.log"
  [[ "$output" == *":443/grafana"*"set"*"unix:/run/grafana/grafana.sock (with sudo)"* ]]
  [[ "$output" == *":443/ "*"ok"* ]]
}

@test "serve apply, linux: served as the operator too, and every change once a unix: target is live" {
  stub_unix
  export STUB_OPERATOR="$(id -un)"
  printf '443:\n  /: http://127.0.0.1:9393\n' > "$XDG_CONFIG_HOME/tailscale/serve.yml"
  printf '{"Web":{"box.tail.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:9292"},"/grafana":{"Proxy":"unix:/run/grafana/grafana.sock"}}}}}\n' > "$TMP/serve.json"
  run "$TSM" serve apply </dev/null
  [ "$status" -eq 0 ]
  grep -qx "sudo -- $TAILSCALE_BIN serve --bg --https=443 --set-path=/ http://127.0.0.1:9393" "$TMP/argv.log"
  [[ "$output" == *":443/grafana"*"kept"* ]]
}

@test "serve apply, linux: a unix: target that matches is ok, with nothing run" {
  stub_unix
  printf '{"Web":{"box.tail.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:9292"},"/grafana":{"Proxy":"unix:/run/grafana/grafana.sock"}}}}}\n' > "$TMP/serve.json"
  run "$TSM" serve apply </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *":443/grafana"*"ok"*"unix:/run/grafana/grafana.sock"* ]]
  ! grep -q 'serve --bg' "$TMP/argv.log"
}

@test "serve apply, linux: a relative, missing, symlinked or plain-file unix: path refuses the file" {
  stub_unix
  printf '443:\n  /a: unix:run/x.sock\n  /b: unix:/run/none.sock\n  /c: unix:/run/link.sock\n  /d: unix:/run/file\n  /e: unix:/run/open.sock\n' \
    > "$XDG_CONFIG_HOME/tailscale/serve.yml"
  run "$TSM" serve apply </dev/null
  [ "$status" -ne 0 ]
  ! grep -q 'serve --bg' "$TMP/argv.log"
  [[ "$output" == *"unix:run/x.sock is not unix:/abs/path"* ]]
  [[ "$output" == *"/run/none.sock does not exist"* ]]
  [[ "$output" == *"/run/link.sock is a symlink"* ]]
  [[ "$output" == *"/run/file is a regular file, not a socket"* ]]
  [[ "$output" != *"/e:"* ]]
  [[ "$output" == *"nothing changed"* ]]
  # a socket this user can stat is not asked of root
  ! grep -q 'sudo -- stat -c %F -- /run/open.sock' "$TMP/argv.log"
}

@test "serve apply, linux: tailscale older than 1.104.4 refuses a unix: target, naming the version" {
  stub_unix
  STUB_VERSION=1.104.2 run "$TSM" serve apply </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"needs tailscale >= 1.104.4 (TS-2026-005, TS-2026-016); this host has 1.104.2"* ]]
  ! grep -q 'serve --bg' "$TMP/argv.log"
  STUB_VERSION=1.110.0 run "$TSM" serve apply -n </dev/null
  [ "$status" -eq 0 ]
  STUB_VERSION=garbage run "$TSM" serve apply </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"this host has no version tsm can read"* ]]
}

@test "serve apply, macOS: a unix: target is refused with the reason, nothing run" {
  stub_unix
  export TSM_PLATFORM=darwin
  run "$TSM" serve apply </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"unix:/run/grafana/grafana.sock: refused on macOS: tailscale serve cannot reach a socket inside the podman machine"* ]]
  ! grep -q -e 'serve --bg' -e '^sudo' -e '^stat' "$TMP/argv.log"
}

@test "serve list: a unix: target is kind unix, with no port" {
  stub_serve
  printf '{"TCP":{"443":{"HTTPS":true}},"Web":{"box.tail.ts.net:443":{"Handlers":{"/grafana":{"Proxy":"unix:/run/grafana/grafana.sock"}}}}}\n' > "$TMP/serve.json"
  run "$TSM" serve list --json </dev/null
  [ "$status" -eq 0 ]
  [ "$(yq -p json -r '.[0].kind' <<< "$output")" = unix ]
  [ "$(yq -p json -r '.[0].url' <<< "$output")" = "https://box.tail.ts.net/grafana" ]
  [ "$(yq -p json -r '.[0].target' <<< "$output")" = "unix:/run/grafana/grafana.sock" ]
  [ "$(yq -p json -r '.[0].port' <<< "$output")" = null ]
  run "$TSM" serve list </dev/null
  [[ "$output" == *"https://box.tail.ts.net/grafana"*"unix:/run/grafana/grafana.sock"* ]]
}

@test "the toolkit API may run tsm (package.yml meta: {rpc: true}); its reads are serve list, status, show and config list; join, set and serve apply need a terminal" {
  [ "$(yq -r '.meta.rpc' "$PKG/package.yml")" = true ]
  [ "$("$TSM" __grant serve list | tr '\0' '|')" = 'read|serve list|' ]
  [ "$("$TSM" __grant serve apply | tr '\0' '|')" = 'terminal|serve apply|' ]
  [ "$("$TSM" __grant join | tr '\0' '|')" = 'terminal|join|' ]
  [ "$("$TSM" __grant set | tr '\0' '|')" = 'terminal|set|' ]
  [ "$("$TSM" __grant prereqs | tr '\0' '|')" = 'write|prereqs|' ]
  [ "$("$TSM" __schema | yq -p json -o json -I0 '[.methods[] | select(.["x-anfs-grant"] == "terminal") | .name]')" = '["tsm.join","tsm.set","tsm.serve.apply"]' ]

  [ "$("$TSM" __schema | yq -p json -o json -I0 '[.methods[] | select(.["x-anfs-grant"] == "read") | .name]')" = '["tsm.status","tsm.show","tsm.serve.list","tsm.config.list"]' ]
}
