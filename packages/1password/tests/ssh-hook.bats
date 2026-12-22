#!/usr/bin/env bats
# sh/20-tools/op-ssh.sh: the ssh.connecting handler that forwards the service account token,
# through anfs/ssh's wrapper (sh/20-tools/ssh.sh; its own tests are packages/ssh/tests). Each case
# runs under bash 5.2+ (Homebrew's when present) and under `zsh -f`. Everything is stubbed: no
# network, no 1Password, no real ssh.
# Run: bats packages/1password/tests/ssh-hook.bats

# not <command> [args...]: succeeds when the command fails. A bare `! command` fails a test only as
# its last line (bash's errexit ignores a negated command); a call to not fails it anywhere.
not() { ! "$@"; }

setup() {
  REPO="$BATS_TEST_DIRNAME/../../.."
  SSH_SH="$REPO/packages/ssh/home/.config/sh/20-tools/ssh.sh"
  OP_SSH="$REPO/packages/1password/home/.config/sh/20-tools/op-ssh.sh"
  # anfs/anfs's hooks: ANFS_TEST_LIB's checkout (its lib/anfs), else the installed one
  HOOKS="$HOME/.config/sh/10-lib/anfs-hooks.sh"
  [ -z "${ANFS_TEST_LIB:-}" ] || HOOKS="$ANFS_TEST_LIB/../../../packages/anfs/home/.config/sh/10-lib/anfs-hooks.sh"
  [ -f "$HOOKS" ] || skip "anfs/anfs's anfs-hooks.sh is not at $HOOKS"
  # anfs/anfs's anfs-shell.sh beside it (anfs_complete, which ssh.sh calls)
  SHELL_LIB="${HOOKS%/*}/anfs-shell.sh"
  [ -f "$SHELL_LIB" ] || skip "anfs/anfs's anfs-shell.sh is not at $SHELL_LIB"
  STUB="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$STUB"
  BASH5=bash
  [ -x "${HOMEBREW_PREFIX:-/nonexistent}/bin/bash" ] && BASH5="$HOMEBREW_PREFIX/bin/bash"
  "$BASH5" -c '[ "${BASH_VERSINFO[0]}${BASH_VERSINFO[1]}" -ge 52 ]' || skip "$BASH5 is older than 5.2"
  command -v zsh >/dev/null || skip "no zsh"
}

# $1 = token fnox should return, or "" for "declared but unresolvable",
#      or "undeclared" for a directory with no such secret
#
# The token is passed through a file, never interpolated into the stub's source:
# one of the tests below feeds in a shell-injection payload, and a stub built by
# string substitution would execute it itself and report a false failure.
make_fnox() {
  printf '%s' "$1" > "$BATS_TEST_TMPDIR/token"
  cat > "$STUB/fnox" <<'EOF'
#!/usr/bin/env bash
tok=$(cat "$BATS_TEST_TMPDIR/token")
case "$1" in
  get)  [[ -z "$tok" || "$tok" == undeclared ]] && exit 1; printf '%s' "$tok"; exit 0 ;;
  list) if [[ "$tok" == undeclared ]]; then printf ' Key\n SOMETHING_ELSE\n'
        else printf ' Key\n OP_SERVICE_ACCOUNT_TOKEN\n'; fi ;;
esac
EOF
  chmod +x "$STUB/fnox"
}

# run_ssh <shell> [ssh args...]: ssh through the wrapper and op's handler, with a recording
# _ssh_next standing in for the real ssh: its argv to $ARGV_<shell>, the token it sees to $ENV_<shell>
run_ssh() {
  local sh=$1
  shift
  ARGV="$BATS_TEST_TMPDIR/argv.$sh" ENVF="$BATS_TEST_TMPDIR/env.$sh"
  local -a cmd=("$BASH5" --norc --noprofile -c)
  [ "$sh" = bash ] || cmd=(zsh -f -c)
  PATH="$STUB:$PATH" BATS_TEST_TMPDIR="$BATS_TEST_TMPDIR" run "${cmd[@]}" '
    ARGV=$1; ENVF=$2; . "$6"; . "$3"; . "$4"; . "$5"; shift 6
    _ssh_next() { printf "%s\n" "$*" > "$ARGV"; printf "%s\n" "${OP_SERVICE_ACCOUNT_TOKEN-UNSET}" > "$ENVF"; }
    ssh "$@"
  ' _ "$ARGV" "$ENVF" "$HOOKS" "$SSH_SH" "$OP_SSH" "$SHELL_LIB" "$@"
}

