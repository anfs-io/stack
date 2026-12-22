#!/usr/bin/env bats
# sh/20-tools/ssh.sh: the ssh wrapper and its hooks (ssh.connecting, ssh.disconnected; ADR
# anfs-001). Each case runs a small script under bash 5.2+ (Homebrew's when present) and under
# `zsh -f`, and expects the same output from each. A stub `ssh` on PATH prints its argv; nothing
# connects anywhere.
# Run: bats packages/ssh/tests/wrapper.bats

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SSH_SH="$PKG/home/.config/sh/20-tools/ssh.sh"
  # anfs/anfs's 10-lib (the hooks, anfs_complete): ANFS_TEST_LIB's checkout (its lib/anfs), else
  # the core checkout beside this one, else the installed one
  local lib="$HOME/.config/sh/10-lib"
  if [ -n "${ANFS_TEST_LIB:-}" ]; then
    lib="$ANFS_TEST_LIB/../../../packages/anfs/home/.config/sh/10-lib"
  elif [ -f "$PKG/../../../core/packages/anfs/home/.config/sh/10-lib/anfs-shell.sh" ]; then
    lib="$PKG/../../../core/packages/anfs/home/.config/sh/10-lib"
  fi
  HOOKS="$lib/anfs-hooks.sh"
  SHELL_LIB="$lib/anfs-shell.sh"
  [ -f "$HOOKS" ] || skip "anfs/anfs's anfs-hooks.sh is not at $HOOKS"
  [ -f "$SHELL_LIB" ] || skip "anfs/anfs's anfs-shell.sh is not at $SHELL_LIB"
  S="$BATS_TEST_TMPDIR/script"
  E="$BATS_TEST_TMPDIR/expected"
  STUB="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$STUB"
  cat > "$STUB/ssh" <<'EOF'
#!/bin/sh
case "$1" in -G) echo G >> "$STUB_LOG"; printf 'user me\nhostname %s.resolved\nport 22\n' "$2"; exit 0 ;; esac
echo "ssh: $*"
exit "${STUB_STATUS:-0}"
EOF
  chmod +x "$STUB/ssh"
  export STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
  BASH5=bash
  [ -x "${HOMEBREW_PREFIX:-/nonexistent}/bin/bash" ] && BASH5="$HOMEBREW_PREFIX/bin/bash"
}

# The script on stdin, after lines that set $hooks and $ssh_sh (the files to source) and source
# core's anfs-shell.sh, as the rc's 10-lib/ band would (ANFS_SHELL unset: anfs_complete does nothing)
script() {
  { printf 'hooks=%q; ssh_sh=%q; . %q\n' "$HOOKS" "$SSH_SH" "$SHELL_LIB"; cat; } > "$S"
}

expect() {
  cat > "$E"
}

# Run the script under bash and zsh; each one's output (stdout and stderr) must be the expected
both() {
  local sh out
  "$BASH5" -c '[ "${BASH_VERSINFO[0]}${BASH_VERSINFO[1]}" -ge 52 ]' || skip "$BASH5 is older than 5.2"
  command -v zsh >/dev/null || skip "no zsh"
  for sh in bash zsh; do
    if [ "$sh" = bash ]; then
      out=$(PATH="$STUB:$PATH" "$BASH5" --norc --noprofile "$S" 2>&1)
    else
      out=$(PATH="$STUB:$PATH" zsh -f "$S" 2>&1)
    fi
    if [ "$out" != "$(cat "$E")" ]; then
      echo "under $sh:"
      diff <(printf '%s\n' "$out") "$E"
      return 1
    fi
  done
}

@test "without handlers ssh runs the real ssh with its arguments, and returns its status" {
  script <<'SH'
. "$hooks"; . "$ssh_sh"
STUB_STATUS=5 ssh -p 2222 vm1 'echo hi'
echo "ret=$?"
SH
  expect <<'OUT'
ssh: -p 2222 vm1 echo hi
ret=5
OUT
  both
}

@test "ssh.connecting handlers add options and environment for the ssh process only" {
  script <<'SH'
. "$hooks"; . "$ssh_sh"
h() { ssh_opts+=(-o SendEnv=FOO); ssh_env+=("FOO=a b"); }
anfs_hook_add ssh.connecting h
_ssh_next() { echo "next: $* FOO=${FOO-unset}"; }
ssh vm1 uptime
echo "after: FOO=${FOO-unset}"
SH
  expect <<'OUT'
next: -o SendEnv=FOO vm1 uptime FOO=a b
after: FOO=unset
OUT
  both
}

@test "a connecting handler's non-zero stops the rest and the connection; disconnected gets it" {
  script <<'SH'
. "$hooks"; . "$ssh_sh"
no() { echo "no: $*"; return 3; }
later() { echo "later ran"; }
done_() { echo "disconnected: $1"; }
anfs_hook_add ssh.connecting no
anfs_hook_add ssh.connecting later
anfs_hook_add ssh.disconnected done_
_ssh_next() { echo "SHOULD NOT RUN"; }
ssh vm1
echo "ret=$?"
SH
  expect <<'OUT'
no: vm1
disconnected: 3
ret=3
OUT
  both
}

