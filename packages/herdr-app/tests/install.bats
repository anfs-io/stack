#!/usr/bin/env bats
# install.sh: one key, "updates": "notify", in the app's own settings.json: set when missing or
# auto, every other key kept, a person's off/notify kept, a file that is not JSON left alone; the
# removal takes out only our "notify"; the app installed from its vendor installer (a curl stub)
# when missing, and removed with the package.
# Run: timeout 300 bats packages/herdr-app/tests </dev/null

not() { ! "$@"; }

setup() {
  PKG="$BATS_TEST_DIRNAME/.."
  HOME=$(mkdir -p "$BATS_TEST_TMPDIR/home" && cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  export HOME
  unset XDG_CONFIG_HOME HERDR_APP_HOME HERDR_APP_BUNDLE
  # curl stub: "downloads" an installer that makes the app bundle (or fails, with CURL_FAIL)
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/curl" <<'SH'
#!/bin/sh
echo "curl $*" >> "$HOME/curl.log"
[ -n "$CURL_FAIL" ] && exit 22
while [ $# -gt 0 ]; do [ "$1" = -o ] && out=$2; shift; done
printf 'mkdir -p "$HOME/Applications/Herdr.app/Contents/MacOS"\n' > "$out"
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/curl"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  SETTINGS="$HOME/.config/herdr-app/settings.json"
}

hook() {
  bash -c '
    keep_tracker="${KEEP_TRACKER:-false}"
    user_message() { echo "msg: $*"; }
    ppm_fail() { echo "fail: $*"; }
    source "$1/install.sh"; "$2"' _ "$PKG" "$1"
}

key() { yq -p json -o json -r "$1" "$SETTINGS"; }

@test "no settings yet: created with only updates: notify; the message says where the app comes from" {
  run hook post_install
  [ "$status" -eq 0 ]
  [ "$(key '.updates')" = notify ]
  [ "$(key 'keys | length')" = 1 ]
  [ -d "$HOME/Applications/Herdr.app" ]
  grep -q "releases.herdr.dev/app/install.sh" "$HOME/curl.log"
  [[ "$output" == *"installed in ~/Applications/Herdr.app"* ]]
  [[ "$output" == *"uses stack/herdr's herdr-core"* ]]
  [[ "$output" == *"set \"updates\": \"notify\" in $SETTINGS"* ]]
}

@test "existing settings: updates set, every other key and value kept" {
  mkdir -p "${SETTINGS%/*}"
  cat > "$SETTINGS" <<'JSON'
{
  "zoom": 1.1,
  "theme": "dark",
  "core": "~/.local/bin/herdr-core",
  "sounds": false,
  "keys": {"new_tab": "cmd+t"},
  "recent": [1, 2, 3]
}
JSON
  before=$(yq -p json -o json -I0 'del(.updates)' "$SETTINGS")
  run hook post_install
  [ "$status" -eq 0 ]
  [ "$(key '.updates')" = notify ]
  [ "$(yq -p json -o json -I0 'del(.updates)' "$SETTINGS")" = "$before" ]
  [ "$(key 'keys | .[0]')" = zoom ]   # order kept: the file reads as before, plus one key
}

@test "updates: auto becomes notify; a person's off or notify is kept" {
  mkdir -p "${SETTINGS%/*}"
  echo '{"updates": "auto", "zoom": 1}' > "$SETTINGS"
  run hook post_install
  [ "$(key '.updates')" = notify ]

  echo '{"updates": "off", "zoom": 1}' > "$SETTINGS"
  run hook post_install
  [ "$(key '.updates')" = off ]
  [[ "$output" == *"kept your \"updates\": \"off\""* ]]
}

@test "a settings file that is not JSON is left as it was, and said" {
  mkdir -p "${SETTINGS%/*}"
  printf '{ "zoom": 1, // a comment\n' > "$SETTINGS"
  cp "$SETTINGS" "$BATS_TEST_TMPDIR/orig"
  run hook post_install
  [ "$status" -eq 0 ]
  cmp "$SETTINGS" "$BATS_TEST_TMPDIR/orig"
  [[ "$output" == *"fail: stack/herdr-app: $SETTINGS is not a JSON object"* ]]

  echo '[1, 2]' > "$SETTINGS"
  run hook post_install
  [ "$(cat "$SETTINGS")" = '[1, 2]' ]
  [[ "$output" == *"fail:"* ]]
}

@test "HERDR_APP_HOME and XDG_CONFIG_HOME move the file, as they do for the app" {
  HERDR_APP_HOME="$HOME/elsewhere" run hook post_install
  [ "$(yq -p json -o json -r .updates "$HOME/elsewhere/settings.json")" = notify ]
  XDG_CONFIG_HOME="$HOME/xdg" run hook post_install
  [ "$(yq -p json -o json -r .updates "$HOME/xdg/herdr-app/settings.json")" = notify ]
  [ ! -e "$SETTINGS" ]
}

@test "remove takes out only our notify, keeping the rest; a person's off stays" {
  mkdir -p "${SETTINGS%/*}"
  echo '{"zoom": 1.2, "updates": "notify"}' > "$SETTINGS"
  run hook post_remove
  [ "$status" -eq 0 ]
  [ "$(yq -p json -o json -I0 . "$SETTINGS")" = '{"zoom":1.2}' ]
  [[ "$output" == *"took \"updates\": \"notify\" out"* ]]

  echo '{"zoom": 1.2, "updates": "off"}' > "$SETTINGS"
  run hook post_remove
  [ "$(key '.updates')" = off ]
}

@test "remove with no settings file, or during a reinstall, changes nothing" {
  run hook post_remove
  [ "$status" -eq 0 ]
  [ ! -e "$SETTINGS" ]
  mkdir -p "${SETTINGS%/*}"
  echo '{"updates": "notify"}' > "$SETTINGS"
  KEEP_TRACKER=true run hook post_remove
  [ "$(key '.updates')" = notify ]
}

@test "an installed app is left alone: no download" {
  mkdir -p "$HOME/Applications/Herdr.app"
  run hook post_install
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/curl.log" ]
  [[ "$output" == *"is installed (~/Applications/Herdr.app); it updates itself"* ]]
}

@test "a failed download is said, the settings still set" {
  CURL_FAIL=1 run hook post_install
  [ ! -d "$HOME/Applications/Herdr.app" ]
  [[ "$output" == *"fail: stack/herdr-app: could not download"* ]]
  [[ "$output" == *"not installed: get it from https://herdr.dev/download/"* ]]
  [ "$(key '.updates')" = notify ]
}

@test "remove deletes the app and its herdr-app link, not another program's; a reinstall keeps it" {
  mkdir -p "$HOME/Applications/Herdr.app/Contents/MacOS" "$HOME/.local/bin"
  ln -s "$HOME/Applications/Herdr.app/Contents/MacOS/Herdr" "$HOME/.local/bin/herdr-app"
  KEEP_TRACKER=true run hook post_remove
  [ -d "$HOME/Applications/Herdr.app" ]
  run hook post_remove
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/Applications/Herdr.app" ]
  [ ! -L "$HOME/.local/bin/herdr-app" ]
  [[ "$output" == *"herdr-core and its terminals stay"* ]]
  ln -s /usr/bin/true "$HOME/.local/bin/herdr-app"
  run hook post_remove
  [ -L "$HOME/.local/bin/herdr-app" ]
}

@test "package.yml is valid YAML" {
  yq '.description' "$PKG/package.yml" >/dev/null
}
