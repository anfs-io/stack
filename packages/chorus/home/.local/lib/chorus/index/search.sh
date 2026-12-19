#!/usr/bin/env bash
# shellcheck disable=SC2034,SC2153 # the globals are chorus's, format.sh's and index.sh's (P_*, FMT_*, IDX_*, CHAIN)
# chorus search (anfs-yntw1, anfs-hw0r8): words looked for in the index's FTS5 tables (items, units,
# documents, Q&A questions, the register's notices, commit subjects) and in the event log's lines, across the stores a
# reader sees: the source's store, then each store above it (its parent spaces' docs, up to the
# top), nearest first. Federated: each store's own index, brought current, ATTACHed to one query;
# nothing is copied. The work first (items, units, documents, questions), then the history (commits,
# events), each the best matches first (FTS5's bm25; an event matches by its words, unranked).
# Sourced by chorus after format.sh and index.sh, for chorus search only.
#
#   _sr_cmd <word>...     chorus search: the rows (REF TYPE STORE SNIPPET, every key in --json)
#
# A query is words, each looked for as it is written (a phrase: anfs-hw0r8 is its two tokens in
# order), all of them (AND); a word ending in * is a prefix (orient*); OR and NOT, in capitals,
# are FTS5's. A snippet marks what matched with « and ».

# The search's result types, and the tables each is read from
SR_TYPES="item unit doc qa notice commit event"
SR_LIMIT=20
# What a filtered search reads before it is filtered (anfs_list_match), at most
SR_FILTER_MAX=2000

# The FTS5 query of <word>... into REPLY ("" when no word is left): each word a phrase, a
# trailing * a prefix, OR/AND/NOT as written
_sr_match() {
  local w out="" star
  for w in "$@"; do
    case "$w" in
      OR|AND|NOT) [[ -z "$out" ]] || out+=" $w"; continue ;;
    esac
    star=""
    [[ "$w" != *\* ]] || { star="*"; w="${w%\*}"; }
    w="${w//\"/}"
    [[ -n "${w//[[:space:]]/}" ]] || continue
    out+="${out:+ }\"$w\"$star"
  done
  # a query that ends in an operator is FTS5's syntax error: dropped
  out="${out% OR}" out="${out% AND}" out="${out% NOT}"
  REPLY="$out"
}

