#!/usr/bin/env bats
# install.sh: the vendor installer at least at the pin (never a downgrade), ppm upgrade's hooks (the
# newest release, read-only check first), and the removal (the
# core stopped only when the person says so, the installer's files taken out, state kept).
# Run: timeout 300 bats packages/herdr/tests </dev/null

load helper
setup() { herdr_setup; }

pin() { sed -n 's/^HERDR_CORE_MIN=//p' "$PKG/install.sh"; }

@test "the pin is a release version" {
  [[ "$(pin)" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

@test "no core: post_install runs the vendor installer for the pin into ~/.local/bin" {
  run hook post_install
  [ "$status" -eq 0 ]
  grep -q "^curl -fsSL https://releases.herdr.dev/core/install.sh -o " "$STATE/log"
  grep -qx "installer HC_VERSION=$(pin) HC_INSTALL_DIR=$HOME/.local/bin" "$STATE/log"
  [ -x "$HOME/.local/bin/herdr-core" ] && [ -L "$HOME/.local/bin/hc" ]
  [[ "$output" == *"msg: herdr-core $(pin) (hc)"* ]]
  [[ "$output" == *"hca pi"* ]]
}

@test "a core at the pin or newer is left alone: no download, no installer" {
  installed_core "$(pin)"
  run hook post_install
  [ "$status" -eq 0 ]
  not grep -q "^curl" "$STATE/log"
  [[ "$output" == *"debug: herdr-core $(pin) is at least $(pin)"* ]]

  installed_core 9.0.0
  : > "$STATE/log"
  run hook post_install
  not grep -q "^curl" "$STATE/log"
  [[ "$output" == *"herdr-core 9.0.0 (hc)"* ]]
}

@test "Linux, linger off: the message says the core ends at the last logout, and how to keep it" {
  installed_core "$(pin)"
  echo Linux > "$STATE/uname"
  echo no > "$STATE/linger"
  run hook post_install
  [ "$status" -eq 0 ]
  grep -qx "loginctl show-user $(id -un) -p Linger --value" "$STATE/log"
  [[ "$output" == *"Linger is off for $(id -un)"*"sudo loginctl enable-linger -- $(id -un)"* ]]
  # linger on, or macOS: no word of it
  echo yes > "$STATE/linger"
  run hook post_install
  [[ "$output" != *Linger* ]]
  echo Darwin > "$STATE/uname"; echo no > "$STATE/linger"
  run hook post_install
  [[ "$output" != *Linger* ]]
}

@test "an older core is brought up to the pin (the installer updates it in place)" {
  installed_core 0.1.9
  run hook post_install
  [ "$status" -eq 0 ]
  grep -qx "installer HC_VERSION=$(pin) HC_INSTALL_DIR=$HOME/.local/bin" "$STATE/log"
  [[ "$output" == *"herdr-core $(pin) (hc)"* ]]
}

@test "versions compare per number, not as text (0.1.100 is newer than 0.1.23)" {
  run "$HOOK_BASH" -c 'source "$1/install.sh"
    _herdr_version_ge 0.1.100 0.1.23 && _herdr_version_ge 0.2.0 0.1.99 && _herdr_version_ge 0.1.23 0.1.23 &&
    ! _herdr_version_ge 0.1.9 0.1.23 && ! _herdr_version_ge 0.0.99 0.1.0' _ "$PKG"
  [ "$status" -eq 0 ]
}

@test "another program's hc on PATH is not taken for herdr-core" {
  printf '#!/bin/sh\necho "hc 3.1 (herbstluftwm)"\n' > "$STUBS/hc"
  chmod +x "$STUBS/hc"
  run hook post_install
  grep -q "^installer HC_VERSION=$(pin)" "$STATE/log"
}

@test "a failed download or installer is a ppm_fail, not a crash" {
  CURL_FAIL=1 run hook post_install
  [ "$status" -eq 0 ]
  [[ "$output" == *"fail: anfs/herdr: could not download the herdr-core installer"* ]]
  not grep -q "^installer" "$STATE/log"

  INSTALLER_FAIL=1 run hook post_install
  [[ "$output" == *"fail: anfs/herdr: the herdr-core installer failed"* ]]
  [[ "$output" != *"msg:"* ]]
}

@test "remove, core not running: no question, the installer's files go, state and config stay" {
  installed_core "$(pin)"
  mkdir -p "$HOME/.local/state/herdr-core/default" "$HOME/.config/herdr-core"
  run hook pre_remove
  [ "$status" -eq 0 ]
  not grep -q "hc server" "$STATE/log"
  run hook post_remove
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.local/bin/herdr-core" ] && [ ! -L "$HOME/.local/bin/hc" ]
  [ ! -e "$HOME/.local/share/herdr-core" ]
  [ -d "$HOME/.local/state/herdr-core/default" ] && [ -d "$HOME/.config/herdr-core" ]
  [[ "$output" == *"state (~/.local/state/herdr-core) and config (~/.config/herdr-core) are kept"* ]]
}

@test "remove, core running, no terminal and no -y: refused, the core runs on, nothing removed" {
  installed_core "$(pin)"
  touch "$STATE/running"
  run hook pre_remove
  [ "$status" -eq 1 ]
  [[ "$output" == *"Pass -y to stop it"* ]]
  not grep -q "hc server stop" "$STATE/log"
  [ -e "$STATE/running" ] && [ -x "$HOME/.local/bin/herdr-core" ]
}

@test "remove -y, core running: the core is stopped, then the files go" {
  installed_core "$(pin)"
  touch "$STATE/running"
  YES=true run hook pre_remove
  [ "$status" -eq 0 ]
  grep -qx "hc server stop" "$STATE/log"
  run hook post_remove
  [ ! -e "$HOME/.local/bin/herdr-core" ] && [ ! -e "$HOME/.local/share/herdr-core" ]
}

@test "remove -f past a refusal: a core still running keeps its files, and says how to finish" {
  installed_core "$(pin)"
  touch "$STATE/running"
  run hook post_remove
  [ "$status" -eq 0 ]
  [ -x "$HOME/.local/bin/herdr-core" ] && [ -d "$HOME/.local/share/herdr-core" ]
  [[ "$output" == *"still running, so its files stay"* ]]
}

@test "an hc that is not the installer's link is never removed" {
  installed_core "$(pin)"
  rm "$HOME/.local/bin/hc"
  printf '#!/bin/sh\n' > "$HOME/.local/bin/hc"
  run hook post_remove
  [ -f "$HOME/.local/bin/hc" ]
  ln -sf /usr/bin/true "$HOME/.local/bin/hc"
  installed_core "$(pin)"
  ln -sf /usr/bin/true "$HOME/.local/bin/hc"
  run hook post_remove
  [ -L "$HOME/.local/bin/hc" ]
}

@test "a reinstall (ppm install -r) runs the remove hooks: the core and its files stay" {
  installed_core "$(pin)"
  touch "$STATE/running"
  KEEP_TRACKER=true run hook pre_remove
  [ "$status" -eq 0 ]
  KEEP_TRACKER=true run hook post_remove
  not grep -q "hc server" "$STATE/log"
  [ -x "$HOME/.local/bin/herdr-core" ] && [ -e "$STATE/running" ]
}

@test "the running check looks for this user's core or holders" {
  run "$HOOK_BASH" -c 'source "$1/install.sh"; _herdr_core_running' _ "$PKG"
  grep -q "^pgrep -u $(id -u) -f (^|/)(hc|herdr-core) (serve|hold)( |\$)" "$STATE/log"
}

@test "upgrade_check: says installed and newest when a newer release is out, nothing when current; reads only" {
  installed_core 0.1.23
  echo 0.1.24 > "$STATE/latest"
  run hook upgrade_check
  [ "$status" -eq 0 ]
  [ "$output" = "herdr-core 0.1.23 0.1.24" ]
  grep -q "^curl -fsSL https://releases.herdr.dev/core/latest.json$" "$STATE/log"
  not grep -q "^installer" "$STATE/log"
  [ "$(cat "$STATE/version")" = 0.1.23 ]

  echo 0.1.23 > "$STATE/latest"
  run hook upgrade_check
  [ "$status" -eq 0 ] && [ -z "$output" ]
  # a core newer than the release server's (hc update --from a build) is not a downgrade
  echo 0.1.9 > "$STATE/latest"
  run hook upgrade_check
  [ -z "$output" ]
}

@test "upgrade_check: no core is nothing to upgrade (installing is post_install's), and no download" {
  echo 0.1.24 > "$STATE/latest"
  run hook upgrade_check
  [ "$status" -eq 0 ] && [ -z "$output" ]
  not grep -q "^curl" "$STATE/log"
}

@test "upgrade_check: the release server unreachable is a failure, not 'current'" {
  installed_core 0.1.23
  CURL_FAIL=1 run hook upgrade_check
  [ "$status" -ne 0 ]
  [[ "$output" == *"could not read https://releases.herdr.dev/core/latest.json"* ]]
}

@test "upgrade: the vendor installer for the newest release; nothing when current" {
  installed_core 0.1.23
  echo 0.1.30 > "$STATE/latest"
  run hook upgrade
  [ "$status" -eq 0 ]
  grep -qx "installer HC_VERSION=0.1.30 HC_INSTALL_DIR=$HOME/.local/bin" "$STATE/log"
  [ "$(cat "$STATE/version")" = 0.1.30 ]

  : > "$STATE/log"
  run hook upgrade
  [ "$status" -eq 0 ]
  not grep -q "^installer" "$STATE/log"
  [[ "$output" == *"debug: herdr-core 0.1.30 is the newest"* ]]
}

@test "upgrade: an unreachable server or a failed installer is a ppm_fail and a non-zero exit" {
  installed_core 0.1.23
  echo 0.1.30 > "$STATE/latest"
  CURL_FAIL=1 run hook upgrade
  [ "$status" -ne 0 ]
  [[ "$output" == *"fail: anfs/herdr: could not read"* ]]
  INSTALLER_FAIL=1 run hook upgrade
  [ "$status" -ne 0 ]
  [[ "$output" == *"fail: anfs/herdr: the herdr-core installer failed"* ]]
}