@test "disconnected handlers all run, in the order added, with ssh's status" {
  script <<'SH'
. "$hooks"; . "$ssh_sh"
c1() { echo "one $1"; return 1; }
c2() { echo "two $1"; }
anfs_hook_add ssh.disconnected c1
anfs_hook_add ssh.disconnected c2
STUB_STATUS=42 ssh vm1
echo "ret=$?"
SH
  expect <<'OUT'
ssh: vm1
one 42
two 42
ret=42
OUT
  both
}

@test "--no-op skips both hooks and never reaches ssh; bare ssh runs none" {
  script <<'SH'
. "$hooks"; . "$ssh_sh"
h() { echo "handler: $*"; }
anfs_hook_add ssh.connecting h
anfs_hook_add ssh.disconnected h
ssh --no-op vm1 uptime
ssh vm1 --no-op
STUB_STATUS=255 ssh | tr -d ' '
STUB_STATUS=255 ssh >/dev/null
echo "ret=$?"
SH
  expect <<'OUT'
ssh: vm1 uptime
ssh: vm1
ssh:
ret=255
OUT
  both
}

@test "an ssh function defined before is chained, not clobbered" {
  script <<'SH'
ssh() { echo "PREEXISTING got: $*"; }
. "$hooks"; . "$ssh_sh"
h() { ssh_opts+=(-A); }
anfs_hook_add ssh.connecting h
ssh vm1
type _ssh_next >/dev/null && echo "_ssh_next defined"
SH
  expect <<'OUT'
PREEXISTING got: -A vm1
_ssh_next defined
OUT
  both
}

@test "an ssh function defined after the rc is adopted at the first prompt, keeping \$?" {
  script <<'SH'
. "$hooks"; . "$ssh_sh"
h() { ssh_opts+=(-A); }
anfs_hook_add ssh.connecting h
ssh() { echo "LATER got: $*"; }       # Ghostty's integration, after the rc
(exit 9); _ssh_prompt; echo "status kept: $?"
ssh vm1
ssh() { echo "redefined again"; }      # only the first prompt adopts
_ssh_prompt
ssh vm1
SH
  expect <<'OUT'
status kept: 9
LATER got: -A vm1
redefined again
OUT
  both
}

@test "the first-prompt hook is registered once, in the shell's own prompt hook list" {
  script <<'SH'
. "$hooks"; . "$ssh_sh"; . "$ssh_sh"
if [ -n "${ZSH_VERSION-}" ]; then echo "${precmd_functions[*]}"; else echo "${PROMPT_COMMAND[*]}"; fi
SH
  expect <<'OUT'
_ssh_prompt
OUT
  both
}

@test "sourcing again keeps the chain and does not recurse" {
  script <<'SH'
ssh() { echo "first: $*"; }
. "$hooks"; . "$ssh_sh"; . "$ssh_sh"
_ssh_adopt; _ssh_prompt; . "$ssh_sh"
ssh vm1
SH
  expect <<'OUT'
first: vm1
OUT
  both
}

@test "without core's hooks ssh still runs, unmodified" {
  script <<'SH'
. "$ssh_sh"
ssh vm1
echo "ret=$?"
SH
  expect <<'OUT'
ssh: vm1
ret=0
OUT
  both
}

@test "ssh_host_arg finds the host past options and their values" {
  script <<'SH'
. "$ssh_sh"
ssh_host_arg -o SendEnv=X -A -J bastion prod-web1 df -h
ssh_host_arg -p 2222 user@rpi4
ssh_host_arg -oProxyJump=x -- host2 ls
ssh_host_arg -p
echo end
SH
  expect <<'OUT'
prod-web1
rpi4
host2
end
OUT
  both
}

@test "ssh_target resolves once per connection, shared by the handlers" {
  script <<'SH'
. "$hooks"; . "$ssh_sh"
a() { ssh_target "$@" && echo "a: $REPLY"; }
b() { ssh_target "$@" && echo "b: $REPLY"; }
anfs_hook_add ssh.connecting a
anfs_hook_add ssh.connecting b
_ssh_next() { :; }
ssh vm1
SH
  expect <<'OUT'
a: vm1.resolved
b: vm1.resolved
OUT
  : > "$STUB_LOG"
  both
  # two shells, one lookup each
  [ "$(wc -l < "$STUB_LOG" | tr -d ' ')" = 2 ]
}

@test "ssh.sh registers ssh-key's completion with anfs_complete, in both shells" {
  script <<'SH'
anfs_complete() { echo "anfs_complete $*"; }
. "$hooks"; . "$ssh_sh"
SH
  expect <<'OUT'
anfs_complete ssh-key
OUT
  both
}
