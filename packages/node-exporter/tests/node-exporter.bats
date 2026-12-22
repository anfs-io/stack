#!/usr/bin/env bats
# anfs/node-exporter: what it declares (macOS, brew's node_exporter) and its hooks (the service
# written and loaded on 127.0.0.1:9100 alone, removed), in a temp HOME with every XDG directory
# inside it. launchctl and node_exporter are stubs: no service manager, no brew.
# Run: bats packages/node-exporter/tests/node-exporter.bats </dev/null

bats_require_minimum_version 1.5.0

unset ANFS_WORK ANFS_WORK_SAID

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)"
  local lib="${ANFS_TEST_LIB:-${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}}"
  [[ -f "$lib/service.sh" && -f "$lib/paths.sh" ]] || skip "anfs's libraries are not at $lib"
  T=$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)
  mkdir -p "$T/home/.local/lib" "$T/stub" "$T/tools"
  ln -s "$(cd -P "$lib" && pwd -P)" "$T/home/.local/lib/anfs"
  ln -s "$(command -v yq)" "$T/tools/yq"
  unset "${!ANFS_@}" "${!PPM_@}" "${!PCM_@}"
  export ANFS_LIB="$(cd -P "$T/home/.local/lib/anfs" && pwd)"
  export ANFS_LIB_DIR="$ANFS_LIB"   # as ppm gives a package hook the library it loaded
  export HOME="$T/home"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  export ANFS_LOG=off ANFS_EVENT_LOG=off ANFS_SERVICE_OS=macos
  printf '#!/bin/sh\necho "launchctl $*" >> "%s/calls"\n' "$T" > "$T/stub/launchctl"
  printf '#!/bin/sh\nexit 0\n' > "$T/stub/node_exporter"
  chmod +x "$T/stub/launchctl" "$T/stub/node_exporter"
  export PATH="$T/stub:$T/tools:/usr/bin:/bin"
  PLIST="$HOME/Library/LaunchAgents/io.anfs.node-exporter.plist"
}

@test "declares macOS alone and brew's node_exporter: Linux stays cim's" {
  [ "$(yq -r '.platforms | join(",")' "$PKG/package.yml")" = macos ]
  [ "$(yq -r '.brew | join(",")' "$PKG/package.yml")" = node_exporter ]
}

@test "post_install writes and loads the agent on 127.0.0.1:9100; post_remove unloads and deletes it" {
  user_message() { echo "msg $*"; }
  ppm_fail() { echo "fail $*"; return 1; }
  source "$PKG/install.sh"
  run post_install
  [ "$status" -eq 0 ]
  [ -f "$PLIST" ]
  grep -qF "<string>$T/stub/node_exporter</string>" "$PLIST"
  grep -qF '<string>--web.listen-address=127.0.0.1:9100</string>' "$PLIST"
  [ "$(grep -c 'listen-address' "$PLIST")" = 1 ]
  grep -qF "<string>$XDG_STATE_HOME/node-exporter/node-exporter.log</string>" "$PLIST"
  [ -d "$XDG_STATE_HOME/node-exporter" ]
  grep -q "^launchctl bootstrap gui/$(id -u) $PLIST" "$T/calls"
  [[ "$output" == *"msg node_exporter on http://127.0.0.1:9100/metrics"* ]]
  run post_remove
  [ "$status" -eq 0 ]
  [ ! -e "$PLIST" ]
  grep -q "^launchctl bootout gui/$(id -u)/io.anfs.node-exporter" "$T/calls"
}

@test "post_install fails, writing nothing, when brew's node_exporter is not on PATH" {
  rm "$T/stub/node_exporter"
  user_message() { :; }
  ppm_fail() { echo "fail $*"; return 1; }
  source "$PKG/install.sh"
  run post_install
  [ "$status" -ne 0 ]
  [[ "$output" == *"fail node_exporter is not on PATH"* ]]
  [ ! -e "$PLIST" ]
}
