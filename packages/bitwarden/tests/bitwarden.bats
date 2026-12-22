#!/usr/bin/env bats
# anfs/bitwarden: what it declares (a vsm backend, bw, its onboarding questions), its onboarding
# step (still a stub), its hooks (fnox's side, the agent's service) and the bitwarden tool (status,
# unlock, lock, login, logout, apikey, agent), run as a person runs them, in a temp HOME with every
# XDG directory inside it. bw, fnox and systemctl are stubs; the keychain is files
# (BITWARDEN_TEST_KEYCHAIN), the boot an id (BITWARDEN_TEST_BOOT_ID): no bw, no keychain, no
# network, no service manager. vsm's plugin: tests/vsm-plugin.bats.
# Run: bats packages/bitwarden/tests/bitwarden.bats </dev/null

bats_require_minimum_version 1.5.0

unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

not() { ! "$@"; }

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)"
  TOOL="$PKG/home/.local/bin/bitwarden"
  local lib="${ANFS_TEST_LIB:-${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}}" t
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" && -f "$lib/service.sh" ]] || skip "anfs's libraries are not at $lib"
  T=$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)
  mkdir -p "$T/home/.local/lib" "$T/home/.local/bin" "$T/home/.config/bitwarden" "$T/tools" "$T/bwt"
  ln -s "$(cd -P "$lib" && pwd -P)" "$T/home/.local/lib/anfs"
  ln -s "$PKG/home/.local/lib/bitwarden" "$T/home/.local/lib/bitwarden"
  ln -s "$PKG/home/.config/bitwarden/bitwarden.env" "$T/home/.config/bitwarden/bitwarden.env"
  ln -s "$TOOL" "$T/home/.local/bin/bitwarden"
  for t in yq; do ln -s "$(command -v "$t")" "$T/tools/$t"; done
  # nothing of the caller's: its settings, its session, its directories, its colour
  unset "${!BITWARDEN_@}" "${!ANFS_@}" "${!FNOX_@}" BW_SESSION BW_CLIENTID BW_CLIENTSECRET BITWARDENCLI_APPDATA_DIR
  export ANFS_LIB="$(cd -P "$T/home/.local/lib/anfs" && pwd)"
  export ANFS_LIB_DIR="$ANFS_LIB"   # as ppm gives a package hook the library it loaded
  unset NO_COLOR CLICOLOR CLICOLOR_FORCE FORCE_COLOR
  export HOME="$T/home"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  export XDG_RUNTIME_DIR="$T/run"
  export ANFS_LOG=off ANFS_EVENT_LOG=off COLUMNS=80
  # never the real keychain, bw's data, launchd or the system's boot
  export BITWARDEN_TEST_KEYCHAIN="$T/keychain" BITWARDEN_TEST_OS=linux BITWARDEN_TEST_BOOT_ID=boot1
  export ANFS_SERVICE_OS=linux BWT="$T/bwt"
  mkstubs "$T/stub"
  export PATH="$T/stub:$T/tools:/usr/bin:/bin"
  KC="$BITWARDEN_TEST_KEYCHAIN" REC="$XDG_STATE_HOME/bitwarden/session"
}

