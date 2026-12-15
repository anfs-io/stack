#!/usr/bin/env bats
# chorus timer: the daily reports' user timer, written and loaded (launchctl and systemctl are
# stubs that record their calls: nothing is ever loaded). Run: bats packages/chorus/tests/timer.bats </dev/null

load helper
setup() {
  chorus_setup
  report_fixture
  for t in launchctl systemctl; do
    printf '#!/usr/bin/env bash\necho "%s $*" >> "$BATS_TEST_TMPDIR/calls"\n[[ "$1 $2" != "print gui/"* && "$*" != *is-active* ]] || [[ -e "$BATS_TEST_TMPDIR/loaded" ]]\n' "$t" > "$BATS_TEST_TMPDIR/bin/$t"
    chmod +x "$BATS_TEST_TMPDIR/bin/$t"
  done
}

@test "macOS: a launchd agent at --at, running tech and summary for the project; loaded" {
  export CHORUS_TEST_OS=macos
  run chorus timer install --at 07:30
  [ "$status" -eq 0 ]
  f="$HOME/Library/LaunchAgents/io.anfs.chorus-report.plist"
  [ -f "$f" ]
  grep -q '<key>Hour</key><integer>7</integer>' "$f"
  grep -q '<key>Minute</key><integer>30</integer>' "$f"
  grep -q "<string>$HOME/.local/bin/chorus</string>" "$f"
  grep -q "launchctl bootstrap gui/$(id -u) $f" "$BATS_TEST_TMPDIR/calls"
  plutil -lint "$f" >/dev/null 2>&1 || [ "$(uname)" != Darwin ]
  touch "$BATS_TEST_TMPDIR/loaded"
  run chorus timer status --json
  [ "$(jf "$output" .status)" = loaded ]
  [ "$(jf "$output" .at)" = 07:30 ]
  [ "$(jf "$output" .command)" = "$HOME/.local/bin/chorus report new tech summary --notify --project anfs" ]
}

@test "Linux: a systemd user service and timer (18:00 by default), enabled" {
  run chorus timer install
  [ "$status" -eq 0 ]
  d="$HOME/.config/systemd/user"
  grep -qx "ExecStart=$HOME/.local/bin/chorus report new tech summary --notify --project anfs" "$d/chorus-report.service"
  grep -qx 'OnCalendar=\*-\*-\* 18:00:00' "$d/chorus-report.timer"
  grep -qx 'Persistent=true' "$d/chorus-report.timer"
  grep -q "systemctl --user enable --now chorus-report.timer" "$BATS_TEST_TMPDIR/calls"
  run chorus timer status
  [[ "$output" == *"not loaded"* ]]
  [[ "$output" == *"18:00"* ]]
}

@test "-n writes and loads nothing; a bad --at is 64" {
  run chorus timer install -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"would write"*"daily at 18:00"* ]]
  [ ! -e "$HOME/.config/systemd" ] && [ ! -e "$BATS_TEST_TMPDIR/calls" ]
  run chorus timer install --at 25:00
  [ "$status" -eq 64 ]
}

@test "remove asks, then unloads and deletes; nothing there is no error" {
  run chorus timer remove
  [ "$status" -eq 0 ]
  [[ "$output" == *"no daily timer"* ]]
  chorus timer install
  run chorus timer remove
  [ "$status" -eq 77 ]
  run chorus timer remove -y
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.config/systemd/user/chorus-report.service" ] && [ ! -e "$HOME/.config/systemd/user/chorus-report.timer" ]
  grep -q "systemctl --user disable --now chorus-report.timer" "$BATS_TEST_TMPDIR/calls"
  run chorus timer status
  [[ "$output" == *"missing"* ]]
}
