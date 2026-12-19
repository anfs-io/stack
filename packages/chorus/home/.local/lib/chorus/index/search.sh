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
# What a filtered search reads before it is filtered in bash (a filter SQL cannot say: a glob with
# [...] or \, a non-ASCII one, a key the query has no column of), at most
SR_FILTER_MAX=2000
# Per type, the FTS5 columns title: and body: name ("" none: a scoped word leaves the type out)
declare -gA SR_TCOL=([item]=title [unit]=objective [doc]=title [qa]=prompt [notice]=title [commit]=subject [event]=title)
declare -gA SR_BCOL=([item]=body [unit]=body [doc]=body [qa]=note [notice]=summary [commit]="" [event]=body)

# The query <word>... parsed into SR_TK (op or term), SR_TF (a term's field: "", title, body), SR_TS
# (* for a prefix) and SR_TT (its text, quotes dropped); SR_NOTOKEN the words with no letter or digit
# (FTS5 holds none of them). An operator first or last is dropped (FTS5 reads neither); two in a
# row are a usage error naming them
_sr_parse() {
  local w f star last=""
  SR_TK=() SR_TF=() SR_TS=() SR_TT=() SR_NOTOKEN=()
  for w in "$@"; do
    case "$w" in
      OR|AND|NOT)
        [[ -n "$last" ]] || continue
        [[ "$last" != op ]] ||
          cli_usage_err "two operators in a row (${SR_TT[-1]} $w): FTS5 reads neither; quote a word to look for it ('\"$w\"'), or chorus search --grep"
        SR_TK+=(op) SR_TF+=("") SR_TS+=("") SR_TT+=("$w") last=op
        continue ;;
    esac
    f=""
    if [[ "$w" =~ ^(title|body):(.+)$ ]]; then f="${BASH_REMATCH[1]}" w="${BASH_REMATCH[2]}"; fi
    star=""
    [[ "$w" != *\* ]] || { star="*"; w="${w%\*}"; }
    w="${w//\"/}"
    [[ -n "${w//[[:space:]]/}" ]] || continue
    if [[ "$w" != *[[:alnum:]]* ]]; then
      SR_NOTOKEN+=("$w")
      # the operator before it goes with it
      if [[ "$last" == op ]]; then
        unset 'SR_TK[-1]' 'SR_TF[-1]' 'SR_TS[-1]' 'SR_TT[-1]'
        if [[ ${#SR_TK[@]} -gt 0 ]]; then last=term; else last=""; fi
      fi
      continue
    fi
    SR_TK+=(term) SR_TF+=("$f") SR_TS+=("$star") SR_TT+=("$w") last=term
  done
  while [[ ${#SR_TK[@]} -gt 0 && "${SR_TK[-1]}" == op ]]; do
    unset 'SR_TK[-1]' 'SR_TF[-1]' 'SR_TS[-1]' 'SR_TT[-1]'
  done
}

# The FTS5 query of the parse for <type>'s table into REPLY: each term a phrase, a prefix with *, a
# field's term a column filter ({title} : "word"); "" when a term names a column the type has not
_sr_mq() {
  local t="$1" i col out="" w
  REPLY=""
  for i in "${!SR_TK[@]}"; do
    if [[ "${SR_TK[$i]}" == op ]]; then out+=" ${SR_TT[$i]}"; continue; fi
    w="\"${SR_TT[$i]}\"${SR_TS[$i]}"
    case "${SR_TF[$i]}" in
      title) col="${SR_TCOL[$t]:-}"; [[ -n "$col" ]] || return 0; w="{$col} : $w" ;;
      body) col="${SR_BCOL[$t]:-}"; [[ -n "$col" ]] || return 0; w="{$col} : $w" ;;
    esac
    out+="${out:+ }$w"
  done
  REPLY="$out"
}

# The events' condition (they have no FTS) into REPLY: each term in their type, subject or data, as
# written (any case; title: their type and subject, body: their data), joined as FTS5 joins them
# (two terms AND, OR, NOT as AND NOT: SQL's precedence is FTS5's); SR_EVW the first term not NOT'd,
# for the snippet
_sr_ev_sql() {
  local i hay out="" prev="" neg=false
  local all="lower(e.type || ' ' || COALESCE(e.subject, '') || ' ' || COALESCE(e.data, ''))"
  SR_EVW=""
  for i in "${!SR_TK[@]}"; do
    if [[ "${SR_TK[$i]}" == op ]]; then
      case "${SR_TT[$i]}" in OR) out+=" OR" ;; AND) out+=" AND" ;; NOT) out+=" AND NOT" ;; esac
      prev=op neg=false
      [[ "${SR_TT[$i]}" != NOT ]] || neg=true
      continue
    fi
    [[ "$prev" != term ]] || out+=" AND"
    case "${SR_TF[$i]}" in
      title) hay="lower(e.type || ' ' || COALESCE(e.subject, ''))" ;;
      body) hay="lower(COALESCE(e.data, ''))" ;;
      *) hay="$all" ;;
    esac
    _idx_q "${SR_TT[$i],,}"
    out+=" instr($hay, $REPLY) > 0"
    [[ -n "$SR_EVW" ]] || $neg || SR_EVW="${SR_TT[$i],,}"
    prev=term neg=false
  done
  REPLY="($out )"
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

