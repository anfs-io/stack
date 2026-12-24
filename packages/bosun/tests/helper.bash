# anfs/bosun's tests: the app's Minitest suite, and bosun end to end as a space's coordinator.
#
# Every test runs in a HOME in its per-test temp directory with every XDG_* directory, the anfs
# and wsm homes and anfsd's inside it (bosun_guard refuses one outside it). Core's agm, wsm and
# libraries come from a core checkout: ANFS_TEST_LIB's (a core checkout's distro/lib/anfs), else
# the one beside this source (a job's worktrees: <work>/<job>-kernel beside <work>/<job>-extensions,
# or the anfs space's kernel link), else the installed libraries'. The app runs on Homebrew's Ruby
# (BOSUN_RUBY to choose) with a bundle that has its test group: BOSUN_TEST_BUNDLE (a BUNDLE_PATH),
# else the installed one's (~/.local/share/bosun/bundle; without the test group the Minitest
# suite skips). The Messages API is a fake (test/support/fake_api.rb) on 127.0.0.1, reached
# through ANTHROPIC_BASE_URL with a dummy key; any other HTTPS goes to a dead proxy. PATH is the
# test's bin (stubs, links), then the system's directories; fakes for podman, brew, ssh,
# launchctl, herdr and hc come first and record any call (no_reach fails a test that made one).

not() { ! "$@"; }

_BOSUN_REAL_HOME="${_BOSUN_REAL_HOME:-$HOME}"
_BOSUN_REAL_DATA="${_BOSUN_REAL_DATA:-${XDG_DATA_HOME:-$HOME/.local/share}}"

# The core checkout's distro/lib/anfs into REPLY; 1 when there is none
_bosun_lib() {
  local lib="${ANFS_TEST_LIB:-}" here d
  here=$(cd -P "$BATS_TEST_DIRNAME/../../.." && pwd -P)
  if [[ -z "$lib" ]]; then
    for d in "${here%-extensions}-kernel/distro/lib/anfs" "$here/../kernel/distro/lib/anfs" \
             "$BATS_TEST_DIRNAME/../../../../kernel/distro/lib/anfs"; do
      [[ -f "$d/lease.sh" ]] && { lib="$d"; break; }
    done
  fi
  [[ -n "$lib" ]] || lib="${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}"
  [[ -f "$lib/lease.sh" ]] || return 1
  REPLY=$(cd -P "$lib" && pwd -P)
}

# Homebrew's Ruby into RUBY (BOSUN_RUBY first), as the launcher finds it; 1 when none
_bosun_ruby() {
  local p
  if [[ -n "${BOSUN_RUBY:-}" ]]; then RUBY="$BOSUN_RUBY"; [[ -x "$RUBY" ]]; return; fi
  for p in /opt/homebrew /home/linuxbrew/.linuxbrew /usr/local; do
    RUBY="$p/opt/ruby/bin/ruby"; [[ -x "$RUBY" ]] && return 0
  done
  return 1
}

