# Shared setup for chorus's tests.
#
# Every test runs the package's scripts linked into a HOME in the per-test temp directory, as ppm
# links them (~/.local/bin/chorus, ~/.local/lib/chorus), with every XDG_* directory inside it, so
# nothing reaches the real ~/.config/chorus, ~/.claude, ~/.config/opencode, ~/.pi or the skips
# (PI_CODING_AGENT_DIR and OPENCODE_* unset). anfs's libraries are
# ANFS_TEST_LIB's (stack's convention: a core checkout's lib/anfs), else the installed ones, linked
# in; dsm (core/dsm: the stores and their records, which chorus reads and runs) is DSM_TEST_PKG's,
# else that core checkout's packages/dsm, else the installed one. PATH is the stubs', bash's, git's, yq's and jq's directories and the system's. Git
# repositories are made in the test (repo, worktree); none has a remote but the one a test adds.

# not <command> [args...]: succeeds when the command fails. A bare `! command` fails a test only as
# its last line (bash's errexit ignores a negated command); a call to not fails it anywhere.
not() { ! "$@"; }

_CHORUS_REAL_HOME="${_CHORUS_REAL_HOME:-$HOME}"

# Node, for the OpenCode and Pi adapters' tests (adapter.mjs): CHORUS_TEST_NODE, else mise's
# install of the person running the tests, else the one on PATH (a mise shim does not run in the
# test HOME, so the install's binary is preferred), found before HOME changes
if [[ -z "${CHORUS_NODE:-}" ]]; then
  for CHORUS_NODE in "${CHORUS_TEST_NODE:-}" "$_CHORUS_REAL_HOME/.local/share/mise/installs/node/latest/bin/node" "$(command -v node 2>/dev/null)"; do
    [[ -n "$CHORUS_NODE" && -x "$CHORUS_NODE" ]] && break
    CHORUS_NODE=""
  done
  export CHORUS_NODE
fi

# Skips the test without a Node that strips TypeScript's types (22.6 or later)
need_node() {
  [[ -n "$CHORUS_NODE" ]] || skip "no node (CHORUS_TEST_NODE)"
  "$CHORUS_NODE" -e 'const [a,b]=process.versions.node.split(".").map(Number); process.exit(a>22||(a===22&&b>=6)?0:1)' ||
    skip "node $("$CHORUS_NODE" --version) does not strip types (22.6 or later)"
}

# adapter <harness> <args...>: the harness's adapter through adapter.mjs (its usage there)
adapter() { "$CHORUS_NODE" --experimental-strip-types --no-warnings "$BATS_TEST_DIRNAME/adapter.mjs" "$@"; }

