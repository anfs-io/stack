#!/usr/bin/env bats
# The cc shortcuts (home/.config/sh/20-tools/claude.sh): the session each shell remembers.
#
# Each test sources the file in a fresh bash and a fresh zsh (zsh -f, bash --norc: no rc file of
# the person's) and runs the shortcuts against a stub claude on PATH that records its arguments,
# prints a line, exits with CC_STUB_RC and, with CC_STUB_WRITE=<id>, writes that session's
# transcript where Claude Code keeps it. HOME, every XDG_* directory and TMPDIR are in the test's
# temp directory; no real claude runs.

load helper

SH="$BATS_TEST_DIRNAME/../home/.config/sh/20-tools/claude.sh"
U1=11111111-2222-4333-8444-555555555555
U2=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee

setup() {
  mkdir -p "$BATS_TEST_TMPDIR/home" "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/tmp" "$BATS_TEST_TMPDIR/work"
  HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  export HOME XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share" \
    XDG_CACHE_HOME="$HOME/.cache" XDG_STATE_HOME="$HOME/.local/state" TMPDIR="$BATS_TEST_TMPDIR/tmp"
  unset CLAUDE_CONFIG_DIR CC_SESSION_ID CC_STUB_RC CC_STUB_WRITE
  ARGS="$BATS_TEST_TMPDIR/args"
  export ARGS
  cat > "$BATS_TEST_TMPDIR/bin/claude" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$ARGS"
echo "stub claude ran"
if [ -n "${CC_STUB_WRITE:-}" ]; then
  d="$HOME/.claude/projects/$(pwd -P | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$d" && echo '{}' > "$d/$CC_STUB_WRITE.jsonl"
fi
exit "${CC_STUB_RC:-0}"
EOF
  printf '#!/bin/sh\n:\n' > "$BATS_TEST_TMPDIR/bin/clear"
  chmod +x "$BATS_TEST_TMPDIR/bin/claude" "$BATS_TEST_TMPDIR/bin/clear"
  PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  export PATH
  WORK=$(cd "$BATS_TEST_TMPDIR/work" && pwd -P)
  cd "$WORK" || return 1
  SHELLS=(bash)
  command -v zsh >/dev/null && SHELLS+=(zsh)
}

# insh <shell> <script>: the script run with claude.sh sourced, in a fresh <shell>
insh() {
  case "$1" in
    bash) bash --norc --noprofile -c "source '$SH'; $2" ;;
    zsh) zsh -f -c "source '$SH'; $2" ;;
  esac
}

# The project directory of the test's work directory, as Claude Code names it
projdir() { printf '%s/.claude/projects/%s\n' "$HOME" "$(printf '%s' "$WORK" | sed 's/[^A-Za-z0-9]/-/g')"; }

@test "the shortcuts are functions in bash and zsh, an old alias of cc's does not shadow them" {
  for s in "${SHELLS[@]}"; do
    run insh "$s" 'for f in cc cc-continue cc-resume cc-yolo cc-yolo-continue cc-yolo-resume; do typeset -f "$f" >/dev/null || echo "missing $f"; done'
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$s: $output"; false; }
    run insh "$s" "alias cc='echo old alias'; source '$SH'; cc hi"
    [[ "$output" == *"stub claude ran"* && "$output" != *"old alias"* ]] || { echo "$s: $output"; false; }
  done
}