# Fail unless anfs's, wsm's and anfsd's directories, as paths.sh resolves them here, are inside
# the test's temp directory
bosun_guard() {
  local tmp out d
  tmp=$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)
  out=$(bash -c 'source "$HOME/.local/lib/anfs/paths.sh"
    printf "%s\n" "$ANFS_STATE_HOME" "$ANFS_CONFIG_HOME" "$ANFS_DATA_HOME" "$ANFS_CACHE_HOME" "$ANFS_SOURCES_HOME" \
      "${WSM_STATE_HOME:-$XDG_STATE_HOME/wsm}" "$ANFS_DATA_HOME/spaces" "$XDG_STATE_HOME" "$XDG_CONFIG_HOME" \
      "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "${XDG_RUNTIME_DIR:-}" "${ANFSD_STATE_HOME:-$XDG_STATE_HOME/anfsd}" "$HOME"') ||
    { echo "bosun_guard: paths.sh failed" >&2; return 1; }
  while IFS= read -r d; do
    [[ -n "$d" ]] || continue
    if [[ ( "$d" != "$tmp"/* && "$d" != "$BATS_TEST_TMPDIR"/* ) || "$d" == "$_BOSUN_REAL_HOME"/* ]]; then
      echo "bosun_guard: $d is outside the test's temp directory: refusing to run" >&2
      return 1
    fi
  done <<< "$out"
}

# The app and its Ruby and bundle: APP, RUBY, BUNDLE (skips when there are none)
bosun_app() {
  PKG=$(cd -P "$BATS_TEST_DIRNAME/.." && pwd -P)
  APP="$PKG/home/.local/lib/bosun"
  _bosun_ruby || skip "no Homebrew Ruby (brew install ruby, or BOSUN_RUBY)"
  BUNDLE="${BOSUN_TEST_BUNDLE:-$_BOSUN_REAL_DATA/bosun/bundle}"
  BUNDLE_GEMFILE="$APP/Gemfile" BUNDLE_PATH="$BUNDLE" BUNDLE_APP_CONFIG="$BUNDLE/.bundle" \
    BUNDLE_WITHOUT= "${RUBY%/*}/bundle" check >/dev/null 2>&1 ||
    skip "no bundle with bosun's test gems at $BUNDLE (BOSUN_TEST_BUNDLE)"
}

bosun_setup() {
  bosun_app
  _bosun_lib || skip "anfs's libraries: no core checkout (ANFS_TEST_LIB)"
  local lib="$REPLY"
  CORE=$(cd -P "$lib/../../.." && pwd -P)
  WSM="$CORE/packages/wsm/home/.local/bin/wsm" AGM="$CORE/packages/agm/home/.local/bin/agm"
  [[ -x "$WSM" && -x "$AGM" ]] || skip "no wsm or agm in the core checkout $CORE"
  T=$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)
  mkdir -p "$T/home" "$T/bin" "$T/fx" "$T/run"
  HOME="$T/home" XDG_STATE_HOME="$T/home/.local/state" XDG_CONFIG_HOME="$T/home/.config"
  XDG_DATA_HOME="$T/home/.local/share" XDG_CACHE_HOME="$T/home/.cache" XDG_RUNTIME_DIR="$T/run"
  chmod 700 "$XDG_RUNTIME_DIR"
  ANFS_CONFIG_HOME="$XDG_CONFIG_HOME/anfs" ANFS_DATA_HOME="$XDG_DATA_HOME/anfs"
  ANFS_CACHE_HOME="$XDG_CACHE_HOME/anfs" ANFS_STATE_HOME="$XDG_STATE_HOME/anfs"
  WSM_CONFIG_HOME="$XDG_CONFIG_HOME/wsm" WSM_DATA_HOME="$XDG_DATA_HOME/wsm"
  WSM_CACHE_HOME="$XDG_CACHE_HOME/wsm" WSM_STATE_HOME="$XDG_STATE_HOME/wsm"
  ANFSD_STATE_HOME="$XDG_STATE_HOME/anfsd" ANFSD_CONFIG_HOME="$XDG_CONFIG_HOME/anfsd"
  SPACES="$ANFS_DATA_HOME/spaces"
  # nothing of the session running the tests: its run, actor, harness, settings, keys
  unset ANFS_WORK ANFS_WORK_SAID ANFS_EVENT_SPOOL ANFS_RUN ANFS_ACTOR ANFS_AS ANFS_SPACE AI_AGENT ANFS_TEST
  unset ANFS_LEASE_NOW ANFS_COORDINATOR ANFS_MESSAGE_HINT WSM_ANFS ANFS_DEBUG ANFS_JSON ANFS_SCOPE
  unset "${!CLAUDE@}" "${!AGM_@}" "${!BOSUN_@}" "${!ANTHROPIC_@}" DSM_AGENT DSM_SESSION
  export HOME XDG_STATE_HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_RUNTIME_DIR SPACES
  export ANFS_CONFIG_HOME ANFS_DATA_HOME ANFS_CACHE_HOME ANFS_STATE_HOME
  export WSM_CONFIG_HOME WSM_DATA_HOME WSM_CACHE_HOME WSM_STATE_HOME ANFSD_STATE_HOME ANFSD_CONFIG_HOME
  export ANFS_LOG=off ANFS_EVENT_LOG=on ANFS_MACHINE_DEFAULT= TMPDIR="$T"
  # what ppm links: core's libraries, wsm and agm (its library, settings, anfsd's library), and
  # this package: its launcher, its app and agm's adapter (one link each)
  mkdir -p "$HOME/.local/bin" "$HOME/.local/lib/agm.d" "$XDG_CONFIG_HOME/agm" "$XDG_CONFIG_HOME/bosun"
  ln -s "$lib" "$HOME/.local/lib/anfs"
  export ANFS_LIB="$HOME/.local/lib/anfs"
  ln -s "$WSM" "$HOME/.local/bin/wsm"
  ln -s "$AGM" "$HOME/.local/bin/agm"
  ln -s "$CORE/packages/agm/home/.local/lib/agm" "$HOME/.local/lib/agm"
  ln -s "$CORE/packages/agm/home/.config/agm/agm.env" "$XDG_CONFIG_HOME/agm/agm.env"
  ln -s "$CORE/packages/anfsd/home/.local/lib/anfsd" "$HOME/.local/lib/anfsd"
  ln -s "$PKG/home/.local/bin/bosun" "$HOME/.local/bin/bosun"
  ln -s "$APP" "$HOME/.local/lib/bosun"
  ln -s "$PKG/home/.local/lib/agm.d/bosun" "$HOME/.local/lib/agm.d/bosun"
  ln -s "$PKG/home/.config/bosun/bosun.env" "$XDG_CONFIG_HOME/bosun/bosun.env"
  # the system's tools, linked in; the fakes that must never be reached
  local t
  for t in bash yq jq git ruby; do
    if [[ $t == ruby ]]; then ln -s "$RUBY" "$T/bin/ruby"; else ln -s "$(command -v "$t")" "$T/bin/$t"; fi
  done
  for t in podman brew ssh launchctl herdr hc curl; do
    printf '#!/bin/sh\necho "%s $*" >> "%s/fx/reached"\nexit 1\n' "$t" "$T" > "$T/bin/$t"
    chmod +x "$T/bin/$t"
  done
  PATH="$T/bin:$HOME/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  export PATH USER=tester
  # bosun's Ruby and bundle (the launcher's internal settings), the fake API's key, a dead proxy
  export BOSUN_RUBY="$RUBY" BOSUN_BUNDLE_PATH="$BUNDLE" ANTHROPIC_API_KEY=test-key
  export https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 no_proxy=127.0.0.1,localhost NO_PROXY=127.0.0.1,localhost
  export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
  printf '[user]\n  name = t\n  email = t@t\n[init]\n  defaultBranch = main\n' > "$GIT_CONFIG_GLOBAL"
  bosun_guard || return 1
  bosun_actor
  cd "$HOME" || return 1
}

# Who acts in bosun's commands: this package's meta.actor, in core's actors cache as actors.sh
# writes it from what ppm lists (the test HOME has no source)
bosun_actor() {
  [[ -f "$ANFS_LIB/actors.sh" ]] || return 0
  mkdir -p "$ANFS_STATE_HOME/actors"
  (source "$ANFS_LIB/actors.sh"
    yq -o json -I0 '[{"package": "anfs/bosun", "value": (.meta.actor | to_json(0))}]' "$PKG/package.yml" |
      yq -p json -r "$_ANFS_ACTORS_EXPR") > "$ANFS_STATE_HOME/actors/declared"
}

# ppm, a stub: the harnesses (this package's meta.harness, as ppm lists it) and the session host
stub_ppm() {
  yq -o json -I0 '[{"package": "anfs/bosun", "status": "installed", "version": .version, "value": (.meta.harness | to_json(0))}]' \
    "$PKG/package.yml" > "$T/fx/harness.json"
  yq -o json -I0 '[{"package": "anfs/bosun", "status": "installed", "value": (.meta.skills | to_json(0))}]' \
    "$PKG/package.yml" > "$T/fx/skills.json"
  printf '[{"package":"test/testhost","status":"installed","version":"1.0.0","value":"{\\"name\\":\\"testhost\\",\\"title\\":\\"Test host\\",\\"priority\\":1}"}]\n' > "$T/fx/host.json"
  cat > "$T/bin/ppm" <<STUB
#!/usr/bin/env bash
case "\$*" in
  *"--meta harness"*) cat "$T/fx/harness.json" ;;
  *"--meta skills"*) cat "$T/fx/skills.json" ;;
  *"--meta session_host"*) cat "$T/fx/host.json" ;;
  *--json*) echo '[]' ;;
esac
STUB
  chmod +x "$T/bin/ppm"
}

# A session host (agm.d/testhost/session-host) that runs each session as a real process here:
# its stdin what deliver appends to its input (tail -f), its output its log, AGM_SESSION_NAME in
# its environment; $T/fx/sessions/<name>/ holds labels, pid, input, out
stub_host() {
  mkdir -p "$HOME/.local/lib/agm.d/testhost" "$T/fx/sessions"
  cat > "$HOME/.local/lib/agm.d/testhost/session-host" <<STUB
#!/usr/bin/env bash
S="$T/fx/sessions"
d="\$S/\${2:-none}"
alive() { [[ -f "\$d/pid" ]] && kill -0 "\$(cat "\$d/pid")" 2>/dev/null; }
case "\$1" in
  start) name="\$2"; shift 2; mkdir -p "\$S/\$name"; d="\$S/\$name"; : > "\$d/labels"; : > "\$d/input"; cwd="\$PWD"
         while [[ "\$1" != -- ]]; do
           case "\$1" in --label) printf '%s\n' "\$2" >> "\$d/labels"; shift 2 ;; --cwd) cwd="\$2"; shift 2 ;; *) shift ;; esac
         done; shift
         q=\$(( \$(cat "\$S/.seq" 2>/dev/null || echo 0) + 1 )); echo "\$q" > "\$S/.seq"; echo "\$q" > "\$d/created"
         printf '%s\n' "\$*" > "\$d/command"
         ( cd "\$cwd" && export AGM_SESSION_NAME="\$name" && exec bash -c 'tail -n +1 -f "\$1" | "\${@:2}"' _ "\$d/input" "\$@" ) > "\$d/out" 2>&1 </dev/null &
         echo \$! > "\$d/pid" ;;
  status|wait) alive && echo idle || { echo exited; exit 1; } ;;
  deliver) alive || exit 1; cat >> "\$d/input" ;;
  logs) tail -n "\${4:-200}" "\$d/out" ;;
  stop) if alive; then p=\$(cat "\$d/pid"); pkill -TERM -P "\$p" 2>/dev/null; kill -TERM "\$p" 2>/dev/null; fi
        for i in 1 2 3 4 5 6 7 8 9 10; do alive || break; sleep 0.2; done; rm -f "\$d/pid" ;;
  list) shift; want=(); while (( \$# )); do [[ "\$1" == --label ]] && want+=("\$2"); shift 2; done
        for d in "\$S"/*/; do d="\${d%/}"; [[ -f "\$d/labels" ]] && alive || continue
          ok=1; for w in \${want[@]+"\${want[@]}"}; do grep -qxF -- "\$w" "\$d/labels" || ok=0; done; (( ok )) || continue
          printf '%s\tidle\t%s' "\${d##*/}" "\$(cat "\$d/created")"; while IFS= read -r l; do printf '\t%s' "\$l"; done < "\$d/labels"; echo; done ;;
  *) exit 69 ;;
esac
STUB
  chmod +x "$HOME/.local/lib/agm.d/testhost/session-host"
}

# Stop every session the host started, and the fake API (teardown)
bosun_teardown() {
  local d p
  for d in "$T"/fx/sessions/*/; do
    [[ -f "$d/pid" ]] || continue
    p=$(cat "$d/pid"); pkill -TERM -P "$p" 2>/dev/null || true; kill -TERM "$p" 2>/dev/null || true
  done
  [[ -z "${API_PID:-}" ]] || kill "$API_PID" 2>/dev/null || true
}

# The fake Messages API on a free port, serving the replies in <script> (a JSON array): API_URL,
# API_LOG (a request a line), API_PID
fake_api() {
  API_LOG="$T/fx/api.jsonl"
  : > "$API_LOG"
  BUNDLE_GEMFILE="$APP/Gemfile" BUNDLE_PATH="$BUNDLE" BUNDLE_APP_CONFIG="$BUNDLE/.bundle" BUNDLE_WITHOUT= \
    "$RUBY" -rbundler/setup "$APP/test/support/fake_api.rb" --script "$1" --port-file "$T/fx/api.port" --log "$API_LOG" \
    > "$T/fx/api.out" 2>&1 </dev/null &
  API_PID=$!
  wait_for 20 test -s "$T/fx/api.port" || { cat "$T/fx/api.out"; return 1; }
  export ANTHROPIC_BASE_URL="http://127.0.0.1:$(cat "$T/fx/api.port")"
}

# wait_for <seconds> <command...>: until the command succeeds (polled every 0.2s); 1 at the end
wait_for() {
  local n=$(( $1 * 5 )); shift
  while (( n-- > 0 )); do "$@" && return 0; sleep 0.2; done
  "$@"
}

# The number of messages requests the fake API has had
api_requests() { local n; n=$(grep -c '"path":"/v1/messages"' "$API_LOG" 2>/dev/null) || true; echo "${n:-0}"; }
api_at_least() { (( $(api_requests) >= $1 )); }

# Nothing reached the fakes that stand for the real podman, brew, ssh, launchctl, herdr, curl
no_reach() { [[ ! -s "$T/fx/reached" ]] || { cat "$T/fx/reached"; return 1; }; }

wsm() { "$WSM" "$@"; }
agm() { "$AGM" "$@"; }

# An organisation <org> whose default source is a local directory (as wsm's tests make one)
mksource() {
  local dir="$T/srcs/$1" list="$HOME/.config/anfs/machine.yml"
  mkdir -p "$dir/spaces" "$HOME/.config/anfs" "$HOME/.local/share/anfs/sources/$1"
  ln -sfn "$dir" "$HOME/.local/share/anfs/sources/$1/anfs"
  [[ -f "$list" ]] || printf 'organizations: {}\n' > "$list"
  K="$1" U="$dir" yq -i '.organizations[strenv(K)] = {"resolve": "auto", "sources": {"anfs": {"origin": strenv(U)}}} | .organizations[strenv(K)].sources.anfs style="flow"' "$list"
}

# A space resource <org>/spaces/<path>/space.yml from stdin
space_def() { mkdir -p "$T/srcs/$1/spaces${2:+/$2}"; cat > "$T/srcs/$1/spaces${2:+/$2}/space.yml"; }

# A bare repository <name> with one commit on main; its URL on stdout
mkbare() {
  local w="$T/src/$1"
  mkdir -p "$w" "$T/bare"
  git -C "$w" init -q -b main && echo "$1" > "$w/README.md" && git -C "$w" add -A && git -C "$w" commit -q -m "init $1"
  git clone -q --bare "$w" "$T/bare/$1.git" && printf '%s\n' "$T/bare/$1.git"
}
