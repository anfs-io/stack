#!/usr/bin/env bats
# sh/20-tools/ghostty-ssh.sh: per-host colour and title over ssh, through anfs/ssh's wrapper and
# its hooks. Each case runs under bash 5.2+ (Homebrew's when present) and under `zsh -f`, and
# expects the same output from each. The escape-sequence functions are stubbed to print what they
# would set; nothing connects.
# Run: bats packages/reference-ghostty/tests/ssh-theme.bats

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
  SSH_SH="$REPO/packages/ssh/home/.config/sh/20-tools/ssh.sh"
  THEME="$REPO/packages/reference-ghostty/home/.config/sh/20-tools/ghostty-ssh.sh"
  # anfs/core's hooks: ANFS_TEST_LIB's checkout (its lib/anfs), else the installed one
  HOOKS="$HOME/.config/sh/10-lib/anfs-hooks.sh"
  [ -z "${ANFS_TEST_LIB:-}" ] || HOOKS="$ANFS_TEST_LIB/../../../packages/core/home/.config/sh/10-lib/anfs-hooks.sh"
  [ -f "$HOOKS" ] || skip "anfs/core's anfs-hooks.sh is not at $HOOKS"
  # anfs/core's anfs-shell.sh beside it (anfs_complete, which ssh.sh calls)
  SHELL_LIB="${HOOKS%/*}/anfs-shell.sh"
  [ -f "$SHELL_LIB" ] || skip "anfs/core's anfs-shell.sh is not at $SHELL_LIB"
  export GHOSTTY_SSHG_PROFILES="$BATS_TEST_TMPDIR/profiles.conf"
  cat > "$GHOSTTY_SSHG_PROFILES" <<'EOF'
# a comment
   *prod*   |  #4d0000 |  PROD: %h
*rpi*|#3d0000|
web-[0-9]* | | web %h on %h

EOF
  S="$BATS_TEST_TMPDIR/script"
  mkdir -p "$BATS_TEST_TMPDIR/work/here"
  BASH5=bash
  [ -x "${HOMEBREW_PREFIX:-/nonexistent}/bin/bash" ] && BASH5="$HOMEBREW_PREFIX/bin/bash"
}

# The script on stdin, after the files and stubs that print what the terminal would be told
script() {
  {
    printf 'cd %q; . %q; . %q; . %q; . %q\n' "$BATS_TEST_TMPDIR/work/here" "$SHELL_LIB" "$HOOKS" "$SSH_SH" "$THEME"
    cat <<'SH'
set_bg() { echo "bg $1"; }
tab_title() { echo "title $1"; }
reset_colors() { echo "reset"; }
_ssh_next() { echo "ssh $*"; }
SH
    cat
  } > "$S"
}

both() {
  local sh out
  "$BASH5" -c '[ "${BASH_VERSINFO[0]}${BASH_VERSINFO[1]}" -ge 52 ]' || skip "$BASH5 is older than 5.2"
  command -v zsh >/dev/null || skip "no zsh"
  for sh in bash zsh; do
    if [ "$sh" = bash ]; then
      out=$("$BASH5" --norc --noprofile "$S" 2>&1)
    else
      out=$(zsh -f "$S" 2>&1)
    fi
    if [ "$out" != "$(cat "$BATS_TEST_TMPDIR/expected")" ]; then
      echo "under $sh:"
      diff <(printf '%s\n' "$out") "$BATS_TEST_TMPDIR/expected"
      return 1
    fi
  done
}

expect() { cat > "$BATS_TEST_TMPDIR/expected"; }

@test "the first matching profile wins, case-insensitively, blanks trimmed; restored after" {
  script <<'SH'
ssh -p 22 me@My-PROD-db uptime
SH
  expect <<'OUT'
bg #4d0000
title PROD: My-PROD-db
ssh -p 22 me@My-PROD-db uptime
reset
title here
OUT
  both
}

@test "an empty field keeps the default; %h is replaced everywhere" {
  script <<'SH'
ssh rpi4
ssh web-3
SH
  expect <<'OUT'
bg #3d0000
title 🖥 rpi4
ssh rpi4
reset
title here
bg #001a33
title web web-3 on web-3
ssh web-3
reset
title here
OUT
  both
}

@test "no profile matches: the default look; no host: nothing set and nothing restored" {
  script <<'SH'
ssh elsewhere
ssh -V
GHOSTTY_SSHG_PROFILES=/nonexistent ssh prod1
SH
  expect <<'OUT'
bg #001a33
title 🖥 elsewhere
ssh elsewhere
reset
title here
ssh -V
bg #001a33
title 🖥 prod1
ssh prod1
reset
title here
OUT
  both
}
