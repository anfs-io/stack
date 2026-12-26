#!/usr/bin/env bats
# claude-import: planning, rehearsing, running and taking back an import of a project's Claude Code
# sessions and memory from another machine, every case the script it came from was tested on
# (~/claude-port.md, "Tested") and the redesign's (anfs-4ekph): the names, SOURCE, create then
# run -n then run, remove of a plan and of an import, -i, the sessions listed at the end; then
# either side Linux (node2's shape: /home/ansible, ~/spaces, uname, hostname and id faked there or
# here), the conversations' directories rewritten. With stand-ins: the old machine is a HOME of
# its own on this machine, reached through a fake ssh (ssh -G too) and scp first on PATH (each
# side its own HOME and CLAUDE_CONFIG_DIR), and a fake claude there writes the handoff note. Only
# synthetic transcripts; no real ssh, scp or claude runs (the guard test checks which are found).
# anfs's libraries: ANFS_TEST_LIB's (a core checkout's distro/lib/anfs), else ANFS_LIB's, else
# the installed anfs's.
#   bats packages/claude/tests/import.bats </dev/null

unset ANFS_JOB ANFS_JOB_SAID  # a person's ANFS_JOB never reaches a test (lib/anfs/job.sh)

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TOOL="$PKG/home/.local/bin/claude-import"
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
  unset $(for _p in ${ANFS_TEST_UNSET:-}; do compgen -v "$_p"; done) "${!CLAUDE_IMPORT_@}" "${!ANFS_@}" "${!CLAUDE@}" \
    NO_COLOR CLICOLOR CLICOLOR_FORCE FORCE_COLOR SSH_AUTH_SOCK
  export PATH="$T/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  # this Mac
  export HOME="$T/here"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  export XDG_RUNTIME_DIR="$T/run"
  export CLAUDE_CONFIG_DIR="$HOME/claude-config"
  mkdir -p "$XDG_CONFIG_HOME/claude-import" "$HOME/code/app"
  ln -s "$PKG/home/.config/claude-import/claude-import.env" "$XDG_CONFIG_HOME/claude-import/claude-import.env"
  # claude is looked for only in each Mac's ~/.local/bin; the first name is known ahead
  export CLAUDE_IMPORT_PATH="~/.local/bin" CLAUDE_IMPORT_NAME_TRY="falcon"
  export ANFS_LIB="$lib" ANFS_LOG=off ANFS_EVENT_LOG=off COLUMNS=80
  # the old Mac
  export THERE="$T/there" THERE_CLAUDE="$T/there/.claude"
  export FAKE="$T/fake"
  mkdir -p "$THERE/code/app" "$THERE/.local/bin"
  HERE_DIR="$HOME/code/app" THERE_DIR="$THERE/code/app"
  SID=11111111-2222-3333-4444-555555555555 SID2=66666666-7777-8888-9999-000000000000
  HSESS="$CLAUDE_CONFIG_DIR/projects/$(enc "$HERE_DIR")" TSESS="$THERE_CLAUDE/projects/$(enc "$THERE_DIR")"
  HMEM="$HSESS/memory" TMEM="$TSESS/memory"
  IMPORTS="$XDG_STATE_HOME/claude-import/imports"
  PROMPT="Fix the synthetic widget so that it renders the long title correctly on every page"
  cd "$HERE_DIR"
}

# A directory as Claude Code names its project folder: every character not a letter or digit a -
enc() { printf '%s' "$1" | sed 's/[^a-zA-Z0-9]/-/g'; }

# The stand-ins: ssh runs the command in the old Mac's HOME (ssh -G prints its config and connects
# to nothing; FAKE_G_BAD names a host it refuses), scp copies from it; claude there writes a note.
# THERE_PATH is put first on PATH there (a Linux machine's uname, hostname and id: linux_there);
# FAKE_LOGIN=denied refuses the login; FAKE_DROP_AFTER=N loses the connection after N connections
# (ssh and scp alike); FAKE_SCP_FAIL=1 fails every copy
fakes() {
  cat > "$T/bin/ssh" <<'EOF'
#!/bin/bash
for a; do [ "$a" != -O ] || exit 0; done   # the control master's exit
if [ "$1" = -G ]; then
  echo "G $2" >> "$FAKE/log"
  [ "$2" != "${FAKE_G_BAD:-}" ] || { echo "ssh: hostname contains invalid characters" >&2; exit 255; }
  case $2 in *@*) echo "user ${2%%@*}";; *) echo "user tester";; esac
  echo "hostname ${2#*@}.example"; echo "port 22"; exit 0
