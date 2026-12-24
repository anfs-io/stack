#!/usr/bin/env bats
# anfs/bash's hooks and your own rc files: pre_install moves one aside as .pre-ppm (the next past
# the newest .pre-ppm.<n> when there is one), post_remove puts the newest back once the package's
# link is gone. install.sh sourced in a temp HOME with every XDG_* inside it; os() says linux, so
# the macOS login-shell steps are not reached.
# Run: bats packages/bash/tests/backup.bats </dev/null

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)"
  T=$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)
  export HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" XDG_DATA_HOME="$T/home/.local/share"
  export XDG_STATE_HOME="$T/home/.local/state" XDG_CACHE_HOME="$T/home/.cache"
  mkdir -p "$HOME"
  os() { echo linux; }
  user_message() { printf 'msg %s\n' "$*"; }
  source "$PKG/install.sh"
}

@test "install moves the distro's rc to .pre-ppm; remove puts it back" {
  echo distro > "$HOME/.bashrc"
  run pre_install
  [[ "$output" == *".bashrc -> .bashrc.pre-ppm"* ]]
  [ "$(cat "$HOME/.bashrc.pre-ppm")" = distro ]
  [ ! -e "$HOME/.bashrc" ]
  run post_remove
  [ "$(cat "$HOME/.bashrc")" = distro ]
  [ ! -e "$HOME/.bashrc.pre-ppm" ]
}

@test "your own rc moved aside on a reinstall is the one remove puts back, the distro's stays beside it" {
  echo distro > "$HOME/.bashrc"
  pre_install
  echo mine > "$HOME/.bashrc"
  run pre_install
  [[ "$output" == *".bashrc -> .bashrc.pre-ppm.1"* ]]
  echo later > "$HOME/.bashrc"
  pre_install
  [ "$(cat "$HOME/.bashrc.pre-ppm.2")" = later ]
  run post_remove
  [[ "$output" == *"from .bashrc.pre-ppm.2"* ]]
  [ "$(cat "$HOME/.bashrc")" = later ]
  [ "$(cat "$HOME/.bashrc.pre-ppm")" = distro ]
  [ "$(cat "$HOME/.bashrc.pre-ppm.1")" = mine ]
}

@test "numbers compare as numbers (.pre-ppm.10 is newer than .pre-ppm.9), and a gap is not reused" {
  echo a > "$HOME/.bash_profile.pre-ppm.9"
  echo b > "$HOME/.bash_profile.pre-ppm.10"
  echo c > "$HOME/.bash_profile"
  pre_install
  [ "$(cat "$HOME/.bash_profile.pre-ppm.11")" = c ]
  [ ! -e "$HOME/.bash_profile.pre-ppm" ]
  post_remove
  [ "$(cat "$HOME/.bash_profile")" = c ]
  post_remove
  [ "$(cat "$HOME/.bash_profile")" = c ]
  [ "$(cat "$HOME/.bash_profile.pre-ppm.10")" = b ]
}

@test "remove leaves an rc that is there (the package's link, or yours) and its backups alone" {
  echo distro > "$HOME/.bashrc.pre-ppm"
  ln -s /nonexistent "$HOME/.bashrc"
  echo yours > "$HOME/.bash_login"
  echo old > "$HOME/.bash_login.pre-ppm"
  run post_remove
  [ -z "$output" ]
  [ -L "$HOME/.bashrc" ]
  [ "$(cat "$HOME/.bash_login")" = yours ]
  [ -e "$HOME/.bashrc.pre-ppm" ] && [ -e "$HOME/.bash_login.pre-ppm" ]
}
