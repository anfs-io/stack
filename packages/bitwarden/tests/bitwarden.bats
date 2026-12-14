#!/usr/bin/env bats
# stack/bitwarden: what it declares (a vsm backend, bw, its onboarding questions) and that its
# onboarding step does nothing yet. The walk over it (collect, apply) is in stack/git's
# tests/onboard.bats. No bw, no network.
# Run: bats packages/bitwarden/tests/bitwarden.bats

not() { ! "$@"; }

setup() {
  PKG="$BATS_TEST_DIRNAME/.."
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  mkdir -p "$HOME"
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

@test "applying the step is a stub: it says so, runs no bw, writes nothing" {
  onboard_state() { echo "state $1"; }
  onboard_detail() { echo "detail $*"; }
  onboard_opt() { case "$1" in bitwarden-email) echo ada@example.com ;; bitwarden-folder) echo ada-dev ;; esac; }
  bw() { echo "bw ran" >&2; return 1; }
  source "$PKG/install.sh"
  run onboard_bitwarden
  [ "$status" -eq 1 ]
  [[ "$output" == *"state optional"* ]]
  [[ "$output" == *"Bitwarden integration: vsm/05 (not built yet); ada@example.com, folder ada-dev"* ]]
  [[ "$output" != *"bw ran"* ]]
  [ -z "$(ls -A "$HOME")" ]
}
