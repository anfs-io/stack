#!/usr/bin/env bats
# install.sh: one key, "updates": "notify", in the app's own settings.json: set when missing or
# auto, every other key kept, a person's off/notify kept, a file that is not JSON left alone; the
# removal takes out only our "notify". Nothing is installed.
# Run: timeout 300 bats packages/herdr-app/tests </dev/null

not() { ! "$@"; }

setup() {
  PKG="$BATS_TEST_DIRNAME/.."
  HOME=$(mkdir -p "$BATS_TEST_TMPDIR/home" && cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  export HOME
  unset XDG_CONFIG_HOME HERDR_APP_HOME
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
  [[ "$output" == *"https://herdr.dev/download/"* ]]
  [[ "$output" == *"curl -fsSL https://releases.herdr.dev/app/install.sh | sh"* ]]
  [[ "$output" == *"~/Applications/Herdr.app (Apple silicon only)"* ]]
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

@test "install.sh installs nothing: no download, no app" {
  # a command at the start of a line (the install line is only in user_message's text)
  not grep -nE '^[[:space:]]*(curl|brew|open|cp|ln|sh|ditto) ' "$PKG/install.sh"
  not grep -q "^cask\|^brew" "$PKG/package.yml"
}