# The date --since names (YYYY-MM-DD, or Nd / Nw ago) into REPLY; a usage error otherwise
_sr_since() {
  local v="$1" n
  if [[ "$v" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then REPLY="$v"; return 0; fi
  if [[ "$v" =~ ^([0-9]+)([dw])$ ]]; then
    n="${BASH_REMATCH[1]}"
    [[ "${BASH_REMATCH[2]}" == d ]] || n=$(( n * 7 ))
    _now
    printf -v REPLY '%(%Y-%m-%d)T' "$(( REPLY - n * 86400 ))"
    return 0
  fi
  cli_usage_err "--since $v: a date (2026-12-01) or an age (7d, 2w)"
}

# The types a --type filter names, when it is a plain comma list of them, into REPLY (space-
# separated); else every type (the list's filter then does the rest)
_sr_types() {
  local f="${CLI_FILTER[type]:-}" t out=""
  REPLY="$SR_TYPES"
  [[ -n "$f" && "$f" != *$'\n'* && "$f" != ^* && "$f" != *[\*\?\[]* ]] || return 0
  for t in ${f//,/ }; do
    t="${t,,}"
    [[ " $SR_TYPES " == *" $t "* ]] || return 0
    out+="${out:+ }$t"
  done
  REPLY="$out"
}

# One store's part of the query (schema <s>): a SELECT per type, UNION ALL'd. The store's literals:
# <src> its directory (with /), <base> and <q> an item's link (the ui's address, ?repo=), <label>
# its label, <sid> its id, <ord> its place in the walk (0 nearest). Globals: SR_MQ (the FTS5
# query, a literal), SR_WORDS (the words, for the events), SR_SINCE (a literal or ""), SR_WANT
_sr_store_sql() {
  local s="$1" src="$2" base="$3" q="$4" label="$5" sid="$6" ord="$7" t w ev="" sep=""
  local cols="$label, $sid, $ord"
  local snip="'«', '»', '…', 14"
  for t in $SR_WANT; do
    printf '%s' "$sep"
    sep=$'\nUNION ALL\n'
    case "$t" in
      item)
        printf "SELECT 'item', i.id, i.title, snippet(items_fts, -1, %s), bm25(items_fts, 4.0, 1.0), i.kind, i.state, i.unit, i.created, %s || i.path, %s || '/items/' || i.id || %s, %s FROM %s.items_fts JOIN %s.items i ON i.n = items_fts.rowid WHERE items_fts MATCH %s" \
          "$snip" "$src" "$base" "$q" "$cols" "$s" "$s" "$SR_MQ"
        [[ -z "$SR_SINCE" ]] || printf ' AND (i.created >= %s OR i.closed >= %s)' "$SR_SINCE" "$SR_SINCE" ;;
      unit)
        printf "SELECT 'unit', u.id, u.objective, snippet(units_fts, -1, %s), bm25(units_fts, 2.0, 1.0), NULL, u.state, u.id, NULL, %s || u.path, %s || '/units/' || u.id || %s, %s FROM %s.units_fts JOIN %s.units u ON u.n = units_fts.rowid WHERE units_fts MATCH %s" \
          "$snip" "$src" "$base" "$q" "$cols" "$s" "$s" "$SR_MQ" ;;
      doc)
        printf "SELECT 'doc', d.path, d.title, snippet(docs_fts, -1, %s), bm25(docs_fts, 4.0, 1.0), d.type, NULL, NULL, NULL, %s || d.path, %s || '/docs/' || d.path || %s, %s FROM %s.docs_fts JOIN %s.docs d ON d.n = docs_fts.rowid WHERE docs_fts MATCH %s" \
          "$snip" "$src" "$base" "$q" "$cols" "$s" "$s" "$SR_MQ" ;;
      qa)
        printf "SELECT 'qa', x.item || '#' || x.qid, x.prompt, snippet(questions_fts, -1, %s), bm25(questions_fts), x.type, x.state, NULL, substr(x.asked_at, 1, 10), %s || x.path, %s || '/items/' || x.item || %s, %s FROM %s.questions_fts JOIN %s.questions x ON x.n = questions_fts.rowid WHERE questions_fts MATCH %s" \
          "$snip" "$src" "$base" "$q" "$cols" "$s" "$s" "$SR_MQ"
        [[ -z "$SR_SINCE" ]] || printf ' AND substr(x.asked_at, 1, 10) >= %s' "$SR_SINCE" ;;
      notice)
        # a notice of the register (FORMAT.md 2.12): its page is the register's
        printf "SELECT 'notice', x.id, x.title, snippet(notices_fts, -1, %s), bm25(notices_fts, 4.0, 1.0), NULL, x.state, NULL, substr(x.published_at, 1, 10), %s || x.path, %s || '/register/' || x.id || %s, %s FROM %s.notices_fts JOIN %s.notices x ON x.n = notices_fts.rowid WHERE notices_fts MATCH %s" \
          "$snip" "$src" "$base" "$q" "$cols" "$s" "$s" "$SR_MQ"
        [[ -z "$SR_SINCE" ]] || printf ' AND substr(x.published_at, 1, 10) >= %s' "$SR_SINCE" ;;
      commit)
        printf "SELECT 'commit', COALESCE(r.label, '') || '@' || c.short, c.subject, snippet(commits_fts, 0, %s), bm25(commits_fts), NULL, CASE c.merged WHEN 1 THEN 'merged' ELSE 'unmerged' END, NULL, date(c.time, 'unixepoch'), c.repo, NULL, %s FROM %s.commits_fts JOIN %s.commits c ON c.n = commits_fts.rowid LEFT JOIN %s.repos r ON r.path = c.repo WHERE commits_fts MATCH %s" \
          "$snip" "$cols" "$s" "$s" "$s" "$SR_MQ"
        [[ -z "$SR_SINCE" ]] || printf " AND date(c.time, 'unixepoch') >= %s" "$SR_SINCE" ;;
      event)
        # the event log has no FTS: each word in its type, subject or data, as written (any case)
        ev=""
        for w in "${SR_WORDS[@]}"; do
          _idx_q "${w,,}"
          ev+=" AND instr(lower(e.type || ' ' || COALESCE(e.subject, '') || ' ' || COALESCE(e.data, '')), $REPLY) > 0"
        done
        _idx_q "${SR_WORDS[0],,}"
        printf "SELECT 'event', e.id, e.type || COALESCE(' ' || e.subject, ''), replace(substr(COALESCE(e.data, ''), max(1, instr(lower(COALESCE(e.data, '')), %s) - 40), 120), char(10), ' '), 0, NULL, e.severity, NULL, substr(e.time, 1, 10), NULL, NULL, %s FROM %s.events e WHERE 1%s" \
          "$REPLY" "$cols" "$s" "$ev"
        [[ -z "$SR_SINCE" ]] || printf ' AND substr(e.time, 1, 10) >= %s' "$SR_SINCE" ;;
    esac
  done
}

