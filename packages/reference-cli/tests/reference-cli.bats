#!/usr/bin/env bats
# anfs/reference-cli over anfs/cli (anfs-k0ski): readline's vi mode, bat as the pager and its
# helpers in both shells; removed, none of them. The snippets sourced with bat stubbed.
#   bats packages/reference-cli/tests </dev/null

setup() {
  STACK="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
  PKG="$STACK/packages/reference-cli"
  STUB="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$STUB"
  printf '#!/bin/sh\nexit 0\n' > "$STUB/bat"
  printf '#!/bin/sh\nexit 0\n' > "$STUB/fzf"
  chmod +x "$STUB/bat" "$STUB/fzf"
  BASH_BIN="$(command -v bash)"
  [ -x /opt/homebrew/bin/bash ] && BASH_BIN=/opt/homebrew/bin/bash
}

load_both() {
  env -i HOME="$BATS_TEST_TMPDIR" PATH="$STUB:/usr/bin:/bin" "$1" -c \
    ". '$STACK/packages/cli/home/.config/sh/20-tools/cli.sh'; $2 $3"
}

@test "readline in vi mode; PAGER, ff, bata, tsa, ip_addr and xt in bash and zsh" {
  grep -qx 'set editing-mode vi' "$PKG/home/.inputrc"
  for sh in "$BASH_BIN" zsh; do
    command -v "$sh" >/dev/null || continue
    run load_both "$sh" ". '$PKG/home/.config/sh/20-tools/reference-cli.sh'; . '$PKG/home/.config/sh/30-ui/reference-cli.sh';" \
      'echo "$PAGER"; for f in bata tsa tsac tsap ip_addr xt; do type "$f" >/dev/null || echo "no $f"; done; alias ff'
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = bat ]
    [[ "${lines[1]}" == *"fzf --filter"* ]]
    [ "${#lines[@]}" -eq 2 ]
  done
}

@test "without it, anfs/cli alone sets no pager and no helper" {
  run load_both "$BASH_BIN" "" 'echo "pager=${PAGER-unset}"; type bata 2>/dev/null || echo no-bata'
  [ "${lines[0]}" = pager=unset ]
  [ "${lines[1]}" = no-bata ]
}
