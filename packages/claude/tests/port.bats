#!/usr/bin/env bats
# claude-port: importing a project's Claude Code sessions and memory from another Mac, every case
# the script it came from was tested on (~/claude-port.md, "Tested"), with stand-ins: the old Mac
# is a HOME of its own on this machine, reached through a fake ssh and scp first on PATH (each
# side its own HOME and CLAUDE_CONFIG_DIR), and a fake claude there writes the handoff note. Only
# synthetic transcripts; no real ssh, scp or claude runs (the guard test checks which are found).
# anfs's libraries: ANFS_TEST_LIB's (a core checkout's distro/lib/anfs), else ANFS_LIB's, else the
# installed anfs's.
#   bats packages/claude/tests/port.bats </dev/null

unset ANFS_JOB ANFS_JOB_SAID  # a person's ANFS_JOB never reaches a test (lib/anfs/job.sh)

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TOOL="$PKG/home/.local/bin/claude-port"
  local lib="${ANFS_TEST_LIB:-${ANFS_LIB:-}}" a b
  if [[ -z "$lib" ]] && a=$(command -v anfs); then
    a=$(cd -P "${a%/*}" && pwd -P)/${a##*/}
    while [[ ! -d "${a%/*/*}/lib/anfs" && -L "$a" ]]; do
      a=$(cd -P "${a%/*}" && cd -P "$(dirname "$(readlink "$a")")" && pwd -P)/$(basename "$(readlink "$a")")
    done
    lib="${a%/*/*}/lib/anfs"
  fi
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" ]] || skip "anfs's libraries are not at ${lib:-(no anfs)}"
  lib=$(cd -P "$lib" && pwd -P)
  T=$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)
  # what the tool runs, from the caller's PATH, before PATH is narrowed to the fakes and the system
  mkdir -p "$T/bin" "$T/fake"
  for b in bash git yq jq; do
    a=$(command -v "$b") || skip "no $b"
    ln -s "$a" "$T/bin/$b"
  done
  fakes
  # nothing of the caller's: its settings, its directories, its colour, a harness's
  unset $(for _p in ${ANFS_TEST_UNSET:-}; do compgen -v "$_p"; done) "${!CLAUDE_PORT_@}" "${!ANFS_@}" "${!CLAUDE@}" \
    NO_COLOR CLICOLOR CLICOLOR_FORCE FORCE_COLOR SSH_AUTH_SOCK
  export PATH="$T/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  # this Mac
  export HOME="$T/here"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  export XDG_RUNTIME_DIR="$T/run"
  export CLAUDE_CONFIG_DIR="$HOME/claude-config"
  mkdir -p "$XDG_CONFIG_HOME/claude-port" "$HOME/code/app"
  ln -s "$PKG/home/.config/claude-port/claude-port.env" "$XDG_CONFIG_HOME/claude-port/claude-port.env"
  # claude is looked for only in each Mac's ~/.local/bin
  export CLAUDE_PORT_PATH="~/.local/bin"
  export ANFS_LIB="$lib" ANFS_LOG=off ANFS_EVENT_LOG=off COLUMNS=80
  # the old Mac
  export THERE="$T/there" THERE_CLAUDE="$T/there/.claude"
  export FAKE="$T/fake"
  mkdir -p "$THERE/code/app" "$THERE/.local/bin"
  HERE_DIR="$HOME/code/app" THERE_DIR="$THERE/code/app"
  SID=11111111-2222-3333-4444-555555555555 SID2=66666666-7777-8888-9999-000000000000
  HSESS="$CLAUDE_CONFIG_DIR/projects/$(enc "$HERE_DIR")" TSESS="$THERE_CLAUDE/projects/$(enc "$THERE_DIR")"
  HMEM="$HSESS/memory" TMEM="$TSESS/memory"
  cd "$HERE_DIR"
}

# A directory as Claude Code names its project folder: every character not a letter or digit a -
enc() { printf '%s' "$1" | sed 's/[^a-zA-Z0-9]/-/g'; }

