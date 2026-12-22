#!/usr/bin/env bats
# sh/20-tools/fnox.sh: the generated global config, fnox_wrap and fnox.loaded (ADR anfs-001).
# Each case runs a small script under bash 5.2+ (Homebrew's when present) and under `zsh -f`, and
# expects the same output from each. A stub `fnox` on PATH serves values from a file; a stub `gh`
# prints its argv and whether GH_TOKEN reached it. No secret store is touched.
# Run: bats packages/fnox/tests/wrap.bats

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  FNOX_SH="$PKG/home/.config/sh/20-tools/fnox.sh"
  # anfs/anfs's events: ANFS_TEST_LIB's checkout (its lib/anfs), else the installed one
  EVENTS="$HOME/.config/sh/10-lib/anfs-events.sh"
  [ -z "${ANFS_TEST_LIB:-}" ] || EVENTS="$ANFS_TEST_LIB/../../../packages/anfs/home/.config/sh/10-lib/anfs-events.sh"
  [ -f "$EVENTS" ] || skip "anfs/anfs's anfs-events.sh is not at $EVENTS"
  # anfs/anfs's anfs-shell.sh beside it (anfs_complete, which the rc's 10-lib/ band defines)
  SHELL_LIB="${EVENTS%/*}/anfs-shell.sh"
  [ -f "$SHELL_LIB" ] || skip "anfs/anfs's anfs-shell.sh is not at $SHELL_LIB"
  S="$BATS_TEST_TMPDIR/script"
  E="$BATS_TEST_TMPDIR/expected"
  STUB="$BATS_TEST_TMPDIR/bin"
  T="$BATS_TEST_TMPDIR/t"
  mkdir -p "$STUB" "$T/config/fnox" "$T/state" "$T/home" "$T/data" "$T/cache"
  echo '[daemon]' > "$T/config/fnox/config.toml"
  # fnox: `--if-missing error get VAR` prints VAR's line of $FNOX_VALUES (VAR=value), else fails;
  # `list` prints a table of $FNOX_DECLARED's names. Each call is logged.
  cat > "$STUB/fnox" <<'EOF'
#!/bin/sh
echo "fnox $*" >> "$FNOX_LOG"
while :; do
  case $1 in --if-missing) shift 2 ;; --no-color) shift ;; *) break ;; esac
done
case $1 in
  get)
    line=$(grep "^$2=" "$FNOX_VALUES" 2>/dev/null) || { echo "Error: $2 not found" >&2; exit 1; }
    printf '%s\n' "${line#*=}" ;;
  list)
    echo " Key  Type"
    for k in $FNOX_DECLARED; do echo " $k  provider (personal)"; done ;;
  *) exit 1 ;;
esac
EOF
  cat > "$STUB/gh" <<'EOF'
#!/bin/sh
echo "gh: $* token=${GH_TOKEN-unset}"
exit "${GH_STATUS:-0}"
EOF
  chmod +x "$STUB/fnox" "$STUB/gh"
  export FNOX_LOG="$BATS_TEST_TMPDIR/fnox.log" FNOX_VALUES="$BATS_TEST_TMPDIR/values"
  export FNOX_DECLARED=GH_TOKEN
  echo 'GH_TOKEN=tok en' > "$FNOX_VALUES"
  : > "$FNOX_LOG"
  BASH5=bash
  [ -x "${HOMEBREW_PREFIX:-/nonexistent}/bin/bash" ] && BASH5="$HOMEBREW_PREFIX/bin/bash"
}

# The script on stdin, after lines that set $events and $fnox_sh (the files to source), a temp
# HOME and every XDG dir inside the test's directory
script() {
  {
    printf 'events=%q; fnox_sh=%q; . %q\n' "$EVENTS" "$FNOX_SH" "$SHELL_LIB"
    printf 'export HOME=%q XDG_CONFIG_HOME=%q XDG_STATE_HOME=%q XDG_DATA_HOME=%q XDG_CACHE_HOME=%q\n' \
      "$T/home" "$T/config" "$T/state" "$T/data" "$T/cache"
    printf 'unset FNOX_CONFIG_DIR FNOX_DAEMON_SOCKET_DIR GH_TOKEN\n'
    cat
  } > "$S"
}

expect() {
  cat > "$E"
}