chorus_setup() {
  PKG=$(cd -P "$BATS_TEST_DIRNAME/.." && pwd -P)
  local lib="${ANFS_TEST_LIB:-$HOME/.local/lib/anfs}"
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" ]] || skip "anfs's libraries are not installed at $lib"
  lib=$(cd -P "$lib" && pwd -P)
  local dsm="${DSM_TEST_PKG:-$lib/../../../../../dsm}"
  if [[ -f "$dsm/home/.local/lib/dsm/dsm.sh" ]]; then
    dsm=$(cd -P "$dsm" && pwd -P)
    DSM_TLIB="$dsm/home/.local/lib/dsm" DSM_TBIN="$dsm/home/.local/bin/dsm"
  elif [[ -f "$HOME/.local/lib/dsm/dsm.sh" ]]; then
    DSM_TLIB=$(cd -P "$HOME/.local/lib/dsm" && pwd -P) DSM_TBIN=$(cd -P "$HOME/.local/bin" && pwd -P)/dsm
  else
    skip "dsm (core/dsm) is not installed, and no DSM_TEST_PKG"
  fi
  mkdir -p "$BATS_TEST_TMPDIR/home" "$BATS_TEST_TMPDIR/bin"
  # BATS_TEST_TMPDIR sits under /var on macOS, a symlink to /private/var: HOME canonical, so the
  # paths chorus prints and stores compare equal
  HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  [[ "$HOME" != "$_CHORUS_REAL_HOME" && "$HOME" != "$_CHORUS_REAL_HOME"/* ]] || { echo "HOME is not a temp dir" >&2; return 1; }
  XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset ANFS_CONFIG_HOME ANFS_DATA_HOME ANFS_CACHE_HOME ANFS_STATE_HOME ANFS_DEBUG ANFS_TABLE ANFS_JSON
  unset CHORUS_CONFIG_HOME CHORUS_DATA_HOME CHORUS_STATE_HOME CHORUS_CACHE_HOME CHORUS_AGENT CHORUS_NOW CHORUS_UI_URL
  unset DSM_CONFIG_HOME DSM_DATA_HOME DSM_STATE_HOME DSM_CACHE_HOME DSM_AGENT DSM_SESSION DSM_NOW DSM_LIB DSM_UI_URL DSM_INDEX
  unset PPM_STATE_HOME CLAUDE_ENV_FILE "${!CLAUDE@}" PI_CODING_AGENT_DIR "${!OPENCODE@}"
  unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)
  unset COLUMNS NO_COLOR GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  export ANFS_LOG=off ANFS_EVENTS=off
  export USER=tester
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
  export GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$HOME/.local/lib" "$HOME/.local/bin"
  ln -s "$lib" "$HOME/.local/lib/anfs"
  ln -s "$PKG/home/.local/lib/chorus" "$HOME/.local/lib/chorus"
  ln -s "$DSM_TLIB" "$HOME/.local/lib/dsm"
  ln -s "$DSM_TBIN" "$HOME/.local/bin/dsm"
  ln -s "$PKG/home/.local/bin/chorus" "$HOME/.local/bin/chorus"
  CHORUS="$HOME/.local/bin/chorus"
  HOOK="$HOME/.local/lib/chorus/claude/hook"
  SET="$PKG/home/.local/lib/chorus/claude/settings"
  export HOOK
  stubs
  PATH="$BATS_TEST_TMPDIR/bin:$(dirname "$(command -v bash)"):$(dirname "$(command -v git)"):$(dirname "$(command -v yq)"):$(dirname "$(command -v jq)"):/usr/bin:/bin:/usr/sbin:/sbin"
  export PATH
  cd "$HOME" || return 1
}

chorus() { "$CHORUS" "$@"; }
dsm() { "$HOME/.local/bin/dsm" "$@"; }

# A file in the test HOME: <path relative to ~> <content, \n-escaped>
file() {
  mkdir -p "$(dirname "$HOME/$1")"
  printf '%b' "$2" > "$HOME/$1"
}

# A git repository at ~/<path>, on <branch> (default main), with one commit
repo() {
  git init -q -b "${2:-main}" "$HOME/$1"
  git -C "$HOME/$1" commit -q --allow-empty -m init
}

# --- The repositories anfs knows (chorus finds projects among them: anfs-daqw) ----------------
# Stub anfs and wsm, reading what the test registered: `anfs src ls --json` prints
# $STUB/src.json ({source, path}), `wsm repo list --json` $STUB/wsm.json (wsm's keys; filters
# ignored: chorus filters), `anfs events ...` $STUB/events.jsonl (the report's event log);
# `anfs notify ...` keeps its argv in $STUB/notified, failing (69) while $STUB/notify-fail exists
stubs() {
  STUB="$BATS_TEST_TMPDIR/stub"
  mkdir -p "$STUB" "$BATS_TEST_TMPDIR/bin"
  printf '[]\n' > "$STUB/src.json"
  printf '[]\n' > "$STUB/wsm.json"
  cat > "$BATS_TEST_TMPDIR/bin/anfs" <<STUBEOF
#!/usr/bin/env bash
case "\$1 \${2:-}" in
  "src ls"|"src list") cat "$STUB/src.json" ;;
  events*) [[ ! -f "$STUB/events.jsonl" ]] || cat "$STUB/events.jsonl" ;;
  notify*) printf '%s|' "\$@" > "$STUB/notified"; [[ ! -f "$STUB/notify-fail" ]] || exit 69 ;;
  *) exit 64 ;;
esac
STUBEOF
  cat > "$BATS_TEST_TMPDIR/bin/wsm" <<STUBEOF
#!/usr/bin/env bash
case "\$1 \${2:-}" in
  "repo list") cat "$STUB/wsm.json" ;;
  "role list") [[ -f "$STUB/roles.json" ]] || exit 64; cat "$STUB/roles.json" ;;
  "ls "*|"list "*) [[ -f "$STUB/spaces.json" ]] || exit 64; cat "$STUB/spaces.json" ;;
  *) exit 64 ;;
esac
STUBEOF
  chmod +x "$BATS_TEST_TMPDIR/bin/anfs" "$BATS_TEST_TMPDIR/bin/wsm"
  export STUB
}

# A source anfs knows: <alias> <dir, ~-relative or absolute>
src() {
  local d="$2"
  [[ "$d" == /* ]] || d="$HOME/${d#\~/}"
  jq --arg s "$1" --arg p "$d" '. + [{source: $s, status: "clean", path: $p}]' "$STUB/src.json" > "$STUB/src.tmp" &&
    mv "$STUB/src.tmp" "$STUB/src.json"
  rm -f "$HOME/.cache/chorus/projects.tsv" "$HOME/.cache/dsm/stores.tsv"
}

# A wsm repository: <id> (<space>/<path>) <dir, ~-relative or absolute; - not cloned> [role]
# [space] (default: the id's first segment)
wsm_repo() {
  local d="$2" id="$1" role="${3:-code}" space="${4:-${1%%/*}}"
  [[ "$d" == - || "$d" == /* ]] || d="$HOME/${d#\~/}"
  jq --arg r "$id" --arg d "$d" --arg role "$role" --arg sp "$space" '. + [{repository: $r, status: (if $d == "-" then "not installed" else "clean" end),
      space: $sp, path: ($r | ltrimstr($sp + "/")), dir: (if $d == "-" then null else $d end), role: $role}]' \
    "$STUB/wsm.json" > "$STUB/wsm.tmp" && mv "$STUB/wsm.tmp" "$STUB/wsm.json"
  rm -f "$HOME/.cache/chorus/projects.tsv" "$HOME/.cache/dsm/stores.tsv"
}

# What wsm role ls --role=docs says: <space> <the repository its docs resolve to> [from] [parent]
# (the space's parent, wsm 0.21.0's: none at the top); the stub answers role list only once one is
# given (a wsm before 0.20.0 has none)
wsm_role() {
  [[ -f "$STUB/roles.json" ]] || printf '[]\n' > "$STUB/roles.json"
  jq --arg s "$1" --arg r "$2" --arg f "${3:-own}" --arg p "${4:-}" \
    '. + [{space: $s, role: "docs", repository: $r, from: $f, dir: "", parent: (if $p == "" then null else $p end)}]' \
    "$STUB/roles.json" > "$STUB/roles.tmp" && mv "$STUB/roles.tmp" "$STUB/roles.json"
  rm -f "$HOME/.cache/chorus/projects.tsv" "$HOME/.cache/dsm/stores.tsv"
}

# What wsm ls says of an installed space: <space> <dir, ~-relative or absolute> (its space.yml's
# directory); the stub answers ls only once one is given
wsm_space() {
  local d="$2"
  [[ "$d" == /* ]] || d="$HOME/${d#\~/}"
  [[ -f "$STUB/spaces.json" ]] || printf '[]\n' > "$STUB/spaces.json"
  jq --arg s "$1" --arg d "$d" '. + [{space: $s, status: "installed", dir: $d}]' "$STUB/spaces.json" > "$STUB/spaces.tmp" &&
    mv "$STUB/spaces.tmp" "$STUB/spaces.json"
}

# The id of the repo at <dir> (absolute) the stubs know, else it is made a source: its path under
# ~, / made - (~/space/docs: space-docs)
repo_id() {
  local d="$1" id
  id=$(jq -r --arg d "$d" 'map(select(.dir == $d)) | .[0].repository // empty' "$STUB/wsm.json")
  [[ -n "$id" ]] || id=$(jq -r --arg d "$d" 'map(select(.path == $d)) | .[0].source // empty' "$STUB/src.json")
  if [[ -z "$id" ]]; then
    id="${d#"$HOME"/}" id="${id//\//-}"
    src "$id" "$d"
  fi
  printf '%s\n' "$id"
}

# A docs store, as chorus 0.10's project file said it: <name> <yaml, \n-escaped: source.path,
# repos (paths), level, prefix, report.repos>. Written as chorus 0.34 and dsm have it: the
# source a wsm repository of role docs (the one at that directory, else <name>/<its directory's
# name>, in the space <name> whose directory is the one above it), the space's space.yml naming it
# (stores: {docs: <its path>, also: the repos}) and its guard (guard.level: the level; guard.also:
# the repos, each path the id of a repo the stubs know, made a source when none; the stub wsm still
# says role docs, as a wsm before 0.23 does), the store's .anfs/store.yml its prefix (default the
# name, its label), its chorus.yml report.repos. project_v1 writes the old file instead
project() {
  local name="$1" y sp p tag out sid space path spdir pol
  y=$(printf '%b' "$2")
  sp=$(yq -r '.source.path // ""' <<< "$y")
  sp="${sp/#\~/$HOME}"
  mkdir -p "$sp"
  sid=$(jq -r --arg d "$sp" 'map(select(.dir == $d)) | .[0].repository // empty' "$STUB/wsm.json")
  if [[ -n "$sid" ]]; then
    jq --arg r "$sid" 'map(if .repository == $r then .role = "docs" else . end)' "$STUB/wsm.json" > "$STUB/wsm.tmp" &&
      mv "$STUB/wsm.tmp" "$STUB/wsm.json"
  else
    sid="$name/${sp##*/}"
    wsm_repo "$sid" "$sp" docs "$name"
  fi
  space=$(jq -r --arg r "$sid" 'map(select(.repository == $r)) | .[0].space' "$STUB/wsm.json")
  path=$(jq -r --arg r "$sid" 'map(select(.repository == $r)) | .[0].path' "$STUB/wsm.json")
  spdir="${sp%/"$path"}"
  # dsm's settings (.anfs/store.yml: the prefix), chorus's (chorus.yml: report.repos) where any
  mkdir -p "$sp/.anfs"
  out="prefix: $(yq -r ".prefix // \"$name\"" <<< "$y")"$'\n'
  [[ ! -f "$sp/.anfs/store.yml" ]] || out+="$(grep -v '^prefix:' "$sp/.anfs/store.yml" || true)"
  printf '%s\n' "${out%$'\n'}" > "$sp/.anfs/store.yml"
  if [[ "$(yq -r '.report | tag' <<< "$y")" != '!!null' ]]; then
    printf 'report:\n%s\n' "$(_ids_yaml repos "$(yq -o=json -I=0 '.report.repos' <<< "$y")" "  ")" > "$sp/chorus.yml"
  fi
  # its id (.anfs/id, read from its default branch): committed where the store is a git clone
  if [[ ! -f "$sp/.anfs/id" ]]; then
    mkdir -p "$sp/.anfs" && printf '%s\n' "$(printf '%s' "$name" | shasum | tr '0189' 'abcd' | cut -c1-10)" > "$sp/.anfs/id"
    if git -C "$sp" rev-parse -q --verify HEAD >/dev/null 2>&1; then
      git -C "$sp" add .anfs/id && git -C "$sp" commit -q -m "store id" -- .anfs/id
    fi
  fi
  # its space.yml in the new shape (anfs-pvkbg): stores: names it, guard: {level, also}
  pol="guard:"$'\n'
  tag=$(yq -r '.level | tag' <<< "$y")
  [[ "$tag" == '!!null' ]] || pol+="  level: $(yq -r '.level' <<< "$y")"$'\n'
  p=$(_ids_yaml also "$(yq -o=json -I=0 '.repos' <<< "$y")" "  ")
  [[ -z "$p" ]] || pol+="$p"$'\n'
  [[ "$pol" != "guard:"$'\n' ]] || pol="guard: {}"$'\n'
  # stores.also: the same repos, whose commits count (dsm's, as dsm migrate writes it)
  printf 'repositories: []\nstores:\n  docs: %s\n%s%s' "$path" "${p:+$p$'\n'}" "$pol" > "$spdir/space.yml"
  rm -f "$HOME/.cache/chorus/projects.tsv" "$HOME/.cache/dsm/stores.tsv"
}

# A project as chorus 0.10-0.25's chorus.yml said it (name, prefix, level, repos, report.repos:
# deprecated, read for a while), at its source, a repo the stubs know (made a source when none)
project_v1() {
  local name="$1" y sp p tag out
  y=$(printf '%b' "$2")
  sp=$(yq -r '.source.path // ""' <<< "$y")
  sp="${sp/#\~/$HOME}"
  mkdir -p "$sp"
  repo_id "$sp" >/dev/null
  out="name: $name"$'\n'
  p=$(yq -r '.prefix // ""' <<< "$y"); [[ -z "$p" ]] || out+="prefix: $p"$'\n'
  tag=$(yq -r '.level | tag' <<< "$y")
  [[ "$tag" == '!!null' ]] || out+="level: $(yq -r '.level' <<< "$y")"$'\n'
  p=$(_ids_yaml repos "$(yq -o=json -I=0 '.repos' <<< "$y")" "")
  [[ -z "$p" ]] || out+="$p"$'\n'
  if [[ "$(yq -r '.report | tag' <<< "$y")" != '!!null' ]]; then
    out+="report:"$'\n'"$(_ids_yaml repos "$(yq -o=json -I=0 '.report.repos' <<< "$y")" "  ")"$'\n'
  fi
  printf '%s' "$out" > "$sp/chorus.yml"
  rm -f "$HOME/.cache/chorus/projects.tsv" "$HOME/.cache/dsm/stores.tsv"
}

# <key> <JSON value> <indent>: the key with each path made an id (a list), or the value as it is
_ids_yaml() {
  local key="$1" v="$2" ind="$3" p
  case "$v" in
    null) ;;
    \[*)
      printf '%s%s:\n' "$ind" "$key"
      if [[ "$v" == "[]" ]]; then printf '%s  []\n' "$ind"; return 0; fi
      while IFS= read -r p; do
        if [[ "$p" == "~"* || "$p" == /* ]]; then p="${p/#\~/$HOME}"; p=$(repo_id "$p"); fi
        printf '%s  - %s\n' "$ind" "$p"
      done < <(jq -r '.[] | tostring' <<< "$v") ;;
    *)
      p=$(jq -r 'tostring' <<< "$v")
      if [[ "$p" == "~"* || "$p" == /* ]]; then p="${p/#\~/$HOME}"; p=$(repo_id "$p"); fi
      printf '%s%s: %s\n' "$ind" "$key" "$p" ;;
  esac
}

# A docs store taken away: its space's repository is no longer role: docs (an edit of its
# space.yml, which the cache watches: written again, the cache older)
unstore() {
  local d
  jq 'map(if .role == "docs" then .role = "code" else . end)' "$STUB/wsm.json" > "$STUB/wsm.tmp" &&
    mv "$STUB/wsm.tmp" "$STUB/wsm.json"
  for d in $(jq -r '.[] | .dir // empty' "$STUB/wsm.json"); do [[ ! -f "${d%/*}/space.yml" ]] || touch "${d%/*}/space.yml"; done
  [[ ! -f "$HOME/.cache/dsm/stores.tsv" ]] || touch -t 200001010000 "$HOME/.cache/dsm/stores.tsv"
}

# The usual fixture: ~/repo governed by project anfs (level <level>, default block), its source
# ~/docs (a git repository, not governed; its chorus.yml defines the project)
governed() {
  repo repo
  repo docs
  project anfs "source: {type: chorus, path: ~/docs}\nrepos:\n  - ~/repo\nlevel: ${1:-block}\n"
}

# stack/<pkg> installed, as ppm records it: a tracker, and the source's package.yml declaring
# meta.agent <agent>
installed() {
  mkdir -p "$HOME/.local/state/ppm/installed/stack" "$HOME/.local/share/anfs/sources/stack/packages/$1"
  printf 'version: 0.1.0\n' > "$HOME/.local/state/ppm/installed/stack/$1.yml"
  printf 'version: 0.1.0\nmeta:\n  agent: %s\n' "$2" > "$HOME/.local/share/anfs/sources/stack/packages/$1/package.yml"
}

# A JSON field of <json>: <json> <jq filter>
jf() { jq -r "$2" <<< "$1"; }

# --- Reports (report.bats, report-facts.bats, report-check.bats, timer.bats) --------------------

# 15 Dec 2026, 00:00 in +08, the fixtures' day
T0=1797264000

# commit_at <repo> <seconds after T0> <message> [<file> <content>]...: a commit at that time
commit_at() {
  local r="$HOME/$1" t=$(( T0 + $2 )) msg="$3"
  shift 3
  while [[ $# -ge 2 ]]; do
    mkdir -p "$(dirname "$r/$1")"
    printf '%b' "$2" > "$r/$1"
    git -C "$r" add -- "$1"
    shift 2
  done
  GIT_AUTHOR_DATE="@$t +0800" GIT_COMMITTER_DATE="@$t +0800" git -C "$r" commit -q --allow-empty -m "$msg"
}

# The report fixture: project anfs governing ~/core, its source ~/docs (both with commits before
# and in the period 00:00 → 06:00 of 15 Dec 2026, +08), an unmerged branch, an event log (a stub
# anfs), and a narrative command (bin/narrate) that keeps its prompt and prints NARRATIVE's file
report_fixture() {
  export TZ='<+08>-8' CHORUS_NOW=$(( T0 + 6 * 3600 )) CHORUS_REPORT_HOST=testhost CHORUS_TEST_OS=linux
  export CHORUS_REPORT_NARRATIVE="$BATS_TEST_TMPDIR/bin/narrate" CHORUS_REPORT_RETRIES=0
  git init -q -b main "$HOME/core"
  commit_at core -3600 "old: before the period" packages/anfs/package.yml 'version: 0.1.0\n'
  commit_at core 3600 "anfs 0.2.0: cli/09, actions speak JSON" packages/anfs/package.yml 'version: 0.2.0\n'
  commit_at core 7200 "a fix with no plan" README.md 'fixed\n'
  git -C "$HOME/core" checkout -q -b work
  commit_at core 5400 "work in progress on the next thing"
  git -C "$HOME/core" checkout -q main
  git init -q -b main "$HOME/docs"
  # the docs, in chorus format 2 (FORMAT.md): a unit, its plans (cli/09 and cli/10 before), a
  # backlog idea and bug
  commit_at docs -7200 "docs: the start" \
    units/cli.md '---\ntype: unit\nid: cli\nobjective: one CLI\nstate: active\n---\n\n# cli\n' \
    items/anfs-09ac-actions.md '---\ntype: item\nid: anfs-09ac\ntitle: Actions speak JSON\nkind: plan\nstate: draft\nunit: cli\naka: [cli/09]\n---\n\n# 09\n' \
    items/anfs-10nx-next.md '---\ntype: item\nid: anfs-10nx\ntitle: chorus next\nkind: plan\nstate: draft\nunit: cli\naka: [cli/10]\n---\n\n# 10\n' \
    items/anfs-0ld1-old-entry.md '---\ntype: item\nid: anfs-0ld1\ntitle: Old entry\nkind: idea\nstate: draft\n---\n\nStill open.\n' \
    items/anfs-f1x0-fixed-thing.md '---\ntype: item\nid: anfs-f1x0\ntitle: Fixed thing\nkind: bug\nstate: ready\n---\n\nBroken.\n' \
    ROADMAP.md '# Roadmap\n\n- [ ] `cli/09`: actions\n- [ ] `cli/10`: next\n' \
    DELIVERABLE.md '# The deliverable\n\n| # | Milestone | Done when | Status |\n|---|---|---|---|\n| M1 | **One toolkit** | every tool passes; cli | **Started.** cli/09 open |\n| M2 | **Machines** | machines from repos | **Not started.** |\n'
  commit_at docs 10800 "cli/09: done; backlog; decided" \
    units/cli.md '---\ntype: unit\nid: cli\nobjective: one CLI\nstate: active\n---\n\n# cli\n\n## Decisions\n\n### D1. JSON Lines for actions\n\n*Decided 2026-12-15 by human:person.*\n' \
    items/anfs-09ac-actions.md '---\ntype: item\nid: anfs-09ac\ntitle: Actions speak JSON\nkind: plan\nstate: done\nunit: cli\naka: [cli/09]\n---\n\n# 09\n' \
    items/anfs-09ac-actions.log.md '## 2026-12-15\n\nDone.\n' \
    items/anfs-f1x0-fixed-thing.md '---\ntype: item\nid: anfs-f1x0\ntitle: Fixed thing\nkind: bug\nstate: done\n---\n\nBroken; fixed.\n' \
    items/anfs-pu5h-push-the-repos.md '---\ntype: item\nid: anfs-pu5h\ntitle: Push the repos\nkind: task\nstate: ready\nneeds: person\n---\n\n**Needs the person:** the push, from their key.\n' \
    ROADMAP.md '# Roadmap\n\n- [x] `cli/09`: actions (done 2026-12-15)\n- [ ] `cli/10`: next\n' \
    notes/idea.md '# An idea\n' \
    DELIVERABLE.md '# The deliverable\n\n| # | Milestone | Done when | Status |\n|---|---|---|---|\n| M1 | **One toolkit** | every tool passes; cli | **Nearly done.** cli/09 done |\n| M2 | **Machines** | machines from repos | **Not started.** |\n'
  project anfs "source: {type: chorus, path: ~/docs}\nrepos:\n  - ~/core\nlevel: block\n"
  # the event log: anfs events ls's JSON lines (the stub anfs prints them)
  cat > "$STUB/events.jsonl" <<'EVENTS'
{"type":"io.anfs.package.installed","subject":"core/ppm","time":"2026-12-14T15:00:00.123Z","actor":"shell:tester","data":{"package":"ppm","version":"0.11.2","from":"0.11.1"}}
{"type":"io.anfs.site.applied","subject":"home","time":"2026-12-14T21:00:00Z","actor":"shell:tester","data":{}}
EVENTS
  # the narrative: keeps each prompt (prompt-1, prompt-2, ...), prints NARRATIVE's file (or a
  # body naming only facts)
  cat > "$BATS_TEST_TMPDIR/bin/narrate" <<'STUB'
#!/usr/bin/env bash
n=1; while [[ -e "$BATS_TEST_TMPDIR/prompt-$n" ]]; do n=$((n + 1)); done
cat > "$BATS_TEST_TMPDIR/prompt-$n"
pwd > "$BATS_TEST_TMPDIR/narrate-pwd"
if [[ -n "${NARRATIVE:-}" ]]; then cat "$NARRATIVE"; else printf '## Done\n\n- Actions speak JSON.\n'; fi
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/narrate"
  export BATS_TEST_TMPDIR
  cd "$HOME/docs" || return 1
}

# A report body for the narrative stub to print: <body, \n-escaped>
narrative() {
  printf '%b' "$1" > "$BATS_TEST_TMPDIR/narrative.md"
  export NARRATIVE="$BATS_TEST_TMPDIR/narrative.md"
}
