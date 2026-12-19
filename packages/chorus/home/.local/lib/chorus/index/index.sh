#!/usr/bin/env bash
# shellcheck disable=SC2034,SC2153,SC2190 # the globals are format.sh's and chorus's (I_*, U_*, R_*, DOC_*, P_*)
# chorus's index of a source (anfs-adru2): one SQLite database per source, in chorus's cache
# ($XDG_CACHE_HOME/chorus/<store id>.sqlite3), never in the repo. Git stays the single truth: the
# index holds only what can be read again from git (and the event log's files), so deleting it
# loses nothing (chorus index --rebuild, or any read, builds it again). Sourced by chorus after
# format.sh, for chorus index and the readers that use it (chorus list). The display still reads
# the files: chorus show, the ui's item page.
#
#   _idx_usable           whether the source can be indexed: IDX_DB, its database
#   _idx_refresh [full]   bring the index current (only what changed), or build it from nothing
#   _idx_list             chorus list's rows (or its --json) from the index; 1 when it cannot
#   _idx_cmd              chorus index
#
# WHAT IS IN IT. Each row is stamped with what it came from: a file's row with its blob (git's
# hash of the file as read) and the last commit that changed the file (NULL when it was read from
# a working tree that differs: a file not yet committed).
#
#   items        an item's front matter as chorus list reads it (_fmt_load's I_*; the list keys
#                also as JSON arrays), what its body says (needs_line, tasks), its body (FTS5)
#   units        a unit's front matter and body (FTS5); features: the rows of its catalog
#                (_fmt_rows_load's) that a trailer may name (<unit>#<slug>)
#   docs         every other .md of the source: type, title, description, body (FTS5); an item's
#                attachment names its item
#   attachments  every file of items/ that is not an item's own: its item, part and type
#                (research, review, findings, log, qa, session, ...)
#   questions    the Q&A sidecars' questions (items/<id>.qa.yml, FORMAT.md 2.10), each answer
#                (FTS5 over prompt and note)
#   notices      the register's notices (notices/<id>.yml, FORMAT.md 2.12): id, title, summary
#                (FTS5), publisher, state as written, when; their responses are not indexed
#   repos        the project's code repos (progress counts their commits) and the source itself
#   commits      every commit of their default branches, and of their other branches (merged 0),
#                its subject in FTS5; commit_items its Chorus-Item trailers; branches and
#                branch_ids the branch names that name an item (FORMAT.md 7)
#   events       the event log's lines of the scopes the project lives in (the spaces of its
#                source and repos; host for a repo in none), from $ANFS_STATE_HOME/events
#
# FRESHNESS. Every read checks first that the index is current, cheaply: one git status of the
# source (its HEAD and what differs from it), one git for-each-ref per repo, one stat of the event
# log's month files; equal to what the index was built from, the rows are read as they are. Else
# only what changed is read again: the source's paths that changed between the commit indexed and
# HEAD, and those that differ from HEAD now or did then; a repo's commits since its default branch
# was indexed (all of them when it moved elsewhere: a rewrite), its other branches again when they
# changed; each month file from the offset reached. One transaction, guarded: a refresh that
# another finished first is thrown away and done again from what that one wrote. A failed refresh
# is not fatal to a read: chorus list reads the files instead.
#
# CHORUS_INDEX=off: no index; chorus list reads the files (what the index is tested against).

IDX_SCHEMA=5
# What a row's field may not hold: a newline, a list's separator
IDX_NLRS=$'\n'$'\x1e'
# The event log's month files (lib/anfs/events.sh): <scope>/<YYYY-MM>[.bus].jsonl
IDX_MONTH_RE='^[0-9]{4}-[0-9]{2}(\.bus)?\.jsonl$'

# --- Where, and whether -----------------------------------------------------------------------

# 0 when FMT_SRC can be indexed: CHORUS_INDEX is not off, sqlite3 is here, the source is the top
# of a git work tree. IDX_DB: its database: <store id>.sqlite3 for a docs store's own clone (its
# repository's id, .anfs/id: anfs-49apq), <label>.sqlite3 for one with no id yet (a project of
# chorus 0.25, as it was named then), else <directory>-<hash of its path>.sqlite3 (a worktree of
# it, a source no store has)
_idx_usable() {
  local name top base
  IDX_DB=""
  [[ "${CHORUS_INDEX:-}" != off ]] || return 1
  command -v sqlite3 >/dev/null 2>&1 || return 1
  if [[ -n "${FMT_PI:-}" && "$FMT_SRC" == "${P_SCANON[$FMT_PI]}" ]]; then
    name="${P_STORE[$FMT_PI]:-${P_NAME[$FMT_PI]}}"
    # the index of the name it had (the label) is the old one: rebuilt under the id, the old file gone
    if [[ -n "${P_STORE[$FMT_PI]:-}" && -f "$CHORUS_CACHE_HOME/${P_NAME[$FMT_PI]}.sqlite3" &&
          ! -f "$CHORUS_CACHE_HOME/$name.sqlite3" ]]; then
      rm -f -- "$CHORUS_CACHE_HOME/${P_NAME[$FMT_PI]}.sqlite3" "$CHORUS_CACHE_HOME/${P_NAME[$FMT_PI]}.sqlite3-journal" 2>/dev/null || true
    fi
  else
    base="${FMT_SRC##*/}"
    name="$base-$(printf '%s' "$FMT_SRC" | git hash-object --stdin)"
    name="${name:0:$(( ${#base} + 9 ))}"
  fi
  IDX_DB="$CHORUS_CACHE_HOME/$name.sqlite3"
  # the source is a work tree's top: checked once, when its index is made (meta's top)
  [[ ! -f "$IDX_DB" ]] || return 0
  top=$(git -C "$FMT_SRC" rev-parse --show-toplevel 2>/dev/null) || return 1
  _canon "$top"
  [[ "$REPLY" == "$FMT_SRC" ]]
}

# SQL of <column>'s value on one line: its backslashes doubled, its newlines \n (printf %b's)
_idx_nl() { printf '%s' "replace(replace($1, '\\', '\\\\'), char(10), '\\n')"; }

# <text> as an SQL string literal into REPLY
_idx_q() { REPLY="'${1//\'/\'\'}'"; }

# sqlite3 on the index (or <db>), the script on stdin: busy waits up to 10 s, stops at the first
# error
_idx_sql() { sqlite3 -batch -bail -cmd '.timeout 10000' "${IDX_TARGET:-$IDX_DB}" "$@"; }

# --- The schema -------------------------------------------------------------------------------

# shellcheck disable=SC2016
IDX_SCHEMA_SQL='
PRAGMA journal_mode=DELETE;
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE items(n INTEGER PRIMARY KEY, path TEXT UNIQUE, id TEXT, title TEXT, kind TEXT, state TEXT,
  unit TEXT, after TEXT, needs TEXT, aka TEXT, created TEXT, closed TEXT, priority TEXT, assignee TEXT,
  tags TEXT, repos TEXT, after_json TEXT, aka_json TEXT, tags_json TEXT, repos_json TEXT,
  needs_line TEXT, tasks_done TEXT, tasks_total TEXT, body TEXT, ids TEXT, blob TEXT, "commit" TEXT);
CREATE INDEX items_id ON items(id);
CREATE TABLE units(n INTEGER PRIMARY KEY, path TEXT UNIQUE, id TEXT, state TEXT, objective TEXT,
  tags TEXT, body TEXT, blob TEXT, "commit" TEXT);
CREATE TABLE features(unit TEXT, n INTEGER, uord INTEGER, ref TEXT, item TEXT, priority TEXT,
  feature TEXT, path TEXT, line INTEGER, PRIMARY KEY(unit, n));
CREATE INDEX features_ref ON features(ref);
CREATE TABLE docs(n INTEGER PRIMARY KEY, path TEXT UNIQUE, item TEXT, type TEXT, title TEXT,
  description TEXT, body TEXT, blob TEXT, "commit" TEXT);
CREATE TABLE attachments(path TEXT PRIMARY KEY, item TEXT, part TEXT, type TEXT, blob TEXT, "commit" TEXT);
CREATE INDEX attachments_item ON attachments(item);
CREATE TABLE questions(n INTEGER PRIMARY KEY, path TEXT, k INTEGER, item TEXT, round INTEGER, qid TEXT,
  prompt TEXT, type TEXT, options TEXT, state TEXT, value TEXT, note TEXT, asked_by TEXT, session TEXT,
  asked_at TEXT, answered_by TEXT, answered_at TEXT, blob TEXT, "commit" TEXT, UNIQUE(path, k));
CREATE INDEX questions_item ON questions(item);
CREATE TABLE notices(n INTEGER PRIMARY KEY, path TEXT UNIQUE, id TEXT, title TEXT, summary TEXT, publisher TEXT,
  state TEXT, published_at TEXT, supersedes TEXT, expires TEXT, blob TEXT, "commit" TEXT);
CREATE INDEX notices_id ON notices(id);
CREATE TABLE repos(path TEXT PRIMARY KEY, ord INTEGER, label TEXT, common TEXT, counts INTEGER,
  def TEXT, def_sha TEXT, refs TEXT);
CREATE TABLE commits(n INTEGER PRIMARY KEY, repo TEXT, sha TEXT, short TEXT, merged INTEGER, pos INTEGER,
  time INTEGER, author TEXT, subject TEXT, UNIQUE(repo, sha));
CREATE TABLE commit_items(repo TEXT, sha TEXT, k INTEGER, ref TEXT, kind TEXT, PRIMARY KEY(repo, sha, k));
CREATE INDEX commit_items_ref ON commit_items(ref);
CREATE TABLE branches(repo TEXT, ord INTEGER, name TEXT, sha TEXT, PRIMARY KEY(repo, name));
CREATE TABLE branch_ids(repo TEXT, name TEXT, k INTEGER, id TEXT, PRIMARY KEY(repo, name, k));
CREATE TABLE event_files(file TEXT PRIMARY KEY, scope TEXT, size INTEGER, off INTEGER);
CREATE TABLE events(file TEXT, off INTEGER, id TEXT, time TEXT, type TEXT, subject TEXT, source TEXT,
  actor TEXT, spacepath TEXT, severity TEXT, data TEXT, PRIMARY KEY(file, off));
CREATE TABLE links(path TEXT, line INTEGER, via TEXT, store TEXT, target TEXT);
CREATE INDEX links_target ON links(target);
CREATE INDEX links_path ON links(path);
CREATE INDEX events_id ON events(id);
CREATE INDEX events_time ON events(time);
CREATE VIRTUAL TABLE items_fts USING fts5(title, body, ids, content=items, content_rowid=n);
CREATE VIRTUAL TABLE units_fts USING fts5(objective, body, content=units, content_rowid=n);
CREATE VIRTUAL TABLE docs_fts USING fts5(title, body, content=docs, content_rowid=n);
CREATE VIRTUAL TABLE questions_fts USING fts5(prompt, note, content=questions, content_rowid=n);
CREATE VIRTUAL TABLE notices_fts USING fts5(title, summary, content=notices, content_rowid=n);
CREATE VIRTUAL TABLE commits_fts USING fts5(subject, content=commits, content_rowid=n);
'
# The FTS5 tables follow their tables (rows are deleted and inserted, never updated)
_idx_fts_triggers() {
  local t cols c new old
  for t in "items:title body ids" "units:objective body" "docs:title body" "questions:prompt note" "notices:title summary" "commits:subject"; do
    cols="${t#*:}" t="${t%%:*}" new="" old=""
    for c in $cols; do new+=", new.$c"; old+=", old.$c"; done
    printf 'CREATE TRIGGER %s_ai AFTER INSERT ON %s BEGIN INSERT INTO %s_fts(rowid, %s) VALUES (new.n%s); END;\n' \
      "$t" "$t" "$t" "${cols// /, }" "$new"
    printf "CREATE TRIGGER %s_ad AFTER DELETE ON %s BEGIN INSERT INTO %s_fts(%s_fts, rowid, %s) VALUES ('delete', old.n%s); END;\n" \
      "$t" "$t" "$t" "$t" "${cols// /, }" "$old"
  done
}

