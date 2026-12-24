#!/usr/bin/env bats
# bosun's app: its Minitest suite and RuboCop (the bundle's test and development groups), the
# launcher's install, check and uninstall of the bundle's place, and agm's adapter. The suite's
# own fake Messages API (test/support/fake_api.rb) stands for the real one: no real call.
# Run: timeout 600 bats packages/bosun/tests/app.bats </dev/null

load helper

setup() { bosun_app; }

_bundle() {
  BUNDLE_GEMFILE="$APP/Gemfile" BUNDLE_PATH="$BUNDLE" BUNDLE_APP_CONFIG="$BUNDLE/.bundle" BUNDLE_WITHOUT= \
    HOME="$BATS_TEST_TMPDIR" XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config" XDG_STATE_HOME="$BATS_TEST_TMPDIR/state" \
    PATH="${RUBY%/*}:/usr/bin:/bin" https_proxy=http://127.0.0.1:9 no_proxy=127.0.0.1,localhost \
    "${RUBY%/*}/bundle" "$@"
}

@test "the Minitest suite passes" {
  cd "$APP"
  run _bundle exec rake test
  [ "$status" -eq 0 ] || { echo "$output" | tail -40; false; }
  [[ "$output" == *" 0 failures, 0 errors"* ]] || { echo "$output" | tail -20; false; }
}

@test "RuboCop: no offenses" {
  _bundle exec rubocop --version >/dev/null 2>&1 || skip "no RuboCop in the bundle (its development group)"
  cd "$APP"
  run _bundle exec rubocop
  [ "$status" -eq 0 ] || { echo "$output" | tail -40; false; }
}

@test "the launcher: __check says where the gems go; no Ruby: 69, said; an unknown __ command: 64" {
  L="$BATS_TEST_DIRNAME/../home/.local/bin/bosun"
  run env HOME="$BATS_TEST_TMPDIR" XDG_DATA_HOME="$BATS_TEST_TMPDIR/data" BOSUN_RUBY="$RUBY" "$L" __check
  [ "$status" -eq 0 ] && [[ "$output" == *"bosun's gems in ~/data/bosun/bundle"* ]] || { echo "$output"; false; }
  run env HOME="$BATS_TEST_TMPDIR" BOSUN_RUBY=/nonexistent "$L" --help
  [ "$status" -eq 69 ] && [[ "$output" == *"no Ruby"* ]]
  run env HOME="$BATS_TEST_TMPDIR" BOSUN_RUBY="$RUBY" "$L" __nope
  [ "$status" -eq 64 ]
  # __uninstall takes its bundle away, and nothing else
  mkdir -p "$BATS_TEST_TMPDIR/data/bosun/bundle/x" "$BATS_TEST_TMPDIR/data/other"
  run env HOME="$BATS_TEST_TMPDIR" XDG_DATA_HOME="$BATS_TEST_TMPDIR/data" "$L" __uninstall
  [ "$status" -eq 0 ] && [ ! -e "$BATS_TEST_TMPDIR/data/bosun" ] && [ -d "$BATS_TEST_TMPDIR/data/other" ]
}

@test "the launcher runs the app: --help on its bundle" {
  run env HOME="$BATS_TEST_TMPDIR" BOSUN_RUBY="$RUBY" BOSUN_BUNDLE_PATH="$BUNDLE" "$BATS_TEST_DIRNAME/../home/.local/bin/bosun" --help
  [ "$status" -eq 0 ] && [[ "$output" == *"--headless"* ]] || { echo "$output"; false; }
}

@test "agm's adapter: hooks check and sync and guard check in place; mcp and others 69; none: 64" {
  A="$BATS_TEST_DIRNAME/../home/.local/lib/agm.d/bosun/adapter"
  run "$A" hooks check
  [ "$status" -eq 0 ] && [[ "$output" == *"agm hook run"* ]]
  run "$A" hooks sync
  [ "$status" -eq 0 ]
  run "$A" guard check
  [ "$status" -eq 0 ] && [[ "$output" == *before-edit* ]]
  run "$A" mcp list /tmp
  [ "$status" -eq 69 ]
  run "$A"
  [ "$status" -eq 64 ]
}