@test "a new session: cc passes a fresh lowercase uuid as --session-id and remembers it; output and exit status kept" {
  for s in "${SHELLS[@]}"; do
    : > "$ARGS"
    run insh "$s" 'CC_STUB_RC=3 cc --model opus; echo "rc=$? id=$CC_SESSION_ID"'
    [[ "${lines[0]}" == "stub claude ran" ]] || { echo "$s: $output"; false; }
    [[ "${lines[1]}" =~ ^rc=3\ id=[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$ ]] || { echo "$s: $output"; false; }
    id="${lines[1]#*id=}"
    [ "$(cat "$ARGS")" = "--session-id $id --model opus" ] || { echo "$s: $(cat "$ARGS")"; false; }
  done
}

@test "the uuid falls back when uuidgen is missing" {
  [ -r /proc/sys/kernel/random/uuid ] || skip "no /proc/sys/kernel/random/uuid here"
  for s in "${SHELLS[@]}"; do
    run insh "$s" 'uuidgen() { return 127; }; cc; echo "id=$CC_SESSION_ID"'
    [[ "${lines[1]}" =~ ^id=[0-9a-f-]{36}$ ]] || { echo "$s: $output"; false; }
  done
}

@test "cc-resume: no argument resumes this shell's last session; twice in a row; yolo too" {
  for s in "${SHELLS[@]}"; do
    : > "$ARGS"
    run insh "$s" 'cc; cc-resume; cc-resume; cc-yolo-resume; echo "id=$CC_SESSION_ID"'
    [ "$status" -eq 0 ]
    mapfile -t a < "$ARGS"
    id="${a[0]#--session-id }"
    [ "${a[1]}" = "--resume $id" ] && [ "${a[2]}" = "--resume $id" ] &&
      [ "${a[3]}" = "--dangerously-skip-permissions --resume $id" ] &&
      [ "${lines[-1]}" = "id=$id" ] || { echo "$s: ${a[*]} / $output"; false; }
  done
}

@test "cc-resume <id> uses the argument and remembers it; options after it are kept" {
  for s in "${SHELLS[@]}"; do
    : > "$ARGS"
    run insh "$s" "cc; cc-resume $U1 --model opus; cc-resume; echo \"id=\$CC_SESSION_ID\""
    mapfile -t a < "$ARGS"
    [ "${a[1]}" = "--resume $U1 --model opus" ] && [ "${a[2]}" = "--resume $U1" ] &&
      [ "${lines[-1]}" = "id=$U1" ] || { echo "$s: ${a[*]} / $output"; false; }
  done
}

@test "cc-resume with nothing remembered opens the picker; options alone go with the remembered id" {
  for s in "${SHELLS[@]}"; do
    : > "$ARGS"
    run insh "$s" "cc-resume; CC_SESSION_ID=$U2; cc-resume --model opus"
    mapfile -t a < "$ARGS"
    [ "${a[0]}" = "--resume" ] && [ "${a[1]}" = "--resume $U2 --model opus" ] || { echo "$s: ${a[*]}"; false; }
  done
}

@test "the picker and --continue: the transcript written during the run is remembered, an older one is not" {
  for s in "${SHELLS[@]}"; do
    rm -rf "$HOME/.claude"
    mkdir -p "$(projdir)"
    echo '{}' > "$(projdir)/$U2.jsonl"
    touch -t 202001010000 "$(projdir)/$U2.jsonl"
    : > "$ARGS"
    run insh "$s" "CC_STUB_WRITE=$U1; export CC_STUB_WRITE; cc-resume; echo \"a=\$CC_SESSION_ID\"; cc-continue; echo \"b=\$CC_SESSION_ID\"; cc-resume"
    mapfile -t a < "$ARGS"
    [ "${a[0]}" = "--resume" ] && [ "${a[1]}" = "--continue" ] && [ "${a[2]}" = "--resume $U1" ] ||
      { echo "$s: ${a[*]}"; false; }
    [[ "$output" == *"a=$U1"* && "$output" == *"b=$U1"* ]] || { echo "$s: $output"; false; }
    # the marker is gone
    [ -z "$(ls -A "$TMPDIR")" ] || { echo "$s: left $(ls -A "$TMPDIR")"; false; }
  done
}

@test "nothing written during a picked run: the remembered id stays as it was" {
  for s in "${SHELLS[@]}"; do
    run insh "$s" "CC_SESSION_ID=$U2; cc --continue; echo \"id=\$CC_SESSION_ID\""
    [ "${lines[-1]}" = "id=$U2" ] || { echo "$s: $output"; false; }
  done
}

@test "--fork-session and --resume <name> are found on disk; --session-id given is used as is" {
  for s in "${SHELLS[@]}"; do
    rm -rf "$HOME/.claude"
    : > "$ARGS"
    run insh "$s" "CC_STUB_WRITE=$U2 cc --resume $U1 --fork-session; echo \"a=\$CC_SESSION_ID\"; CC_STUB_WRITE=$U1 cc -r myname; echo \"b=\$CC_SESSION_ID\"; cc --session-id $U2; echo \"c=\$CC_SESSION_ID\""
    [[ "$output" == *"a=$U2"* && "$output" == *"b=$U1"* && "$output" == *"c=$U2"* ]] || { echo "$s: $output"; false; }
    mapfile -t a < "$ARGS"
    [ "${a[2]}" = "--session-id $U2" ] || { echo "$s: ${a[*]}"; false; }
  done
}

@test "subcommands, --help and --version pass through: no --session-id, nothing remembered" {
  for s in "${SHELLS[@]}"; do
    : > "$ARGS"
    run insh "$s" "cc doctor; cc mcp list; cc --version; cc -h; echo \"id=\${CC_SESSION_ID:-none}\""
    mapfile -t a < "$ARGS"
    [ "${a[*]}" = "doctor mcp list --version -h" ] && [ "${lines[-1]}" = "id=none" ] || { echo "$s: ${a[*]} / $output"; false; }
  done
}

@test "CLAUDE_CONFIG_DIR is where the transcripts are looked for" {
  for s in "${SHELLS[@]}"; do
    rm -rf "$BATS_TEST_TMPDIR/cfg"
    cat > "$BATS_TEST_TMPDIR/bin/claude" <<'EOF'
#!/bin/sh
d="$CLAUDE_CONFIG_DIR/projects/$(pwd -P | sed 's/[^A-Za-z0-9]/-/g')"
mkdir -p "$d" && echo '{}' > "$d/aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee.jsonl"
EOF
    run insh "$s" "CLAUDE_CONFIG_DIR='$BATS_TEST_TMPDIR/cfg'; export CLAUDE_CONFIG_DIR; cc -c; echo \"id=\$CC_SESSION_ID\""
    [ "${lines[-1]}" = "id=$U2" ] || { echo "$s: $output"; false; }
  done
}