# The list's filters (--kind, --store, ...) as SQL over the result's columns into REPLY ("1": none);
# SR_BASHF true when one cannot be said in SQL (then the rows are filtered in bash too, as before).
# A glob is LIKE (ASCII case folded, as the list's nocasematch), a cell's - for an empty value, and
# a glob with no / matches a source/name value's name too (the list's rule: _anfs_list_field)
_sr_filter_sql() {
  local k line g v cond any sql="1" neg
  local -a globs=()
  SR_BASHF=false
  [[ ${#CLI_PATTERNS[@]} -eq 0 ]] || SR_BASHF=true
  for k in "${!CLI_FILTER[@]}"; do
    case "$k" in
      ref|type|store|title|kind|state|unit|date|store_id) ;;
      *) SR_BASHF=true; continue ;;
    esac
    v="COALESCE(NULLIF(t.$k, ''), '-')"
    while IFS= read -r line; do
      neg=false
      [[ "$line" != ^* ]] || { neg=true; line="${line#^}"; }
      IFS=, read -ra globs <<< "$line"
      any="" cond=""
      for g in ${globs[@]+"${globs[@]}"}; do
        if [[ -z "$g" || "$g" == *[\[\\]* ]] || ! LC_ALL=C _sr_ascii "$g"; then any=x; break; fi
        g="${g//%/\\%}" g="${g//_/\\_}" g="${g//\*/%}" g="${g//\?/_}"
        _idx_q "$g"
        cond+="${cond:+ OR }$v LIKE $REPLY ESCAPE '\\'"
        [[ "$g" == */* ]] ||
          cond+=" OR (instr($v, '/') > 1 AND substr($v, 1, 1) <> '~' AND substr($v, instr($v, '/') + 1) LIKE $REPLY ESCAPE '\\')"
      done
      if [[ -n "$any" || -z "$cond" ]]; then SR_BASHF=true; continue; fi
      if $neg; then sql+=" AND NOT ($cond)"; else sql+=" AND ($cond)"; fi
    done <<< "${CLI_FILTER[$k]}"
  done
  REPLY="$sql"
}
_sr_ascii() { [[ "$1" =~ ^[\ -~]*$ ]]; }

# One store's part of the ranking (schema <s>): a SELECT per type, UNION ALL'd, no snippet (made
# after, for the rows kept: _sr_snip_sql). The store's literals: <src> its directory (with /),
# <base> and <q> an item's link (the ui's address, ?repo=), <label> its label, <sid> its id, <ord>
# its place in the walk (0 nearest). Globals: SR_MQS[type] (the FTS5 query, a literal; none: the
# type left out), SR_EV (the events' condition), SR_SINCE (a literal or ""), SR_WANT
_sr_store_sql() {
  local s="$1" src="$2" base="$3" q="$4" label="$5" sid="$6" ord="$7" t sep="" mq
  local cols="$label, $sid, $ord"
  for t in $SR_WANT; do
    mq="${SR_MQS[$t]:-}"
    [[ -n "$mq" ]] || continue
    printf '%s' "$sep"
    sep=$'\nUNION ALL\n'
    case "$t" in
      item)
        printf "SELECT 'item', i.id, i.title, NULL, bm25(items_fts, 4.0, 1.0, 8.0), i.kind, i.state, i.unit, i.created, %s || i.path, %s || '/items/' || i.id || %s, %s, items_fts.rowid FROM %s.items_fts JOIN %s.items i ON i.n = items_fts.rowid WHERE items_fts MATCH %s" \
          "$src" "$base" "$q" "$cols" "$s" "$s" "$mq"
        [[ -z "$SR_SINCE" ]] || printf ' AND (i.created >= %s OR i.closed >= %s)' "$SR_SINCE" "$SR_SINCE" ;;
      unit)
        printf "SELECT 'unit', u.id, u.objective, NULL, bm25(units_fts, 2.0, 1.0), NULL, u.state, u.id, NULL, %s || u.path, %s || '/units/' || u.id || %s, %s, units_fts.rowid FROM %s.units_fts JOIN %s.units u ON u.n = units_fts.rowid WHERE units_fts MATCH %s" \
          "$src" "$base" "$q" "$cols" "$s" "$s" "$mq" ;;
      doc)
        printf "SELECT 'doc', d.path, d.title, NULL, bm25(docs_fts, 4.0, 1.0), d.type, NULL, NULL, NULL, %s || d.path, %s || '/docs/' || d.path || %s, %s, docs_fts.rowid FROM %s.docs_fts JOIN %s.docs d ON d.n = docs_fts.rowid WHERE docs_fts MATCH %s" \
          "$src" "$base" "$q" "$cols" "$s" "$s" "$mq" ;;
      qa)
        printf "SELECT 'qa', x.item || '#' || x.qid, x.prompt, NULL, bm25(questions_fts), x.type, x.state, NULL, substr(x.asked_at, 1, 10), %s || x.path, %s || '/items/' || x.item || %s, %s, questions_fts.rowid FROM %s.questions_fts JOIN %s.questions x ON x.n = questions_fts.rowid WHERE questions_fts MATCH %s" \
          "$src" "$base" "$q" "$cols" "$s" "$s" "$mq"
        [[ -z "$SR_SINCE" ]] || printf ' AND substr(x.asked_at, 1, 10) >= %s' "$SR_SINCE" ;;
      notice)
        # a notice of the register (FORMAT.md 2.12): its page is the register's
        printf "SELECT 'notice', x.id, x.title, NULL, bm25(notices_fts, 4.0, 1.0), NULL, x.state, NULL, substr(x.published_at, 1, 10), %s || x.path, %s || '/register/' || x.id || %s, %s, notices_fts.rowid FROM %s.notices_fts JOIN %s.notices x ON x.n = notices_fts.rowid WHERE notices_fts MATCH %s" \
          "$src" "$base" "$q" "$cols" "$s" "$s" "$mq"
        [[ -z "$SR_SINCE" ]] || printf ' AND substr(x.published_at, 1, 10) >= %s' "$SR_SINCE" ;;
      commit)
        printf "SELECT 'commit', COALESCE(r.label, '') || '@' || c.short, c.subject, NULL, bm25(commits_fts), NULL, CASE c.merged WHEN 1 THEN 'merged' ELSE 'unmerged' END, NULL, date(c.time, 'unixepoch'), c.repo, NULL, %s, commits_fts.rowid FROM %s.commits_fts JOIN %s.commits c ON c.n = commits_fts.rowid LEFT JOIN %s.repos r ON r.path = c.repo WHERE commits_fts MATCH %s" \
          "$cols" "$s" "$s" "$s" "$mq"
        [[ -z "$SR_SINCE" ]] || printf " AND date(c.time, 'unixepoch') >= %s" "$SR_SINCE" ;;
      event)
        # the event log has no FTS: its words (_sr_ev_sql), unranked
        printf "SELECT 'event', e.id, e.type || COALESCE(' ' || e.subject, ''), NULL, 0, NULL, e.severity, NULL, substr(e.time, 1, 10), NULL, NULL, %s, e.rowid FROM %s.events e WHERE %s" \
          "$cols" "$s" "$SR_EV"
        [[ -z "$SR_SINCE" ]] || printf ' AND substr(e.time, 1, 10) >= %s' "$SR_SINCE" ;;
    esac
  done
}

# One store's snippets (schema <s>, place <ord>): for the rows the ranking kept (temp.top) only,
# each FTS5 table's snippet() of them (MATCH and their rowids), an event's its data around the word.
# An item's snippet is never its ids column's (the id is the REF): its body's, else its title's
_sr_snip_sql() {
  local s="$1" ord="$2" t sep="" mq kept
  local m="'«', '»', '…', 14"
  for t in $SR_WANT; do
    mq="${SR_MQS[$t]:-}"
    [[ -n "$mq" ]] || continue
    kept="rowid IN (SELECT rid FROM temp.top WHERE type = '$t' AND so = $ord)"
    printf '%s' "$sep"
    sep=$'\nUNION ALL\n'
    case "$t" in
      item)
        printf "SELECT 'item', %s, rowid, CASE WHEN snippet(items_fts, -1, %s) <> snippet(items_fts, 2, %s) THEN snippet(items_fts, -1, %s) WHEN instr(snippet(items_fts, 1, %s), '«') > 0 THEN snippet(items_fts, 1, %s) WHEN instr(snippet(items_fts, 0, %s), '«') > 0 THEN snippet(items_fts, 0, %s) END FROM %s.items_fts WHERE items_fts MATCH %s AND %s" \
          "$ord" "$m" "$m" "$m" "$m" "$m" "$m" "$m" "$s" "$mq" "$kept" ;;
      unit|doc|qa|notice)
        local f="${t}s_fts"
        [[ "$t" != qa ]] || f=questions_fts
        printf "SELECT '%s', %s, rowid, snippet(%s, -1, %s) FROM %s.%s WHERE %s MATCH %s AND %s" \
          "$t" "$ord" "$f" "$m" "$s" "$f" "$f" "$mq" "$kept" ;;
      commit)
        printf "SELECT 'commit', %s, rowid, snippet(commits_fts, 0, %s) FROM %s.commits_fts WHERE commits_fts MATCH %s AND %s" \
          "$ord" "$m" "$s" "$mq" "$kept" ;;
      event)
        _idx_q "$SR_EVW"
        printf "SELECT 'event', %s, e.rowid, replace(substr(COALESCE(e.data, ''), max(1, instr(lower(COALESCE(e.data, '')), %s) - 40), 120), char(10), ' ') FROM %s.events e WHERE e.%s" \
          "$ord" "$REPLY" "$s" "$kept" ;;
    esac
  done
}

# chorus search <word>...: see the header. The stores: the source's (DIR, --repo, --space, the
# current directory's), then those above it unless --here. --grep, or no index here
# (CHORUS_INDEX=off, no sqlite3): _sr_grep_cmd
_sr_cmd() {
  local -a words=("$@") chain=() dbs=() parts=() ords=()
  local k j limit="${CLI_OPT[limit]:-$SR_LIMIT}" q out line t
  [[ "$limit" =~ ^[0-9]+$ ]] || cli_usage_err "--limit $limit: a number (0: no limit)"
  _sr_parse "${words[@]}"
  if [[ ${#SR_TK[@]} -eq 0 ]]; then
    [[ ${#SR_NOTOKEN[@]} -eq 0 ]] || cli_usage_err "${SR_NOTOKEN[*]}: no letter or digit, so no word the index holds; chorus search --grep -- '${SR_NOTOKEN[*]}' looks for it as written"
    cli_usage_err "give a word to look for"
  fi
  [[ ${#SR_NOTOKEN[@]} -eq 0 ]] || anfs_note "left out: ${SR_NOTOKEN[*]} (no letter or digit: the index holds none; --grep looks for it as written)"
  SR_SINCE=""
  if [[ -n "${CLI_OPT[since]:-}" ]]; then _sr_since "${CLI_OPT[since]}"; _idx_q "$REPLY"; SR_SINCE="$REPLY"; fi
  _sr_types; SR_WANT="$REPLY"
  # units and documents have no date here: --since leaves them out
  [[ -z "$SR_SINCE" ]] || { SR_WANT=" $SR_WANT "; SR_WANT="${SR_WANT/ unit / }"; SR_WANT="${SR_WANT/ doc / }"; }
  declare -gA SR_MQS=()
  for t in $SR_WANT; do
    if [[ "$t" == event ]]; then _sr_ev_sql; SR_EV="$REPLY"; SR_MQS[event]=1; continue; fi
    _sr_mq "$t"
    [[ -z "$REPLY" ]] || { _idx_q "$REPLY"; SR_MQS[$t]="$REPLY"; }
  done
  ANFS_TABLE_EMPTY="nothing matches"
  [[ ${#SR_MQS[@]} -gt 0 ]] || { printf '' | anfs_table; return 0; }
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
      anfs_fail 1 "$(anfs_display "$FMT_SRC") is not the top of a git work tree: it has no index to search (chorus search --grep reads the files)"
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
    ords+=("$schema $k")
  done
  [[ ${#parts[@]} -gt 0 ]] || { printf '' | anfs_table; return 0; }
  # the list's filters are SQL (before the limit); one SQL cannot say is applied to what the query
  # gives too, and then more is read
  local sqllimit="$limit" filtering=false where
  _sr_filter_sql; where="$REPLY"
  if $SR_BASHF; then filtering=true sqllimit="$SR_FILTER_MAX"; fi
  [[ "$sqllimit" != 0 ]] || sqllimit=-1
  local tmp="${TMPDIR:-/tmp}/chorus-search.$$.sql"
  {
    printf '.bail on\n.timeout 10000\n'
    for k in "${!dbs[@]}"; do
      (( k > 0 )) || continue
      _idx_q "${dbs[$k]}"; printf 'ATTACH %s AS s%d;\n' "$REPLY" "$k"
    done
    # the ranking: every match's columns but its snippet, a ref once (the nearest store's), the
    # filters, the order, the limit
    printf 'CREATE TEMP TABLE top AS WITH r(type, ref, title, snippet, rank, kind, state, unit, date, path, url, store, store_id, so, rid) AS (\n'
    local sep=""
    for k in "${!parts[@]}"; do printf '%s%s' "$sep" "${parts[$k]}"; sep=$'\nUNION ALL\n'; done
    printf '\n)\n'
    printf "SELECT row_number() OVER (ORDER BY type IN ('commit', 'event'), rank, so, type, ref) AS pos, * FROM (\n"
    printf '  SELECT *, row_number() OVER (PARTITION BY type, ref ORDER BY so) AS dup FROM r\n'
    printf ") t WHERE dup = 1 AND %s ORDER BY pos LIMIT %s;\n" "$where" "$sqllimit"
    # the snippets of those rows only
    printf 'CREATE TEMP TABLE snips(type, so, rid, snip);\nINSERT INTO snips\n'
    sep=""
    for k in "${!ords[@]}"; do
      read -r q j <<< "${ords[$k]}"
      printf '%s%s' "$sep" "$(_sr_snip_sql "$q" "$j")"
      sep=$'\nUNION ALL\n'
    done
    printf ';\n'
    # what was made: the rows ranked and kept, the snippets (chorus -d says)
    printf "SELECT 'counts', (SELECT count(*) FROM temp.top), (SELECT count(*) FROM temp.snips);\n"
    # REF TYPE STORE SNIPPET, then the keys: the table's order; a snippet on one line, its runs of
    # blanks one space
    printf "SELECT t.ref, t.type, t.store, trim(replace(replace(replace(replace(replace(COALESCE(s.snip, t.title, ''), char(10), ' '), char(13), ''), '    ', ' '), '  ', ' '), '  ', ' ')), replace(t.title, char(10), ' '), t.kind, t.state, t.unit, t.date, t.path, t.url, t.store_id\n"
    printf 'FROM temp.top t LEFT JOIN temp.snips s ON s.type = t.type AND s.so = t.so AND s.rid = t.rid ORDER BY t.pos;\n'
  } > "$tmp"
  out=$(sqlite3 -batch -noheader -list -separator "$US" -nullvalue '' "${dbs[0]}" < "$tmp" 2>&1) || {
    rm -f "$tmp"
    if [[ "$out" =~ (fts5: syntax error near \"[^\"]*\"|unterminated string|malformed MATCH[^$'\n']*) ]]; then
      cli_usage_err "the query is not one FTS5 reads (${BASH_REMATCH[1]}): ${words[*]}; quote a word to look for it as written, or chorus search --grep"
    fi
    anfs_fail 1 "chorus search: $(head -3 <<< "$out")"
  }
  rm -f "$tmp"
  line="${out%%$'\n'*}"
  if [[ "$out" == *$'\n'* ]]; then out="${out#*$'\n'}"; else out=""; fi
  IFS="$US" read -r _ k j <<< "$line"
  anfs_debug "search: $k rows kept, $j snippets made"
  # nothing found for one quoted argument of several words: it was one phrase (anfs-rbv2c). The
  # words' count first; emptiness without a substitution (one over the whole output is quadratic)
  if [[ ${#words[@]} -eq 1 && "${words[0]}" == *[[:space:]]* && "$out" != *[![:space:]]* ]]; then
    local -a split=()
    local phrase="${words[0]//\"/}"
    read -ra split <<< "$phrase"
    anfs_note "nothing has \"$phrase\" as one phrase, its words in that order: drop the quotes to look for each word (chorus search ${split[*]})"
  fi
  if ! $filtering; then
    if [[ -n "$out" ]]; then printf '%s\n' "$out"; else printf ''; fi | anfs_table
    return 0
  fi
  local n=0
  {
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      anfs_list_match "$line" || continue
      if [[ "$limit" != 0 ]] && (( n >= limit )); then break; fi
      n=$(( n + 1 ))
      printf '%s\n' "$line"
    done <<< "$out"
  } | anfs_table
}

# --- chorus search --grep: the files, through rg ---------------------------------------------------

# What a file of a store is to --grep (one line of awk per path read; the index's kinds,
# _idx_kind, and its rows' columns), and the row it makes: REF TYPE STORE SNIPPET and the keys,
# after a sort key (the store's place, the type's, the path). The front matter (or a notice's YAML)
# gives the id, title, kind, state, unit and date; a document's title is else its first heading; a
# question is the one whose entry the match is in. The match line is the snippet, its matches marked
# « » (rg's), cut to the words around the first
# shellcheck disable=SC2016
_SR_GREP_AWK='
function unq(v) {
  sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
  if (v ~ /^".*"$/) { v = substr(v, 2, length(v) - 2); gsub(/\\"/, "\"", v) }
  else if (v ~ /^\047.*\047$/) { v = substr(v, 2, length(v) - 2); gsub(/\047\047/, "\047", v) }
  else sub(/[ \t]+#.*$/, "", v)
  return v
}
function kindof(rel,   base, stem) {
  base = rel; sub(/^.*\//, "", base); stem = base; sub(/\.md$/, "", stem)
  if (rel ~ /^items\/[^\/]+\/.*\.md$/) return "doc"
  if (rel ~ /^items\/[^\/]+\.qa\.yml$/) return "qa"
  if (rel ~ /^items\/[^\/]+\.md$/) return (stem ~ /\./) ? "doc" : "item"
  if (rel ~ /^items\//) return ""
  if (rel ~ /^units\/[^\/]+\/.*\.md$/) return "doc"
  if (rel ~ /^units\/[^\/]+\.md$/) return (stem ~ /\./) ? "doc" : "unit"
  if (rel ~ /^notices\/[^\/]+\.qa\.yml$/ || rel ~ /^notices\/[^\/]+\/.*/) return ""
  if (rel ~ /^notices\/[^\/]+\.yml$/) return "notice"
  if (rel ~ /\.md$/) return "doc"
  return ""
}
# the file <f>: its keys into M[], a heading into H, the question around line <ln> into QID, QP
function meta(f, type, ln,   line, n, fm, k, v, yml) {
  split("", M); H = ""; QID = ""; QP = ""; n = 0; fm = 0; yml = (f ~ /\.yml$/)
  while ((getline line < f) > 0) {
    n++
    sub(/\r$/, "", line)
    if (!yml) {
      if (n == 1 && line ~ /^---[ \t]*$/) { fm = 1; continue }
      if (fm && line ~ /^(---|\.\.\.)[ \t]*$/) { fm = 0; if (type != "doc" || M["title"] != "") break; continue }
      if (!fm) { if (line ~ /^# /) { H = line; sub(/^#[ \t]+/, "", H); break } if (n > 400) break; continue }
    }
    if (type == "qa") {
      if (n > ln) break
      if (line ~ /^[ \t]*- id:[ \t]/) { v = line; sub(/^[ \t]*- id:/, "", v); QID = unq(v); QP = "" }
      else if (line ~ /^[ \t]+prompt:[ \t]/) { v = line; sub(/^[ \t]+prompt:/, "", v); QP = unq(v) }
    }
    if (line ~ /^[A-Za-z_][A-Za-z0-9_]*:/) {
      k = line; sub(/:.*$/, "", k); v = line; sub(/^[^:]*:/, "", v)
      if (!(k in M)) M[k] = unq(v)
    }
    if (yml && type != "qa" && n > 200) break
  }
  close(f)
}
function cut(t,   n, w, i, at, a, b, out) {
  gsub(/[\t\r]/, " ", t); gsub(/  +/, " ", t); sub(/^ /, "", t); sub(/ $/, "", t)
  if (length(t) <= 200) return t
  n = split(t, w, " "); at = 1
  for (i = 1; i <= n; i++) if (index(w[i], "«")) { at = i; break }
  a = at - 8; if (a < 1) a = 1
  b = a + 22; if (b > n) b = n
  out = (a > 1) ? "…" : ""
  for (i = a; i <= b; i++) out = out (i > a ? " " : "") w[i]
  return out ((b < n) ? "…" : "")
}
BEGIN { FS = US; split("item unit doc qa notice", o, " "); for (i in o) ORD[o[i]] = i }
{
  path = $1; ln = $2 + 0; text = $0; sub(/^[^\037]*\037[^\037]*\037/, "", text)
  rel = substr(path, length(DIR) + 2)
  type = kindof(rel)
  if (type == "" || index(" " WANT " ", " " type " ") == 0) next
  meta(path, type, ln)
  base = rel; sub(/^.*\//, "", base); stem = base; sub(/\.(md|qa\.yml|yml)$/, "", stem)
  nid = split(stem, ip, "-"); fid = (nid >= 2) ? ip[1] "-" ip[2] : stem
  ref = ""; title = ""; kind = ""; state = ""; unit = ""; date = ""; url = ""
  if (type == "item") {
    ref = (M["id"] != "") ? M["id"] : fid; title = M["title"]; kind = M["kind"]; state = M["state"]
    unit = M["unit"]; date = M["created"]; if (BASE != "") url = BASE "/items/" ref Q
  } else if (type == "unit") {
    ref = (M["id"] != "") ? M["id"] : stem; title = M["objective"]; state = M["state"]; unit = ref
    if (BASE != "") url = BASE "/units/" ref Q
  } else if (type == "doc") {
    ref = rel; title = (M["title"] != "") ? M["title"] : H; kind = M["type"]
    if (BASE != "") url = BASE "/docs/" rel Q
  } else if (type == "qa") {
    it = (M["item"] != "") ? M["item"] : fid
    ref = (QID != "") ? it "#" QID : it; title = QP
    if (BASE != "") url = BASE "/items/" it Q
  } else if (type == "notice") {
    ref = (M["id"] != "") ? M["id"] : stem; title = M["title"]; state = M["state"]
    date = substr(M["published_at"], 1, 10); if (BASE != "") url = BASE "/register/" ref Q
  }
  gsub(/[\037\n]/, " ", title)
  printf "%d%s%d%s%s%s", SO, US, ORD[type], US, rel, US
  printf "%s%s%s%s%s%s%s%s%s%s", ref, US, type, US, LABEL, US, cut(text), US, title, US
  printf "%s%s%s%s%s%s%s%s%s%s%s%s%s\n", kind, US, state, US, unit, US, date, US, path, US, url, US, SID
}
'

# chorus search --grep <pattern...> (the words one regular expression: rg's, smart case), or with
# no index here (SR_FALLBACK: each word as written, every one in the file, any case): the stores'
# files, the same walk as _sr_cmd's, the rows _SR_GREP_AWK makes, a ref once (the nearest store's),
# the list's filters, the limit
_sr_grep_cmd() {
  local -a words=("$@") chain=() rg=(rg --no-messages --no-heading --with-filename -n -m1 --color never)
  local k j w limit="${CLI_OPT[limit]:-$SR_LIMIT}" fallback=false rc=0 out err
  [[ -z "${SR_FALLBACK:-}" ]] || fallback=true
  [[ "$limit" =~ ^[0-9]+$ ]] || cli_usage_err "--limit $limit: a number (0: no limit)"
  [[ ${#words[@]} -gt 0 ]] || cli_usage_err "give a word to look for"
  if $fallback; then
    [[ -z "${CLI_OPT[since]:-}" ]] || anfs_fail 69 "no index here (CHORUS_INDEX=off, or no sqlite3): --since needs it"
    anfs_require rg "chorus search reads the files with it when there is no index: its system package, ripgrep"
  else
    [[ -z "${CLI_OPT[since]:-}" ]] || cli_usage_err "--since is the index's: chorus search without --grep"
    anfs_require rg "chorus search --grep: its system package, ripgrep"
  fi
  # the words: one pattern, or (no index) each one, fixed and any case, every one in the file
  local -a pats=() nots=()
  if $fallback; then
    local neg=false
    for w in "${words[@]}"; do
      case "$w" in OR|AND) continue ;; NOT) neg=true; continue ;; esac
      w="${w%\*}" w="${w//\"/}"
      [[ "$w" =~ ^(title|body):(.+)$ ]] && w="${BASH_REMATCH[2]}"
      if [[ -n "${w//[[:space:]]/}" ]]; then
        if $neg; then nots+=("$w"); else pats+=("$w"); fi
      fi
      neg=false
    done
    [[ ${#pats[@]} -gt 0 ]] || cli_usage_err "give a word to look for"
    rg+=(-F -i)
    anfs_note "no index here (CHORUS_INDEX=off, or no sqlite3): looked for in the files with rg, each word as written, every one, none after NOT (no OR, ranking, commits or events)"
  else
    pats=("${words[*]}")
    rg+=(-S)
  fi
  _sr_types; SR_WANT=" $REPLY "
  SR_WANT="${SR_WANT/ commit / }" SR_WANT="${SR_WANT/ event / }"
  ANFS_TABLE_EMPTY="nothing matches"
  [[ -n "${SR_WANT// /}" ]] || { printf '' | anfs_table; return 0; }
  _fmt_source "${CLI_OPT[source]:-}"
  _fmt_require_v2
  if [[ "${CLI_OPT[here]:-false}" == true ]]; then CHAIN=(); else _store_chain "${FMT_PI:-}"; fi
  chain=(${CHAIN[@]+"${CHAIN[@]}"})
  [[ ${#chain[@]} -gt 0 ]] || chain=("${FMT_PI:-}")
  local -a mark=()
  for w in "${pats[@]}"; do mark+=(-e "$w"); done
  err="${TMPDIR:-/tmp}/chorus-grep.$$.err"
  out=$(
    for k in "${!chain[@]}"; do
      j="${chain[$k]}"
      if (( k > 0 )); then
        FMT_SRC="${P_SCANON[$j]}"
        [[ -d "$FMT_SRC/items" ]] || continue
      fi
      local base="" q="" label="" sid=""
      if [[ -n "${CHORUS_UI_URL:-}" ]]; then
        base="${CHORUS_UI_URL%/}"
        [[ -z "$j" || "${P_SID[$j]:-}" != */* ]] || q="?repo=${P_SID[$j]}"
      fi
      [[ -z "$j" ]] || label="${P_NAME[$j]}" sid="${P_STORE[$j]}"
      {
        if [[ ${#pats[@]} -gt 1 || ${#nots[@]} -gt 0 ]]; then
          # every word in the file: the files of the first, each next one narrowing them
          local -a files=()
          mapfile -d '' -t files < <(rg --no-messages -l -0 -F -i -g '*.md' -g '*.yml' -e "${pats[0]}" -- "$FMT_SRC")
          for w in "${pats[@]:1}"; do
            [[ ${#files[@]} -gt 0 ]] || break
            mapfile -d '' -t files < <(printf '%s\0' "${files[@]}" | xargs -0 rg --no-messages -l -0 -F -i -e "$w" --)
          done
          for w in ${nots[@]+"${nots[@]}"}; do
            [[ ${#files[@]} -gt 0 ]] || break
            mapfile -d '' -t files < <(printf '%s\0' "${files[@]}" | xargs -0 rg --no-messages --files-without-match -0 -F -i -e "$w" --)
          done
          [[ ${#files[@]} -eq 0 ]] ||
            printf '%s\0' "${files[@]}" | xargs -0 "${rg[@]}" --field-match-separator "$US" -r '«$0»' "${mark[@]}" --
        else
          "${rg[@]}" --field-match-separator "$US" -g '*.md' -g '*.yml' -r '«$0»' "${mark[@]}" -- "$FMT_SRC"
        fi
      } 2>>"$err" | awk -v US="$US" -v DIR="$FMT_SRC" -v SO="$k" -v WANT="$SR_WANT" -v BASE="$base" -v Q="$q" \
          -v LABEL="$label" -v SID="$sid" "$_SR_GREP_AWK"
    done | LC_ALL=C sort -t "$US" -k1,1n -k2,2n -k3,3 |
      awk -v US="$US" -v LIMIT="$( if anfs_list_filtering; then echo 0; else echo "$limit"; fi )" '
        BEGIN { FS = US }
        { key = $5 US $4; if (key in seen) next; seen[key] = 1
          sub(/^[^\037]*\037[^\037]*\037[^\037]*\037/, ""); print; n++
          if (LIMIT > 0 && n >= LIMIT) exit }'
  ) || rc=$?
  if [[ -s "$err" ]]; then
    local msg
    msg=$(head -5 "$err")
    rm -f "$err"
    # rg names what in the pattern it cannot read
    [[ "$msg" != *"regex parse error"* && "$msg" != *"error parsing"* ]] || cli_usage_err "the pattern is not one rg reads: $msg"
    anfs_warn "rg: ${msg%%$'\n'*}"
  fi
  rm -f "$err"
  if ! anfs_list_filtering; then
    if [[ -n "$out" ]]; then printf '%s\n' "$out"; else printf ''; fi | anfs_table
    return 0
  fi
  local n=0 line
  {
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      anfs_list_match "$line" || continue
      if [[ "$limit" != 0 ]] && (( n >= limit )); then break; fi
      n=$(( n + 1 ))
      printf '%s\n' "$line"
    done <<< "$out"
  } | anfs_table
}