# --- What the index was built from, and what is there now --------------------------------------

# The index's state into IDX_M[key] (meta) and, per repo path, IDX_RSHA (its default branch's
# commit indexed) and IDX_ROREFS (its for-each-ref then); IDX_OK false when there is no index of
# this schema
_idx_state() {
  local k v p d r
  declare -gA IDX_M=() IDX_RSHA=() IDX_ROREFS=()
  IDX_OK=false
  [[ -f "$IDX_DB" ]] || return 0
  # a value's newlines come through as \n (its backslashes doubled): sqlite3 shows a control
  # character in a value as ^X
  while IFS="$US" read -r k v; do printf -v "IDX_M[$k]" '%b' "$v"; done < <(
    _idx_sql -separator "$US" "SELECT key, $(_idx_nl value) FROM meta;" 2>/dev/null)
  [[ "${IDX_M[schema]:-}" == "$IDX_SCHEMA" ]] || return 0
  # the links (a bare id is one when its prefix is a store's here): read again when the stores'
  # prefixes changed
  _ref_prefixes
  [[ "${IDX_M[prefixes]:-}" == "$REPLY" ]] || { anfs_debug "index: the stores' prefixes changed"; return 0; }
  while IFS="$US" read -r p d r; do
    IDX_RSHA[$p]="$d"
    printf -v "IDX_ROREFS[$p]" '%b' "$r"
  done < <(_idx_sql -separator "$US" "SELECT path, def_sha, $(_idx_nl refs) FROM repos;" 2>/dev/null)
  IDX_OK=true
}

# What the index is built from now, into IDX_NOW_*:
#   SRC_HEAD (the source's HEAD, "" before its first commit) and SRC_DIRTY (its paths that differ
#   from HEAD, each "<blob> <path>" (a deleted one's blob "-"), sorted; one git status)
#   the repos: IDX_R (paths, in order), IDX_RLABEL IDX_RCOMMON IDX_RCOUNTS IDX_RDEF (the branch
#   their merged commits are on, or HEAD) IDX_RDEFSHA IDX_RREFS (for-each-ref's lines); the
#   source is the last, counts 0
#   IDX_SCOPES (the event log's scopes) and IDX_EV[file]=size (their month files)
_idx_now() {
  local rec path line i ok=false
  local -a dirty=() hash=()
  IDX_NOW_HEAD="" IDX_NOW_DIRTY=""
  # status always says branch.oid: none, and it failed (not a work tree)
  while IFS= read -r -d '' rec; do
    case "$rec" in
      "# branch.oid "*) ok=true line="${rec#\# branch.oid }"; [[ "$line" == "(initial)" ]] || IDX_NOW_HEAD="$line" ;;
      "#"*) ;;
      "1 "*) path="${rec#* * * * * * * * }"; dirty+=("$path") ;;
      "u "*) path="${rec#* * * * * * * * * * }"; dirty+=("$path") ;;
      "? "*) dirty+=("${rec#? }") ;;
    esac
  done < <(git -C "$FMT_SRC" -c core.quotepath=off status --porcelain=v2 --branch -z --untracked-files=all --no-renames 2>/dev/null)
  $ok || return 1
  if [[ ${#dirty[@]} -gt 0 ]]; then
    # each one's blob as it is now (a deleted file: -), so an edit of a file already dirty is seen
    local -a present=()
    for path in "${dirty[@]}"; do [[ ! -f "$FMT_SRC/$path" ]] || present+=("$path"); done
    if [[ ${#present[@]} -gt 0 ]]; then
      mapfile -t hash < <(printf '%s\n' "${present[@]}" | git -C "$FMT_SRC" hash-object --stdin-paths 2>/dev/null)
    fi
    local -A blob=()
    for i in "${!present[@]}"; do blob[${present[$i]}]="${hash[$i]:--}"; done
    IDX_NOW_DIRTY=$(for path in "${dirty[@]}"; do printf '%s %s\n' "${blob[$path]:--}" "$path"; done | LC_ALL=C sort -u -k2)
  fi
  _idx_now_repos
  _idx_now_events
}

# The project's repos (FORMAT.md 7, _fmt_progress's): its repos, but the source and any worktree
# of it, each clone once; label its directory's name. Then the source itself (its commits are
# indexed, never counted). What _locate finds of each is kept in the index while the project's
# repos are those (meta's repos), so a read runs one git per repo: for-each-ref
_idx_now_repos() {
  local r i label def sha refs line key="" common
  local -a repos=() stored=()
  IDX_R=()
  declare -gA IDX_RLABEL=() IDX_RCOMMON=() IDX_RCOUNTS=() IDX_RDEF=() IDX_RDEFSHA=() IDX_RREFS=()
  if [[ -n "${FMT_PI:-}" ]]; then
    # the project's repos, and which of them are here (a clone made later is found)
    key="${P_RCANON[$FMT_PI]}$GS${P_SCOMMON[$FMT_PI]}$GS"
    IFS="$RS" read -ra repos <<< "${P_RCANON[$FMT_PI]}"
    for r in "${repos[@]}"; do if [[ -d "$r" ]]; then key+="1"; else key+="0"; fi; done
  fi
  key="${key//[$'\x1d\x1e']/|}"
  IDX_NOW_REPOS_KEY="$key"
  if $IDX_OK && [[ "${IDX_M[repos_key]:-}" == "$key" && -n "${IDX_M[repo_list]:-}" ]]; then
    mapfile -t stored <<< "${IDX_M[repo_list]}"
    for line in "${stored[@]}"; do
      IFS=$'\t' read -r r label common <<< "$line"
      IDX_R+=("$r") IDX_RLABEL[$r]="$label" IDX_RCOMMON[$r]="$common" IDX_RCOUNTS[$r]=1
    done
  elif [[ -n "${FMT_PI:-}" ]]; then
    IFS="$RS" read -ra repos <<< "${P_RCANON[$FMT_PI]}"
    local seen=" ${P_SCOMMON[$FMT_PI]} "
    for r in "${repos[@]}"; do
      [[ -n "$r" && -d "$r" ]] || continue
      _locate "$r" || continue
      [[ "$seen" != *" $L_COMMON "* ]] || continue
      seen+="$L_COMMON "
      IDX_R+=("$r") IDX_RLABEL[$r]="${r##*/}" IDX_RCOMMON[$r]="$L_COMMON" IDX_RCOUNTS[$r]=1
    done
  fi
  for r in "${IDX_R[@]}"; do
    [[ -d "$r" ]] || continue
    refs=$(git -C "$r" for-each-ref refs/heads --format='%(objectname) %(refname:short)' 2>/dev/null) || refs=""
    # the default branch, as _locate finds it (files read, no git but in a reftable repo)
    L_COMMON="${IDX_RCOMMON[$r]}" L_DIR="$r"
    _default_branch
    def="$L_DEFAULT" sha=""
    local oid name
    while IFS=' ' read -r oid name; do [[ "$name" != "$def" ]] || sha="$oid"; done <<< "$refs"
    if [[ -z "$sha" ]]; then def=HEAD sha=$(git -C "$r" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null) || sha=""; fi
    IDX_RDEF[$r]="$def" IDX_RDEFSHA[$r]="$sha" IDX_RREFS[$r]="$refs"
  done
  # the source: its HEAD's commits (status said which)
  r="$FMT_SRC"
  IDX_R+=("$r") IDX_RLABEL[$r]="${r##*/}" IDX_RCOMMON[$r]="" IDX_RCOUNTS[$r]=0
  IDX_RDEF[$r]=HEAD IDX_RDEFSHA[$r]="$IDX_NOW_HEAD" IDX_RREFS[$r]=""
}

# The event log's scopes the project lives in: the space (its space.yml's id) of the source and
# of each repo, host for one in no space; IDX_SCOPES (space-separated). Its month files' sizes
# into IDX_EV[<scope>/<file>] (one stat)
_idx_now_events() {
  local d id out size f
  local -a files=()
  local -A seen=()
  declare -gA IDX_EV=()
  IDX_EVHOME="${ANFS_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/anfs}/events"
  if $IDX_OK && [[ "${IDX_M[repos_key]:-}" == "$IDX_NOW_REPOS_KEY" && -n "${IDX_M[scopes]+x}" ]]; then
    IDX_SCOPES="${IDX_M[scopes]}"
  else
    IDX_SCOPES=""
    for d in "$FMT_SRC" "${IDX_R[@]}"; do
      id=host
      while [[ -n "$d" ]]; do
        if [[ -f "$d/space.yml" ]]; then
          # its top-level id: (lib/anfs/events.sh's anfs_space_id_read)
          id=$(awk '/^id:[ \t]*/ { v = $0; sub(/^id:[ \t]*["'"'"']?/, "", v); sub(/["'"'"']?[ \t]*(#.*)?$/, "", v); print v; exit }' "$d/space.yml")
          [[ "$id" =~ ^[a-z0-9]{10}$ ]] || id=host
          break
        fi
        d="${d%/*}"
      done
      [[ -n "${seen[$id]:-}" ]] || { seen[$id]=1; IDX_SCOPES+="${IDX_SCOPES:+ }$id"; }
    done
  fi
  for id in $IDX_SCOPES; do
    for f in "$IDX_EVHOME/$id"/*.jsonl; do
      [[ -f "$f" && "${f##*/}" =~ $IDX_MONTH_RE ]] && files+=("$f")
    done
  done
  [[ ${#files[@]} -gt 0 ]] || return 0
  if [[ -z "${_IDX_STAT:-}" ]]; then
    if stat -c %s / >/dev/null 2>&1; then _IDX_STAT=gnu; else _IDX_STAT=bsd; fi
  fi
  if [[ "$_IDX_STAT" == gnu ]]; then out=$(stat -c '%s %n' -- "${files[@]}" 2>/dev/null) || out=""
  else out=$(stat -f '%z %N' -- "${files[@]}" 2>/dev/null) || out=""
  fi
  while IFS=' ' read -r size f; do
    [[ -n "$f" ]] && IDX_EV[${f#"$IDX_EVHOME"/}]="$size"
  done <<< "$out"
}

# 0 when the index is what it would be built from now (after _idx_state and _idx_now)
_idx_current() {
  local r
  $IDX_OK || { anfs_debug "index: none of schema $IDX_SCHEMA"; return 1; }
  [[ "${IDX_M[src_head]:-}" == "$IDX_NOW_HEAD" ]] || { anfs_debug "index: the source's HEAD moved"; return 1; }
  [[ "${IDX_M[src_dirty]:-}" == "$IDX_NOW_DIRTY" ]] || { anfs_debug "index: the source's working tree changed"; return 1; }
  [[ "${IDX_M[repos_key]:-}" == "$IDX_NOW_REPOS_KEY" && "${IDX_M[repo_paths]:-}" == "${IDX_R[*]}" ]] ||
    { anfs_debug "index: the project's repos changed"; return 1; }
  for r in "${IDX_R[@]}"; do
    [[ -n "${IDX_RSHA[$r]+x}" && "${IDX_RSHA[$r]}" == "${IDX_RDEFSHA[$r]}" && "${IDX_ROREFS[$r]}" == "${IDX_RREFS[$r]}" ]] ||
      { anfs_debug "index: $r's branches moved"; return 1; }
  done
  [[ "${IDX_M[event_files]:-}" == "$(_idx_ev_list)" ]] || { anfs_debug "index: the event log grew"; return 1; }
}

# The month files and their sizes, one "<size> <file>" a line, sorted: what meta keeps
_idx_ev_list() {
  local f
  for f in "${!IDX_EV[@]}"; do printf '%s %s\n' "${IDX_EV[$f]}" "$f"; done | LC_ALL=C sort -k2
}

# --- Bringing it current ------------------------------------------------------------------------

# Bring the index current: nothing when it is; else what changed, in one transaction (a full
# build when there is none, its schema is another, or <full> is given: made aside, then moved in).
# IDX_DID: what was read again ("" nothing), for chorus index. 1 when it could not be (sqlite3 or
# git failed: the reason on stderr)
_idx_refresh() {
  local full="${1:-}" _try t0="$EPOCHREALTIME" kind ms
  IDX_DID=""
  mkdir -p "$CHORUS_CACHE_HOME" || return 1
  for _try in 1 2; do
    _idx_state
    [[ -z "$full" ]] || IDX_OK=false
    _idx_now || return 1
    ! _idx_current || return 0
    kind=update
    $IDX_OK || kind=full
    if _idx_apply; then
      # how long it took (chorus index stats): kept beside what it was built from, which this does
      # not change
      ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 ))
      _idx_sql "INSERT OR REPLACE INTO meta VALUES ('build_ms', '$ms'), ('build_kind', '$kind'), ('build_at', '$EPOCHSECONDS');" 2>/dev/null || true
      return 0
    fi
    # another refresh finished first (the guard): again, from what it wrote
    [[ "${IDX_RACED:-}" == 1 ]] || return 1
  done
  return 1
}

# Write the script of what changed and run it; IDX_RACED=1 when the guard stopped it
_idx_apply() {
  local tmp script gen rc=0
  IDX_RACED=""
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/chorus-index.XXXXXX") || return 1
  IDX_TMP="$tmp" script="$tmp/script.sql"
  gen="$EPOCHREALTIME.$$.$SRANDOM"
  IDX_TARGET=""
  {
    printf '.bail on\n.timeout 10000\n'
    if ! $IDX_OK; then
      IDX_TARGET="$tmp/new.sqlite3"
      printf '%s\n' "$IDX_SCHEMA_SQL"
      _idx_fts_triggers
      _idx_q "$IDX_SCHEMA"; printf "INSERT INTO meta VALUES ('schema', %s);\n" "$REPLY"
      _idx_q "$FMT_SRC"; printf "INSERT INTO meta VALUES ('top', %s);\n" "$REPLY"
      printf 'BEGIN IMMEDIATE;\n'
    else
      printf 'BEGIN IMMEDIATE;\n'
      # the guard: what this was worked out from is still what is there
      _idx_q "${IDX_M[gen]:-}"
      printf "CREATE TEMP TABLE guard(x CHECK (x = 0));\nINSERT INTO guard SELECT 1 WHERE (SELECT value FROM meta WHERE key = 'gen') IS NOT %s;\n" "$REPLY"
    fi
    _idx_src_script
    _idx_repos_script
    _idx_events_script
    local k v
    for k in src_head src_dirty repos_key repo_paths repo_list scopes event_files prefixes built gen; do
      case "$k" in
        prefixes) _ref_prefixes; v="$REPLY" ;;
        src_head) v="$IDX_NOW_HEAD" ;;
        src_dirty) v="$IDX_NOW_DIRTY" ;;
        repos_key) v="$IDX_NOW_REPOS_KEY" ;;
        repo_paths) v="${IDX_R[*]}" ;;
        repo_list) v=$(for r in "${IDX_R[@]}"; do [[ "${IDX_RCOUNTS[$r]}" != 1 ]] || printf '%s\t%s\t%s\n' "$r" "${IDX_RLABEL[$r]}" "${IDX_RCOMMON[$r]}"; done) ;;
        scopes) v="$IDX_SCOPES" ;;
        event_files) v=$(_idx_ev_list) ;;
        built) _iso "${EPOCHSECONDS}"; v="$REPLY" ;;
        gen) v="$gen" ;;
      esac
      _idx_q "$v"; printf "INSERT OR REPLACE INTO meta VALUES ('%s', %s);\n" "$k" "$REPLY"
    done
    printf 'COMMIT;\n'
  } > "$script" || rc=1
  if (( rc == 0 )); then
    if ! (cd "$tmp" && _idx_sql < "$script") >"$tmp/out" 2>&1; then
      if grep -q 'CHECK constraint failed' "$tmp/out"; then IDX_RACED=1
      else anfs_warn "chorus index: $(head -3 "$tmp/out")"
      fi
      rc=1
    elif [[ -n "$IDX_TARGET" ]]; then
      mv -f "$IDX_TARGET" "$IDX_DB" || rc=1
      rm -f "$IDX_DB-journal"
    fi
  fi
  IDX_TARGET=""
  rm -rf -- "$tmp"
  return "$rc"
}

