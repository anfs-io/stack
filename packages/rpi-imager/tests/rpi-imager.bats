#!/usr/bin/env bats
# rpi-imager's profiles: list and show read rpi-image.yml; a profile with the old image.yml is
# refused, with the move (anfs-3l4nz). No disk is touched: list and show only.
# Run: timeout 120 bats packages/rpi-imager/tests/rpi-imager.bats </dev/null

setup() {
  BIN="$(cd "$BATS_TEST_DIRNAME/.." && pwd)/home/.local/bin/rpi-imager"
  T="$BATS_TEST_TMPDIR"
  export RPI_IMAGER_CONFIG_HOME="$T/profiles" RPI_IMAGER_CACHE="$T/cache"
  unset RPI_IMAGER_PROFILE_DIR RPI_IMAGER_IN_PROFILE RPI_IMAGER_FNOX_DIR
  mkdir -p "$T/bin"
  # no fnox: the profile's environment is this run's
  PATH="$T/bin:$(printf '%s' "$PATH" | tr ':' '\n' | while IFS= read -r d; do [[ -x "$d/fnox" ]] || printf '%s:' "$d"; done)"
}

# profile <name> <file>: a profile with a user-data, and its profile file named <file>
profile() {
  local d="$RPI_IMAGER_CONFIG_HOME/$1"
  mkdir -p "$d"
  printf '#cloud-config\nhostname: %s\n' "$1" > "$d/user-data"
  printf 'description: The %s Pi\nurl: https://example.invalid/pi.img.xz\n' "$1" > "$d/$2"
}

@test "list and show read a profile's rpi-image.yml" {
  profile kitchen rpi-image.yml
  run "$BIN" list
  [ "$status" -eq 0 ]
  [[ "$output" == *"kitchen"*"The kitchen Pi"* ]] || { echo "$output"; false; }
  run "$BIN" show kitchen
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"hostname: kitchen"* ]]
}

@test "a profile with the old image.yml is refused, with the move, by list, show and write" {
  profile garage image.yml
  local d="$RPI_IMAGER_CONFIG_HOME/garage"
  local want="rpi-imager: $d/image.yml is the old name of the profile file, rpi-image.yml now
next: mv $d/image.yml $d/rpi-image.yml"
  run "$BIN" show garage
  [ "$status" -eq 1 ]
  [ "$output" = "$want" ]
  run "$BIN" list
  [ "$status" -eq 1 ]
  [ "$output" = "$want" ]
  run "$BIN" write garage --dry-run
  [ "$status" -eq 1 ]
  [ "$output" = "$want" ]
  # with both, the old one is still refused: nothing reads it, so it is not left behind
  profile garage rpi-image.yml
  run "$BIN" show garage
  [ "$status" -eq 1 ]
  # moved: shown
  rm "$d/image.yml"
  run "$BIN" show garage
  [ "$status" -eq 0 ]
}

@test "the shipped example's profile file is rpi-image.yml" {
  local ex
  ex="$(cd "$BATS_TEST_DIRNAME/.." && pwd)/home/.config/rpi-imager/example"
  [ -f "$ex/rpi-image.yml" ]
  [ ! -e "$ex/image.yml" ]
}