fi
while [ $# -gt 0 ]; do case $1 in -o) shift 2;; -T) echo "no tty" >> "$FAKE/log"; shift;; -*) shift;; *) break;; esac; done
host=$1; shift
n=$(( $(cat "$FAKE/connections" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$FAKE/connections"
echo "ssh $host" >> "$FAKE/log"
[ "${FAKE_LOGIN:-ok}" = ok ] || { echo "$host: Permission denied (publickey)." >&2; exit 255; }
if [ -n "${FAKE_DROP_AFTER:-}" ] && [ "$n" -gt "$FAKE_DROP_AFTER" ]; then echo "Connection to $host closed by remote host." >&2; exit 255; fi
cd "$THERE" && exec env HOME="$THERE" CLAUDE_CONFIG_DIR="$THERE_CLAUDE" PATH="${THERE_PATH:+$THERE_PATH:}$PATH" /bin/bash -c "$*"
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

# A synthetic session on the old Mac: <id>.jsonl (its first prompt PROMPT, or the one given), its
# folder, an upload
session() {
  local id="$1" p="${2:-$PROMPT}"
  mkdir -p "$TSESS/$id/subagents" "$THERE_CLAUDE/uploads/$id"
  printf '{"type":"user","cwd":"%s","message":{"role":"user","content":"%s"}}\n{"type":"assistant","text":"ok"}\n' "$THERE_DIR" "$p" > "$TSESS/$id.jsonl"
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

# A session as the copy here has it: the old directory the new one (_rewrite). Usage: here_copy <id>
here_copy() { sed "s#$THERE_DIR#$HERE_DIR#g" "$TSESS/$1.jsonl"; }

# Older than two minutes (a session written that recently draws a warning)
old() { find "$@" -exec touch -t 202001010000 {} +; }

# A listing of a tree with each file's checksum: equal when nothing in it changed
tree() { [[ -d "$1" ]] || { echo none; return; }; (cd "$1" && find . -type f -exec shasum {} + | LC_ALL=C sort; find . | LC_ALL=C sort); }

standard() { session "$SID"; memory "- [Topic](topic.md) — a synthetic memory"; fake_claude; }

# Plan the import falcon, from ~/code/app there, into this directory, with create's options
plan() { "$TOOL" create there --from '~/code/app' --name falcon "$@" >/dev/null; }
# Run falcon (planning it first when there is none), with run's options
port() { [[ -d "$IMPORTS/falcon" ]] || plan; run "$TOOL" run falcon "$@"; }

@test "the stand-ins are the ones found, and both homes are inside the test" {
  [ "$(command -v ssh)" = "$T/bin/ssh" ]
  [ "$(command -v scp)" = "$T/bin/scp" ]
  ! command -v claude
  [[ "$HOME" == "$T"/* && "$THERE" == "$T"/* && "$CLAUDE_CONFIG_DIR" == "$T"/* ]]
}

@test "help: bare, -h and the topic" {
  run "$TOOL"
  [ "$status" -eq 0 ]
  [[ "$output" == *"import"* ]]
  run "$TOOL" run -h
  [ "$status" -eq 0 ]
  [[ "$output" == *"--force"* && "$output" == *"--dry-run"* ]]
  run "$TOOL" help bootstrap
  [ "$status" -eq 0 ]
  [[ "$output" == *"--fork-session"* ]]
}

@test "create: saved under a generated name, nothing connected; the next step is the rehearsal" {
  run "$TOOL" create there --from '~/code/app'
  [ "$status" -eq 0 ]
  [[ "$output" == *"falcon"*created*"there:~/code/app to ~/code/app, all conversations"* ]]
  [ "${lines[-1]}" = "next: claude-import run falcon -n" ]
  [ ! -e "$FAKE/connections" ]
  grep -qx "G there" "$FAKE/log"
  grep -qx "source=there" "$IMPORTS/falcon/plan"
  grep -qx "from=~/code/app" "$IMPORTS/falcon/plan"
  # falcon is taken: the next is a word of core's list no import has
  run "$TOOL" create there --json
  [ "$status" -eq 0 ]
  local w; w=$(jq -r 'select(.result) | .result.import' <<< "$output")
  [ "$w" != falcon ]
  grep -qx "$w" "$ANFS_LIB/words"
  [ -f "$IMPORTS/$w/plan" ]
}

@test "create --name: its own; a clash is 73, a bad name 64; the --to default is this directory" {
  run "$TOOL" create there --name heron
  [ "$status" -eq 0 ]
  grep -qx "to=~/code/app" "$IMPORTS/heron/plan"
  grep -qx "from=~/code/app" "$IMPORTS/heron/plan"
  run "$TOOL" create there --name heron
  [ "$status" -eq 73 ]
  [[ "$output" == *"an import named heron is here already"* ]]
  run "$TOOL" create there --name 'Not A Word'
  [ "$status" -eq 64 ]
}

@test "SOURCE: an ssh config name or user@host, checked with ssh -G; what ssh refuses is 64" {
  run "$TOOL" create me@there --name a1
  [ "$status" -eq 0 ]
  grep -qx "source=me@there" "$IMPORTS/a1/plan"
  FAKE_G_BAD=bad run "$TOOL" create bad --name a2
  [ "$status" -eq 64 ]
  [[ "$output" == *"ssh does not take 'bad': ssh: hostname contains invalid characters"* ]]
  [ ! -e "$IMPORTS/a2" ]
  run "$TOOL" create --name a3
  [ "$status" -eq 64 ]
  [ ! -e "$FAKE/connections" ]
}

@test "create, run -n, run: planned, rehearsed (its result on it), imported; a second run is refused" {
  standard
  plan
  run "$TOOL" list
  [[ "${lines[0]}" == falcon$'\tplanned\tthere\tall\t'* ]]
  port -n
  [ "$status" -eq 0 ]
  run "$TOOL" list
  [[ "${lines[0]}" == falcon$'\trehearsed\tthere\t1\t'* ]]
  run "$TOOL" show falcon
  [[ "$output" == *"Status: rehearsed"* && "$output" == *"Rehearsal: passed (Would import 1 session(s), memory, BOOTSTRAP.md from there)"* ]]
  [[ "$output" == *"Preview: ~/.local/state/claude-import/imports/falcon/preview.md"* ]]
  port
  [ "$status" -eq 0 ]
  run "$TOOL" list
  [[ "${lines[0]}" == falcon$'\timported\tthere\t1\t'* ]]
  port
  [ "$status" -eq 73 ]
  [[ "$output" == *"falcon was imported on"*"remove it first"* ]]
}

@test "the noun is implicit: import create, import list, import show are the same commands" {
  run "$TOOL" import create there --name heron
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "next: claude-import run heron -n" ]
  run "$TOOL" import list
  [[ "${lines[0]}" == heron$'\tplanned\t'* ]]
  run "$TOOL" ls
  [[ "${lines[0]}" == heron$'\tplanned\t'* ]]
  run "$TOOL" import show heron
  [ "$status" -eq 0 ]
  [[ "$output" == *"Status: planned"* ]]
}

@test "run -n: the whole rehearsal, nothing changed here or there; the fork asked on stdin" {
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
  [ ! -e "$IMPORTS/falcon/ran" ]
  [ -z "$(ls -A "$XDG_STATE_HOME/claude-import/staging")" ]
  [ "$(head -1 "$IMPORTS/falcon/preview.md")" = "<!-- written by claude-import -->" ]
  grep -q "the synthetic task" "$IMPORTS/falcon/preview.md"
  [ "$(tree "$THERE")" = "$before" ]
  [ "$(paste -sd' ' "$FAKE/claude.args")" = "-p --resume $SID --fork-session --no-session-persistence --safe-mode --tools " ]
  grep -q "Write the handoff note for yourself" "$FAKE/claude.stdin"
}

@test "run -n --json and run --json: JSON Lines only; the prompt never in them" {
  standard
  port -n --json
  [ "$status" -eq 0 ]
  local l
  while IFS= read -r l; do jq -e . <<< "$l" >/dev/null; done <<< "$output"
  jq -s -e 'map(select(.item == "session:'"$SID"'"))[0] | .change == "create" and .status == "plan" and .kind == "session"' <<< "$output"
  port --json
  [ "$status" -eq 0 ]
  while IFS= read -r l; do jq -e . <<< "$l" >/dev/null; done <<< "$output"
  jq -s -e 'map(select(.item == "session:'"$SID"'"))[0] | .status == "done" and .undo == "claude-import remove falcon"' <<< "$output"
  jq -s -e 'map(select(.result))[0].result | .import == "falcon" and .sessions == ["'"$SID"'"]' <<< "$output"
  [[ "$output" != *"synthetic widget"* ]]
}

@test "run: everything in place, the old Mac untouched; each session listed with its date, prompt and resume line" {
  standard
  local before; before=$(tree "$THERE")
  ANFS_LOG= port
  [ "$status" -eq 0 ]
  here_copy "$SID" | cmp - "$HSESS/$SID.jsonl"
  cmp "$TSESS/$SID/subagents/a.jsonl" "$HSESS/$SID/subagents/a.jsonl"
  cmp "$THERE_CLAUDE/uploads/$SID/notes.txt" "$CLAUDE_CONFIG_DIR/uploads/$SID/notes.txt"
  cmp "$TMEM/MEMORY.md" "$HMEM/MEMORY.md"
  cmp "$TMEM/topic.md" "$HMEM/topic.md"
  grep -q "is now \`$HERE_DIR\`" "$HERE_DIR/BOOTSTRAP.md"
  grep -q "## Handoff note from the agent on the old machine" "$HERE_DIR/BOOTSTRAP.md"
  [[ "$output" == *"session:$SID"*create*done* ]]
  [[ "$output" == *"$SID  2020-01-01 00:00  “${PROMPT:0:60}…”"* ]]
  [[ "$output" == *"    cd $HERE_DIR && claude --resume $SID \"Read BOOTSTRAP.md and follow it\""* ]]
  [[ "${lines[-1]}" == "next: cd $HERE_DIR && claude --resume $SID \"Read BOOTSTRAP.md and follow it\"" ]]
  [ "$(tree "$THERE")" = "$before" ]
  # the prompt is shown, never kept: not in the log, nor in claude-import's state
  ! grep -rq "synthetic widget" "$XDG_STATE_HOME"
  [ -z "$(ls -A "$XDG_STATE_HOME/claude-import/staging")" ]
}

@test "show: the sessions with their resume lines; --json has no prompt" {
  standard
  port
  run "$TOOL" show falcon
  [ "$status" -eq 0 ]
  [[ "$output" == *"Status: imported"* && "$output" == *"Source: there"* ]]
  [[ "$output" == *"- $SID  (2020-01-01 00:00, “${PROMPT:0:60}…”)"* ]]
  [[ "$output" == *"- cd $HERE_DIR && claude --resume $SID \"Read BOOTSTRAP.md and follow it\""* ]]
  run "$TOOL" show falcon --json
  jq -e '.status == "imported" and .sessions[0].id == "'"$SID"'" and .sessions[0].date == "2020-01-01 00:00" and (.resume[0] | endswith("--resume '"$SID"' \"Read BOOTSTRAP.md and follow it\"")) and .added > 0' <<< "$output"
  [[ "$output" != *"synthetic widget"* ]]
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
  [ ! -e "$IMPORTS/falcon/ran" ]
  port -n
  [ "$status" -eq 1 ]
  run "$TOOL" show falcon
  [[ "$output" == *"Rehearsal: refused"* && "$output" == *"- memory:topic.md: differs here"* ]]
  port --force
  [ "$status" -eq 0 ]
  here_copy "$SID" | cmp - "$HSESS/$SID.jsonl"
  cmp "$TMEM/topic.md" "$HMEM/topic.md"
  run "$TOOL" remove falcon
  [ "$status" -eq 0 ]
  [ "$(tree "$CLAUDE_CONFIG_DIR")" = "$before" ]
  [ ! -e "$HERE_DIR/BOOTSTRAP.md" ]
}

@test "a copy here that is the start of the old Mac's is brought up to date without --force" {
  standard
  mkdir -p "$HSESS"
  here_copy "$SID" | head -1 > "$HSESS/$SID.jsonl"
  port
  [ "$status" -eq 0 ]
  [[ "$output" == *"session:$SID"*update*done*"more messages"* ]]
  here_copy "$SID" | cmp - "$HSESS/$SID.jsonl"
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
  run "$TOOL" remove falcon
  [ "$status" -eq 0 ]
  [ "$(cat "$HMEM/MEMORY.md")" = "$was" ]
}

@test "remove of an import: what it added goes, nothing else, the folders it made pruned, its record too" {
  standard
  mkdir -p "$CLAUDE_CONFIG_DIR/projects/-mine"
  echo '{}' > "$CLAUDE_CONFIG_DIR/projects/-mine/keep.jsonl"
  local before; before=$(tree "$CLAUDE_CONFIG_DIR")
  port
  [ "$status" -eq 0 ]
  run "$TOOL" remove falcon -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"session:$SID"*remove*plan* ]]
  [[ "$output" == *"memory:MEMORY.md"*remove*plan* ]]
  [ -f "$HSESS/$SID.jsonl" ]
  run "$TOOL" remove falcon
  [ "$status" -eq 0 ]
  [[ "$output" == *"Took back falcon"* ]]
  [ "$(tree "$CLAUDE_CONFIG_DIR")" = "$before" ]
  [ ! -e "$HSESS" ]
  [ ! -e "$CLAUDE_CONFIG_DIR/uploads/$SID" ]
  [ ! -e "$HERE_DIR/BOOTSTRAP.md" ]
  [ ! -e "$IMPORTS/falcon" ]
  run "$TOOL" remove falcon
  [ "$status" -eq 69 ]
}

@test "remove of a plan, planned or rehearsed: its record deleted (-n leaves it)" {
  standard
  plan
  run "$TOOL" remove falcon -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"import:falcon"*remove*plan*"a plan, planned, never run"* ]]
  [ -d "$IMPORTS/falcon" ]
  run "$TOOL" remove falcon
  [ "$status" -eq 0 ]
  [ ! -e "$IMPORTS/falcon" ]
  port -n
  run "$TOOL" remove falcon
  [ "$status" -eq 0 ]
  [ ! -e "$IMPORTS/falcon" ]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
}

@test "remove refuses when the imported files were used since; --force (asking first) undoes it anyway" {
  standard
  port
  echo '{"type":"user","text":"a new message here"}' >> "$HSESS/$SID.jsonl"
  run "$TOOL" list
  [[ "${lines[0]}" == *$'\tchanged\t'* ]]
  run "$TOOL" remove falcon
  [ "$status" -eq 1 ]
  [[ "$output" == *"session:$SID"*remove*refused*"changed since"* ]]
  [ -f "$HSESS/$SID.jsonl" ]
  run "$TOOL" remove falcon --force
  [ "$status" -eq 77 ]
  [ -f "$HSESS/$SID.jsonl" ]
  run "$TOOL" remove falcon --force -y
  [ "$status" -eq 0 ]
  [ ! -e "$HSESS/$SID.jsonl" ]
}

@test "an import run after another is taken back first" {
  standard
  port
  session "$SID2"
  "$TOOL" create there --from '~/code/app' --name heron --session "$SID2" >/dev/null
  run "$TOOL" run heron
  [ "$status" -eq 0 ]
  run "$TOOL" remove falcon
  [ "$status" -eq 1 ]
  [[ "$output" == *"heron was imported after falcon: take it back first"* ]]
  run "$TOOL" remove heron
  [ "$status" -eq 0 ]
  run "$TOOL" remove falcon
  [ "$status" -eq 0 ]
}

@test "a failure while copying changes nothing here, and leaves no staging folder" {
  standard
  FAKE_SCP_FAIL=1 port
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not copy the sessions from there: nothing changed"* ]]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
  [ ! -e "$HERE_DIR/BOOTSTRAP.md" ]
  [ ! -e "$IMPORTS/falcon/ran" ]
  [ -z "$(ls -A "$XDG_STATE_HOME/claude-import/staging")" ]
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
  run "$TOOL" list
  [[ "${lines[0]}" == *$'\tpartial\t'* ]]
  run "$TOOL" remove falcon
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
  run "$TOOL" remove falcon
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
  plan --no-handoff
  port
  [ "$status" -eq 0 ]
  [ ! -e "$FAKE/claude.args" ]
  [ -f "$HERE_DIR/BOOTSTRAP.md" ]
  run "$TOOL" remove falcon
  plan --no-bootstrap
  port
  [ "$status" -eq 0 ]
  [ ! -e "$HERE_DIR/BOOTSTRAP.md" ]
  [[ "${lines[-1]}" == "next: cd $HERE_DIR && claude --resume $SID" ]]
}

@test "memory only: no sessions copied; the next step starts a session" {
  standard
  plan --memory-only
  port
  [ "$status" -eq 0 ]
  [ ! -e "$HSESS/$SID.jsonl" ]
  cmp "$TMEM/MEMORY.md" "$HMEM/MEMORY.md"
  grep -q "Your memory was copied here" "$HERE_DIR/BOOTSTRAP.md"
  [[ "${lines[-1]}" == "next: cd $HERE_DIR && claude \"Read BOOTSTRAP.md and follow it\"" ]]
  run "$TOOL" create there --memory-only --sessions-only
  [ "$status" -eq 64 ]
  run "$TOOL" create there --memory-only --session "$SID"
  [ "$status" -eq 64 ]
}

@test "--session, given more than once: those conversations only; one that is not there finds nothing" {
  standard
  session "$SID2"
  local third=99999999-0000-0000-0000-000000000001
  session "$third"
  plan --session "$SID2" -s "$third"
  port
  [ "$status" -eq 0 ]
  [ -f "$HSESS/$SID2.jsonl" ] && [ -f "$HSESS/$third.jsonl" ]
  [ ! -e "$HSESS/$SID.jsonl" ]
  "$TOOL" create there --from '~/code/app' --name gone --session 99999999-0000-0000-0000-000000000000 >/dev/null
  run "$TOOL" run gone -n
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing found for session(s) 99999999-0000-0000-0000-000000000000"* ]]
  run "$TOOL" create there --session 'bad id'
  [ "$status" -eq 64 ]
}

@test "missing directories: here (refused at create), there (nothing found at run, its projects named), relative there (64)" {
  standard
  run "$TOOL" create there --from '~/code/app' --to "$HOME/nowhere"
  [ "$status" -eq 1 ]
  [[ "$output" == *"nowhere does not exist here"* ]]
  "$TOOL" create there --from '~/code/gone' --name gone >/dev/null
  run "$TOOL" run gone
  [ "$status" -eq 1 ]
  [[ "$output" == *"a project on there: ~/code/app"* ]]
  [[ "$output" == *"nothing found for $THERE/code/gone on there"* ]]
  run "$TOOL" create there --from code/app
  [ "$status" -eq 64 ]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
}

@test "a dropped connection: while copying, nothing changed; while writing BOOTSTRAP.md, the same, the rehearsal's failure recorded" {
  standard
  FAKE_DROP_AFTER=2 port
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing changed"* ]]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
  [ -z "$(ls -A "$XDG_STATE_HOME/claude-import/staging")" ]
  rm -f "$FAKE/connections"
  # resolve, list, three copies: then the handoff note and the facts are lost
  FAKE_DROP_AFTER=5 port
  [ "$status" -eq 1 ]
  [[ "$output" == *"lost there while writing BOOTSTRAP.md: nothing changed"* ]]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
  [ ! -e "$HERE_DIR/BOOTSTRAP.md" ]
  [ ! -e "$IMPORTS/falcon/ran" ]
  rm -f "$FAKE/connections"
  FAKE_DROP_AFTER=5 port -n
  [ "$status" -eq 1 ]
  run "$TOOL" show falcon
  [[ "$output" == *"Rehearsal: failed (lost there while writing BOOTSTRAP.md: nothing changed)"* ]]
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
  local b="$IMPORTS/falcon/preview.md"
  grep -qF "https://example.com/acme/app.git" "$b"
  ! grep -q "s3cr3t" "$b"
  ! grep -q "someone" "$b"
  grep -qF -- "- \`$THERE_DIR/.env\`" "$b"
  grep -qF -- "- \`$THERE_DIR/dev.sqlite3\`" "$b"
  ! grep -q "do-not-copy" "$b"
}

@test "a BOOTSTRAP.md here that is not claude-import's is refused, even with --force" {
  standard
  echo "# mine" > "$HERE_DIR/BOOTSTRAP.md"
  port --force
  [ "$status" -eq 1 ]
  [[ "$output" == *"bootstrap:BOOTSTRAP.md"*refused*"not claude-import's"* ]]
  [ "$(cat "$HERE_DIR/BOOTSTRAP.md")" = "# mine" ]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
  rm -r "$IMPORTS/falcon"
  plan --no-bootstrap
  port
  [ "$status" -eq 0 ]
  [ "$(cat "$HERE_DIR/BOOTSTRAP.md")" = "# mine" ]
}

@test "a path over 200 characters is refused, nothing changed" {
  standard
  local long="$HOME/$(printf 'a%.0s' {1..100})/$(printf 'b%.0s' {1..100})"
  mkdir -p "$long"
  "$TOOL" create there --from '~/code/app' --to "$long" --name long >/dev/null
  run "$TOOL" run long
  [ "$status" -eq 1 ]
  [[ "$output" == *"path over 200 characters"* ]]
  [ ! -e "$CLAUDE_CONFIG_DIR/projects" ]
}

@test "-i: SOURCE from the ssh config's Hosts (no wildcards), the project from the old Mac's, the sessions from a list, then a confirmation" {
  standard
  session "$SID2" "The second synthetic prompt"
  touch -t 202101010000 "$TSESS/$SID2.jsonl"
  mkdir -p "$HOME/.ssh"
  printf 'Host *.wild\n  User x\nHost sapphire there\n  User me\n' > "$HOME/.ssh/config"
  # there (2), the directory here (Enter), the project (1), the second session only (its number,
  # newest first: 1), yes
  ANFS_TEST_TERMINAL=1 run "$TOOL" create -i <<< $'2\n\n1\n1\ny'
  [ "$status" -eq 0 ]
  [[ "$output" == *"1) sapphire"* && "$output" == *"2) there"* ]]
  [[ "$output" != *"wild"* ]]
  [[ "$output" == *"~/code/app"* ]]
  [[ "$output" == *"$SID2"*"2021-01-01 00:00  The second synthetic prompt"* ]]
  [[ "$output" == *"$SID"*"2020-01-01 00:00  ${PROMPT:0:60}…"* ]]
  grep -qx "source=there" "$IMPORTS/falcon/plan"
  grep -qx "from=~/code/app" "$IMPORTS/falcon/plan"
  grep -qx "to=~/code/app" "$IMPORTS/falcon/plan"
  grep -qx "sessions=$SID2" "$IMPORTS/falcon/plan"
  # no at the confirmation: nothing saved
  ANFS_TEST_TERMINAL=1 run "$TOOL" create there --from '~/code/app' --name heron -i <<< $'\n\nn'
  [ "$status" -eq 1 ]
  [ ! -e "$IMPORTS/heron" ]
}

# --- either side Linux ------------------------------------------------------------------------

# A Debian machine's stand-ins in <dir>: uname (Linux; -n node2), hostname that fails (a minimal
# install has none: uname -n is used), id -un <user>. Usage: linux_bin <dir> <user>
linux_bin() {
  mkdir -p "$1"
  cat > "$1/uname" <<'EOF'
#!/bin/bash
case ${1:--s} in -s) echo Linux ;; -n) echo node2 ;; -r) echo 6.12.0-amd64 ;; *) echo Linux ;; esac
EOF
  printf '#!/bin/bash\nexit 1\n' > "$1/hostname"
  printf '#!/bin/bash\n[ "$1" = -un ] && echo %s || exec /usr/bin/id "$@"\n' "$2" > "$1/id"
  chmod +x "$1/uname" "$1/hostname" "$1/id"
}

# The old machine as node2 is: Debian, its home /home/ansible (here $T/home/ansible), the project
# ~/spaces, claude in mise's shims; uname, hostname and id faked there only
linux_there() {
  export THERE="$T/home/ansible" THERE_CLAUDE="$T/home/ansible/.claude" THERE_PATH="$T/linux"
  linux_bin "$THERE_PATH" ansible
  mkdir -p "$THERE/spaces/lib" "$THERE/.local/share/mise/shims" "$THERE/.local/bin"
  THERE_DIR="$THERE/spaces"
  TSESS="$THERE_CLAUDE/projects/$(enc "$THERE_DIR")" TMEM="$THERE_CLAUDE/projects/$(enc "$THERE_DIR")/memory"
  export CLAUDE_IMPORT_PATH="~/.local/share/mise/shims:~/.local/bin"
  fake_claude
  mv "$THERE/.local/bin/claude" "$THERE/.local/share/mise/shims/claude"
}

# A Linux transcript: its cwd, the paths a session names (the project's files, its memory, an
# upload), and paths it must keep (another directory, a longer name, a deeper path)
linux_session() {
  mkdir -p "$TSESS/$1/subagents" "$THERE_CLAUDE/uploads/$1"
  cat > "$TSESS/$1.jsonl" <<EOF
{"type":"user","cwd":"$THERE_DIR","message":{"role":"user","content":"$PROMPT"}}
{"type":"assistant","cwd":"$THERE_DIR","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"$THERE_DIR/lib/a.rb"}}]}}
{"type":"assistant","cwd":"$THERE_DIR","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"$TMEM/topic.md"}}]}}
{"type":"user","cwd":"$THERE_DIR","message":{"content":"see $THERE_CLAUDE/uploads/$1/notes.txt and $THERE/other/x, $THERE_DIR-old/y, /srv$THERE_DIR/z"}}
EOF
  echo "{\"type\":\"user\",\"cwd\":\"$THERE_DIR\",\"text\":\"sub\"}" > "$TSESS/$1/subagents/a.jsonl"
  echo "an uploaded file" > "$THERE_CLAUDE/uploads/$1/notes.txt"
  old "$TSESS" "$THERE_CLAUDE/uploads"
}

@test "Linux there: node2's ~/spaces found by its own name for the folder, copied here, the handoff asked with claude from mise's shims" {
  linux_there
  linux_session "$SID"
  memory "- [Topic](topic.md) — a synthetic memory"
  [[ "$TSESS" == *-home-ansible-spaces ]]
  run "$TOOL" create node2 --from '~/spaces' --name falcon
  [ "$status" -eq 0 ]
  grep -qx "from=~/spaces" "$IMPORTS/falcon/plan"
  run "$TOOL" run falcon
  [ "$status" -eq 0 ]
  [[ "$output" == *"from node2: $THERE_DIR"* && "$output" == *"to here: $HERE_DIR"* ]]
  [ -f "$HSESS/$SID.jsonl" ] && [ -f "$HSESS/$SID/subagents/a.jsonl" ]
  cmp "$THERE_CLAUDE/uploads/$SID/notes.txt" "$CLAUDE_CONFIG_DIR/uploads/$SID/notes.txt"
  cmp "$TMEM/MEMORY.md" "$HMEM/MEMORY.md"
  [ "$(paste -sd' ' "$FAKE/claude.args")" = "-p --resume $SID --fork-session --no-session-persistence --safe-mode --tools " ]
  # every script went without a tty (-T): its stdin is the script
  [ "$(grep -c '^ssh node2$' "$FAKE/log")" -eq "$(grep -c '^no tty$' "$FAKE/log")" ]
  grep -q "the synthetic task" "$HERE_DIR/BOOTSTRAP.md"
  # the machines: node2 by uname -n (no hostname there), its user, home and system; then this one
  grep -qF "| Old | node2 | ansible | $THERE | Linux | 9.9.9 (Claude Code) |" "$HERE_DIR/BOOTSTRAP.md"
  grep -qE "^\| New \| [^|]+ \| [^|]+ \| $HOME \| macOS " "$HERE_DIR/BOOTSTRAP.md"
  grep -qF -- "- **Operating system:** Linux is now macOS" "$HERE_DIR/BOOTSTRAP.md"
  grep -qF "is now \`$HERE_DIR\`" "$HERE_DIR/BOOTSTRAP.md"
  [[ "${lines[-1]}" == "next: cd $HERE_DIR && claude --resume $SID \"Read BOOTSTRAP.md and follow it\"" ]]
}

@test "Linux there: the conversations' old directories rewritten to here's, the rest kept, each file's time too; a later import of more still takes it" {
  linux_there
  linux_session "$SID"
  memory "- x"
  plan_l() { "$TOOL" create node2 --from '~/spaces' --name "$1" >/dev/null; }
  plan_l falcon
  run "$TOOL" run falcon
  [ "$status" -eq 0 ]
  [[ "$output" == *"the old directories rewritten to here's in 2 conversation file(s): $THERE_DIR is $HERE_DIR"* ]]
  local f="$HSESS/$SID.jsonl"
  ! grep -qF "\"cwd\":\"$THERE_DIR\"" "$f"
  [ "$(grep -cF "\"cwd\":\"$HERE_DIR\"" "$f")" -eq 4 ]
  grep -qF "\"file_path\":\"$HERE_DIR/lib/a.rb\"" "$f"
  grep -qF "\"file_path\":\"$HMEM/topic.md\"" "$f"
  grep -qF "see $CLAUDE_CONFIG_DIR/uploads/$SID/notes.txt and $THERE/other/x, $THERE_DIR-old/y, /srv$THERE_DIR/z" "$f"
  grep -qF "\"cwd\":\"$HERE_DIR\"" "$HSESS/$SID/subagents/a.jsonl"
  while IFS= read -r l; do jq -e . <<< "$l" >/dev/null; done < "$f"
  # the old machine's copy is as it was; the copy here keeps its time
  grep -qF "\"cwd\":\"$THERE_DIR\"" "$TSESS/$SID.jsonl"
  run "$TOOL" show falcon
  [[ "$output" == *"- $SID  (2020-01-01 00:00, “${PROMPT:0:60}…”)"* ]]
  grep -qF "The project's own paths in the conversation were rewritten to the new directory" "$HERE_DIR/BOOTSTRAP.md"
  # the conversation went on there: the copy here, rewritten the same way, is the start of it
  echo "{\"type\":\"user\",\"cwd\":\"$THERE_DIR\",\"text\":\"later\"}" >> "$TSESS/$SID.jsonl"
  old "$TSESS"
  plan_l heron
  run "$TOOL" run heron
  [ "$status" -eq 0 ]
  [[ "$output" == *"session:$SID"*update*done*"more messages"* ]]
  [ "$(tail -1 "$f")" = "{\"type\":\"user\",\"cwd\":\"$HERE_DIR\",\"text\":\"later\"}" ]
}

@test "the same directory on both machines: nothing rewritten" {
  standard
  plan
  # there the project is ~/code/app as here, but each home its own: rewritten; the same absolute
  # path on both is not
  run "$TOOL" run falcon -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"rewritten to here's in 1 conversation file(s)"* ]]
  rm -r "$IMPORTS/falcon"
  local shared="$T/shared/app"
  mkdir -p "$shared"
  export THERE_DIR="$shared"
  TSESS="$THERE_CLAUDE/projects/$(enc "$shared")"
  session "$SID2"
  "$TOOL" create there --from "$shared" --to "$shared" --name heron >/dev/null
  run "$TOOL" run heron
  [ "$status" -eq 0 ]
  [[ "$output" != *"rewritten"* ]]
  cmp "$TSESS/$SID2.jsonl" "$CLAUDE_CONFIG_DIR/projects/$(enc "$shared")/$SID2.jsonl"
}

@test "Linux there: ~/spaces a link, its folder under the name Claude Code was started through" {
  linux_there
  mkdir -p "$THERE/work"
  rm -r "$THERE/spaces"
  local mv_to="$THERE/work/spaces"; mkdir -p "$mv_to"
  ln -s "$mv_to" "$THERE/spaces"
  # sessions under the link's name (-home-ansible-spaces), none under the physical path's
  linux_session "$SID"
  [ ! -e "$THERE_CLAUDE/projects/$(enc "$mv_to")" ]
  "$TOOL" create node2 --from '~/spaces' --name falcon --no-bootstrap >/dev/null
  run "$TOOL" run falcon
  [ "$status" -eq 0 ]
  [[ "$output" == *"from node2: $THERE/spaces"* ]]
  [ -f "$HSESS/$SID.jsonl" ]
  grep -qF "\"file_path\":\"$HERE_DIR/lib/a.rb\"" "$HSESS/$SID.jsonl"
}

@test "Linux here: from a Mac (its system said), and Linux to Linux (none said)" {
  # this machine Linux, the old one a Mac: uname here only, the Mac's own there
  linux_bin "$T/bin" tester
  mkdir -p "$T/mac"
  printf '#!/bin/bash\nexec /usr/bin/uname "$@"\n' > "$T/mac/uname"; chmod +x "$T/mac/uname"
  export THERE_PATH="$T/mac"
  standard
  plan
  run "$TOOL" run falcon -n
  [ "$status" -eq 0 ]
  grep -qE "^\| Old \| [^|]+ \| [^|]+ \| $THERE \| macOS " "$IMPORTS/falcon/preview.md"
  grep -qF "| New | node2 | tester | $HOME | Linux | unknown |" "$IMPORTS/falcon/preview.md"
  grep -qF -- "- **Operating system:** macOS" "$IMPORTS/falcon/preview.md"
  grep -qF "is now Linux:" "$IMPORTS/falcon/preview.md"
  # Linux to Linux: the same system, not said
  export THERE_PATH="$T/bin"
  run "$TOOL" run falcon -n
  [ "$status" -eq 0 ]
  grep -qF "| Old | node2 | tester | $THERE | Linux |" "$IMPORTS/falcon/preview.md"
  ! grep -q "Operating system" "$IMPORTS/falcon/preview.md"
}

@test "-i, Linux there: node2's projects by the directory each was worked in, ~/spaces under its home" {
  linux_there
  linux_session "$SID"
  memory "- x"
  # the directory here (Enter), the project (1), every conversation (Enter), yes
  ANFS_TEST_TERMINAL=1 run "$TOOL" create node2 -i --name falcon <<< $'\n1\n\ny'
  [ "$status" -eq 0 ]
  [[ "$output" == *"~/spaces"* ]]
  grep -qx "from=~/spaces" "$IMPORTS/falcon/plan"
  grep -qx "sessions=" "$IMPORTS/falcon/plan"
}
