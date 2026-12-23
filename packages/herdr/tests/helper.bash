# Shared setup for anfs/herdr's tests.
#
# Every test has its own HOME and a PATH of stubs plus /usr/bin:/bin, so neither the person's hc
# nor a real core is ever reached. The stubs:
#   curl     -o <file>: writes the stub vendor installer there (CURL_FAIL=1: fails); .../latest.json
#            prints the release manifest with $STATE/latest's version
#   pgrep    succeeds while $STATE/running exists (a running core)
#   uname    prints $STATE/uname (Darwin); loginctl prints $STATE/linger (yes), as --value does
#   the stub installer, run by install.sh, writes $HOME/.local/bin/herdr-core (with an hc link, as
#   the real one does) and logs its HC_VERSION and HC_INSTALL_DIR; that herdr-core answers
#   --version from $STATE/version and `server stop` by logging it and ending "the core".
# Everything run is logged to $STATE/log.

not() { ! "$@"; }

herdr_setup() {
  PKG="$BATS_TEST_DIRNAME/.."
  HOME=$(mkdir -p "$BATS_TEST_TMPDIR/home" && cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  STATE="$BATS_TEST_TMPDIR/state"
  STUBS="$BATS_TEST_TMPDIR/stubs"
  mkdir -p "$STATE" "$STUBS"
  : > "$STATE/log"
  export HOME STATE
  HOOK_BASH=$(command -v bash)   # ppm's bash (5.x), found before PATH is narrowed to the stubs
  unset HC_VERSION HC_INSTALL_DIR HERDR_CORE_INSTALLER XDG_CONFIG_HOME XDG_STATE_HOME

  cat > "$STUBS/curl" <<'STUB'
#!/bin/sh
echo "curl $*" >> "$STATE/log"
[ "${CURL_FAIL:-0}" = 1 ] && exit 22
out=""
url=""
while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; case "$1" in */latest.json) url="$1" ;; esac; shift; done
case "$url" in
  */latest.json) printf '{\n  "version": "%s",\n  "generation": 1\n}\n' "$(cat "$STATE/latest")"; exit 0 ;;
esac
cat > "$out" <<'INSTALLER'
#!/bin/sh
echo "installer HC_VERSION=$HC_VERSION HC_INSTALL_DIR=$HC_INSTALL_DIR" >> "$STATE/log"
[ "${INSTALLER_FAIL:-0}" = 1 ] && exit 1
mkdir -p "$HC_INSTALL_DIR" "$HOME/.local/share/herdr-core"
cat > "$HOME/.local/share/herdr-core/herdr-core" <<'CORE'
#!/bin/sh
case "$1" in
  --version) echo "hc $(cat "$STATE/version")" ;;
  server) echo "hc server $2" >> "$STATE/log"; [ "$2" = stop ] && rm -f "$STATE/running" ;;
esac
CORE
chmod +x "$HOME/.local/share/herdr-core/herdr-core"
ln -sf "$HOME/.local/share/herdr-core/herdr-core" "$HC_INSTALL_DIR/herdr-core"
[ -e "$HC_INSTALL_DIR/hc" ] || ln -s herdr-core "$HC_INSTALL_DIR/hc"
echo "$HC_VERSION" > "$STATE/version"
INSTALLER
STUB
  cat > "$STUBS/pgrep" <<'STUB'
#!/bin/sh
echo "pgrep $*" >> "$STATE/log"
[ -e "$STATE/running" ]
STUB
  # the system: uname says $STATE/uname (Darwin), loginctl's Linger is $STATE/linger (yes)
  echo Darwin > "$STATE/uname"
  echo yes > "$STATE/linger"
  cat > "$STUBS/uname" <<'STUB'
#!/bin/sh
cat "$STATE/uname"
STUB
  cat > "$STUBS/loginctl" <<'STUB'
#!/bin/sh
echo "loginctl $*" >> "$STATE/log"
cat "$STATE/linger"
STUB
  chmod +x "$STUBS/curl" "$STUBS/pgrep" "$STUBS/uname" "$STUBS/loginctl"
  export PATH="$STUBS:/usr/bin:/bin"
}

# An installed core of <version> in ~/.local/bin, as the vendor installer leaves it
installed_core() {
  mkdir -p "$HOME/.local/bin" "$HOME/.local/share/herdr-core"
  cat > "$HOME/.local/share/herdr-core/herdr-core" <<'CORE'
#!/bin/sh
case "$1" in
  --version) echo "hc $(cat "$STATE/version")" ;;
  server) echo "hc server $2" >> "$STATE/log"; [ "$2" = stop ] && rm -f "$STATE/running" ;;
esac
CORE
  chmod +x "$HOME/.local/share/herdr-core/herdr-core"
  ln -sf "$HOME/.local/share/herdr-core/herdr-core" "$HOME/.local/bin/herdr-core"
  ln -sf herdr-core "$HOME/.local/bin/hc"
  echo "$1" > "$STATE/version"
}

# hook <name> [env...]: runs one install.sh hook in a bash that sourced it, with ppm's functions
# stubbed (each prints what it was given). YES=true is ppm's -y; KEEP_TRACKER=true a reinstall.
hook() {
  "$HOOK_BASH" -c '
    declare -A CLI_OPT=([yes]="${YES:-false}")
    keep_tracker="${KEEP_TRACKER:-false}"
    user_message() { echo "msg: $*"; }
    ppm_fail() { echo "fail: $*"; }
    debug() { echo "debug: $*"; }
    source "$1/install.sh"; "$2"' _ "$PKG" "$1"
}
