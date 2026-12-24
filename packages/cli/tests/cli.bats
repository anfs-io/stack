#!/usr/bin/env bats
# anfs/cli, a framework package (anfs-k0ski): the tools and fzf's key bindings, no one's aliases,
# functions, pager or readline keys. Each snippet is sourced in bash and zsh with the tools absent
# and with bat and fzf stubbed.
# Run: bats packages/cli/tests </dev/null

setup() {
  PKG="$BATS_TEST_DIRNAME/.."
  STUB="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$STUB"
  BASH_BIN="$(command -v bash)"
  [ -x /opt/homebrew/bin/bash ] && BASH_BIN=/opt/homebrew/bin/bash
}

# <shell> <ANFS_SHELL> <script>: both snippets sourced, then the script, PATH the stubs and /usr/bin:/bin
in_shell() {
  local sh=$1 name=$2 script=$3
  env -i HOME="$BATS_TEST_TMPDIR" PATH="$STUB:/usr/bin:/bin" "$sh" -c \
    "ANFS_SHELL=$name; . '$PKG/home/.config/sh/20-tools/cli.sh'; . '$PKG/home/.config/sh/30-ui/cli.sh'; $script"
}

@test "no tools: both snippets load in bash and zsh, set nothing and say nothing" {
  for pair in "$BASH_BIN bash" "zsh zsh"; do
    set -- $pair
    command -v "$1" >/dev/null || continue
    # zsh's own two (run-help, which-command) are the shell's
    run in_shell "$1" "$2" 'alias | grep -v -e ^run-help= -e ^which-command=; echo "pager=${PAGER-unset}"'
    [ "$status" -eq 0 ]
    [ "$output" = "pager=unset" ]
  done
}

@test "batcat alone: bat names it; fzf's bindings come from fzf" {
  printf '#!/bin/sh\nexit 0\n' > "$STUB/batcat"
  printf '#!/bin/sh\n[ "$1" = --bash ] || [ "$1" = --zsh ] && echo "fzf_loaded=$1"\n' > "$STUB/fzf"
  chmod +x "$STUB/batcat" "$STUB/fzf"
  run in_shell "$BASH_BIN" bash 'alias bat; echo "$fzf_loaded"'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "alias bat='batcat'" ]
  [ "${lines[1]}" = "--bash" ]
}

@test "the framework ships no alias, function, pager or readline keys of anyone's" {
  [ ! -e "$PKG/home/.inputrc" ]
  ! grep -nE '^(alias|export PAGER|[a-z_]+\(\))' "$PKG/home/.config/sh/20-tools/cli.sh" "$PKG/home/.config/sh/30-ui/cli.sh" | grep -v 'alias bat=batcat'
}