# The stand-ins: ssh runs the command in the old Mac's HOME, scp copies from it; claude there
# writes a note. FAKE_LOGIN=denied refuses the login; FAKE_DROP_AFTER=N loses the connection
# after N connections (ssh and scp alike); FAKE_SCP_FAIL=1 fails every copy
fakes() {
  cat > "$T/bin/ssh" <<'EOF'
#!/bin/bash
for a; do [ "$a" != -O ] || exit 0; done   # the control master's exit
while [ $# -gt 0 ]; do case $1 in -o) shift 2;; -*) shift;; *) break;; esac; done
host=$1; shift
n=$(( $(cat "$FAKE/connections" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$FAKE/connections"
echo "ssh $host" >> "$FAKE/log"
[ "${FAKE_LOGIN:-ok}" = ok ] || { echo "$host: Permission denied (publickey)." >&2; exit 255; }
if [ -n "${FAKE_DROP_AFTER:-}" ] && [ "$n" -gt "$FAKE_DROP_AFTER" ]; then echo "Connection to $host closed by remote host." >&2; exit 255; fi
cd "$THERE" && exec env HOME="$THERE" CLAUDE_CONFIG_DIR="$THERE_CLAUDE" /bin/bash -c "$*"
EOF
  cat > "$T/bin/scp" <<'EOF'
#!/bin/bash
args=()
while [ $# -gt 0 ]; do case $1 in -o) shift 2;; -*) shift;; *) args+=("$1"); shift;; esac; done
n=$(( $(cat "$FAKE/connections" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$FAKE/connections"
echo "scp ${#args[@]}" >> "$FAKE/log"
if [ -n "${FAKE_DROP_AFTER:-}" ] && [ "$n" -gt "$FAKE_DROP_AFTER" ]; then echo "Connection closed" >&2; exit 255; fi
[ -z "${FAKE_SCP_FAIL:-}" ] || { echo "scp: write failed" >&2; exit 1; }
dest=${args[${#args[@]}-1]}; unset "args[${#args[@]}-1]"
for s in "${args[@]}"; do cp -Rp "${s#*:}" "$dest" || exit 1; done
EOF
  chmod +x "$T/bin/ssh" "$T/bin/scp"
}

# claude on the old Mac: records its arguments and stdin; FAKE_CLAUDE=fail|empty
fake_claude() {
  cat > "$THERE/.local/bin/claude" <<'EOF'
#!/bin/bash
[ "$1" != --version ] || { echo "9.9.9 (Claude Code)"; exit 0; }
printf '%s\n' "$@" > "$FAKE/claude.args"; cat > "$FAKE/claude.stdin"
case ${FAKE_CLAUDE:-ok} in
  ok) echo "### Work under way"; echo "- the synthetic task, waiting on the move" ;;
  empty) ;;
  *) echo "model unavailable"; exit 1 ;;
esac
EOF
  chmod +x "$THERE/.local/bin/claude"
}

# A synthetic session on the old Mac: <id>.jsonl, its folder, an upload
session() {
  local id="$1"
  mkdir -p "$TSESS/$id/subagents" "$THERE_CLAUDE/uploads/$id"
  printf '{"type":"user","text":"synthetic %s"}\n{"type":"assistant","text":"ok"}\n' "$id" > "$TSESS/$id.jsonl"
  echo '{"type":"user","text":"sub"}' > "$TSESS/$id/subagents/a.jsonl"
  echo "an uploaded file" > "$THERE_CLAUDE/uploads/$id/notes.txt"
  old "$TSESS" "$THERE_CLAUDE/uploads"
}

# Memory on the old Mac: MEMORY.md's lines, then a topic file
memory() {
  mkdir -p "$TMEM"
  printf '%s\n' "$@" > "$TMEM/MEMORY.md"
  echo "the topic, as the old Mac has it" > "$TMEM/topic.md"
  old "$TMEM"
}

# Older than two minutes (a session written that recently draws a warning)
old() { find "$@" -exec touch -t 202001010000 {} +; }

# A listing of a tree with each file's checksum: equal when nothing in it changed
tree() { [[ -d "$1" ]] || { echo none; return; }; (cd "$1" && find . -type f -exec shasum {} + | LC_ALL=C sort; find . | LC_ALL=C sort); }

standard() { session "$SID"; memory "- [Topic](topic.md) — a synthetic memory"; fake_claude; }

# Import with the defaults: from ~/code/app there, into this directory
port() { run "$TOOL" import create there --from '~/code/app' "$@"; }

@test "the stand-ins are the ones found, and both homes are inside the test" {
  [ "$(command -v ssh)" = "$T/bin/ssh" ]
  [ "$(command -v scp)" = "$T/bin/scp" ]
  ! command -v claude
  [[ "$HOME" == "$T"/* && "$THERE" == "$T"/* && "$CLAUDE_CONFIG_DIR" == "$T"/* ]]
}

@test "help: bare, -h and --help, within 80 columns; the topic" {
  run "$TOOL"
  [ "$status" -eq 0 ]
  [[ "$output" == *"import"* ]]
  run "$TOOL" import create -h
  [ "$status" -eq 0 ]
  [[ "$output" == *"--force"* && "$output" == *"--dry-run"* && "$output" == *"--from"* ]]
  run "$TOOL" help bootstrap
  [ "$status" -eq 0 ]
  [[ "$output" == *"--fork-session"* ]]
}

@test "dry run: the whole rehearsal, nothing changed here or there; a preview of BOOTSTRAP.md" {
  standard
  local before; before=$(tree "$THERE")
  port -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"session:$SID"*create*plan*"new here"* ]]
  [[ "$output" == *"memory:MEMORY.md"*create*plan* ]]
  [[ "$output" == *"bootstrap:BOOTSTRAP.md"*create*plan* ]]
  [[ "$output" == *"nothing is changed (-n)"* ]]
  [[ "$output" == *"the old session wrote its handoff note"* ]]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
  [ ! -e "$HERE_DIR/BOOTSTRAP.md" ]
  [ ! -e "$XDG_STATE_HOME/claude-port/imports" ]
  [ -z "$(ls -A "$XDG_STATE_HOME/claude-port/staging")" ]
  local preview="$XDG_STATE_HOME/claude-port/preview/BOOTSTRAP.md"
  [ "$(head -1 "$preview")" = "<!-- written by claude-port -->" ]
  grep -q "the synthetic task" "$preview"
  [ "$(tree "$THERE")" = "$before" ]
  # the handoff note: a throwaway fork, no tools, nothing saved, the prompt on stdin
  [ "$(paste -sd' ' "$FAKE/claude.args")" = "-p --resume $SID --fork-session --no-session-persistence --safe-mode --tools " ]
  grep -q "Write the handoff note for yourself" "$FAKE/claude.stdin"
}

@test "dry run --json: JSON Lines only, the plan's rows" {
  standard
  port -n --json
  [ "$status" -eq 0 ]
  local l
  while IFS= read -r l; do jq -e . <<< "$l" >/dev/null; done <<< "$output"
  jq -s -e 'map(select(.item == "session:'"$SID"'"))[0] | .change == "create" and .status == "plan" and .kind == "session"' <<< "$output"
}

@test "import --json: JSON Lines only, the rows done, the import's id as its result" {
  standard
  port --json
  [ "$status" -eq 0 ]
  local l
  while IFS= read -r l; do jq -e . <<< "$l" >/dev/null; done <<< "$output"
  jq -s -e 'map(select(.item == "session:'"$SID"'"))[0] | .status == "done" and (.undo | startswith("claude-port import remove "))' <<< "$output"
  local id; id=$(jq -s -r 'map(select(.result))[0].result.import' <<< "$output")
  [ -d "$XDG_STATE_HOME/claude-port/imports/$id" ]
}

@test "import: sessions, their folders and uploads, memory and BOOTSTRAP.md in place; the old Mac untouched" {
  standard
  local before; before=$(tree "$THERE")
  port
  [ "$status" -eq 0 ]
  cmp "$TSESS/$SID.jsonl" "$HSESS/$SID.jsonl"
  cmp "$TSESS/$SID/subagents/a.jsonl" "$HSESS/$SID/subagents/a.jsonl"
  cmp "$THERE_CLAUDE/uploads/$SID/notes.txt" "$CLAUDE_CONFIG_DIR/uploads/$SID/notes.txt"
  cmp "$TMEM/MEMORY.md" "$HMEM/MEMORY.md"
  cmp "$TMEM/topic.md" "$HMEM/topic.md"
  grep -q "is now \`$HERE_DIR\`" "$HERE_DIR/BOOTSTRAP.md"
  grep -q "## Handoff note from the agent on the old machine" "$HERE_DIR/BOOTSTRAP.md"
  [[ "$output" == *"session:$SID"*create*done* ]]
  [[ "${lines[-1]}" == "next: cd $HERE_DIR && claude --resume $SID \"Read BOOTSTRAP.md and follow it\"" ]]
  [ "$(tree "$THERE")" = "$before" ]
  run "$TOOL" import list
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == *$'\tok\tthere\t'* ]]
  [ -z "$(ls -A "$XDG_STATE_HOME/claude-port/staging")" ]
}

@test "import show: the newest, its sessions and counts" {
  standard
  port
  run "$TOOL" import show
  [ "$status" -eq 0 ]
  [[ "$output" == *"Status: ok"* && "$output" == *"Host: there"* && "$output" == *"- $SID"* ]]
  run "$TOOL" import show --json
  jq -e '.status == "ok" and (.sessions == ["'"$SID"'"]) and .created > 0' <<< "$output"
}

@test "conflicts: what differs here is refused, nothing changed; --force replaces it; undo puts it back" {
  standard
  mkdir -p "$HMEM"
  printf '{"type":"user","text":"only here"}\n' > "$HSESS/$SID.jsonl"
  echo "the topic, as this Mac has it" > "$HMEM/topic.md"
  local before; before=$(tree "$CLAUDE_CONFIG_DIR")
  port
  [ "$status" -eq 1 ]
  [[ "$output" == *"session:$SID"*update*refused*"lacks"* ]]
  [[ "$output" == *"memory:topic.md"*update*refused*"differs here"* ]]
  [[ "$output" == *"--force replaces what differs"* ]]
  [ "$(tree "$CLAUDE_CONFIG_DIR")" = "$before" ]
  [ ! -e "$HERE_DIR/BOOTSTRAP.md" ]
  [ ! -e "$XDG_STATE_HOME/claude-port/imports" ]
  port --force
  [ "$status" -eq 0 ]
  cmp "$TSESS/$SID.jsonl" "$HSESS/$SID.jsonl"
  cmp "$TMEM/topic.md" "$HMEM/topic.md"
  run "$TOOL" import remove
  [ "$status" -eq 0 ]
  [ "$(tree "$CLAUDE_CONFIG_DIR")" = "$before" ]
  [ ! -e "$HERE_DIR/BOOTSTRAP.md" ]
}

@test "a copy here that is the start of the old Mac's is brought up to date without --force" {
  standard
  mkdir -p "$HSESS"
  head -1 "$TSESS/$SID.jsonl" > "$HSESS/$SID.jsonl"
  port
  [ "$status" -eq 0 ]
  [[ "$output" == *"session:$SID"*update*done*"more messages"* ]]
  cmp "$TSESS/$SID.jsonl" "$HSESS/$SID.jsonl"
}

@test "a session already here under another project is refused, even with --force" {
  standard
  mkdir -p "$CLAUDE_CONFIG_DIR/projects/-elsewhere"
  echo '{}' > "$CLAUDE_CONFIG_DIR/projects/-elsewhere/$SID.jsonl"
  local before; before=$(tree "$CLAUDE_CONFIG_DIR")
  port --force
  [ "$status" -eq 1 ]
  [[ "$output" == *"session:$SID"*create*refused*"another project"*"-elsewhere"*"--resume"* ]]
  [ "$(tree "$CLAUDE_CONFIG_DIR")" = "$before" ]
  port --force -n
  [ "$status" -eq 1 ]
  [[ "$output" == *refused* ]]
}

@test "MEMORY.md is merged by line: the lines here stay, the old Mac's missing ones are added; undo restores it" {
  session "$SID"; fake_claude
  memory "- [A](a.md) — both" "- [C](c.md) — the old Mac's"
  mkdir -p "$HMEM"
  printf '%s\n' "- [A](a.md) — both" "- [B](b.md) — this Mac's" > "$HMEM/MEMORY.md"
  local was; was=$(cat "$HMEM/MEMORY.md")
  port
  [ "$status" -eq 0 ]
  [[ "$output" == *"memory:MEMORY.md"*update*done*"merged by line: 1 added"* ]]
  [ "$(cat "$HMEM/MEMORY.md")" = "$(printf '%s\n' "- [A](a.md) — both" "- [B](b.md) — this Mac's" "- [C](c.md) — the old Mac's")" ]
  run "$TOOL" import remove
  [ "$status" -eq 0 ]
  [ "$(cat "$HMEM/MEMORY.md")" = "$was" ]
}

@test "undo: removes what the import added, restores nothing else, prunes the folders it made" {
  standard
  mkdir -p "$CLAUDE_CONFIG_DIR/projects/-mine"
  echo '{}' > "$CLAUDE_CONFIG_DIR/projects/-mine/keep.jsonl"
  local before; before=$(tree "$CLAUDE_CONFIG_DIR")
  port
  [ "$status" -eq 0 ]
  run "$TOOL" import remove -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"session:$SID"*remove*plan* ]]
  [[ "$output" == *"memory:MEMORY.md"*remove*plan* ]]
  [ -f "$HSESS/$SID.jsonl" ]
  run "$TOOL" import remove
  [ "$status" -eq 0 ]
  [[ "$output" == *"Took back the import of"* ]]
  [ "$(tree "$CLAUDE_CONFIG_DIR")" = "$before" ]
  [ ! -e "$HSESS" ]
  [ ! -e "$CLAUDE_CONFIG_DIR/uploads/$SID" ]
  [ ! -e "$HERE_DIR/BOOTSTRAP.md" ]
  [ ! -e "$XDG_STATE_HOME/claude-port/imports" ]
  run "$TOOL" import remove
  [ "$status" -eq 69 ]
}

@test "undo refuses when the imported files were used since; --force (asking first) undoes it anyway" {
  standard
  port
  echo '{"type":"user","text":"a new message here"}' >> "$HSESS/$SID.jsonl"
  run "$TOOL" import list
  [[ "${lines[0]}" == *$'\tchanged\t'* ]]
  run "$TOOL" import remove
  [ "$status" -eq 1 ]
  [[ "$output" == *"session:$SID"*remove*refused*"changed since"* ]]
  [ -f "$HSESS/$SID.jsonl" ]
  run "$TOOL" import remove --force
  [ "$status" -eq 77 ]
  [ -f "$HSESS/$SID.jsonl" ]
  run "$TOOL" import remove --force -y
  [ "$status" -eq 0 ]
  [ ! -e "$HSESS/$SID.jsonl" ]
}

@test "only the newest import is taken back" {
  standard
  port
  session "$SID2"
  port --session "$SID2"
  [ "$status" -eq 0 ]
  local first; first=$("$TOOL" import list | head -1 | cut -f1)
  run "$TOOL" import remove "$first"
  [ "$status" -eq 1 ]
  [[ "$output" == *"is not the newest import"* ]]
}

@test "a failure while copying changes nothing here, and leaves no staging folder" {
  standard
  FAKE_SCP_FAIL=1 port
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not copy the sessions from there: nothing changed"* ]]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
  [ ! -e "$HERE_DIR/BOOTSTRAP.md" ]
  [ ! -e "$XDG_STATE_HOME/claude-port/imports" ]
  [ -z "$(ls -A "$XDG_STATE_HOME/claude-port/staging")" ]
}

@test "a failure part way through putting it in place: undo puts everything back" {
  standard
  mkdir -p "$HSESS"
  # the memory's folder is a file here: the sessions go in, then the memory cannot
  echo "in the way" > "$HMEM"
  local before; before=$(tree "$CLAUDE_CONFIG_DIR")
  port
  [ "$status" -eq 1 ]
  [[ "$output" == *"memory:"*failed* ]]
  [[ "$output" == *"stopped part way"* ]]
  [ -f "$HSESS/$SID.jsonl" ]
  run "$TOOL" import list
  [[ "${lines[0]}" == *$'\tpartial\t'* ]]
  run "$TOOL" import remove
  [ "$status" -eq 0 ]
  [ "$(tree "$CLAUDE_CONFIG_DIR")" = "$before" ]
}

@test "no login: the old Mac refuses ssh; nothing changed, and the next step is a login" {
  standard
  FAKE_LOGIN=denied port
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not read there: there: Permission denied (publickey)."* ]]
  [[ "${lines[-1]}" == "next: ssh there true" ]]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
}

@test "no claude on the old Mac: the import goes on without a note, or with the handoff.md there" {
  session "$SID"; memory "- x"
  port
  [ "$status" -eq 0 ]
  [[ "$output" == *"claude not found there"* ]]
  ! grep -q "Handoff note" "$HERE_DIR/BOOTSTRAP.md"
  grep -q "| Old | .* | unknown |" "$HERE_DIR/BOOTSTRAP.md"
  run "$TOOL" import remove
  echo "- an earlier, synthetic note" > "$TSESS/handoff.md"
  port
  [ "$status" -eq 0 ]
  [[ "$output" == *"using the handoff.md written there earlier"* ]]
  grep -q "an earlier, synthetic note" "$HERE_DIR/BOOTSTRAP.md"
}

@test "a handoff note that fails never fails the import" {
  standard
  FAKE_CLAUDE=fail port
  [ "$status" -eq 0 ]
  [[ "$output" == *"the old session gave no handoff note: model unavailable"* ]]
  [ -f "$HSESS/$SID.jsonl" ]
  ! grep -q "Handoff note" "$HERE_DIR/BOOTSTRAP.md"
}

@test "--no-handoff asks nothing; --no-bootstrap writes no BOOTSTRAP.md" {
  standard
  port --no-handoff
  [ "$status" -eq 0 ]
  [ ! -e "$FAKE/claude.args" ]
  [ -f "$HERE_DIR/BOOTSTRAP.md" ]
  run "$TOOL" import remove
  port --no-bootstrap
  [ "$status" -eq 0 ]
  [ ! -e "$HERE_DIR/BOOTSTRAP.md" ]
  [[ "${lines[-1]}" == "next: cd $HERE_DIR && claude --resume $SID" ]]
}

@test "memory only: no sessions copied; the next step starts a session" {
  standard
  port --memory-only
  [ "$status" -eq 0 ]
  [ ! -e "$HSESS/$SID.jsonl" ]
  cmp "$TMEM/MEMORY.md" "$HMEM/MEMORY.md"
  grep -q "Your memory was copied here" "$HERE_DIR/BOOTSTRAP.md"
  [[ "${lines[-1]}" == "next: cd $HERE_DIR && claude \"Read BOOTSTRAP.md and follow it\"" ]]
  run "$TOOL" import create there --memory-only --sessions-only
  [ "$status" -eq 64 ]
  run "$TOOL" import create there --memory-only --session "$SID"
  [ "$status" -eq 64 ]
}

@test "--session: that conversation only; one that is not there finds nothing" {
  standard
  session "$SID2"
  port --session "$SID2"
  [ "$status" -eq 0 ]
  [ -f "$HSESS/$SID2.jsonl" ]
  [ ! -e "$HSESS/$SID.jsonl" ]
  port --session 99999999-0000-0000-0000-000000000000 -n
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing found for session 99999999"* ]]
  run "$TOOL" import create there --session 'bad id'
  [ "$status" -eq 64 ]
}

@test "missing directories: here (refused), there (nothing found, its projects named), relative there (64)" {
  standard
  run "$TOOL" import create there --from '~/code/app' --to "$HOME/nowhere"
  [ "$status" -eq 1 ]
  [[ "$output" == *"nowhere does not exist here"* ]]
  run "$TOOL" import create there --from '~/code/gone'
  [ "$status" -eq 1 ]
  [[ "$output" == *"a project on there: $(enc "$THERE_DIR")"* ]]
  [[ "$output" == *"nothing found for $THERE/code/gone on there"* ]]
  run "$TOOL" import create there --from code/app
  [ "$status" -eq 64 ]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
}

@test "the --to default is this directory, and paths under home are each Mac's own" {
  standard
  run "$TOOL" import create there -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"from there: $THERE_DIR"* && "$output" == *"to here: $HERE_DIR"* ]]
}

@test "a dropped connection: while copying, nothing changed; while writing BOOTSTRAP.md, the same" {
  standard
  FAKE_DROP_AFTER=2 port
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing changed"* ]]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
  [ -z "$(ls -A "$XDG_STATE_HOME/claude-port/staging")" ]
  rm -f "$FAKE/connections"
  # resolve, list, three copies: then the handoff note and the facts are lost
  FAKE_DROP_AFTER=5 port
  [ "$status" -eq 1 ]
  [[ "$output" == *"lost there while writing BOOTSTRAP.md: nothing changed"* ]]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
  [ ! -e "$HERE_DIR/BOOTSTRAP.md" ]
  [ ! -e "$XDG_STATE_HOME/claude-port/imports" ]
}

@test "BOOTSTRAP.md: credentials taken out of remote URLs, local-only files by name only" {
  standard
  git -C "$THERE_DIR" init -q
  git -C "$THERE_DIR" remote add origin "https://someone:s3cr3t-token@example.com/acme/app.git"
  printf '.env\n*.sqlite3\n' > "$THERE_DIR/.gitignore"
  echo "SYNTHETIC_API_KEY=do-not-copy" > "$THERE_DIR/.env"
  echo "x" > "$THERE_DIR/dev.sqlite3"
  git -C "$THERE_DIR" add .gitignore
  git -C "$THERE_DIR" -c user.name=t -c user.email=t@example.com commit -qm one
  port -n
  [ "$status" -eq 0 ]
  local b="$XDG_STATE_HOME/claude-port/preview/BOOTSTRAP.md"
  grep -qF "https://example.com/acme/app.git" "$b"
  ! grep -q "s3cr3t" "$b"
  ! grep -q "someone" "$b"
  grep -qF -- "- \`$THERE_DIR/.env\`" "$b"
  grep -qF -- "- \`$THERE_DIR/dev.sqlite3\`" "$b"
  ! grep -q "do-not-copy" "$b"
}

@test "a BOOTSTRAP.md here that is not claude-port's is refused, even with --force" {
  standard
  echo "# mine" > "$HERE_DIR/BOOTSTRAP.md"
  port --force
  [ "$status" -eq 1 ]
  [[ "$output" == *"bootstrap:BOOTSTRAP.md"*refused*"not claude-port's"* ]]
  [ "$(cat "$HERE_DIR/BOOTSTRAP.md")" = "# mine" ]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
  port --no-bootstrap
  [ "$status" -eq 0 ]
  [ "$(cat "$HERE_DIR/BOOTSTRAP.md")" = "# mine" ]
}

@test "a path over 200 characters is refused, nothing changed" {
  standard
  local long="$HOME/$(printf 'a%.0s' {1..100})/$(printf 'b%.0s' {1..100})"
  mkdir -p "$long"
  run "$TOOL" import create there --from '~/code/app' --to "$long"
  [ "$status" -eq 1 ]
  [[ "$output" == *"path over 200 characters"* ]]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
}