# Stubs: bw (a login per profile in $BWT/login-<p>; unlocked while the session in its environment
# is $BWT/session-<p>; each call logged, with what reached its environment), fnox and systemctl
# (logged; the agent running while $BWT/agent-running exists)
mkstubs() {
  local d="$1"
  mkdir -p "$d"
  cat > "$d/bw" <<'S'
#!/usr/bin/env bash
p=default
[[ -z "${BITWARDENCLI_APPDATA_DIR:-}" ]] || p=${BITWARDENCLI_APPDATA_DIR##*Bitwarden CLI }
{ printf 'bw'; printf ' %s' "$@"; printf '\n'; echo "profile=$p session=${BW_SESSION:-} clientid=${BW_CLIENTID:+set} secret=${BW_CLIENTSECRET:+set}"; } >> "$BWT/bw.log"
for a; do [[ "$a" != --session ]] || { echo SESSION-IN-ARGV >> "$BWT/bw.log"; exit 3; }; done
w=(); for a; do [[ "$a" == --* ]] || w+=("$a"); done
case "${w[0]:-}" in
  status)
    if [[ ! -f "$BWT/login-$p" ]]; then st=unauthenticated
    elif [[ -n "${BW_SESSION:-}" && -f "$BWT/session-$p" && "$BW_SESSION" == "$(< "$BWT/session-$p")" ]]; then st=unlocked
    else st=locked; fi
    em=null; [[ ! -f "$BWT/login-$p" ]] || em="\"$(< "$BWT/login-$p")\""
    printf '{"serverUrl":%s,"lastSync":null,"userEmail":%s,"userId":null,"status":"%s"}\n' "$(if [[ -f "$BWT/server" ]]; then printf '"%s"' "$(< "$BWT/server")"; else echo null; fi)" "$em" "$st" ;;
  unlock)
    [[ -f "$BWT/login-$p" ]] || { echo "You are not logged in." >&2; exit 1; }
    [[ ! -f "$BWT/fail-unlock" ]] || { echo "Invalid master password." >&2; exit 1; }
    echo "? Master password: [hidden]" >&2
    echo "sess-$p-$RANDOM" | tee "$BWT/session-$p" ;;
  login)
    if [[ " $* " == *" --apikey "* ]]; then
      [[ -n "${BW_CLIENTID:-}" && -n "${BW_CLIENTSECRET:-}" ]] || exit 1
      echo apikey@example.com > "$BWT/login-$p"; echo "You are logged in!"
    else
      echo "${w[1]:-me@example.com}" > "$BWT/login-$p"
      echo "sess-$p-login" | tee "$BWT/session-$p"
    fi ;;
  logout) rm -f "$BWT/login-$p" "$BWT/session-$p"; echo "You have logged out." ;;
  lock) rm -f "$BWT/session-$p"; echo "Your vault is locked." ;;
  sync) [[ -n "${BW_SESSION:-}" ]] || exit 1; echo "Syncing complete." ;;
  config) echo "${w[2]}" > "$BWT/server"; echo "Saved setting \`config\`." ;;
  *) echo "stub bw: ${w[*]}" >&2; exit 2 ;;
esac
S
  cat > "$d/fnox" <<'S'
#!/usr/bin/env bash
echo "fnox $*" >> "$BWT/fnox.log"
[[ "$*" != --version ]] || echo "fnox $(cat "$BWT/fnox-version" 2>/dev/null || echo 1.53.0)"
S
  cat > "$d/systemctl" <<'S'
#!/usr/bin/env bash
echo "systemctl $*" >> "$BWT/systemctl.log"
case "$*" in
  *show*) if [[ -f "$BWT/agent-running" ]]; then printf 'ActiveState=active\nMainPID=4242\n'; else printf 'ActiveState=inactive\nMainPID=0\n'; fi ;;