@test "no token declared: ssh runs unmodified and says nothing" {
  make_fnox undeclared
  for sh in bash zsh; do
    run_ssh $sh vm1 uptime
    [ "$status" -eq 0 ]
    [ "$(cat "$ARGV")" = "vm1 uptime" ]
    [ "$(cat "$ENVF")" = "UNSET" ]
    [ -z "$output" ]
  done
}

@test "token resolves: SendEnv is added and the value reaches ssh's environment" {
  make_fnox "ops_TESTTOKEN"
  for sh in bash zsh; do
    run_ssh $sh vm1
    [ "$status" -eq 0 ]
    [ "$(cat "$ARGV")" = "-o SendEnv=OP_SERVICE_ACCOUNT_TOKEN vm1" ]
    [ "$(cat "$ENVF")" = "ops_TESTTOKEN" ]
  done
}

@test "the token never appears in argv" {
  make_fnox "ops_TESTTOKEN"
  for sh in bash zsh; do
    run_ssh $sh vm1
    not grep -q "ops_TESTTOKEN" "$ARGV"
  done
}

@test "declared but unresolvable: warns, still connects, sends nothing" {
  make_fnox ""
  for sh in bash zsh; do
    run_ssh $sh vm1
    [ "$status" -eq 0 ]
    [[ "$output" == *"could not resolve OP_SERVICE_ACCOUNT_TOKEN"* ]]
    [ "$(cat "$ARGV")" = "vm1" ]
    [ "$(cat "$ENVF")" = "UNSET" ]
  done
}

@test "a token containing quotes, newlines and command substitution survives intact" {
  # The wrapper this replaced interpolated the token into a remote shell string,
  # so a single quote in it was remote code execution.
  local evil='abc'"'"'; touch '"$BATS_TEST_TMPDIR"'/pwned; echo '"'"'$(id)'
  make_fnox "$evil"
  for sh in bash zsh; do
    run_ssh $sh vm1
    [ "$status" -eq 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
    [ "$(cat "$ENVF")" = "$evil" ]
    not grep -q "pwned" "$ARGV"
  done
}

@test "--no-op skips the handler and is not passed to ssh" {
  make_fnox "ops_TESTTOKEN"
  for sh in bash zsh; do
    run_ssh $sh --no-op vm1 uptime
    [ "$status" -eq 0 ]
    [ "$(cat "$ARGV")" = "vm1 uptime" ]
    [ "$(cat "$ENVF")" = "UNSET" ]
  done
}

@test "without fnox the handler does nothing" {
  make_fnox "ops_TESTTOKEN"
  rm "$STUB/fnox"
  for sh in bash zsh; do
    run_ssh $sh vm1
    [ "$status" -eq 0 ]
    [ "$(cat "$ARGV")" = "vm1" ]
  done
}

@test "op-ssh.sh adds its handler once to ssh.connecting, with or without anfs/ssh" {
  run "$BASH5" --norc --noprofile -c '. "$1"; . "$2"; . "$2"; anfs_hook_add --list' _ "$HOOKS" "$OP_SSH"
  [ "$status" -eq 0 ]
  [ "$output" = "ssh.connecting _op_ssh_hook" ]
  run zsh -f -c '. "$1"; . "$2"; . "$2"; anfs_hook_add --list' _ "$HOOKS" "$OP_SSH"
  [ "$status" -eq 0 ]
  [ "$output" = "ssh.connecting _op_ssh_hook" ]
}