# chorus search <word>...: see the header. The stores: the source's (DIR, --repo, --space, the
# current directory's), then those above it unless --here
_sr_cmd() {
  local -a words=("$@") chain=() dbs=() parts=()
  local k j limit="${CLI_OPT[limit]:-$SR_LIMIT}" base="" q sql out n=0 line
  [[ "$limit" =~ ^[0-9]+$ ]] || cli_usage_err "--limit $limit: a number (0: no limit)"
  anfs_require sqlite3 "ppm install stack/chorus: its system packages"
  _sr_match "${words[@]}"
  [[ -n "$REPLY" ]] || cli_usage_err "give a word to look for"
  _idx_q "$REPLY"; SR_MQ="$REPLY"
  SR_WORDS=()
  for k in "${words[@]}"; do
    case "$k" in OR|AND|NOT) continue ;; esac
    k="${k%\*}" k="${k//\"/}"
    [[ -z "$k" ]] || SR_WORDS+=("$k")
  done
  SR_SINCE=""
  if [[ -n "${CLI_OPT[since]:-}" ]]; then _sr_since "${CLI_OPT[since]}"; _idx_q "$REPLY"; SR_SINCE="$REPLY"; fi
  _sr_types; SR_WANT="$REPLY"
  # units and documents have no date here: --since leaves them out
  [[ -z "$SR_SINCE" ]] || { SR_WANT=" $SR_WANT "; SR_WANT="${SR_WANT/ unit / }"; SR_WANT="${SR_WANT/ doc / }"; }
  ANFS_TABLE_EMPTY="nothing matches"
  [[ -n "${SR_WANT// /}" ]] || { printf '' | anfs_table; return 0; }
  _fmt_source "${CLI_OPT[source]:-}"
  _fmt_require_v2
  if [[ "${CLI_OPT[here]:-false}" == true ]]; then CHAIN=(); else _store_chain "${FMT_PI:-}"; fi
  chain=(${CHAIN[@]+"${CHAIN[@]}"})
  [[ ${#chain[@]} -gt 0 ]] || chain=("${FMT_PI:-}")
  # each store's index, brought current; its part of the query
  for k in "${!chain[@]}"; do
    j="${chain[$k]}"
    if (( k > 0 )); then
      FMT_SRC="${P_SCANON[$j]}" FMT_PI="$j"
      [[ -d "$FMT_SRC/items" ]] || continue
    fi
    if ! _idx_usable; then
      (( k > 0 )) && continue
      [[ "${CHORUS_INDEX:-}" != off ]] || anfs_fail 69 "CHORUS_INDEX is off: chorus search reads the index"
      anfs_fail 1 "$(anfs_display "$FMT_SRC") is not the top of a git work tree: it has no index to search"
    fi
    if ! _idx_refresh; then
      anfs_warn "the index of $(anfs_display "$FMT_SRC") could not be brought current: it is left out"
      continue
    fi
    local schema="main" src label="" sid="" bq="" qq=""
    if [[ ${#dbs[@]} -gt 0 ]]; then schema="s${#dbs[@]}"; fi
    dbs+=("$IDX_DB")
    _idx_q "$FMT_SRC/"; src="$REPLY"
    if [[ -n "${CHORUS_UI_URL:-}" ]]; then
      _idx_q "${CHORUS_UI_URL%/}"; bq="$REPLY"
      q=""
      [[ -z "$j" || "${P_SID[$j]:-}" != */* ]] || q="?repo=${P_SID[$j]}"
      _idx_q "$q"; qq="$REPLY"
    else
      bq="NULL" qq="''"
    fi
    [[ -z "$j" ]] || label="${P_NAME[$j]}" sid="${P_STORE[$j]}"
    _idx_q "$label"; label="$REPLY"
    _idx_q "$sid"; sid="$REPLY"
    parts+=("$(_sr_store_sql "$schema" "$src" "$bq" "$qq" "$label" "$sid" "$k")")
  done
  [[ ${#parts[@]} -gt 0 ]] || { printf '' | anfs_table; return 0; }
  # a filter of the list's (--kind, --store, ...) is applied to what the query gives: then more is
  # read, and the limit counted after it
  local sqllimit="$limit" filtering=false
  if anfs_list_filtering; then filtering=true sqllimit="$SR_FILTER_MAX"; fi
  [[ "$sqllimit" != 0 ]] || sqllimit=-1
  {
    printf '.bail on\n.timeout 10000\n'
    for k in "${!dbs[@]}"; do
      (( k > 0 )) || continue
      _idx_q "${dbs[$k]}"; printf 'ATTACH %s AS s%d;\n' "$REPLY" "$k"
    done
    printf 'WITH r(type, ref, title, snippet, rank, kind, state, unit, date, path, url, store, store_id, so) AS (\n'
    local sep=""
    for k in "${!parts[@]}"; do printf '%s%s' "$sep" "${parts[$k]}"; sep=$'\nUNION ALL\n'; done
    printf '\n)\n'
    # a snippet on one line, its runs of blanks one space
    printf "SELECT type, ref, store, trim(replace(replace(replace(replace(replace(snippet, char(10), ' '), char(13), ''), '    ', ' '), '  ', ' '), '  ', ' ')), replace(title, char(10), ' '), kind, state, unit, date, path, url, store_id FROM (\n"
    printf '  SELECT *, row_number() OVER (PARTITION BY type, ref ORDER BY so) AS dup FROM r\n'
    printf ") WHERE dup = 1 ORDER BY type IN ('commit', 'event'), rank, so, type, ref LIMIT %s;\n" "$sqllimit"
  } > "${TMPDIR:-/tmp}/chorus-search.$$.sql"
  out=$(sqlite3 -batch -noheader -list -separator "$US" -nullvalue '' "${dbs[0]}" < "${TMPDIR:-/tmp}/chorus-search.$$.sql" 2>&1) || {
    rm -f "${TMPDIR:-/tmp}/chorus-search.$$.sql"
    case "$out" in
      *"fts5: syntax error"*|*"malformed MATCH"*|*"unterminated string"*) cli_usage_err "the query is not one FTS5 reads: ${words[*]}" ;;
    esac
    anfs_fail 1 "chorus search: $(head -3 <<< "$out")"
  }
  rm -f "${TMPDIR:-/tmp}/chorus-search.$$.sql"
  # nothing found for one quoted argument of several words: it was one phrase (anfs-rbv2c)
  if [[ -z "${out//[[:space:]]/}" && ${#words[@]} -eq 1 && "${words[0]}" == *[[:space:]]* ]]; then
    local -a split=()
    local phrase="${words[0]//\"/}"
    read -ra split <<< "$phrase"
    anfs_note "nothing has \"$phrase\" as one phrase, its words in that order: drop the quotes to look for each word (chorus search ${split[*]})"
  fi
  # REF TYPE STORE SNIPPET, then the keys: the table's order (type was first for the dedupe)
  local type ref store snippet title kind state unit date path url sid2
  {
    while IFS="$US" read -r type ref store snippet title kind state unit date path url sid2; do
      [[ -n "$type" ]] || continue
      line="$(anfs_row "$ref" "$type" "$store" "$snippet" "$title" "$kind" "$state" "$unit" "$date" "$path" "$url" "$sid2")"
      if $filtering; then
        anfs_list_match "$line" || continue
        if [[ "$limit" != 0 ]] && (( n >= limit )); then break; fi
      fi
      n=$(( n + 1 ))
      printf '%s\n' "$line"
    done <<< "$out"
  } | anfs_table
}