esac
exit 0
S
  chmod +x "$d"/*
}

@test "a vsm backend, with bw from Homebrew, depending on fnox and vsm only" {
  [ "$(yq -r '.meta.vsm.backend' "$PKG/package.yml")" = bitwarden ]
  [ "$(yq -r '.brew | join(" ")' "$PKG/package.yml")" = bitwarden-cli ]
  [ "$(yq -r '.depends | join(" ")' "$PKG/package.yml")" = "fnox vsm" ]
  [ "$(yq -r '.description | tag' "$PKG/package.yml")" = '!!str' ]
}

@test "its onboarding questions: email, unattended, the API key when unattended (the secret hidden), the folder" {
  q() { yq -r ".onboard.steps[0].questions[] | select(.name == \"$1\") | $2" "$PKG/package.yml"; }
  [ "$(yq -r '[.onboard.steps[0].questions[].name] | join(" ")' "$PKG/package.yml")" = \
    "bitwarden-email bitwarden-unattended bitwarden-client-id bitwarden-client-secret bitwarden-folder" ]
  [ "$(q bitwarden-unattended .type)" = confirm ]
  [ "$(q bitwarden-client-id '.when."bitwarden-unattended"')" = yes ]
  [ "$(q bitwarden-client-secret .secret)" = true ]
  [ "$(q bitwarden-folder .default)" = "{user}-dev" ]
  # the email given for git (About you) is the default, else git's
  [ "$(q bitwarden-email .default.answer)" = email ]
  [[ "user.0f3a-12" =~ $(q bitwarden-client-id .check) ]]
  not [[ "0f3a" =~ $(q bitwarden-client-id .check) ]]
}

@test "written for a newcomer: a title, and each question a prompt and a help, with no tool names" {
  [ "$(yq -r '.title' "$PKG/package.yml")" = Bitwarden ]
  [ "$(yq -r '[.onboard.steps[0].questions[] | select((.prompt // "") == "" or (.help // "") == "")] | length' "$PKG/package.yml")" = 0 ]
  not grep -qwE 'vsm|fnox|ppm|anfs|bw' <(yq -r '.onboard.steps[0] | (.summary, .topic, (.questions[] | .prompt, .help))' "$PKG/package.yml")
}

@test "applying the step is still a stub: it says so, runs no bw, writes nothing" {
  onboard_state() { echo "state $1"; }
  onboard_detail() { echo "detail $*"; }
  onboard_opt() { case "$1" in bitwarden-email) echo ada@example.com ;; bitwarden-folder) echo ada-dev ;; esac; }
  bw() { echo "bw ran" >&2; return 1; }
  source "$PKG/install.sh"
  run onboard_bitwarden
  [ "$status" -eq 1 ]
  [[ "$output" == *"state optional"* ]]
  [[ "$output" == *"not applied yet (bitwarden login, then bitwarden unlock); ada@example.com, folder ada-dev"* ]]
  [[ "$output" != *"bw ran"* ]]
  [ ! -e "$XDG_STATE_HOME" ]
  [ ! -e "$BWT/bw.log" ]
}

# --- the tool ---------------------------------------------------------------------------------

# The widest line of $output
widest() { local l w=0; while IFS= read -r l; do (( ${#l} <= w )) || w=${#l}; done <<< "$output"; echo "$w"; }

# A login for profile <p> (default: default), as `bw login` leaves it: locked
logged_in() { echo "${2:-ada@example.com}" > "$BWT/login-${1:-default}"; }

@test "help: bare, -h and --help, within 80 columns; settings in --help" {
  run "$TOOL"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Your Bitwarden login and its session"* ]]
  (( $(widest) <= 80 ))
  run "$TOOL" --help
  [ "$status" -eq 0 ]
  (( $(widest) <= 80 ))
  run "$TOOL" unlock --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"BITWARDEN_SESSION_TTL"* ]]
  run "$TOOL" frobnicate
  [ "$status" -eq 64 ]
}

@test "status: logged out, locked; --json's keys; the agent's state; no bw call with a session" {
  run "$TOOL" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"State: logged out"* && "$output" == *"Server: bitwarden.com"* && "$output" == *"Agent: not installed"* ]]
  logged_in
  run "$TOOL" status --json
  [ "$status" -eq 0 ]
  [ "$(yq -p json -r 'keys | join(",")' <<< "$output")" = "account,profile,state,until,left,server,agent,api_key,fnox" ]
  [ "$(yq -p json -r '.account + " " + .state + " " + .api_key' <<< "$output")" = "ada@example.com locked none" ]
  not grep -q 'session=sess' "$BWT/bw.log"
}

@test "fnox: the package declares the oldest it works with; status warns on an older one, naming the upgrade" {
  [ "$(yq -r '.meta.fnox.min' "$PKG/package.yml")" = 1.53.0 ]
  run "$TOOL" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"Fnox: 1.53.0"* && "$output" != *warning* ]]
  echo 1.52.0 > "$BWT/fnox-version"
  run --separate-stderr "$TOOL" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"Fnox: 1.52.0 (older than 1.53.0: ppm upgrade fnox)"* ]]
  [[ "$stderr" == *"warning: fnox 1.52.0 is older than 1.53.0, which a Bitwarden provider with a collection needs: ppm upgrade fnox"* ]]
  # --json: the version alone; the warning stays on stderr
  run --separate-stderr "$TOOL" status --json
  [ "$(yq -p json -r '.fnox' <<< "$output")" = 1.52.0 ]
  [[ "$stderr" == *"ppm upgrade fnox"* ]]
  # newer, by number not by text
  echo 1.100.0 > "$BWT/fnox-version"
  run --separate-stderr "$TOOL" status
  [[ "$stderr" != *warning* ]]
  # no fnox: no version, no warning
  rm "$T/stub/fnox"
  run --separate-stderr "$TOOL" status --json
  [ "$(yq -p json -r '.fnox' <<< "$output")" = null ]
  [[ "$stderr" != *warning* ]]
}

@test "version order: by number, a missing part is 0" {
  source "$PKG/home/.local/lib/bitwarden/session.sh"
  bitwarden_version_lt 1.52.0 1.53.0
  bitwarden_version_lt 1.9 1.53.0
  not bitwarden_version_lt 1.53.0 1.53.0
  not bitwarden_version_lt 1.53 1.53.0
  not bitwarden_version_lt 1.100.0 1.53.0
  not bitwarden_version_lt 2.0.0 1.53.0
  bitwarden_version_lt 1.53.0 1.53.1
}

@test "unlock: needs a terminal (77) and a login; bw asks, the session goes to the keychain, never a file or argv" {
  run "$TOOL" unlock </dev/null
  [ "$status" -eq 77 ]
  ANFS_TEST_TERMINAL=1 run "$TOOL" unlock </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"not logged in"* && "$output" == *"next: bitwarden login"* ]]
  logged_in
  ANFS_TEST_TERMINAL=1 run "$TOOL" unlock </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Unlocked ada@example.com until "* ]]
  [[ "$output" == *"the agent that ends it at its timeout is not installed"* ]]
  local sess
  sess=$(< "$BWT/session-default")
  [ "$(< "$KC/BW_SESSION")" = "$sess" ]
  # bw unlock ran with no session in its environment, and the sync with it
  grep -qx 'bw unlock --raw' "$BWT/bw.log"
  grep -A1 -x 'bw --nointeraction sync' "$BWT/bw.log" | grep -q "session=$sess"
  not grep -q SESSION-IN-ARGV "$BWT/bw.log"
  # the session in no file but the keychain's; the record has its end, its boot
  not grep -rqF "$sess" "$HOME"
  grep -qx 'profile=default' "$REC"
  grep -qx 'boot=boot1' "$REC"
  # fnox's side
  grep -qF 'BW_SESSION = { provider = "anfs-bitwarden-session", value = "BW_SESSION", env = false, if_missing = "ignore" }' \
    "$XDG_STATE_HOME/fnox/imports.d/bitwarden.toml"
  run "$TOOL" status
  [[ "$output" == *"State: unlocked"* && "$output" == *"Left: 12h"* ]]
  # bw refusing the password: nothing kept
  "$TOOL" lock
  touch "$BWT/fail-unlock"
  ANFS_TEST_TERMINAL=1 run "$TOOL" unlock </dev/null
  [ "$status" -eq 1 ]
  [ "$(< "$KC/BW_SESSION")" = locked ]
  [ ! -e "$REC" ]
}

@test "unlock: BITWARDEN_SESSION_TTL sets its end; none: until lock; a bad one is said" {
  logged_in
  local now
  now=$(date +%s)
  BITWARDEN_SESSION_TTL=30m ANFS_TEST_TERMINAL=1 run "$TOOL" unlock </dev/null
  [ "$status" -eq 0 ]
  local until
  until=$(sed -n 's/^until=//p' "$REC")
  (( until >= now + 1800 && until <= now + 1810 ))
  BITWARDEN_SESSION_TTL=none ANFS_TEST_TERMINAL=1 run "$TOOL" unlock </dev/null
  [[ "$output" == *"until bitwarden lock (BITWARDEN_SESSION_TTL=none)"* ]]
  grep -qx 'until=0' "$REC"
  BITWARDEN_SESSION_TTL=soon ANFS_TEST_TERMINAL=1 run "$TOOL" unlock </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"BITWARDEN_SESSION_TTL 'soon'"* ]]
}

@test "lock: bw lock, the keychain's entry ended, the record gone, fnox's daemon cleared; again is fine" {
  logged_in
  ANFS_TEST_TERMINAL=1 "$TOOL" unlock </dev/null
  run "$TOOL" lock
  [ "$status" -eq 0 ]
  [ "$(< "$KC/BW_SESSION")" = locked ]
  [ ! -e "$REC" ]
  [ ! -e "$BWT/session-default" ]
  grep -qx 'fnox daemon clear' "$BWT/fnox.log"
  run "$TOOL" status
  [[ "$output" == *"State: locked"* ]]
  run "$TOOL" lock
  [ "$status" -eq 0 ]
}

@test "a session past its end, or from another boot, is ended by whatever reads it" {
  logged_in
  BITWARDEN_SESSION_TTL=1s ANFS_TEST_TERMINAL=1 "$TOOL" unlock </dev/null
  sleep 2
  run "$TOOL" status
  [[ "$output" == *"State: locked"* ]]
  [ "$(< "$KC/BW_SESSION")" = locked ]
  ANFS_TEST_TERMINAL=1 "$TOOL" unlock </dev/null
  BITWARDEN_TEST_BOOT_ID=boot2 run "$TOOL" status
  [[ "$output" == *"State: locked"* ]]
  [ ! -e "$REC" ]
}

@test "the agent: starting, it ends a session from before; then one at its timeout; stopped, it locks" {
  logged_in
  ANFS_TEST_TERMINAL=1 "$TOOL" unlock </dev/null
  BITWARDEN_AGENT_TICK=0 BITWARDEN_AGENT_ONCE=1 run "$TOOL" agent
  [ "$status" -eq 0 ]
  [[ "$output" == *"a session from before this agent started: locked"* ]]
  [ ! -e "$REC" ]
  # running: a session made after it started, at its timeout
  BITWARDEN_AGENT_TICK=1 "$TOOL" agent > "$T/agent.out" 2>&1 &
  local pid=$!
  sleep 1
  BITWARDEN_SESSION_TTL=1s ANFS_TEST_TERMINAL=1 "$TOOL" unlock </dev/null
  local i
  for (( i = 0; i < 50; i++ )); do [[ -e "$REC" ]] || break; sleep 0.1; done
  [ ! -e "$REC" ]
  grep -q 'the session ended (timeout): locked' "$T/agent.out"
  # stopped (logout): a session it holds is locked
  BITWARDEN_SESSION_TTL=1h ANFS_TEST_TERMINAL=1 "$TOOL" unlock </dev/null
  kill -TERM "$pid"
  wait "$pid" || true
  [ ! -e "$REC" ]
  [ "$(< "$KC/BW_SESSION")" = locked ]
}

@test "login: at a terminal, bw's own login, the session kept as unlock keeps it; a server first; logged in already is said" {
  run "$TOOL" login </dev/null
  [ "$status" -eq 77 ]
  BITWARDEN_SERVER=https://vault.example.com ANFS_TEST_TERMINAL=1 run "$TOOL" login ada@example.com </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Logged in and unlocked ada@example.com until "* ]]
  grep -qx 'bw --nointeraction config server https://vault.example.com' "$BWT/bw.log"
  grep -qx 'bw login ada@example.com --raw' "$BWT/bw.log"
  [ "$(< "$KC/BW_SESSION")" = sess-default-login ]
  ANFS_TEST_TERMINAL=1 run "$TOOL" login </dev/null
  [[ "$output" == *"Logged in already: ada@example.com"* ]]
}

@test "apikey set: the secret from stdin, kept in the keychain only; login --apikey gives it to bw's environment only" {
  run "$TOOL" login --apikey
  [ "$status" -eq 1 ]
  [[ "$output" == *"next: bitwarden apikey set"* ]]
  run "$TOOL" apikey set
  [ "$status" -eq 64 ]
  run bash -c 'printf "%s" "cs-SECRET7" | "$1" apikey set --client-id user.0f3a-12' _ "$TOOL"
  [ "$status" -eq 0 ]
  [ "$(< "$KC/BW_CLIENTID")" = user.0f3a-12 ]
  [ "$(< "$KC/BW_CLIENTSECRET")" = cs-SECRET7 ]
  not grep -rq SECRET7 "$HOME"
  run "$TOOL" status
  [[ "$output" == *"API key: kept"* ]]
  run "$TOOL" login --apikey
  [ "$status" -eq 0 ]
  [[ "$output" == *"Logged in as apikey@example.com with the API key; locked: bitwarden unlock"* ]]
  grep -A1 -x 'bw --nointeraction login --apikey' "$BWT/bw.log" | grep -q 'clientid=set secret=set'
  not grep -q SECRET7 "$BWT/bw.log"
  run "$TOOL" apikey rm
  [ "$status" -eq 0 ]
  run "$TOOL" status
  [[ "$output" == *"API key: none"* ]]
  run bash -c 'printf "x" | "$1" apikey set --client-id 0f3a' _ "$TOOL"
  [ "$status" -eq 64 ]
}

@test "logout: the session ended, then bw logout" {
  logged_in
  ANFS_TEST_TERMINAL=1 "$TOOL" unlock </dev/null
  run "$TOOL" logout
  [ "$status" -eq 0 ]
  [ ! -e "$REC" ]
  [ ! -e "$BWT/login-default" ]
  run "$TOOL" status
  [[ "$output" == *"State: logged out"* ]]
}

@test "--profile: another bw directory; unlocking one ends the other's session (fnox reads one)" {
  logged_in work bob@example.com
  mkdir -p "$XDG_CONFIG_HOME/Bitwarden CLI work"
  logged_in
  ANFS_TEST_TERMINAL=1 "$TOOL" unlock </dev/null
  ANFS_TEST_TERMINAL=1 run "$TOOL" unlock --profile work </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Unlocked bob@example.com"* ]]
  grep -qx 'profile=work' "$REC"
  [ ! -e "$BWT/session-default" ]
  run "$TOOL" status --profile work
  [[ "$output" == *"State: unlocked"* ]]
  run "$TOOL" status
  [[ "$output" == *"State: locked"* ]]
}

# --- the hooks --------------------------------------------------------------------------------

@test "post_install writes fnox's side and the agent's service, and loads it; post_remove locks and removes both" {
  user_message() { echo "msg $*"; }
  source "$PKG/install.sh"
  run post_install
  [ "$status" -eq 0 ]
  local unit="$XDG_CONFIG_HOME/systemd/user/anfs-bitwarden.service"
  [ -f "$unit" ]
  grep -q "^ExecStart=.*$HOME/.local/bin/bitwarden.* agent" "$unit"
  [ -f "$XDG_STATE_HOME/fnox/imports.d/bitwarden.toml" ]
  grep -q 'enable.*anfs-bitwarden.service\|start.*anfs-bitwarden.service' "$BWT/systemctl.log"
  touch "$BWT/agent-running"
  logged_in
  ANFS_TEST_TERMINAL=1 run "$TOOL" unlock </dev/null
  not grep -q 'agent that ends it' <<< "$output"
  run "$TOOL" status
  [[ "$output" == *"Agent: running"* ]]
  run post_remove
  [ "$status" -eq 0 ]
  [ ! -e "$unit" ]
  [ ! -e "$XDG_STATE_HOME/fnox/imports.d/bitwarden.toml" ]
  [ ! -e "$REC" ]
  [ "$(< "$KC/BW_SESSION")" = locked ]
}

@test "the library: durations; the keychain entry never in argv; no jq" {
  source "$PKG/home/.local/lib/bitwarden/session.sh"
  bitwarden_seconds 12h && [ "$REPLY" = 43200 ]
  bitwarden_seconds 1d2h30m && [ "$REPLY" = 95400 ]
  bitwarden_seconds none && [ "$REPLY" = 0 ]
  not bitwarden_seconds 12
  not bitwarden_seconds 0h
  # the real keychain path goes through fnox's keychain provider, the value on its stdin
  unset BITWARDEN_TEST_KEYCHAIN
  cat > "$T/stub/fnox" <<'S'
#!/usr/bin/env bash
{ echo "fnox $*"; echo "stdin=$(cat)"; echo "dir=$PWD config_dir=$FNOX_CONFIG_DIR"; } >> "$BWT/fnox.log"
S
  printf 'kc-SECRET8' | bitwarden_kc_set BW_SESSION
  grep -qx 'fnox --no-daemon set BW_SESSION --provider keychain' "$BWT/fnox.log"
  grep -qx 'stdin=kc-SECRET8' "$BWT/fnox.log"
  grep -q '^service = "anfs-bitwarden"$' "$XDG_STATE_HOME/bitwarden/keychain/fnox.toml"
  run bash -c 'grep -nwE jq "$@" | grep -vE "^[^:]+:[0-9]+:[[:space:]]*#"' _ "$TOOL" "$PKG/home/.local/lib/bitwarden/session.sh"
  [ -z "$output" ]
}