# Run the script under bash and zsh; each one's output (stdout and stderr) must be the expected.
# The state dir starts empty for each shell.
both() {
  local sh out
  "$BASH5" -c '[ "${BASH_VERSINFO[0]}${BASH_VERSINFO[1]}" -ge 52 ]' || skip "$BASH5 is older than 5.2"
  command -v zsh >/dev/null || skip "no zsh"
  for sh in bash zsh; do
    rm -rf "$T/state"; mkdir -p "$T/state"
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

@test "a wrapped command gets the secret; the shell never has it" {
  script <<'SH'
. "$events"; . "$fnox_sh"
fnox_wrap gh GH_TOKEN
GH_STATUS=4 gh api user
echo "ret=$? shell=${GH_TOKEN-unset} exported=$(printenv GH_TOKEN || echo no)"
SH
  expect <<'OUT'
gh: api user token=tok en
ret=4 shell=unset exported=no
OUT
  both
}

@test "fnox_wrap chains to the function the command was, and wrapping again is a no-op" {
  script <<'SH'
. "$events"; . "$fnox_sh"
gh() { echo "mine: $* token=${GH_TOKEN-unset}"; return 3; }
fnox_wrap gh GH_TOKEN
fnox_wrap gh GH_TOKEN
gh pr list
echo "ret=$?"
SH
  expect <<'OUT'
mine: pr list token=tok en
ret=3
OUT
  both
}

@test "a declared secret that does not resolve warns once; the command runs without it" {
  : > "$FNOX_VALUES"
  script <<'SH'
. "$events"; . "$fnox_sh"
fnox_wrap gh GH_TOKEN
gh one
gh two
SH
  expect <<'OUT'
fnox: GH_TOKEN did not resolve; gh runs without it (fnox check says why)
gh: one token=unset
gh: two token=unset
OUT
  both
}

@test "a secret no config declares is skipped quietly" {
  : > "$FNOX_VALUES"
  export FNOX_DECLARED=OTHER
  script <<'SH'
. "$events"; . "$fnox_sh"
fnox_wrap gh GH_TOKEN
gh status
SH
  expect <<'OUT'
gh: status token=unset
OUT
  both
}

@test "<CMD>__<VAR> is used when declared, else <VAR>, and exported as <VAR>" {
  printf 'GH_TOKEN=plain\nGH__GH_TOKEN=for gh\nCLAUDE_CODE__GH_TOKEN=for claude-code\n' > "$FNOX_VALUES"
  export FNOX_DECLARED="GH_TOKEN GH__GH_TOKEN CLAUDE_CODE__GH_TOKEN"
  script <<'SH'
. "$events"; . "$fnox_sh"
claude-code() { echo "cc: token=${GH_TOKEN-unset} prefixed=${CLAUDE_CODE__GH_TOKEN-unset}"; }
glab() { echo "glab: token=${GH_TOKEN-unset}"; }
fnox_wrap gh GH_TOKEN
fnox_wrap claude-code GH_TOKEN
fnox_wrap glab GH_TOKEN
gh x
claude-code
glab
SH
  expect <<'OUT'
gh: x token=for gh
cc: token=for claude-code prefixed=unset
glab: token=plain
OUT
  both
}

@test "a declared prefixed name that does not resolve warns; the plain value is not used instead" {
  printf 'GH_TOKEN=plain\n' > "$FNOX_VALUES"
  export FNOX_DECLARED="GH_TOKEN GH__GH_TOKEN"
  script <<'SH'
. "$events"; . "$fnox_sh"
fnox_wrap gh GH_TOKEN
gh one
gh two
SH
  expect <<'OUT'
fnox: GH__GH_TOKEN did not resolve; gh runs without GH_TOKEN (fnox check says why)
gh: one token=unset
gh: two token=unset
OUT
  both
}

@test "wrapping again adds the new variables to one wrapper; a variable it has adds nothing" {
  printf 'GH_TOKEN=tok\nGH_HOST=host\n' > "$FNOX_VALUES"
  export FNOX_DECLARED="GH_TOKEN GH_HOST"
  script <<'SH'
. "$events"; . "$fnox_sh"
gh() { echo "mine: token=${GH_TOKEN-unset} host=${GH_HOST-unset}"; }
fnox_wrap gh GH_TOKEN
fnox_wrap gh GH_HOST GH_TOKEN
fnox_wrap gh GH_TOKEN
gh
typeset -f gh | grep -o '_fnox_wrap_run.*--'
typeset -f _fnox_next_gh | grep -c mine
SH
  expect <<'OUT'
mine: token=tok host=host
_fnox_wrap_run gh GH GH_TOKEN GH_HOST --
1
OUT
  both
}

@test "one fnox list per call; an undeclared name is never fetched" {
  export FNOX_DECLARED="GH_TOKEN"
  script <<'SH'
. "$events"; . "$fnox_sh"
fnox_wrap gh GH_TOKEN GH_HOST
gh x >/dev/null
SH
  expect </dev/null
  both
  [ "$(cat "$FNOX_LOG")" = "$(printf 'fnox --no-color list --sources\nfnox --if-missing error get GH_TOKEN\n%.0s' 1 2)" ]
}

@test "without fnox on PATH the command runs as it is" {
  rm "$STUB/fnox"
  script <<'SH'
. "$events"; . "$fnox_sh"
fnox_wrap gh GH_TOKEN
gh status
echo "ret=$?"
SH
  expect <<'OUT'
gh: status token=unset
ret=0
OUT
  both
}

@test "fnox.loaded reaches handlers registered before and after the snippet" {
  script <<'SH'
. "$events"
early() { fnox_wrap gh GH_TOKEN; echo early; }
anfs_on fnox.loaded early
. "$fnox_sh"
late() { echo late; }
anfs_on fnox.loaded late
type gh | sed -n '1{s/ from .*//;s/shell function/function/;p;}'
gh x
SH
  expect <<'OUT'
early
late
gh is a function
gh: x token=tok en
OUT
  both
}

@test "without the package's config nothing is defined and fnox.loaded never fires" {
  rm "$T/config/fnox/config.toml"
  script <<'SH'
. "$events"
h() { echo called; }
anfs_on fnox.loaded h
. "$fnox_sh"
command -v fnox_wrap >/dev/null || echo "no fnox_wrap"
echo "dir=${FNOX_CONFIG_DIR-unset}"
SH
  expect <<'OUT'
no fnox_wrap
dir=unset
OUT
  both
}

@test "the generated config imports config.toml, then each package file; rewritten only on change" {
  printf '[secrets]\n' > "$T/config/fnox/git.toml"
  printf '[secrets]\n' > "$T/config/fnox/a-nvim.toml"
  ln -s "$T/config/fnox/missing.toml" "$T/config/fnox/dangling.toml"
  script <<'SH'
. "$events"; . "$fnox_sh"
echo "dir=${FNOX_CONFIG_DIR#$XDG_STATE_HOME/} sock=${FNOX_DAEMON_SOCKET_DIR#$XDG_STATE_HOME/}"
sed -n '/^import/,$p' "$FNOX_CONFIG_DIR/config.toml" | sed "s|$XDG_CONFIG_HOME|C|"
touch -t 200001010000 "$FNOX_CONFIG_DIR/config.toml"
. "$fnox_sh"
[ -n "$(find "$FNOX_CONFIG_DIR/config.toml" -newer "$XDG_CONFIG_HOME/fnox/config.toml")" ] || echo unchanged
printf '[secrets]\n' > "$XDG_CONFIG_HOME/fnox/z.toml"
. "$fnox_sh"
grep -c '\.toml",' "$FNOX_CONFIG_DIR/config.toml"
rm "$XDG_CONFIG_HOME/fnox/z.toml"
SH
  expect <<'OUT'
dir=fnox sock=fnox/daemon
import = [
  "C/fnox/config.toml",
  "C/fnox/a-nvim.toml",
  "C/fnox/git.toml",
]
unchanged
4
OUT
  both
}

@test "a tool's drop-in in imports.d is imported after the package files; a dangling one is skipped" {
  printf '[secrets]\n' > "$T/config/fnox/git.toml"
  script <<'SH'
. "$events"
mkdir -p "$XDG_STATE_HOME/fnox/imports.d"
printf '[providers.roteoh]\ntype = "1password"\n' > "$XDG_STATE_HOME/fnox/imports.d/vsm.toml"
ln -s "$XDG_STATE_HOME/fnox/imports.d/gone.toml" "$XDG_STATE_HOME/fnox/imports.d/dangling.toml"
. "$fnox_sh"
sed -n '/^import/,$p' "$FNOX_CONFIG_DIR/config.toml" | sed "s|$XDG_CONFIG_HOME|C|; s|$XDG_STATE_HOME|S|"
rm "$XDG_STATE_HOME/fnox/imports.d/vsm.toml"
. "$fnox_sh"
grep -c 'imports.d/.*\.toml",' "$FNOX_CONFIG_DIR/config.toml" || true
SH
  expect <<'OUT'
import = [
  "C/fnox/config.toml",
  "C/fnox/git.toml",
  "S/fnox/imports.d/vsm.toml",
]
0
OUT
  both
}