# What a path of the source is to the index: item (an item's own file), unit (a unit's), qa (a
# Q&A sidecar), attachment (any other file of items/), notice (notices/<id>.yml; its responses,
# <id>.qa.yml, none), doc (any other .md), into REPLY ("" none)
_idx_kind() {
  local p="$1" base="${1##*/}"
  REPLY=""
  case "$p" in
    items/*/*) REPLY=attachment ;;
    items/*.qa.yml) REPLY=qa ;;
    items/*.md) if [[ "${base%.md}" != *.* ]]; then REPLY=item; else REPLY=attachment; fi ;;
    items/*) REPLY=attachment ;;
    units/*/*) [[ "$p" != *.md ]] || REPLY=doc ;;
    units/*.md) if [[ "${base%.md}" != *.* ]]; then REPLY=unit; else REPLY=doc; fi ;;
    notices/*/*|notices/*.qa.yml) ;;
    notices/*.yml) REPLY=notice ;;
    *.md) REPLY=doc ;;
  esac
}

# The source's part of the script: the paths read again (all of them in a full build), their
# rows deleted, then those that are files read into their tables; the units (and their
# catalogs) all read again when any of units/ changed
_idx_src_script() {
  local old="${IDX_M[src_head]:-}" p line full=false units=false f
  local -a paths=() reread=() items=() docs=() atts=() qas=() notices=()
  local -A seen=()
  $IDX_OK || full=true
  if ! $full && [[ -n "$old" ]] && ! git -C "$FMT_SRC" cat-file -e "$old^{commit}" 2>/dev/null; then full=true; fi
  IDX_FULL="$full"
  if $full; then
    printf 'DELETE FROM items; DELETE FROM units; DELETE FROM features; DELETE FROM docs; DELETE FROM attachments; DELETE FROM questions; DELETE FROM notices; DELETE FROM links;\n'
    mapfile -d '' -t paths < <(git -C "$FMT_SRC" -c core.quotepath=off ls-files -z --cached --others --exclude-standard 2>/dev/null)
  else
    if [[ -n "$IDX_NOW_HEAD" && "$old" != "$IDX_NOW_HEAD" ]]; then
      if [[ -n "$old" ]]; then
        mapfile -d '' -t paths < <(git -C "$FMT_SRC" -c core.quotepath=off diff --name-only -z --no-renames "$old" "$IDX_NOW_HEAD" 2>/dev/null)
      else
        mapfile -d '' -t paths < <(git -C "$FMT_SRC" -c core.quotepath=off ls-tree -r -z --name-only "$IDX_NOW_HEAD" 2>/dev/null)
      fi
    fi
    while IFS= read -r line; do [[ -z "$line" ]] || paths+=("${line#* }"); done <<< "${IDX_M[src_dirty]:-}"$'\n'"$IDX_NOW_DIRTY"
  fi
  for p in "${paths[@]}"; do
    [[ -n "$p" && -z "${seen[$p]:-}" ]] || continue
    seen[$p]=1
    _idx_kind "$p"
    [[ -n "$REPLY" ]] || continue
    [[ "$REPLY" != unit && "$p" != units/* ]] || units=true
    reread+=("$p")
    [[ -f "$FMT_SRC/$p" ]] || continue
    case "$REPLY" in
      item) items+=("$p") ;;
      qa) qas+=("$p") atts+=("$p") ;;
      attachment) atts+=("$p"); [[ "$p" != *.md ]] || docs+=("$p") ;;
      doc) docs+=("$p") ;;
      notice) notices+=("$p") ;;
    esac
  done
  [[ ${#reread[@]} -gt 0 ]] || return 0
  declare -gA IDX_BLOB=() IDX_COMMIT=() IDX_KNOWN=()
  IDX_DID+="${IDX_DID:+, }${#reread[@]} file$( (( ${#reread[@]} == 1 )) || echo s)"
  # the paths read again: their old rows go
  printf '%s\n' "${reread[@]}" > "$IDX_TMP/paths"
  printf "CREATE TEMP TABLE chg(path TEXT PRIMARY KEY);\n.import --ascii '%s' chg\n" "$IDX_TMP/paths" | _idx_ascii_rs $'\n'
  printf 'DELETE FROM items WHERE path IN (SELECT path FROM chg);\n'
  printf 'DELETE FROM docs WHERE path IN (SELECT path FROM chg);\n'
  printf 'DELETE FROM attachments WHERE path IN (SELECT path FROM chg);\n'
  printf 'DELETE FROM questions WHERE path IN (SELECT path FROM chg);\n'
  printf 'DELETE FROM notices WHERE path IN (SELECT path FROM chg);\n'
  printf 'DELETE FROM links WHERE path IN (SELECT path FROM chg);\n'
  _idx_stamps "$full" "${items[@]}" "${docs[@]}" "${atts[@]}" "${notices[@]}"
  local -a ufiles=()
  if $units; then
    printf 'DELETE FROM links WHERE path IN (SELECT path FROM units); DELETE FROM units; DELETE FROM features;\n'
    _idx_units_script
    shopt -s nullglob
    for f in "$FMT_SRC"/units/*.md; do
      p="${f##*/}"
      [[ "${p%.md}" != *.* ]] || continue
      ufiles+=("$f")
    done
    shopt -u nullglob
  fi
  [[ ${#items[@]} -eq 0 ]] || _idx_items_script "${items[@]}"
  [[ ${#docs[@]} -eq 0 ]] || _idx_docs_script "${docs[@]}"
  [[ ${#atts[@]} -eq 0 ]] || _idx_atts_script "${atts[@]}"
  [[ ${#qas[@]} -eq 0 ]] || _idx_qa_script "${qas[@]}"
  [[ ${#notices[@]} -eq 0 ]] || _idx_notices_script "${notices[@]}"
  _idx_links_script ${ufiles[@]+"${ufiles[@]}"} -- ${items[@]+"${items[@]}"} ${docs[@]+"${docs[@]}"}
}

# The references the files make (refs.sh's _ref_scan: front matter refs:, ids in prose, links to
# items' files), into links: <unit file>... (absolute) -- <path>... (relative to the source). A
# unit's file not deleted with chg (all of units/ read again) is deleted with its unit's rows
_idx_links_script() {
  local p rec file ln via q t
  local -a abs=()
  while [[ $# -gt 0 && "$1" != -- ]]; do abs+=("$1"); shift; done
  [[ "${1:-}" != -- ]] || shift
  for p in "$@"; do [[ "$p" != *.md ]] || abs+=("$FMT_SRC/$p"); done
  [[ ${#abs[@]} -gt 0 ]] || return 0
  _ref_scan "${FMT_PI:-}" "$FMT_SRC" "${abs[@]}" | while IFS="$US" read -r file ln via q t; do
    [[ "$q" != "!" ]] || continue
    rec="${file#"$FMT_SRC"/}$US$ln$US$via$US$q$US$t"
    printf '%s\n' "${rec//[$IDX_NLRS]/ }"
  done > "$IDX_TMP/links"
  printf "CREATE TEMP TABLE ln_in(path, line, via, store, target);\n.import --ascii '%s' ln_in\n" "$IDX_TMP/links" | _idx_ascii_rs $'\n'
  printf 'INSERT INTO links(path, line, via, store, target) SELECT path, CAST(line AS INTEGER), via, store, target FROM ln_in;\nDROP TABLE ln_in;\n'
}

# The .import lines of a script, made to split records on <rs> (the next .import's)
_idx_ascii_rs() {
  local rs="$1" line
  while IFS= read -r line; do
    if [[ "$line" == ".import --ascii "* ]]; then
      if [[ "$rs" == $'\n' ]]; then printf '.mode ascii\n.separator "\\037" "\\n"\n'
      else printf '.mode ascii\n.separator "\\037" "\\036"\n'
      fi
      printf '%s\n' ".import ${line#.import --ascii }"
      printf '.mode list\n'
    else
      printf '%s\n' "$line"
    fi
  done
}

# Each file's stamp, added to IDX_BLOB[path] (git's hash of it as it is) and IDX_COMMIT[path]
# (the last commit that changed it; "" when it differs from HEAD): one hash-object; a stamp the
# index has for the same blob (IDX_KNOWN[path]="<blob> <commit>") is kept; else one log (the whole
# history in a full build, else since the commit indexed), and a log of its own for a file that
# changed back
_idx_stamps() {
  local full="$1" p line c="" old="${IDX_M[src_head]:-}"
  shift
  local -a files=("$@") hash=()
  [[ ${#files[@]} -gt 0 ]] || return 0
  mapfile -t hash < <(printf '%s\n' "${files[@]}" | git -C "$FMT_SRC" hash-object --stdin-paths 2>/dev/null)
  for p in "${!files[@]}"; do IDX_BLOB[${files[$p]}]="${hash[$p]:-}"; done
  [[ -n "$IDX_NOW_HEAD" ]] || return 0
  local -A dirty=() want=()
  while IFS= read -r line; do [[ -z "$line" ]] || dirty[${line#* }]=1; done <<< "$IDX_NOW_DIRTY"
  for p in "${files[@]}"; do
    [[ -z "${dirty[$p]:-}" && -z "${IDX_COMMIT[$p]+x}" ]] || continue
    line="${IDX_KNOWN[$p]:-}"
    if [[ -n "$line" && "${line%% *}" == "${IDX_BLOB[$p]}" && -n "${line#* }" ]]; then IDX_COMMIT[$p]="${line#* }"; continue; fi
    want[$p]=1
  done
  [[ ${#want[@]} -gt 0 ]] || return 0
  local range="$IDX_NOW_HEAD"
  [[ "$full" == true || -z "$old" ]] || range="$old..$IDX_NOW_HEAD"
  if [[ "$full" == true || -z "$old" || "$old" != "$IDX_NOW_HEAD" ]]; then
    while IFS= read -r line; do
      if [[ "$line" == $'\x01'* ]]; then c="${line#$'\x01'}"; continue; fi
      [[ -n "$line" && -n "${want[$line]:-}" && -z "${IDX_COMMIT[$line]:-}" ]] || continue
      IDX_COMMIT[$line]="$c"
    done < <(git -C "$FMT_SRC" -c core.quotepath=off log --format=$'\x01%H' --name-only --no-renames "$range" 2>/dev/null)
  fi
  for p in "${!want[@]}"; do
    [[ -z "${IDX_COMMIT[$p]:-}" ]] || continue
    IDX_COMMIT[$p]=$(git -C "$FMT_SRC" log -1 --format=%H "$IDX_NOW_HEAD" -- "$p" 2>/dev/null) || IDX_COMMIT[$p]=""
  done
}

# A word list ("a b c") as a JSON array into REPLY
_idx_json_words() {
  local w out=""
  local -a ws=()
  read -ra ws <<< "$1"
  for w in "${ws[@]}"; do out+="${out:+,}$(_anfs_json_str "$w")"; done
  REPLY="[$out]"
}

# The bodies of <file>... (absolute), below their front matter, each "<file> US <first # heading>
# US <body> RS" (_fmt_body_of's: \r dropped, leading blank space trimmed)
# shellcheck disable=SC2016
_IDX_AWK_BODY='
function flush() { if (f != "") { sub(/^[ \t\n]+/, "", b); printf "%s%s%s%s%s%s", f, US, h, US, b, RSEP } }
FNR == 1 { flush(); f = FILENAME; b = ""; h = ""; fm = ($0 ~ /^---[ \t]*$/); if (fm) next }
fm { if ($0 ~ /^(---|\.\.\.)[ \t]*$/) fm = 0; next }
{ sub(/\r$/, ""); gsub(/[\036\037]/, " "); b = b $0 "\n"; if (h == "" && $0 ~ /^# /) { h = $0; sub(/^#[ \t]+/, "", h) } }
END { flush() }
'
_idx_bodies() {
  [[ $# -gt 0 ]] || return 0
  printf '%s\0' "$@" | xargs -0 awk -v US="$US" -v RSEP="$RS" "$_IDX_AWK_BODY"
}

# The items <path>... (relative): their front matter as _fmt_load reads it (I_*), what their
# bodies say (_fmt_bodies: needs_line, tasks), their bodies
_idx_items_script() {
  local i rel base stem id v f title kind state unit created closed prio assignee tags repos after needs aka
  local aj tj rj fj
  local -a abs=()
  for rel in "$@"; do abs+=("$FMT_SRC/$rel"); done
  DOC_FILES=() DOC_KEYS=() OPEN_FILES=() DOC_VAL=() DOC_KIND=()
  unset _READ_APPEND
  _read_docs "${abs[@]}"
  {
    for i in "${!DOC_FILES[@]}"; do
      rel="${DOC_FILES[$i]#"$FMT_SRC"/}" base="${rel##*/}" stem="${base%.md}"
      _val "$i" id; id="$REPLY"
      if [[ -z "$id" ]]; then [[ "$stem" =~ ^($FMT_ID_PAT)(-|$) ]] && id="${BASH_REMATCH[1]}" || id="$stem"; fi
      _val "$i" title; title="${REPLY//$'\n'/ }"
      _val "$i" kind; kind="$REPLY"
      _val "$i" state; state="$REPLY"
      _val "$i" unit; unit="$REPLY"
      _val "$i" created; created="$REPLY"
      _val "$i" closed; closed="$REPLY"
      _val "$i" priority; prio="$REPLY"
      _val "$i" assignee; assignee="${REPLY//$'\n'/ }"
      v="${DOC_VAL["$i$US"tags]:-}"; tags="${v//$RS/ }"
      v="${DOC_VAL["$i$US"repos]:-}"; repos="${v//$RS/ }"
      v="${DOC_VAL["$i$US"after]:-}"; after="${v//$RS/ }"
      v="${DOC_VAL["$i$US"needs]:-}"; needs="${v//$RS/ }"
      v="${DOC_VAL["$i$US"aka]:-}"; aka="${v//$RS/ }"
      _idx_json_words "$after"; aj="$REPLY"
      _idx_json_words "$aka"; fj="$REPLY"
      _idx_json_words "$tags"; tj="$REPLY"
      _idx_json_words "$repos"; rj="$REPLY"
      v="$rel$US$id$US$title$US$kind$US$state$US$unit$US$after$US$needs$US$aka$US$created$US$closed$US$prio"
      v+="$US$assignee$US$tags$US$repos$US$aj$US$fj$US$tj$US$rj$US${IDX_BLOB[$rel]:-}$US${IDX_COMMIT[$rel]:-}"
      printf '%s\n' "${v//[$IDX_NLRS]/ }"
    done
  } > "$IDX_TMP/items"
  # the paths in batches (xargs: one awk's arguments are limited, ~8k paths on macOS); a batch that
  # fails stops the build (its script exits) rather than lose the items' bodies
  if ! printf '%s\0' "${abs[@]}" | xargs -0 awk -v US="$US" "$_FMT_AWK_ITEMBODY" > "$IDX_TMP/item_bodies"; then
    anfs_warn "chorus index: the items' bodies could not be read"
    printf '.exit 1\n'
  fi
  _idx_bodies "${abs[@]}" > "$IDX_TMP/item_texts"
  {
    printf 'CREATE TEMP TABLE it_in(path, id, title, kind, state, unit, after, needs, aka, created, closed, priority, assignee, tags, repos, after_json, aka_json, tags_json, repos_json, blob, "commit");\n'
    printf "CREATE TEMP TABLE ib_in(file, needs_line, tasks_done, tasks_total);\nCREATE TEMP TABLE it_txt(file, heading, body);\n"
    printf ".import --ascii '%s' it_in\n" "$IDX_TMP/items"
    printf ".import --ascii '%s' ib_in\n" "$IDX_TMP/item_bodies"
  } | _idx_ascii_rs $'\n'
  printf ".import --ascii '%s' it_txt\n" "$IDX_TMP/item_texts" | _idx_ascii_rs "$RS"
  _idx_q "$FMT_SRC/"
  printf 'INSERT INTO items(path, id, title, kind, state, unit, after, needs, aka, created, closed, priority, assignee, tags, repos, after_json, aka_json, tags_json, repos_json, needs_line, tasks_done, tasks_total, body, ids, blob, "commit")
  SELECT i.path, i.id, i.title, i.kind, i.state, i.unit, i.after, i.needs, i.aka, i.created, i.closed, i.priority, i.assignee, i.tags, i.repos,
    i.after_json, i.aka_json, i.tags_json, i.repos_json, b.needs_line, b.tasks_done, b.tasks_total, t.body, trim(i.id || char(32) || COALESCE(i.aka, %s)), i.blob, NULLIF(i."commit", %s)
  FROM it_in i LEFT JOIN ib_in b ON b.file = %s || i.path LEFT JOIN it_txt t ON t.file = %s || i.path;\n' "''" "''" "$REPLY" "$REPLY"
  printf 'DROP TABLE it_in; DROP TABLE ib_in; DROP TABLE it_txt;\n'
}

# Every unit (units/*.md, a dot in none's name) as _fmt_load reads them (the first file of an id
# wins), and their catalogs' rows (_fmt_rows_load's: what a trailer <unit>#<slug> names)
_idx_units_script() {
  local f base stem i rel id v r
  local -a files=() abs=()
  shopt -s nullglob
  for f in "$FMT_SRC"/units/*.md; do
    base="${f##*/}" stem="${base%.md}"
    [[ "$stem" != *.* && -f "$f" ]] || continue
    files+=("units/$base") abs+=("$f")
  done
  shopt -u nullglob
  [[ ${#files[@]} -gt 0 ]] || return 0
  # a unit that did not change keeps its stamp
  local kp kb kc
  if $IDX_OK; then
    while IFS="$US" read -r kp kb kc; do [[ -z "$kp" ]] || IDX_KNOWN[$kp]="$kb $kc"; done < <(
      _idx_sql -separator "$US" 'SELECT path, blob, "commit" FROM units;' 2>/dev/null)
  fi
  _idx_stamps "$IDX_FULL" "${files[@]}"
  DOC_FILES=() DOC_KEYS=() OPEN_FILES=() DOC_VAL=() DOC_KIND=()
  unset _READ_APPEND
  _read_docs "${abs[@]}"
  UNITS=()
  declare -gA U_FILE=() U_DOC=() U_STATE=() U_OBJ=() U_TAGS=()
  {
    for i in "${!DOC_FILES[@]}"; do
      rel="${DOC_FILES[$i]#"$FMT_SRC"/}" base="${rel##*/}" stem="${base%.md}"
      _val "$i" id; id="${REPLY:-$stem}"
      [[ -z "${U_FILE[$id]:-}" ]] || continue
      UNITS+=("$id") U_FILE[$id]="$rel"
      _val "$i" state; U_STATE[$id]="$REPLY"
      _val "$i" objective; U_OBJ[$id]="${REPLY//$'\n'/ }"
      v="${DOC_VAL["$i$US"tags]:-}"; U_TAGS[$id]="${v//$RS/ }"
      v="$rel$US$id$US${U_STATE[$id]}$US${U_OBJ[$id]}$US${U_TAGS[$id]}$US${IDX_BLOB[$rel]:-}$US${IDX_COMMIT[$rel]:-}"
      printf '%s\n' "${v//[$IDX_NLRS]/ }"
    done
  } > "$IDX_TMP/units"
  unset FMT_ROWS_DONE
  _fmt_rows_load
  local -A uord=()
  for i in "${!UNITS[@]}"; do uord[${UNITS[$i]}]="$i"; done
  {
    for r in "${ROWS[@]}"; do
      v="${R_UNIT[$r]}$US${R_N[$r]}$US${uord[${R_UNIT[$r]}]:-0}$US${R_SLUG[$r]}$US${R_ITEM[$r]}$US${R_PRIO[$r]}$US${R_FEATURE[$r]}$US${R_FILE[$r]}$US${R_LINE[$r]}"
      printf '%s\n' "${v//[$IDX_NLRS]/ }"
    done
  } > "$IDX_TMP/features"
  _idx_bodies "${abs[@]}" > "$IDX_TMP/unit_texts"
  {
    printf 'CREATE TEMP TABLE un_in(path, id, state, objective, tags, blob, "commit");\nCREATE TEMP TABLE un_txt(file, heading, body);\n'
    printf ".import --ascii '%s' un_in\n.import --ascii '%s' features\n" "$IDX_TMP/units" "$IDX_TMP/features"
  } | _idx_ascii_rs $'\n'
  printf ".import --ascii '%s' un_txt\n" "$IDX_TMP/unit_texts" | _idx_ascii_rs "$RS"
  _idx_q "$FMT_SRC/"
  printf 'INSERT INTO units(path, id, state, objective, tags, body, blob, "commit") SELECT u.path, u.id, u.state, u.objective, u.tags, t.body, u.blob, NULLIF(u."commit", %s) FROM un_in u LEFT JOIN un_txt t ON t.file = %s || u.path;\n' "''" "$REPLY"
  printf "UPDATE features SET item = NULLIF(item, ''), priority = NULLIF(priority, '');\n"
  printf 'DROP TABLE un_in; DROP TABLE un_txt;\n'
}

# The documents <path>...: type (the front matter's, else the one an attachment's part name gives
# it), title (the front matter's, else the first # heading), description, body; an attachment
# names its item
_idx_docs_script() {
  local i rel base type title desc item
  local -a abs=()
  for rel in "$@"; do abs+=("$FMT_SRC/$rel"); done
  DOC_FILES=() DOC_KEYS=() OPEN_FILES=() DOC_VAL=() DOC_KIND=()
  unset _READ_APPEND
  _read_docs "${abs[@]}"
  local -A ftype=() ftitle=() fdesc=()
  for i in "${!DOC_FILES[@]}"; do
    rel="${DOC_FILES[$i]#"$FMT_SRC"/}"
    _val "$i" type; ftype[$rel]="$REPLY"
    _val "$i" title; ftitle[$rel]="${REPLY//$'\n'/ }"
    _val "$i" description; fdesc[$rel]="${REPLY//$'\n'/ }"
  done
  {
    for rel in "$@"; do
      _idx_attachment_of "$rel"; item="${IDX_ATT_ITEM}"
      type="${ftype[$rel]:-}"
      [[ -n "$type" ]] || type="$IDX_ATT_TYPE"
      title="${ftitle[$rel]:-}" desc="${fdesc[$rel]:-}"
      v="$rel$US$item$US$type$US$title$US$desc$US${IDX_BLOB[$rel]:-}$US${IDX_COMMIT[$rel]:-}"
      printf '%s\n' "${v//[$IDX_NLRS]/ }"
    done
  } > "$IDX_TMP/docs"
  _idx_bodies "${abs[@]}" > "$IDX_TMP/doc_texts"
  {
    printf 'CREATE TEMP TABLE dc_in(path, item, type, title, description, blob, "commit");\nCREATE TEMP TABLE dc_txt(file, heading, body);\n'
    printf ".import --ascii '%s' dc_in\n" "$IDX_TMP/docs"
  } | _idx_ascii_rs $'\n'
  printf ".import --ascii '%s' dc_txt\n" "$IDX_TMP/doc_texts" | _idx_ascii_rs "$RS"
  _idx_q "$FMT_SRC/"
  printf "INSERT INTO docs(path, item, type, title, description, body, blob, \"commit\") SELECT d.path, NULLIF(d.item, ''), NULLIF(d.type, ''), COALESCE(NULLIF(d.title, ''), NULLIF(t.heading, '')), NULLIF(d.description, ''), t.body, d.blob, NULLIF(d.\"commit\", '') FROM dc_in d LEFT JOIN dc_txt t ON t.file = %s || d.path;\n" "$REPLY"
  printf 'DROP TABLE dc_in; DROP TABLE dc_txt;\n'
}

# What a file of items/ is attached to: IDX_ATT_ITEM (the id its name starts with; "" none),
# IDX_ATT_PART (what follows the item's own name: research, log, qa, transcripts, ...) and
# IDX_ATT_TYPE (research, review, findings, log: the part name's, docs.sh's; qa; session: a
# transcript; else the part)
_idx_attachment_of() {
  local rel="$1" first part
  IDX_ATT_ITEM="" IDX_ATT_PART="" IDX_ATT_TYPE=""
  [[ "$rel" == items/* ]] || return 0
  first="${rel#items/}" first="${first%%/*}"
  [[ "$first" =~ ^($FMT_ID_PAT)([-.]|$) ]] || return 0
  IDX_ATT_ITEM="${BASH_REMATCH[1]}"
  part="${first#"$IDX_ATT_ITEM"}" part="${part#[-.]}"
  case "$part" in
    *.qa.yml|qa.yml) IDX_ATT_PART=qa IDX_ATT_TYPE=qa; return 0 ;;
    *.transcripts|transcripts) IDX_ATT_PART=transcripts IDX_ATT_TYPE=session; return 0 ;;
  esac
  part="${part%.md}" part="${part##*.}"
  IDX_ATT_PART="$part"
  _doc_part_type "$part"
  IDX_ATT_TYPE="${REPLY:-$part}"
}

# The attachments <path>...
_idx_atts_script() {
  local rel v
  {
    for rel in "$@"; do
      _idx_attachment_of "$rel"
      v="$rel$US$IDX_ATT_ITEM$US$IDX_ATT_PART$US$IDX_ATT_TYPE$US${IDX_BLOB[$rel]:-}$US${IDX_COMMIT[$rel]:-}"
      printf '%s\n' "${v//[$IDX_NLRS]/ }"
    done
  } > "$IDX_TMP/atts"
  printf "CREATE TEMP TABLE at_in(path, item, part, type, blob, \"commit\");\n.import --ascii '%s' at_in\n" "$IDX_TMP/atts" | _idx_ascii_rs $'\n'
  printf "INSERT INTO attachments SELECT path, NULLIF(item, ''), NULLIF(part, ''), NULLIF(type, ''), blob, NULLIF(\"commit\", '') FROM at_in;\nDROP TABLE at_in;\n"
}

# The Q&A sidecars <path>... (FORMAT.md 2.10: rounds[], each its asker and questions[]): a row a
# question, its answer as it is written. A sidecar that is not YAML is left out (lint names it)
_idx_qa_script() {
  local rel json id
  command -v yq >/dev/null 2>&1 || return 0
  for rel in "$@"; do
    json=$(yq -o=json -I=0 '.' "$FMT_SRC/$rel" 2>/dev/null) || continue
    [[ -n "$json" && "$json" != null ]] || continue
    id="${rel#items/}" id="${id%.qa.yml}"
    _idx_q "$rel"; local qrel="$REPLY"
    _idx_q "$id"; local qid="$REPLY"
    _idx_q "${IDX_BLOB[$rel]:-}"; local qblob="$REPLY"
    _idx_q "${IDX_COMMIT[$rel]:-}"; local qcommit="$REPLY"
    _idx_q "$json"
    printf "INSERT INTO questions(path, k, item, round, qid, prompt, type, options, state, value, note, asked_by, session, asked_at, answered_by, answered_at, blob, \"commit\")
  SELECT %s, row_number() OVER (ORDER BY r.key, q.key), %s, COALESCE(json_extract(r.value, '\$.round'), r.key + 1),
    json_extract(q.value, '\$.id'), json_extract(q.value, '\$.prompt'), json_extract(q.value, '\$.type'),
    json_extract(q.value, '\$.options'), COALESCE(json_extract(q.value, '\$.state'), 'open'),
    CASE WHEN json_type(q.value, '\$.value') IS NULL THEN NULL ELSE json_extract(json_array(json_extract(q.value, '\$.value')), '\$[0]') END,
    json_extract(q.value, '\$.note'),
    COALESCE(json_extract(r.value, '\$.asked_by.harness'), json_extract(r.value, '\$.asked_by')),
    json_extract(r.value, '\$.asked_by.session'), json_extract(r.value, '\$.asked_at'),
    json_extract(q.value, '\$.answered_by'), json_extract(q.value, '\$.answered_at'), %s, NULLIF(%s, '')
  FROM json_each(%s, '\$.rounds') r, json_each(r.value, '\$.questions') q
  WHERE json_type(%s, '\$.rounds') = 'array' AND json_type(r.value, '\$.questions') = 'array';\n" \
      "$qrel" "$qid" "$qblob" "$qcommit" "$REPLY" "$REPLY"
  done
}

# The register's notices <path>... (FORMAT.md 2.12): a row each, as written. One that is not YAML
# is left out (lint names it)
_idx_notices_script() {
  local rel json
  command -v yq >/dev/null 2>&1 || return 0
  for rel in "$@"; do
    json=$(yq -o=json -I=0 '.' "$FMT_SRC/$rel" 2>/dev/null) || continue
    [[ "$json" == "{"* ]] || continue
    _idx_q "$rel"; local nrel="$REPLY"
    _idx_q "${IDX_BLOB[$rel]:-}"; local nblob="$REPLY"
    _idx_q "${IDX_COMMIT[$rel]:-}"; local ncommit="$REPLY"
    _idx_q "$json"
    printf "INSERT INTO notices(path, id, title, summary, publisher, state, published_at, supersedes, expires, blob, \"commit\")
  SELECT %s, json_extract(j, '\$.id'), json_extract(j, '\$.title'), json_extract(j, '\$.summary'), json_extract(j, '\$.publisher'),
    json_extract(j, '\$.state'), json_extract(j, '\$.published_at'), json_extract(j, '\$.supersedes'), json_extract(j, '\$.expires'), %s, NULLIF(%s, '')
  FROM (SELECT %s AS j) WHERE json_type(j, '\$.id') = 'text';\n" "$nrel" "$nblob" "$ncommit" "$REPLY"
  done
}

# The repos' part of the script: each repo's commits since its default branch was indexed (all
# again when that is no descendant: a rewrite), its other branches' again when they changed;
# a repo no longer the project's, gone
_idx_repos_script() {
  local r q oldsha oldrefs range n=0 ord=0 did=0
  local -A keep=()
  for r in "${IDX_R[@]}"; do
    keep[$r]=1
    _idx_q "$r"; q="$REPLY"
    oldsha="${IDX_RSHA[$r]:-}" oldrefs="${IDX_ROREFS[$r]:-}"
    $IDX_OK && [[ -n "${IDX_RSHA[$r]+x}" ]] || { oldsha="" oldrefs=""; }
    # the row: where it sits, what counts
    local lab com def sha
    _idx_q "${IDX_RLABEL[$r]}"; lab="$REPLY"
    _idx_q "${IDX_RCOMMON[$r]}"; com="$REPLY"
    _idx_q "${IDX_RDEF[$r]}"; def="$REPLY"
    _idx_q "${IDX_RDEFSHA[$r]}"; sha="$REPLY"
    local refs_changed=false def_changed=false
    [[ "$oldsha" == "${IDX_RDEFSHA[$r]}" ]] || def_changed=true
    [[ "$oldrefs" == "${IDX_RREFS[$r]}" ]] || refs_changed=true
    $IDX_OK && [[ -n "${IDX_RSHA[$r]+x}" ]] || { def_changed=true refs_changed=true; }
    if $def_changed; then
      if [[ -n "$oldsha" && -n "${IDX_RDEFSHA[$r]}" ]] && git -C "$r" merge-base --is-ancestor "$oldsha" "${IDX_RDEFSHA[$r]}" 2>/dev/null; then
        range="$oldsha..${IDX_RDEFSHA[$r]}"
      else
        printf 'DELETE FROM commit_items WHERE repo = %s AND sha IN (SELECT sha FROM commits WHERE repo = %s AND merged = 1);\n' "$q" "$q"
        printf 'DELETE FROM commits WHERE repo = %s AND merged = 1;\n' "$q"
        range="${IDX_RDEFSHA[$r]}"
      fi
    fi
    if $refs_changed || $def_changed; then
      # what was on other branches: read again below (some of it may be merged now)
      printf 'DELETE FROM commit_items WHERE repo = %s AND sha IN (SELECT sha FROM commits WHERE repo = %s AND merged = 0);\n' "$q" "$q"
      printf 'DELETE FROM commits WHERE repo = %s AND merged = 0;\n' "$q"
      printf 'DELETE FROM branches WHERE repo = %s; DELETE FROM branch_ids WHERE repo = %s;\n' "$q" "$q"
    fi
    if $def_changed && [[ -n "${IDX_RDEFSHA[$r]}" ]]; then
      _idx_commits "$r" "$q" 1 "$range" "$n"; n=$(( n + 1 ))
      did=$(( did + IDX_NC ))
      # their order is git log's of the branch (by date, not by when they were indexed): one
      # log of the shas
      git -C "$r" log --format=%H "${IDX_RDEFSHA[$r]}" 2>/dev/null > "$IDX_TMP/p$n" || true
      printf "CREATE TEMP TABLE p%d(sha);\n.import --ascii '%s' p%d\nCREATE INDEX temp.p%d_sha ON p%d(sha);\n" "$n" "$IDX_TMP/p$n" "$n" "$n" "$n" | _idx_ascii_rs $'\n'
      printf 'UPDATE commits SET pos = (SELECT rowid FROM p%d WHERE p%d.sha = commits.sha) WHERE repo = %s AND merged = 1;\nDROP TABLE p%d;\n' "$n" "$n" "$q" "$n"
      n=$(( n + 1 ))
    fi
    if [[ "${IDX_RCOUNTS[$r]}" == 1 ]] && { $refs_changed || $def_changed; }; then
      [[ -z "${IDX_RDEFSHA[$r]}" ]] || { _idx_commits "$r" "$q" 0 "--branches --not ${IDX_RDEF[$r]}" "$n"; n=$(( n + 1 )); did=$(( did + IDX_NC )); }
      _idx_branches "$r" "$q" "$n"; n=$(( n + 1 ))
    fi
    local refs
    _idx_q "${IDX_RREFS[$r]}"; refs="$REPLY"
    printf 'INSERT OR REPLACE INTO repos VALUES (%s, %d, %s, %s, %d, %s, %s, %s);\n' \
      "$q" "$ord" "$lab" "$com" "${IDX_RCOUNTS[$r]}" "$def" "$sha" "$refs"
    ord=$(( ord + 1 ))
  done
  # repos no longer the project's
  local p
  for p in "${!IDX_RSHA[@]}"; do
    [[ -z "${keep[$p]:-}" ]] || continue
    _idx_q "$p"
    printf 'DELETE FROM repos WHERE path = %s; DELETE FROM commits WHERE repo = %s; DELETE FROM commit_items WHERE repo = %s; DELETE FROM branches WHERE repo = %s; DELETE FROM branch_ids WHERE repo = %s;\n' \
      "$REPLY" "$REPLY" "$REPLY" "$REPLY" "$REPLY"
  done
  (( did == 0 )) || IDX_DID+="${IDX_DID:+, }$did commit$( (( did == 1 )) || echo s)"
}

# The commits of <range> in repo <r> (<q> quoted) as <merged> (1, 0), in git log's order (a merged
# one's place is set after, from the branch's whole log), with their Chorus-Item trailers (each
# value, its spaces dropped: an item's id, or a catalog row's <unit>#<slug>). IDX_NC: how many
_idx_commits() {
  local r="$1" q="$2" merged="$3" range="$4" k="$5" sha vals v i kind
  local -a rv=() vl=()
  read -ra rv <<< "$range"
  git -C "$r" log "${rv[@]}" --format="%H$US%h$US%ct$US%an$US%s" 2>/dev/null > "$IDX_TMP/c$k" || true
  IDX_NC=$(wc -l < "$IDX_TMP/c$k") IDX_NC="${IDX_NC//[[:space:]]/}"
  {
    while IFS="$US" read -r sha vals; do
      IFS="$RS" read -ra vl <<< "$vals" || true
      i=0
      for v in "${vl[@]}"; do
        v="${v//[[:space:]]/}"
        i=$(( i + 1 ))
        if [[ "$v" =~ $FMT_ID_RE ]]; then kind=id
        elif [[ "$v" == *#* ]]; then kind=row
        else continue
        fi
        printf '%s\n' "$sha$US$i$US$v$US$kind"
      done
    done < <(git -C "$r" log "${rv[@]}" --grep='^Chorus-Item: ' \
      --format="%H$US%(trailers:key=Chorus-Item,valueonly,separator=%x1e)" 2>/dev/null)
  } > "$IDX_TMP/t$k"
  printf "CREATE TEMP TABLE c%d(sha, short, time, author, subject);\nCREATE TEMP TABLE t%d(sha, k, ref, kind);\n.import --ascii '%s' c%d\n.import --ascii '%s' t%d\n" \
    "$k" "$k" "$IDX_TMP/c$k" "$k" "$IDX_TMP/t$k" "$k" | _idx_ascii_rs $'\n'
  printf 'INSERT OR IGNORE INTO commits(repo, sha, short, merged, pos, time, author, subject) SELECT %s, sha, short, %d, rowid, CAST(time AS INTEGER), author, subject FROM c%d;\n' \
    "$q" "$merged" "$k"
  printf 'INSERT OR IGNORE INTO commit_items SELECT %s, sha, CAST(k AS INTEGER), ref, kind FROM t%d;\nDROP TABLE c%d; DROP TABLE t%d;\n' "$q" "$k" "$k" "$k"
}

# The branches of repo <r> but its default one, in for-each-ref's order, and the items' ids their
# names may hold: each word of the name (split on / _ -) with the next (FORMAT.md 7)
_idx_branches() {
  local r="$1" q="$2" k="$3" sha b j o=0
  local -a ws=()
  : > "$IDX_TMP/b$k" && : > "$IDX_TMP/i$k"
  while IFS=' ' read -r sha b; do
    [[ -n "$b" && "$b" != "${IDX_RDEF[$r]}" ]] || continue
    printf '%s\n' "$o$US$b$US$sha" >> "$IDX_TMP/b$k"
    IFS='/_-' read -ra ws <<< "$b"
    for (( j = 0; j + 1 < ${#ws[@]}; j++ )); do printf '%s\n' "$b$US$j$US${ws[$j]}-${ws[$((j + 1))]}" >> "$IDX_TMP/i$k"; done
    o=$(( o + 1 ))
  done <<< "${IDX_RREFS[$r]}"
  printf "CREATE TEMP TABLE b%d(ord, name, sha);\nCREATE TEMP TABLE i%d(name, k, id);\n.import --ascii '%s' b%d\n.import --ascii '%s' i%d\n" \
    "$k" "$k" "$IDX_TMP/b$k" "$k" "$IDX_TMP/i$k" "$k" | _idx_ascii_rs $'\n'
  printf 'INSERT OR IGNORE INTO branches SELECT %s, CAST(ord AS INTEGER), name, sha FROM b%d;\nINSERT OR IGNORE INTO branch_ids SELECT %s, name, CAST(k AS INTEGER), id FROM i%d;\nDROP TABLE b%d; DROP TABLE i%d;\n' \
    "$q" "$k" "$q" "$k" "$k" "$k"
}

# The event log's part: each month file of the scopes from the offset indexed (from its start
# when it is new or shorter than that: rewritten); a file gone, its events gone. A line not yet
# whole (a writer mid-line) waits for the next read
_idx_events_script() {
  local f size off k=0 n=0 q
  local -A old_size=() old_off=()
  if $IDX_OK; then
    while IFS="$US" read -r f size off; do
      [[ -n "$f" ]] || continue
      old_size[$f]="$size" old_off[$f]="$off"
    done < <(_idx_sql -separator "$US" "SELECT file, size, off FROM event_files;" 2>/dev/null)
  else
    printf 'DELETE FROM events; DELETE FROM event_files;\n'
  fi
  for f in "${!old_off[@]}"; do
    [[ -z "${IDX_EV[$f]+x}" ]] || continue
    _idx_q "$f"
    printf 'DELETE FROM events WHERE file = %s; DELETE FROM event_files WHERE file = %s;\n' "$REPLY" "$REPLY"
  done
  for f in "${!IDX_EV[@]}"; do
    size="${IDX_EV[$f]}" off="${old_off[$f]:-0}"
    _idx_q "$f"; q="$REPLY"
    if [[ -n "${old_off[$f]:-}" && "${old_size[$f]:-}" == "$size" ]]; then continue; fi
    if (( size < off )); then
      off=0
      printf 'DELETE FROM events WHERE file = %s;\n' "$q"
    fi
    k=$(( k + 1 ))
    # the bytes from off to size, whole lines only, each with its offset
    tail -c +"$(( off + 1 ))" -- "$IDX_EVHOME/$f" 2>/dev/null | head -c "$(( size - off ))" |
      LC_ALL=C awk -v US="$US" -v base="$off" '{ printf "%d%s%s\n", base, US, $0; base += length($0) + 1 }' > "$IDX_TMP/e$k"
    # a last line with no newline is a writer's, mid-line: left for the next read
    local end="$size"
    if (( size > off )) && [[ "$(tail -c +"$size" -- "$IDX_EVHOME/$f" 2>/dev/null | head -c 1 | od -An -c | tr -d ' ')" != '\n' ]]; then
      end=$(tail -n 1 "$IDX_TMP/e$k" | cut -d"$US" -f1)
      sed '$d' "$IDX_TMP/e$k" > "$IDX_TMP/e$k.whole" && mv -f "$IDX_TMP/e$k.whole" "$IDX_TMP/e$k"
    fi
    printf "CREATE TEMP TABLE e%d(off, line);\n.import --ascii '%s' e%d\n" "$k" "$IDX_TMP/e$k" "$k" | _idx_ascii_rs $'\n'
    printf "INSERT OR IGNORE INTO events SELECT %s, CAST(off AS INTEGER), line ->> '\$.id', line ->> '\$.time', line ->> '\$.type', line ->> '\$.subject',
  line ->> '\$.source', line ->> '\$.actor', line ->> '\$.spacepath',
  CASE WHEN line ->> '\$.severity' IN ('debug', 'info', 'warn', 'error') THEN line ->> '\$.severity'
       WHEN replace(line ->> '\$.type', rtrim(line ->> '\$.type', replace(line ->> '\$.type', '.', '')), '') IN ('failed', 'refused', 'denied') THEN 'error' ELSE 'info' END,
  line -> '\$.data'
  FROM e%d WHERE json_valid(line);\nDROP TABLE e%d;\n" "$q" "$k" "$k"
    _idx_q "${f%%/*}"
    printf 'INSERT OR REPLACE INTO event_files VALUES (%s, %s, %d, %d);\n' "$q" "$REPLY" "$size" "$end"
    n=$(( n + $(wc -l < "$IDX_TMP/e$k") ))
  done
  (( n == 0 )) || IDX_DID+="${IDX_DID:+, }$n event$( (( n == 1 )) || echo s)"
}

# --- Reading it: chorus list ------------------------------------------------------------------

# The list's rows (_fmt_cmd_list's, FORMAT.md 7's progress), as SQL over the index: the CTE every
# form selects from. An item's id is its first file's (by path, as the files are globbed); a
# trailer's value counts for an item's id, an old name (aka: the last item that has it), or a
# catalog's row (its item, else the slug), in the repos the item names (else all of them); a
# branch counts when a pair of its words is an item's id. <src> and the link's parts quoted
_idx_list_cte() {
  local src="$1" base="$2" q="$3"
  cat <<SQL
CREATE TEMP TABLE it AS SELECT * FROM items i WHERE i.path = (SELECT min(j.path) FROM items j WHERE j.id = i.id);
CREATE INDEX temp.it_id ON it(id);
CREATE TEMP TABLE rp AS SELECT path, ord, label FROM repos WHERE counts = 1;
CREATE TEMP TABLE aka AS SELECT e.value AS aka, max(it.path) AS path FROM it, json_each(it.aka_json) e GROUP BY e.value;
CREATE INDEX temp.aka_aka ON aka(aka);
CREATE TEMP TABLE ci AS
  SELECT rp.ord AS rord, rp.label, c.short, c.merged, c.pos, x.k,
    CASE x.kind WHEN 'id' THEN x.ref ELSE COALESCE(
      (SELECT it.id FROM aka JOIN it ON it.path = aka.path WHERE aka.aka = x.ref),
      (SELECT COALESCE(f.item, f.ref) FROM features f WHERE f.ref = x.ref ORDER BY f.uord, f.n LIMIT 1)) END AS key
  FROM commit_items x JOIN commits c ON c.repo = x.repo AND c.sha = x.sha JOIN rp ON rp.path = x.repo;
CREATE TEMP TABLE cnt AS
  SELECT ci.* FROM ci LEFT JOIN it ON it.id = ci.key
  WHERE ci.key IS NOT NULL AND (it.repos IS NULL OR it.repos = '' OR instr(' ' || it.repos || ' ', ' ' || ci.label || ' ') > 0);
CREATE INDEX temp.cnt_key ON cnt(key, rord, merged DESC, pos, k);
CREATE TEMP TABLE br AS
  SELECT b.id, min(rp.ord * 1000000 + br0.ord) AS o, rp.label || ':' || b.name AS word
  FROM branch_ids b JOIN branches br0 ON br0.repo = b.repo AND br0.name = b.name JOIN rp ON rp.path = b.repo
    JOIN it ON it.id = b.id
  WHERE it.repos = '' OR instr(' ' || it.repos || ' ', ' ' || rp.label || ' ') > 0
  GROUP BY b.id, word;
CREATE INDEX temp.br_id ON br(id, o);
CREATE TEMP TABLE blk AS SELECT e.value AS id, it.path, it.id AS blocker FROM it, json_each(it.after_json) e;
CREATE INDEX temp.blk_id ON blk(id, path);
CREATE TEMP TABLE out AS
  SELECT it.*, COALESCE(m.m, 0) AS m, COALESCE(m.u, 0) AS u,
    CASE WHEN EXISTS (SELECT 1 FROM br WHERE br.id = it.id) OR m.u > 0 THEN 'active' WHEN m.m > 0 THEN 'merged' ELSE '' END AS progress,
    $src || it.path AS abs, $base || '/items/' || it.id || $q AS url
  FROM it LEFT JOIN (SELECT key, sum(merged = 1) AS m, sum(merged = 0) AS u FROM cnt GROUP BY key) m ON m.key = it.id;
SQL
  printf '%s\n' "${IDX_DRV_SQL:-CREATE TEMP TABLE drv(id TEXT PRIMARY KEY, blocked TEXT, bys TEXT, bys_json TEXT, depth TEXT, unblocks TEXT);}"
}

# What the graph derives of each item (graph.sh: blocked, blocked_by, depth, unblocks), read from
# the index's items, as the SQL of a temp table drv for the list's query: IDX_DRV_SQL. Never
# stored: another store's item an after: names changes without this index knowing
_idx_derived() {
  local id sql
  IDX_DRV_SQL=""
  _gr_from_index nofresh || return 0
  _gr_derive
  sql="CREATE TEMP TABLE drv(id TEXT PRIMARY KEY, blocked TEXT, bys TEXT, bys_json TEXT, depth TEXT, unblocks TEXT);"
  local vals="" q1 q2 q3
  for id in ${GR_IDS[@]+"${GR_IDS[@]}"}; do
    _idx_q "$id"; q1="$REPLY"
    _idx_q "${DV_BY[$id]}"; q2="$REPLY"
    _idx_json_words "${DV_BY[$id]}"; _idx_q "$REPLY"; q3="$REPLY"
    vals+="${vals:+,}($q1, '${DV_BLOCKED[$id]:-false}', $q2, $q3, '${DV_DEPTH[$id]}', '${DV_UNBLOCKS[$id]}')"
  done
  [[ -z "$vals" ]] || sql+=$'
'"INSERT OR IGNORE INTO drv VALUES $vals;"
  IDX_DRV_SQL="$sql"
}

# chorus list from the index: brought current first. With --json and no list flags, the JSON is
# SQLite's (as anfs_table writes it); else the rows go through anfs_table (its filters, sort,
# columns and forms, as the files' rows do). 1 when the index cannot be used here (the files are
# read then)
_idx_list() {
  local sql
  if anfs_json_on && [[ -z "${ANFS_TABLE:-}" || "$ANFS_TABLE" == json ]] && ! anfs_list_filtering &&
     [[ -z "${CLI_SORT:-}" && -z "${CLI_COLUMNS:-}" ]]; then
    _idx_list_ready || return 1
    sql="$(_idx_list_cte "$IDX_LSRC" "$IDX_LBASE" "$IDX_LQ")
SELECT json_object('id', id, 'kind', NULLIF(kind, ''), 'state', NULLIF(state, ''), 'progress', NULLIF(progress, ''),
  'unit', NULLIF(unit, ''), 'title', NULLIF(title, ''), 'path', abs, 'needs', NULLIF(needs, ''),
  'needs_line', NULLIF(needs_line, ''), 'after', json(after_json),
  'blocks', (SELECT json_group_array(blocker) FROM (SELECT blocker FROM blk WHERE blk.id = out.id ORDER BY blk.path)),
  'aka', json(aka_json), 'created', NULLIF(created, ''), 'closed', NULLIF(closed, ''),
  'priority', CASE WHEN priority = '' THEN NULL WHEN priority NOT GLOB '*[^0-9.-]*' AND priority NOT GLOB '0[0-9]*' AND priority NOT GLOB '-0[0-9]*' THEN json(priority) ELSE json('not a number') END,
  'assignee', NULLIF(assignee, ''), 'tags', json(tags_json), 'repos', json(repos_json), 'merged', m, 'unmerged', u,
  'branches', (SELECT json_group_array(word) FROM (SELECT word FROM br WHERE br.id = out.id ORDER BY o)),
  'commits', (SELECT json_group_array(w) FROM (SELECT label || '@' || short AS w FROM cnt WHERE cnt.key = out.id ORDER BY rord, merged DESC, pos, k)),
  'tasks_done', CASE WHEN tasks_done = '' THEN NULL ELSE json(tasks_done) END,
  'tasks_total', CASE WHEN tasks_total = '' THEN NULL ELSE json(tasks_total) END,
  'url', NULLIF(url, ''), 'store', NULLIF($IDX_LSTORE, ''),
  'blocked', json(COALESCE((SELECT blocked FROM drv WHERE drv.id = out.id), 'false')),
  'blocked_by', json(COALESCE((SELECT bys_json FROM drv WHERE drv.id = out.id), '[]')),
  'depth', (SELECT CASE WHEN depth = '' THEN NULL ELSE json(depth) END FROM drv WHERE drv.id = out.id),
  'unblocks', (SELECT CASE WHEN unblocks = '' THEN NULL ELSE json(unblocks) END FROM drv WHERE drv.id = out.id))
FROM out ORDER BY path;"
    local rows
    if rows=$(_idx_sql -noheader -list <<< "$sql" 2>/dev/null); then
      [[ -z "$rows" ]] || LC_ALL=C awk 'NR > 1 { printf "," } NR == 1 { printf "[" } { printf "%s", $0 } END { if (NR) print "]" }' <<< "$rows"
      return 0
    fi
    # a value the JSON cannot hold as the table types it: anfs_table says which
  fi
  local out
  out=$(_idx_rows) || return 1
  [[ -n "$out" ]] || return 0
  printf '%s\n' "$out" | anfs_table
}

# The index brought current for a list read, and the parts of its rows' SQL: IDX_LSRC (the source's
# directory), IDX_LBASE and IDX_LQ (an item's link: the ui's address, ?repo=), IDX_LSTORE (the
# store's label), each an SQL literal. 1 when the index cannot be used here
_idx_list_ready() {
  local base="" q="" store=""
  _idx_usable || return 1
  if ! _idx_refresh; then
    anfs_debug "chorus list: the index could not be brought current; reading the files"
    return 1
  fi
  _idx_q "$FMT_SRC/"; IDX_LSRC="$REPLY"
  if [[ -n "${CHORUS_UI_URL:-}" ]]; then
    base="${CHORUS_UI_URL%/}"
    [[ -z "${FMT_PI:-}" || "${P_SID[$FMT_PI]:-}" != */* ]] || q="?repo=${P_SID[$FMT_PI]}"
  fi
  _idx_q "$base"; IDX_LBASE="$REPLY"
  _idx_q "$q"; IDX_LQ="$REPLY"
  # no link without a ui address: url empty
  [[ -n "${CHORUS_UI_URL:-}" ]] || IDX_LBASE="NULL"
  [[ -z "${FMT_PI:-}" ]] || store="${P_NAME[$FMT_PI]}"
  _idx_q "$store"; IDX_LSTORE="$REPLY"
  _idx_derived
}

# chorus list's rows from the index (as _fmt_list_rows reads them from the files), on stdout; 1 when
# the index cannot be used here
_idx_rows() {
  local sql
  _idx_list_ready || return 1
  sql="$(_idx_list_cte "$IDX_LSRC" "$IDX_LBASE" "$IDX_LQ")
SELECT id, kind, state, progress, unit, title, abs, needs, needs_line, after,
  (SELECT group_concat(blocker, ' ') FROM (SELECT blocker FROM blk WHERE blk.id = out.id ORDER BY blk.path)),
  aka, created, closed, priority, assignee, tags, repos, m, u,
  (SELECT group_concat(word, ' ') FROM (SELECT word FROM br WHERE br.id = out.id ORDER BY o)),
  (SELECT group_concat(w, ' ') FROM (SELECT label || '@' || short AS w FROM cnt WHERE cnt.key = out.id ORDER BY rord, merged DESC, pos, k)),
  tasks_done, tasks_total, url, $IDX_LSTORE,
  COALESCE((SELECT blocked FROM drv WHERE drv.id = out.id), 'false'), (SELECT bys FROM drv WHERE drv.id = out.id),
  (SELECT depth FROM drv WHERE drv.id = out.id), (SELECT unblocks FROM drv WHERE drv.id = out.id)
FROM out ORDER BY path;"
  _idx_sql -noheader -list -separator "$US" -nullvalue '' <<< "$sql"
}

# --- chorus index -----------------------------------------------------------------------------

# chorus index [dir] [--rebuild] [--check] [--path]: bring the source's index current, and say what
# was read again; --rebuild from nothing; --check only says whether it is current (exit 1 when
# not); --path prints its database
_idx_cmd() {
  local t0="$EPOCHREALTIME" ms counts
  anfs_require sqlite3 "ppm install stack/chorus: its system packages"
  if ! _idx_usable; then
    [[ "${CHORUS_INDEX:-}" != off ]] || anfs_fail 69 "CHORUS_INDEX is off: chorus reads the files"
    anfs_fail 1 "$(anfs_display "$FMT_SRC") is not the top of a git work tree: it has no index (chorus reads the files)"
  fi
  if [[ "${CLI_OPT[path]:-false}" == true ]]; then printf '%s\n' "$IDX_DB"; return 0; fi
  if [[ "${CLI_OPT[check]:-false}" == true ]]; then
    _idx_state
    _idx_now || anfs_fail 1 "git status failed in $(anfs_display "$FMT_SRC")"
    if _idx_current; then
      anfs_json_on && anfs_result current? true db "$IDX_DB"
      anfs_json_on || printf '%s: current\n' "$(anfs_display "$IDX_DB")"
      return 0
    fi
    anfs_json_on && anfs_result current? false db "$IDX_DB"
    anfs_json_on || printf '%s: stale\n' "$(anfs_display "$IDX_DB")"
    return 1
  fi
  local full=""
  [[ "${CLI_OPT[rebuild]:-false}" != true ]] || full=full
  _idx_refresh "$full" || anfs_fail 1 "the index of $(anfs_display "$FMT_SRC") could not be brought current (above)"
  ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 ))
  counts=$(_idx_sql -separator ' ' "SELECT (SELECT count(*) FROM items), (SELECT count(*) FROM docs), (SELECT count(*) FROM questions), (SELECT count(*) FROM commits), (SELECT count(*) FROM events);")
  local ni nd nq nc ne
  read -r ni nd nq nc ne <<< "$counts"
  if anfs_json_on; then
    anfs_result db "$IDX_DB" read "${IDX_DID:-}" items# "$ni" docs# "$nd" questions# "$nq" commits# "$nc" events# "$ne" ms# "$ms"
    return 0
  fi
  printf '%s: %s items, %s documents, %s questions, %s commits, %s events\n' "$(anfs_display "$IDX_DB")" "$ni" "$nd" "$nq" "$nc" "$ne"
  if [[ -n "$IDX_DID" ]]; then printf '  read again: %s (%d ms)\n' "$IDX_DID" "$ms"
  else printf '  current (%d ms)\n' "$ms"
  fi
}

# --- chorus index stats -----------------------------------------------------------------------

# chorus index stats [dir] [--here]: per store (the source's, then each above it, as search reads
# them; --here its own), its rows by type, size, when it was built and how long that took, whether
# it is current, and one sample query's time: its items' most common word (fts5vocab), ranked
# (bm25), the top 20 with snippets, as search makes them; --json an array of those
_idx_stats() {
  local -a chain=() rows=()
  local k j db cur bytes built ms kind at age word n t0 qms sql json=false
  anfs_require sqlite3 "ppm install stack/chorus: its system packages"
  ! anfs_json_on || json=true
  if [[ "${CLI_OPT[here]:-false}" == true ]]; then CHAIN=(); else _store_chain "${FMT_PI:-}"; fi
  chain=(${CHAIN[@]+"${CHAIN[@]}"})
  [[ ${#chain[@]} -gt 0 ]] || chain=("${FMT_PI:-}")
  for k in "${!chain[@]}"; do
    j="${chain[$k]}"
    if (( k > 0 )); then
      FMT_SRC="${P_SCANON[$j]}" FMT_PI="$j"
      [[ -d "$FMT_SRC/items" ]] || continue
    fi
    local label="" sid=""
    [[ -z "$j" ]] || label="${P_NAME[$j]}" sid="${P_STORE[$j]}"
    if ! _idx_usable; then
      (( k > 0 )) && continue
      anfs_fail 1 "$(anfs_display "$FMT_SRC") is not the top of a git work tree: it has no index"
    fi
    db="$IDX_DB"
    if [[ ! -f "$db" ]]; then
      if $json; then
        _idx_q "$label"; local ql="$REPLY"; _idx_q "$sid"; local qs="$REPLY"; _idx_q "$db"
        rows+=("$(sqlite3 :memory: "SELECT json_object('store', $ql, 'store_id', $qs, 'db', $REPLY, 'exists', json('false'));")")
      else
        printf '%s  %s  no index yet (chorus index builds it)
' "${label:-$(anfs_display "$FMT_SRC")}" "$(anfs_display "$db")"
      fi
      continue
    fi
    _idx_state
    cur=false
    if _idx_now && _idx_current; then cur=true; fi
    bytes=$(wc -c < "$db"); bytes="${bytes// /}"
    built="${IDX_M[built]:-}" ms="${IDX_M[build_ms]:-}" kind="${IDX_M[build_kind]:-}" at="${IDX_M[build_at]:-}"
    age=""
    [[ -z "$at" ]] || age=$(( EPOCHSECONDS - at ))
    # the sample: the items' bodies' most common word of four letters or more, then the query timed
    word=$(IDX_TARGET="$db" _idx_sql "CREATE VIRTUAL TABLE temp.v USING fts5vocab(main, items_fts, col); SELECT term FROM temp.v WHERE col = 'body' AND length(term) >= 4 AND term NOT GLOB '*[^a-z]*' ORDER BY doc DESC, term LIMIT 1;" 2>/dev/null) || word=""
    n="" qms=""
    if [[ -n "$word" ]]; then
      _idx_q "\"$word\""
      sql="CREATE TEMP TABLE top AS SELECT rowid AS rid, bm25(items_fts, 4.0, 1.0, 8.0) AS r FROM items_fts WHERE items_fts MATCH $REPLY ORDER BY r LIMIT 20;
SELECT count(*) FROM (SELECT snippet(items_fts, -1, '«', '»', '…', 14) FROM items_fts WHERE items_fts MATCH $REPLY AND rowid IN (SELECT rid FROM temp.top));
SELECT count(*) FROM items_fts WHERE items_fts MATCH $REPLY;"
      t0="$EPOCHREALTIME"
      n=$(IDX_TARGET="$db" _idx_sql <<< "$sql" 2>/dev/null | tail -1) || n=""
      qms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 ))
    fi
    local counts
    counts=$(IDX_TARGET="$db" _idx_sql -separator ' ' "SELECT (SELECT count(*) FROM items), (SELECT count(*) FROM units), (SELECT count(*) FROM docs), (SELECT count(*) FROM attachments), (SELECT count(*) FROM questions), (SELECT count(*) FROM notices), (SELECT count(*) FROM commits), (SELECT count(*) FROM events), (SELECT count(*) FROM links);" 2>/dev/null) || counts=""
    local ni nu nd na nq nn nc ne nl
    read -r ni nu nd na nq nn nc ne nl <<< "$counts"
    if $json; then
      local -a lit=()
      local v
      for v in "$label" "$sid" "$db" "$built" "$kind" "$word"; do _idx_q "$v"; lit+=("$REPLY"); done
      rows+=("$(sqlite3 :memory: "SELECT json_object('store', NULLIF(${lit[0]}, ''), 'store_id', NULLIF(${lit[1]}, ''), 'db', ${lit[2]}, 'exists', json('true'),
        'current', json('$cur'), 'bytes', ${bytes:-0}, 'schema', ${IDX_M[schema]:-0},
        'rows', json_object('item', ${ni:-0}, 'unit', ${nu:-0}, 'doc', ${nd:-0}, 'attachment', ${na:-0}, 'qa', ${nq:-0}, 'notice', ${nn:-0}, 'commit', ${nc:-0}, 'event', ${ne:-0}, 'link', ${nl:-0}),
        'built', NULLIF(${lit[3]}, ''), 'age_s', ${age:-NULL}, 'build_ms', ${ms:-NULL}, 'build_kind', NULLIF(${lit[4]}, ''),
        'sample', CASE WHEN ${lit[5]} = '' THEN NULL ELSE json_object('word', ${lit[5]}, 'matches', ${n:-0}, 'ms', ${qms:-0}) END);")")
      continue
    fi
    local state=stale
    ! $cur || state=current
    printf '%s  %s  %s\n' "${label:-$(anfs_display "$FMT_SRC")}" "$(anfs_display "$db")" "$state"
    printf '  rows: %s items, %s units, %s documents, %s attachments, %s questions, %s notices, %s commits, %s events, %s links\n' \
      "${ni:-?}" "${nu:-?}" "${nd:-?}" "${na:-?}" "${nq:-?}" "${nn:-?}" "${nc:-?}" "${ne:-?}" "${nl:-?}"
    local size
    if (( bytes >= 1048576 )); then size="$(( bytes / 1048576 )).$(( bytes % 1048576 * 10 / 1048576 )) MB"
    else size="$(( bytes / 1024 )) KB"
    fi
    local when="built ${built:-?}"
    if [[ -n "$age" ]]; then
      if (( age < 120 )); then when+=" (${age} s ago)"
      elif (( age < 7200 )); then when+=" ($(( age / 60 )) min ago)"
      elif (( age < 172800 )); then when+=" ($(( age / 3600 )) h ago)"
      else when+=" ($(( age / 86400 )) d ago)"
      fi
    fi
    [[ -z "$ms" ]] || when+=", in $ms ms (${kind:-update})"
    printf '  %s, schema %s; %s\n' "$size" "${IDX_M[schema]:-?}" "$when"
    if [[ -n "$word" ]]; then
      printf '  sample: "%s" in %s items, the top 20 ranked with snippets in %s ms\n' "$word" "${n:-?}" "$qms"
    fi
  done
  if $json; then
    local IFS=,
    printf '[%s]\n' "${rows[*]}"
  fi
  return 0
}
