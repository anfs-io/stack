#!/usr/bin/env bash
# chorus format 2.1: a source's documents (FORMAT.md 2.9), beside its work. Sourced by chorus after
# format.sh, for docs, decisions, show <path>, new doc, new item --attach, lint (a 2.1 source) and
# migrate --to 2.1.
#
#   _doc_load             every document of the source, into D_* (below); after _fmt_load
#   _doc_relations        what is derived: superseded_by, justifies, linked_from, links_to,
#                         updated (git), the documents of each unit and item
#   _doc_decisions        every ADR and every unit's D<n>, into DEC_*
#   _doc_lint             the 2.1 rules, into LINT (a 2.1 source only: _fmt_lint calls it)
#
# A document is a .md file of the source that is not a unit's or an item's own file, with a type:
# its front matter's, else the one its place gives it (an attachment's part name, adr/, standards/,
# reports/, notes/, guides/, ROADMAP*.md, DELIVERABLE.md). A file in an attachment's directory, or
# in the directory beside a document of the same name (notes/dev-speed/ beside notes/dev-speed.md),
# is part of that one, never a document of its own. Its path, relative to the source, is its id.

# shellcheck disable=SC2034 # the globals here are read by format.sh, migrate.sh and chorus
FMT_DOC_TYPES="adr standard guide research review findings report log transcript note roadmap deliverable"
# The types a person or an agent writes with chorus new doc, at their homes
FMT_DOC_NEW="adr standard guide note"
# The snapshots: dated, read-only, no status (their item's state is their lifecycle)
FMT_DOC_SNAPSHOTS="research review findings"
FMT_DOC_DATED="adr research review findings report"
FMT_ADR_STATUS="proposed accepted rejected deprecated superseded"
FMT_DOC_STATUS="draft stable deprecated"
FMT_DOC_FIELDS="type title description date status unit items decisions supersedes superseded_by decision-makers generated verified tags refs"
# The types an item's attachment may be written as (chorus new item --attach)
FMT_ATTACH_TYPES="research review findings"

# --- The format a source declares ------------------------------------------------------------

# The version the source's README declares ("chorus-format: 2.1" on a line of its own) into
# FMT_DECLARED ("" none); FMT_V21 true when it is 2.1 or later
_doc_declared() {
  local v=""
  FMT_DECLARED="" FMT_V21=false
  [[ -f "$FMT_SRC/README.md" ]] && v=$(awk '/^chorus-format:[ \t]*[0-9]/ { sub(/^chorus-format:[ \t]*/, ""); sub(/[ \t].*$/, ""); print; exit }' "$FMT_SRC/README.md")
  FMT_DECLARED="$v"
  case "$v" in 2.[1-9]*|[3-9]*) FMT_V21=true ;; esac
}

# --- Types by place ---------------------------------------------------------------------------

# The type an attachment's part name gives it into REPLY ("" none): .research.md research;
# .review.md, .critique.md, .audit-*.md review; .findings.md, .inventory.md, .residue.md findings;
# *log.md log; a unit's .features.md note (2.7)
_doc_part_type() {
  local p="${1,,}"
  REPLY=""
  case "$p" in
    log|*-log|*.log) REPLY=log ;;
    research|research-*|research.*) REPLY=research ;;
    review|review-*|review.*|*-review|critique|critique-*|audit|audit-*) REPLY=review ;;
    findings|findings-*|inventory|inventory-*|residue|residue-*) REPLY=findings ;;
    features) REPLY=note ;;
  esac
}

# The project's homes: CFG_ADR_DIR (adr/ by default), CFG_STD_DIR (standards/ by default)
_doc_homes() {
  DOC_ADR_DIR="${CFG_ADR_DIR:-adr}" DOC_STD_DIR="${CFG_STD_DIR:-standards}"
}

# What a path's place says of it: REPLY its type ("" none), DC_ATT the item or unit it is attached
# to, DC_ATTKIND item or unit ("" standalone); 1 when it is no document's
# place at all (a unit's or an item's own file, a file in an attachment's directory)
_doc_place() {
  local rel="$1" base stem dir part id
  REPLY="" DC_ATT="" DC_ATTKIND=""
  base="${rel##*/}" stem="${base%.md}"
  dir=""; [[ "$rel" != */* ]] || dir="${rel%/*}"
  case "$dir" in
    units|items)
      [[ "$stem" == *.* ]] || return 1
      part="${stem#*.}"
      if [[ "$dir" == items ]]; then
        if [[ "$stem" =~ ^($FMT_ID_PAT)[-.] ]]; then id="${BASH_REMATCH[1]}"; DC_ATT="$id" DC_ATTKIND=item; fi
      else
        DC_ATT="${stem%%.*}" DC_ATTKIND=unit
      fi
      _doc_part_type "$part"
      return 0 ;;
    units/*|items/*) return 1 ;;
  esac
  # in a directory beside a document of the same name (an attachment directory of a standalone
  # document: notes/dev-speed/ beside notes/dev-speed.md)
  local d="$dir"
  while [[ -n "$d" ]]; do
    [[ ! -f "$FMT_SRC/$d.md" ]] || return 1
    [[ "$d" == */* ]] || break
    d="${d%/*}"
  done
  if [[ -z "$dir" ]]; then
    case "$base" in
      ROADMAP*.md) REPLY=roadmap ;;
      DELIVERABLE.md) REPLY=deliverable ;;
    esac
    return 0
  fi
  case "${base,,}" in readme.md|index.md) return 0 ;; esac
  if [[ "$dir" == "$DOC_ADR_DIR" ]]; then REPLY=adr
  elif [[ "$dir" == "$DOC_STD_DIR" ]]; then REPLY=standard
  else
    local t
    for t in "${!CFG_HOME[@]}"; do [[ "$dir" != "${CFG_HOME[$t]}" ]] || { REPLY="$t"; return 0; }; done
    case "$dir" in
      reports) REPLY=report ;;
      reviews) REPLY=review ;;
      notes) REPLY=note ;;
      guides) REPLY=guide ;;
    esac
  fi
  return 0
}

# --- Loading ----------------------------------------------------------------------------------

# Every document of the source (after _fmt_load and _fmt_config), into:
#   DOCS (paths relative to the source, sorted), D_TYPE[p] (its type), D_TYPED[p] (1: front
#   matter's), D_FM[p] (1: it has front matter), D_PLACE[p] (the type its place gives), D_DOC[p]
#   (its DOC_* index; "" none), D_TITLE D_DESC D_DATE D_STATUS D_UNIT (written, else its item's or
#   unit's) D_ATT D_ATTKIND (what it is attached to) D_ITEMS D_DECISIONS D_SUPERSEDES D_SUPBY
#   (written) D_MAKERS D_TAGS (space-separated) D_GEN (generated's actor) D_GENAT D_VERIFIED
#   (verified's last at) D_H1 (its first # heading)
#   DOC_UNTYPED: the .md files of the source that are no document (no type)
#   DOC_ALL: every .md file read (relative), for the links
_doc_load() {
  local f rel i v base
  local -a files=() cand=()
  DOCS=() DOC_UNTYPED=() DOC_ALL=()
  declare -gA D_TYPE=() D_TYPED=() D_FM=() D_PLACE=() D_DOC=() D_TITLE=() D_DESC=() D_DATE=() D_STATUS=()
  declare -gA D_UNIT=() D_ATT=() D_ATTKIND=() D_ITEMS=() D_DECISIONS=() D_SUPERSEDES=() D_SUPBY=() D_MAKERS=()
  declare -gA D_TAGS=() D_GEN=() D_GENAT=() D_VERIFIED=() D_H1=() D_HEAD=()
  declare -gA _DC_PLACE=() _DC_ATT=() _DC_ATTKIND=()
  _doc_homes
  while IFS= read -r -d '' f; do
    rel="${f#"$FMT_SRC"/}"
    DOC_ALL+=("$rel")
    _doc_place "$rel" || continue
    _DC_PLACE[$rel]="$REPLY" _DC_ATT[$rel]="$DC_ATT" _DC_ATTKIND[$rel]="$DC_ATTKIND"
    cand+=("$rel") files+=("$f")
  done < <(find "$FMT_SRC" \( -name '.*' -o -name node_modules \) -prune -o -type f -name '*.md' -print0 2>/dev/null | LC_ALL=C sort -z)
  [[ ${#cand[@]} -gt 0 ]] || return 0
  # their front matter, after the units' and items' (whose indexes stay)
  local first="${_READ_LAST:--1}"
  _READ_APPEND=1 _read_docs "${files[@]}"
  local -A idx=()
  for (( i = first + 1; i <= ${_READ_LAST:--1}; i++ )); do
    [[ -n "${DOC_FILES[$i]:-}" ]] || continue
    idx["${DOC_FILES[$i]#"$FMT_SRC"/}"]="$i"
  done
  # their first heading and what their first lines say (dates, MADR's bullets)
  local file h1 hd hs hdate hmk hsup
  local -A H1=() HD=() HS=() HDATE=() HMK=() HSUP=()
  while IFS="$US" read -r file h1 hd hs hdate hmk hsup; do
    rel="${file#"$FMT_SRC"/}"
    H1[$rel]="$h1" HD[$rel]="$hd" HS[$rel]="$hs" HDATE[$rel]="$hdate" HMK[$rel]="$hmk" HSUP[$rel]="$hsup"
  done < <(awk -v US="$US" "$_DOC_AWK_HEAD" "${files[@]}")
  for rel in "${cand[@]}"; do
    i="${idx[$rel]:-}"
    local type="" typed=""
    if [[ -n "$i" ]]; then _val "$i" type; type="$REPLY"; [[ -z "$type" ]] || typed=1; fi
    [[ -n "$type" ]] || type="${_DC_PLACE[$rel]}"
    if [[ -z "$type" ]]; then DOC_UNTYPED+=("$rel"); continue; fi
    DOCS+=("$rel")
    D_TYPE[$rel]="$type" D_TYPED[$rel]="$typed" D_DOC[$rel]="$i" D_PLACE[$rel]="${_DC_PLACE[$rel]}"
    D_FM[$rel]=""; [[ -z "$i" ]] || D_FM[$rel]=1
    D_ATT[$rel]="${_DC_ATT[$rel]}" D_ATTKIND[$rel]="${_DC_ATTKIND[$rel]}"
    D_H1[$rel]="${H1[$rel]:-}"
    D_HEAD[$rel]="${HDATE[$rel]:-}$US${HS[$rel]:-}$US${HD[$rel]:-}$US${HMK[$rel]:-}$US${HSUP[$rel]:-}"
    local title="" desc="" date="" status="" unit=""
    if [[ -n "$i" ]]; then
      _val "$i" title; title="${REPLY//$'\n'/ }"
      _val "$i" description; desc="${REPLY//$'\n'/ }"
      _val "$i" date; date="$REPLY"
      _val "$i" status; status="$REPLY"
      _val "$i" unit; unit="$REPLY"
      v="${DOC_VAL["$i$US"items]:-}"; v="${v//\"/}"; D_ITEMS[$rel]="${v//$RS/ }"
      v="${DOC_VAL["$i$US"decisions]:-}"; v="${v//\"/}"; D_DECISIONS[$rel]="${v//$RS/ }"
      v="${DOC_VAL["$i$US"supersedes]:-}"; v="${v//\"/}"; D_SUPERSEDES[$rel]="${v//$RS/ }"
      v="${DOC_VAL["$i$US"superseded_by]:-}"; v="${v//\"/}"; D_SUPBY[$rel]="${v//$RS/ }"
      v="${DOC_VAL["$i$US"decision-makers]:-}"; v="${v//\"/}"; D_MAKERS[$rel]="${v//$RS/, }"
      v="${DOC_VAL["$i$US"tags]:-}"; v="${v//\"/}"; D_TAGS[$rel]="${v//$RS/ }"
      v="${DOC_VAL["$i$US"generated]:-}"
      [[ ! "$v" =~ by:[[:space:]]*\"?([^,\"}]+) ]] || D_GEN[$rel]="${BASH_REMATCH[1]% }"
      [[ ! "$v" =~ at:[[:space:]]*\"?([^,\"}]+) ]] || D_GENAT[$rel]="${BASH_REMATCH[1]% }"
      v="${DOC_VAL["$i$US"verified]:-}"
      [[ ! "$v" =~ at:[[:space:]]*\"?([^,\"}]+)[^$RS]*$ ]] || D_VERIFIED[$rel]="${BASH_REMATCH[1]% }"
    fi
    [[ -n "$title" ]] || title="${H1[$rel]:-}"
    if [[ -z "$title" ]]; then base="${rel##*/}"; title="${base%.md}"; fi
    # an attachment's unit is its item's or its unit's
    if [[ -z "$unit" ]]; then
      case "${D_ATTKIND[$rel]}" in
        item) unit="${I_UNIT[${D_ATT[$rel]}]:-}" ;;
        unit) unit="${D_ATT[$rel]}" ;;
      esac
    fi
    # an ADR not yet given front matter: its MADR or Nygard bullets
    if [[ "$type" == adr ]]; then
      [[ -n "$date" ]] || date="${HD[$rel]:-}"
      [[ -n "$status" ]] || { status="${HS[$rel],,}"; status="${status%%[ .,;(]*}"; }
    fi
    D_TITLE[$rel]="$title" D_DESC[$rel]="$desc" D_DATE[$rel]="$date" D_STATUS[$rel]="$status" D_UNIT[$rel]="$unit"
    : "${D_ITEMS[$rel]:=}" "${D_DECISIONS[$rel]:=}" "${D_SUPERSEDES[$rel]:=}" "${D_SUPBY[$rel]:=}" "${D_MAKERS[$rel]:=}" "${D_TAGS[$rel]:=}"
    : "${D_GEN[$rel]:=}" "${D_GENAT[$rel]:=}" "${D_VERIFIED[$rel]:=}"
  done
}

# Per file: <file> US <its first # heading> US <the date a **Date:** or Date: line gives> US <the
# status a **Status:** line gives> US <a date in the heading or the first lines below it> US
# <**Deciders:** or **Authors:**> US <**Supersedes:**>. Front matter and fenced code are not read;
# the first 40 lines of the body at most
# shellcheck disable=SC2016
_DOC_AWK_HEAD='
function flush() { if (f != "") print f US h1 US d US s US g US mk US sup }
function bullet(line, name,   v) {
  v = line; sub(/^[ \t]*([-*+][ \t]+)?/, "", v)
  if (tolower(v) !~ "^(\\*\\*)?" name "(\\*\\*)?:") return ""
  sub(/^[^:]*:[ \t]*(\*\*[ \t]*)?/, "", v); gsub(/\*\*/, "", v); sub(/[ \t]+$/, "", v)
  return v
}
function adate(t) { if (match(t, /[0-9][0-9][0-9][0-9]-[01][0-9]-[0-3][0-9]/)) return substr(t, RSTART, RLENGTH); return "" }
FNR == 1 { flush(); f = FILENAME; h1 = d = s = g = mk = sup = ""; n = 0; fence = 0; after = 0
           fm = ($0 ~ /^---[ \t]*$/); if (fm) next }
fm { if ($0 ~ /^(---|\.\.\.)[ \t]*$/) fm = 0; next }
{ sub(/\r$/, "") }
/^[ \t]*(```|~~~)/ { fence = !fence; next }
fence { next }
n >= 40 { next }
{ n++ }
h1 == "" && /^# / { h1 = $0; sub(/^#[ \t]+/, "", h1); sub(/[ \t]+#*$/, "", h1); gsub(US, " ", h1); if (g == "") g = adate(h1); after = 0; next }
{
  v = bullet($0, "date"); if (v != "" && d == "") d = adate(v)
  v = bullet($0, "status"); if (v != "" && s == "") s = v
  v = bullet($0, "deciders"); if (v == "") v = bullet($0, "decision-makers"); if (v == "") v = bullet($0, "authors")
  if (v != "" && mk == "") mk = v
  v = bullet($0, "supersedes"); if (v != "" && sup == "") sup = v
  if (g == "" && after < 6 && $0 !~ /^[ \t]*$/) { g = adate($0); after++ }
  gsub(US, " ", d); gsub(US, " ", s); gsub(US, " ", mk); gsub(US, " ", sup)
}
END { flush() }
'

# --- What is derived --------------------------------------------------------------------------

# Every relative link between the source's files, and what each document's relations give back:
#   LINKS_TO[p] LINKED_FROM[p] (paths, space-separated; .md files of the source only)
#   D_SUPBYD[p] (its successors: the documents whose supersedes names it, and its own superseded_by)
#   JUSTIFIES[ref] (the standards and guides whose decisions name it: an ADR's path, or a unit's
#   decision as units/<unit>.md#d<n>)
#   D_UPDATED[p] (its last commit's date, from git)
#   DOCS_OF[<unit or item id>] (the documents of a unit or an item: those naming it in unit or
#   items, its attachments, and a unit's items' attachments)
_doc_relations() {
  local from to p a r
  declare -gA LINKS_TO=() LINKED_FROM=() D_SUPBYD=() JUSTIFIES=() D_UPDATED=() DOCS_OF=()
  local -A seen=()
  if [[ ${#DOC_ALL[@]} -gt 0 ]]; then
    while IFS=$'\t' read -r from to; do
      [[ -n "$to" && "$to" != "$from" && -f "$FMT_SRC/$to" && "$to" == *.md ]] || continue
      [[ -z "${seen[$from$US$to]:-}" ]] || continue
      seen[$from$US$to]=1
      LINKS_TO[$from]+="${LINKS_TO[$from]:+ }$to"
      LINKED_FROM[$to]+="${LINKED_FROM[$to]:+ }$from"
    done < <(cd "$FMT_SRC" && awk "$_DOC_AWK_LINKS" "${DOC_ALL[@]}")
  fi
  for p in ${DOCS[@]+"${DOCS[@]}"}; do
    for a in ${D_SUPBY[$p]}; do _doc_add D_SUPBYD "$p" "$a"; done
    for a in ${D_SUPERSEDES[$p]}; do _doc_add D_SUPBYD "${a#./}" "$p"; done
    for r in ${D_DECISIONS[$p]}; do _doc_ref_norm "$r"; _doc_add JUSTIFIES "$REPLY" "$p"; done
    [[ -z "${D_UNIT[$p]}" ]] || _doc_add DOCS_OF "${D_UNIT[$p]}" "$p"
    [[ -z "${D_ATT[$p]}" ]] || _doc_add DOCS_OF "${D_ATT[$p]}" "$p"
    for a in ${D_ITEMS[$p]}; do
      [[ -z "${AKA[$a]:-}" ]] || a="${AKA[$a]}"
      _doc_add DOCS_OF "$a" "$p"
    done
  done
  # the last commit of each, from one git log
  if git -C "$FMT_SRC" rev-parse --git-dir >/dev/null 2>&1; then
    local line d=""
    while IFS= read -r line; do
      if [[ "$line" == @@* ]]; then d="${line#@@}"; continue; fi
      [[ -n "$line" && -z "${D_UPDATED[$line]:-}" ]] || continue
      D_UPDATED[$line]="$d"
    done < <(git -C "$FMT_SRC" log --format='@@%cs' --name-only --no-renames -- . 2>/dev/null)
  fi
}

# <array> <key> <word>: the word added to the array's value at key, once
_doc_add() {
  local -n _arr="$1"
  [[ " ${_arr[$2]:-} " == *" $3 "* ]] || _arr[$2]+="${_arr[$2]:+ }$3"
}

# A reference to a decision as its key into REPLY: a path as written (./ off), an anchor lowercase
# (units/chorus.md#D20 is units/chorus.md#d20)
_doc_ref_norm() {
  local r="${1#./}"
  if [[ "$r" == *#* ]]; then REPLY="${r%%#*}#${r#*#}"; REPLY="${REPLY,,}"; REPLY="${r%%#*}#${REPLY#*#}"; else REPLY="$r"; fi
}

# The links of the files named (relative to the source; run in it): <from> TAB <to>, to made
# relative to the source. A Markdown link's relative target (an #anchor dropped), and a backticked
# path that starts items/ or units/ (from the source's root). Front matter and fenced code are not
# read
# shellcheck disable=SC2016
_DOC_AWK_LINKS='
function norm(base, t,   n, parts, out, i, k) {
  if (base != "") t = base "/" t
  n = split(t, parts, "/"); k = 0
  for (i = 1; i <= n; i++) {
    if (parts[i] == "" || parts[i] == ".") continue
    if (parts[i] == "..") { if (k > 0) k--; else return ""; continue }
    out[++k] = parts[i]
  }
  t = ""
  for (i = 1; i <= k; i++) t = t (i > 1 ? "/" : "") out[i]
  return t
}
FNR == 1 { dir = FILENAME; if (dir ~ /\//) sub(/\/[^\/]*$/, "", dir); else dir = ""
           fm = ($0 ~ /^---[ \t]*$/); fence = 0; if (fm) next }
fm { if ($0 ~ /^(---|\.\.\.)[ \t]*$/) fm = 0; next }
/^[ \t]*(```|~~~)/ { fence = !fence; next }
fence { next }
{
  t = $0
  while (match(t, /\]\([^) \t]+\)/)) {
    target = substr(t, RSTART + 2, RLENGTH - 3); t = substr(t, RSTART + RLENGTH)
    if (target ~ /^[a-zA-Z][a-zA-Z0-9+.-]*:/ || target ~ /^#/ || target ~ /^\//) continue
    sub(/^</, "", target); sub(/>$/, "", target); sub(/#.*$/, "", target)
    if (target == "") continue
    r = norm(dir, target); if (r != "") print FILENAME "\t" r
  }
  t = $0
  while (match(t, /`(items|units)\/[A-Za-z0-9_.\/-]+(#[A-Za-z0-9_-]+)?`/)) {
    target = substr(t, RSTART + 1, RLENGTH - 2); t = substr(t, RSTART + RLENGTH)
    sub(/#.*$/, "", target)
    print FILENAME "\t" target
  }
}
'

# --- Decisions --------------------------------------------------------------------------------

# Every decision: each ADR (a document of type adr) and each unit's ### D<n>. heading (FORMAT.md
# 3), newest first (then by name), into DECS (refs) and per ref: DEC_KIND (adr, unit) DEC_DATE
# DEC_STATUS (an ADR's; a unit's: superseded when a later one supersedes it, else accepted)
# DEC_UNIT DEC_TITLE DEC_PATH (the file, relative) DEC_BY DEC_SUP DEC_SUPBY DEC_ID (ADR's file
# stem, or D<n>) DEC_LINE. A unit's ref is units/<unit>.md#d<n>
_doc_decisions() {
  local p rel n title date by sup ln u key
  local -a rows=() files=()
  DECS=()
  declare -gA DEC_KIND=() DEC_DATE=() DEC_STATUS=() DEC_UNIT=() DEC_TITLE=() DEC_PATH=() DEC_BY=() DEC_SUP=() DEC_SUPBY=() DEC_ID=() DEC_LINE=()
  for p in ${DOCS[@]+"${DOCS[@]}"}; do
    [[ "${D_TYPE[$p]}" == adr ]] || continue
    DEC_KIND[$p]=adr DEC_DATE[$p]="${D_DATE[$p]}" DEC_STATUS[$p]="${D_STATUS[$p]}" DEC_UNIT[$p]="${D_UNIT[$p]}"
    DEC_TITLE[$p]="${D_TITLE[$p]}" DEC_PATH[$p]="$p" DEC_BY[$p]="${D_MAKERS[$p]}" DEC_SUP[$p]="${D_SUPERSEDES[$p]}"
    DEC_SUPBY[$p]="${D_SUPBYD[$p]:-}" DEC_LINE[$p]=1
    key="${p##*/}"; DEC_ID[$p]="${key%.md}"
    rows+=("${DEC_DATE[$p]:-0000-00-00}$US$p")
  done
  for u in "${UNITS[@]}"; do files+=("$FMT_SRC/${U_FILE[$u]}"); done
  if [[ ${#files[@]} -gt 0 ]]; then
    while IFS="$US" read -r rel ln n title date by sup; do
      rel="${rel#"$FMT_SRC"/}"
      u="${rel#units/}"; u="${u%.md}"
      key="$rel#d$n"
      DEC_KIND[$key]=unit DEC_DATE[$key]="$date" DEC_UNIT[$key]="$u" DEC_TITLE[$key]="$title" DEC_PATH[$key]="$rel"
      DEC_BY[$key]="$by" DEC_SUP[$key]="${sup:+$rel#d$sup}" DEC_SUPBY[$key]="" DEC_ID[$key]="D$n" DEC_LINE[$key]="$ln"
      DEC_STATUS[$key]=accepted
      rows+=("${date:-0000-00-00}$US$key")
    done < <(awk -v US="$US" "$_DOC_AWK_DECISIONS" "${files[@]}")
  fi
  # a unit's decision superseded by a later one
  for key in "${!DEC_KIND[@]}"; do
    [[ "${DEC_KIND[$key]}" == unit && -n "${DEC_SUP[$key]}" ]] || continue
    sup="${DEC_SUP[$key]}"
    [[ -n "${DEC_KIND[$sup]:-}" ]] || continue
    DEC_STATUS[$sup]=superseded
    DEC_SUPBY[$sup]+="${DEC_SUPBY[$sup]:+ }$key"
  done
  [[ ${#rows[@]} -gt 0 ]] || return 0
  mapfile -t DECS < <(printf '%s\n' "${rows[@]}" | LC_ALL=C sort -t"$US" -k1,1r -k2,2V | awk -F"$US" '{ print $2 }')
}

# A unit's decisions: <file> US <line> US <n> US <title> US <date> US <by> US <supersedes m>, from
# "### D<n>. <title>" and the first line under it, "*Decided YYYY-MM-DD by <actor>[ with
# <actor>][; supersedes D<m>].*". Fenced code is not read
# shellcheck disable=SC2016
_DOC_AWK_DECISIONS='
function flush() {
  if (n == "") return
  print file US ln US n US title US date US by US sup
  n = ""
}
FNR == 1 { flush(); fence = 0; want = 0; indec = 0 }
/^[ \t]*(```|~~~)/ { fence = !fence; next }
fence { next }
{ sub(/\r$/, "") }
/^### D[0-9]+\. / {
  flush()
  n = $0; sub(/^### D/, "", n); title = n; sub(/\..*$/, "", n)
  sub(/^[0-9]+\.[ \t]+/, "", title); gsub(US, " ", title)
  file = FILENAME; ln = FNR; date = by = sup = ""; want = 1; next
}
want && /^[ \t]*$/ { next }
# a decision numbered in a list before format 2 (FORMAT.md 3: they stay as they are), under a
# "## Decisions" heading: "<n>. **<title>** ...", dated by a date in the heading
indec && !want && /^[0-9]+\. \*\*[^*]+\*\*/ {
  flush()
  n = $0; sub(/\..*$/, "", n)
  title = $0; sub(/^[0-9]+\. \*\*/, "", title); sub(/\*\*.*$/, "", title); sub(/[.:][ \t]*$/, "", title); gsub(US, " ", title)
  file = FILENAME; ln = FNR; date = decdate; by = sup = ""
  if (match($0, /supersedes (decision |D)?[0-9]+/)) { sup = substr($0, RSTART, RLENGTH); sub(/^[^0-9]*/, "", sup) }
  flush(); next
}
want {
  want = 0
  if ($0 ~ /Decided/) {
    if (match($0, /[0-9][0-9][0-9][0-9]-[01][0-9]-[0-3][0-9]/)) date = substr($0, RSTART, RLENGTH)
    if (match($0, / by [^;.*]+/)) { by = substr($0, RSTART + 4, RLENGTH - 4); sub(/[ \t]+$/, "", by) }
    if (match($0, /supersedes D[0-9]+/)) sup = substr($0, RSTART + 12, RLENGTH - 12)
  }
  flush()
}
/^#{1,2} / { flush(); indec = ($0 ~ /^## Decisions/); decdate = ""
             if (indec && match($0, /[0-9][0-9][0-9][0-9]-[01][0-9]-[0-3][0-9]/)) decdate = substr($0, RSTART, RLENGTH) }
END { flush() }
'

# --- Reading one document's place -------------------------------------------------------------

# <ref> as a document of the source into REPLY (its path relative to the source); 1 when it is
# none. A path relative to the source, to the current directory, or absolute
_doc_find() {
  local ref="$1" p
  REPLY=""
  [[ ${#DOCS[@]} -gt 0 ]] || return 1
  for p in "${ref#./}" "$(cd -P "$(dirname -- "$ref")" 2>/dev/null && pwd -P)/${ref##*/}"; do
    p="${p#"$FMT_SRC"/}"
    if [[ -n "${D_TYPE[$p]:-}" ]]; then REPLY="$p"; return 0; fi
  done
  return 1
}

# How many documents there are into REPLY, records (logs, transcripts) left out
_doc_count() {
  local p n=0
  for p in ${DOCS[@]+"${DOCS[@]}"}; do case "${D_TYPE[$p]}" in log|transcript) ;; *) n=$(( n + 1 )) ;; esac; done
  REPLY=$n
}

# Whether ADR <path> is frozen (accepted: its body is not edited, FORMAT.md 2.9.4)
_doc_frozen() { [[ "${D_TYPE[$1]}" == adr && "${D_STATUS[$1]}" == accepted ]]; }

# --- The 2.1 rules ----------------------------------------------------------------------------

# The project's types and status words: CFG_TYPES (space-separated), CFG_STATUS[type]
# The status words of <type> into REPLY ("" none checked)
_doc_status_words() {
  local t="$1"
  REPLY=""
  if [[ -n "${CFG_STATUS[$t]:-}" ]]; then REPLY="${CFG_STATUS[$t]}"; return 0; fi
  case "$t" in
    adr) REPLY="$FMT_ADR_STATUS" ;;
    standard|guide|note|roadmap|deliverable) REPLY="$FMT_DOC_STATUS" ;;
  esac
}

# Whether <ref> (a path, with an #anchor maybe) names something of the source: a file; a unit's
# decision (units/<unit>.md#d<n>) that exists
_doc_ref_ok() {
  local r="${1#./}" path anchor
  path="${r%%#*}"
  [[ -f "$FMT_SRC/$path" ]] || return 1
  [[ "$r" == *#* ]] || return 0
  anchor="${r#*#}"
  if [[ "$path" == units/*.md && "${anchor,,}" =~ ^d([0-9]+)$ ]]; then
    grep -q "^### D${BASH_REMATCH[1]}\. " "$FMT_SRC/$path"
    return
  fi
  return 0
}

# FORMAT.md 2.9's rules over the documents, into LINT (after _doc_load, _doc_relations)
_doc_lint() {
  local p t i key a typed place known rel
  local -a keys=()
  known="$FMT_DOC_TYPES ${CFG_TYPES:-}"
  local -A named_sup=()
  for p in ${DOCS[@]+"${DOCS[@]}"}; do
    for a in ${D_SUPERSEDES[$p]}; do named_sup[${a#./}]=1; done
  done
  for p in ${DOCS[@]+"${DOCS[@]}"}; do
    t="${D_TYPE[$p]}" typed="${D_TYPED[$p]}" place="${D_PLACE[$p]}" i="${D_DOC[$p]}"
    # a log or a transcript is a record: no front matter needed, and its own when it has some
    [[ "$t" != log && "$t" != transcript ]] || continue
    # [lint: doc-type]
    if [[ -n "$typed" ]]; then
      _fmt_in "$t" "$known" || _lint "$p" 1 doc-type warning "type: $t is none of chorus's ($FMT_DOC_TYPES) nor the project's (docs.types)"
      if [[ "$place" == adr && "$t" != adr ]]; then _lint "$p" 1 doc-type error "type: $t in $DOC_ADR_DIR/: it holds ADRs only (type: adr)"
      elif [[ "$place" == standard && "$t" != standard ]]; then _lint "$p" 1 doc-type error "type: $t in $DOC_STD_DIR/: it holds standards only (type: standard)"
      elif [[ -n "${D_ATTKIND[$p]}" && -n "$place" && "$place" != "$t" ]]; then
        _lint "$p" 1 doc-type warning "type: $t, and its part name says $place"
      fi
      [[ "$t" != adr || "$place" == adr ]] || _lint "$p" 1 doc-type error "type: adr outside $DOC_ADR_DIR/: an ADR lives there"
      [[ "$t" != standard || "$place" == standard ]] || _lint "$p" 1 doc-type error "type: standard outside $DOC_STD_DIR/: a standard lives there"
    fi
    # [lint: untyped]
    if [[ -z "${D_FM[$p]}" && -z "${D_ATTKIND[$p]}" ]]; then
      case "$place" in
        note|adr|standard|guide|report)
          _lint "$p" 1 untyped warning "no front matter: a document in ${p%/*}/ opens with its type (chorus migrate --to 2.1)" ;;
      esac
    fi
    # [lint: doc-required]
    if _fmt_in "$t" "$FMT_DOC_DATED" && [[ -z "${D_DATE[$p]}" ]] && { [[ -n "${D_FM[$p]}" ]] || [[ -z "${D_ATTKIND[$p]}" ]]; }; then
      _lint "$p" 1 doc-required warning "no date: a $t says when it was ${t/adr/decided}${t:+ }written"
    fi
    if [[ -z "${D_ATTKIND[$p]}" && -z "$(_doc_title_written "$p")" && -z "${D_H1[$p]}" ]]; then
      _lint "$p" 1 doc-required warning "no title and no # heading"
    fi
    [[ -n "$i" ]] || continue
    # [lint: enum] status by type
    _doc_status_words "$t"
    if [[ -n "${D_STATUS[$p]}" ]]; then
      if _fmt_in "$t" "$FMT_DOC_SNAPSHOTS" && [[ -z "${CFG_STATUS[$t]:-}" ]]; then
        _lint "$p" 1 enum warning "status: a $t has none (its item's state is its lifecycle)"
      elif [[ -n "$REPLY" ]] && ! _fmt_in "${D_STATUS[$p]}" "$REPLY"; then
        _lint "$p" 1 enum error "status: ${D_STATUS[$p]} is not one of $REPLY"
      fi
    fi
    # [lint: ref]
    [[ -z "${DOC_VAL["$i$US"unit]:-}" || -n "${U_FILE[${D_UNIT[$p]}]:-}" ]] || _lint "$p" 1 ref error "unit: ${D_UNIT[$p]} is no unit (units/${D_UNIT[$p]}.md)"
    for a in ${D_ITEMS[$p]}; do
      [[ -n "${I_FILE[$a]:-}" || -n "${AKA[$a]:-}" ]] || _lint "$p" 1 ref error "items: $a is no item"
    done
    for a in ${D_DECISIONS[$p]}; do _doc_ref_ok "$a" || _lint "$p" 1 ref error "decisions: $a is no ADR or unit decision of the source"; done
    for a in ${D_SUPERSEDES[$p]}; do _doc_ref_ok "$a" || _lint "$p" 1 ref error "supersedes: $a is no document of the source"; done
    for a in ${D_SUPBY[$p]}; do _doc_ref_ok "$a" || _lint "$p" 1 ref error "superseded_by: $a is no document of the source"; done
    # [lint: superseded]
    if [[ "$t" == adr && "${D_STATUS[$p]}" == superseded && -z "${named_sup[$p]:-}" ]]; then
      _lint "$p" 1 superseded warning "status: superseded, and no document's supersedes names it"
    fi
    if [[ "$t" == standard && -n "${named_sup[$p]:-}" && "${D_STATUS[$p]}" != deprecated ]]; then
      _lint "$p" 1 superseded warning "superseded by ${D_SUPBYD[$p]:-another}: a superseded standard is deprecated"
    fi
    # [lint: field]
    IFS="$US" read -ra keys <<< "${DOC_KEYS[$i]:-}" || true
    for key in "${keys[@]}"; do
      [[ "$key" != x-* ]] || continue
      _fmt_in "$key" "$FMT_DOC_FIELDS" || _lint "$p" 1 field warning "unknown field: $key"
    done
  done
  # [lint: untyped], a file in a home with no type at all
  for p in ${DOC_UNTYPED[@]+"${DOC_UNTYPED[@]}"}; do
    rel="${p%/*}"
    [[ "$p" == */* ]] || continue
    case "$rel" in notes|guides|reports|"$DOC_ADR_DIR"|"$DOC_STD_DIR")
      case "${p##*/}" in README.md|readme.md|index.md) continue ;; esac
      _lint "$p" 1 untyped warning "no type: a document here opens with front matter and its type" ;;
    esac
  done
  _doc_lint_frozen
}

# A document's title as written (front matter) on stdout
_doc_title_written() {
  local i="${D_DOC[$1]}"
  [[ -n "$i" ]] || return 0
  _val "$i" title; printf '%s' "$REPLY"
}

# [lint: frozen]: an accepted ADR whose body changed since it was accepted (its front matter's
# status, or a **Status:** Accepted line). The rule is 2.1's: what changed before the source declared
# 2.1 (the commit that wrote "chorus-format: 2.1" in its README; not committed yet: HEAD) is history,
# so the body compared with is the ADR's at that commit when it was accepted then, else at its first
# commit after it that accepts it
_doc_lint_frozen() {
  local p sha c base="" body now
  local -a cands=()
  git -C "$FMT_SRC" rev-parse --git-dir >/dev/null 2>&1 || return 0
  base=$(git -C "$FMT_SRC" log --reverse --format=%H -S'chorus-format: 2.1' -- README.md 2>/dev/null | awk 'NR == 1')
  [[ -n "$base" ]] || base=$(git -C "$FMT_SRC" rev-parse -q --verify HEAD 2>/dev/null) || return 0
  for p in ${DOCS[@]+"${DOCS[@]}"}; do
    _doc_frozen "$p" || continue
    mapfile -t cands < <(printf '%s\n' "$base"; git -C "$FMT_SRC" log --reverse --format=%H "$base..HEAD" -- "$p" 2>/dev/null)
    sha=""
    for c in "${cands[@]}"; do
      [[ -n "$c" ]] || continue
      body=$(git -C "$FMT_SRC" show "$c:$p" 2>/dev/null) || continue
      if awk 'NR == 1 && /^---[ \t]*$/ { fm = 1; next } fm && /^(---|\.\.\.)/ { fm = 0; next }
              fm && /^status:[ \t]*"?accepted/ { ok = 1 } !fm && tolower($0) ~ /^[ \t]*(- )?\*\*status:\*\*[ \t]*accepted/ { ok = 1 }
              END { exit !ok }' <<< "$body"; then
        sha="$c"; break
      fi
    done
    [[ -n "$sha" ]] || continue
    body=$(git -C "$FMT_SRC" show "$sha:$p" 2>/dev/null | _doc_body_text)
    now=$(_doc_body_text < "$FMT_SRC/$p")
    [[ "$body" == "$now" ]] ||
      _lint "$p" 1 frozen warning "an accepted ADR's body changed since it was accepted ($(git -C "$FMT_SRC" log -1 --format=%h "$sha")): a correction is a new ADR that supersedes it"
  done
}

# A document's body on stdin, its front matter and blank lines at either end left out, on stdout;
# the lines MADR or Nygard keep in the body for its front matter's fields (Status, Date, Deciders,
# Authors, Supersedes) left out too, so a status changed there is not an edit of its body
_doc_body_text() {
  awk 'NR == 1 && /^---[ \t]*$/ { fm = 1; next } fm && /^(---|\.\.\.)[ \t]*$/ { fm = 0; next } fm { next }
       tolower($0) ~ /^[ \t]*(- )?(\*\*)?(status|date|deciders|decision-makers|authors|supersedes|superseded by)(\*\*)?:/ { next }
       { print }' | awk 'NF { s = 1 } s' | sed -e :a -e '/^[[:space:]]*$/{$d;N;ba' -e '}'
}

# --- Commands ---------------------------------------------------------------------------------

# The documents' reading, once: the source's units and items, its chorus.yml, the documents, what
# is derived
_doc_ready() {
  [[ -z "${_DOC_READY:-}" ]] || return 0
  _fmt_config
  _doc_load
  _doc_relations
  _DOC_READY=1
}

# chorus docs [dir]: the documents, PATH TYPE DATE STATUS UNIT TITLE; --json every key. Logs and
# transcripts (records, by the hundred) only when --type names them, or with --all
_fmt_cmd_docs() {
  local p rows=() all="${CLI_OPT[all]:-false}" want="${CLI_FILTER[type]:-}"
  _fmt_source "${1:-}"
  _fmt_require_v2
  _fmt_load
  _doc_ready
  for p in ${DOCS[@]+"${DOCS[@]}"}; do
    case "${D_TYPE[$p]}" in
      log|transcript) [[ "$all" == true || "$want" == *"${D_TYPE[$p]}"* ]] || continue ;;
    esac
    rows+=("$(_doc_row "$p")")
  done
  if [[ ${#rows[@]} -gt 0 ]]; then printf '%s\n' "${rows[@]}" | anfs_table; else anfs_table < /dev/null; fi
}

# One document's row (the docs command's --table)
_doc_row() {
  local p="$1" just="${JUSTIFIES[$1]:-}"
  _fmt_url doc "$p"
  anfs_row "$p" "${D_TYPE[$p]}" "${D_DATE[$p]}" "${D_STATUS[$p]}" "${D_UNIT[$p]}" "${D_TITLE[$p]}" \
    "${D_DESC[$p]}" "${D_ITEMS[$p]}" "${D_ATT[$p]}" "${D_ATTKIND[$p]}" "${D_DECISIONS[$p]}" "${D_SUPERSEDES[$p]}" \
    "${D_SUPBYD[$p]:-}" "$just" "${LINKED_FROM[$p]:-}" "${D_UPDATED[$p]:-}" "${D_GEN[$p]}" "${D_VERIFIED[$p]}" \
    "${D_TAGS[$p]}" "$([[ -n "${D_TYPED[$p]}" ]] && echo true || echo false)" "$(_doc_frozen "$p" && echo true || echo false)" \
    "$FMT_SRC/$p" "$REPLY"
}

# chorus decisions [dir]: every ADR and every unit's D<n>, newest first: DATE DECISION STATUS UNIT
# TITLE; --json adds ref, kind, path, line, by, supersedes, superseded_by, justifies
_fmt_cmd_decisions() {
  local k rows=() just
  _fmt_source "${1:-}"
  _fmt_require_v2
  _fmt_load
  _doc_ready
  _doc_decisions
  for k in ${DECS[@]+"${DECS[@]}"}; do
    just="${JUSTIFIES[$k]:-}"
    rows+=("$(anfs_row "${DEC_DATE[$k]}" "${DEC_ID[$k]}" "${DEC_STATUS[$k]}" "${DEC_UNIT[$k]}" "${DEC_TITLE[$k]}" \
      "$k" "${DEC_KIND[$k]}" "${DEC_PATH[$k]}" "${DEC_LINE[$k]}" "${DEC_BY[$k]}" "${DEC_SUP[$k]}" "${DEC_SUPBY[$k]}" "$just")")
  done
  if [[ ${#rows[@]} -gt 0 ]]; then printf '%s\n' "${rows[@]}" | anfs_table; else anfs_table < /dev/null; fi
}

# The documents of a unit or an item, as show's documents entries (path, type, date, status, title,
# description, relation: attached, names it, of its items)
_doc_show_documents() {
  local id="$1" kind="$2" p rel
  local -a ps=()
  _doc_ready
  for p in ${DOCS_OF[$id]:-}; do ps+=("$p"); done
  # a unit's: also its items' attachments and the documents naming them
  if [[ "$kind" == unit ]]; then
    local it
    for it in "${ITEMS[@]}"; do
      [[ "${I_UNIT[$it]}" == "$id" ]] || continue
      for p in ${DOCS_OF[$it]:-}; do [[ " ${ps[*]} " == *" $p "* ]] || ps+=("$p"); done
    done
  fi
  for p in ${ps[@]+"${ps[@]}"}; do
    case "${D_TYPE[$p]}" in log|transcript) continue ;; esac
    if [[ "${D_ATT[$p]}" == "$id" ]]; then rel=attached
    elif [[ " ${D_ITEMS[$p]} " == *" $id "* ]]; then rel=names
    elif [[ "$kind" == unit && "${D_ATTKIND[$p]}" == item ]]; then rel=item
    elif [[ "${D_UNIT[$p]}" == "$id" ]]; then rel=unit
    else rel=item
    fi
    anfs_entry --text "${D_TYPE[$p]}: ${D_TITLE[$p]}" documents "$p" "${D_DATE[$p]:-${D_UPDATED[$p]:-}}" \
      "type=${D_TYPE[$p]}" "date=${D_DATE[$p]}" "status=${D_STATUS[$p]}" "title=${D_TITLE[$p]}" \
      "description=${D_DESC[$p]}" "relation=$rel" "attached_to=${D_ATT[$p]}"
  done
}

# chorus show <path>: one document, its fields and both directions of every relation
_doc_show() {
  local p="$1" url="${2:-}" i a
  local -a items=()
  anfs_field id "$p"
  anfs_field kind document
  anfs_field path "$FMT_SRC/$p"
  anfs_field url "$url"
  anfs_field type "${D_TYPE[$p]}" "$([[ -n "${D_TYPED[$p]}" ]] || echo "by its place")"
  anfs_field title "${D_TITLE[$p]}"
  anfs_field description "${D_DESC[$p]}"
  anfs_field date "${D_DATE[$p]}"
  anfs_field updated "${D_UPDATED[$p]:-}"
  anfs_field status "${D_STATUS[$p]}" "$(_doc_frozen "$p" && echo "frozen: its body is not edited")"
  anfs_field frozen "$(_doc_frozen "$p" && echo true || echo false)"
  anfs_field unit "${D_UNIT[$p]}"
  anfs_field attached_to "${D_ATT[$p]}" "${D_ATTKIND[$p]}"
  anfs_field generated "${D_GEN[$p]}" "${D_GENAT[$p]}"
  anfs_field verified "${D_VERIFIED[$p]}"
  anfs_field decision_makers "${D_MAKERS[$p]}"
  # shellcheck disable=SC2086 # lists of words
  {
    anfs_items items ${D_ITEMS[$p]}
    anfs_items decisions ${D_DECISIONS[$p]}
    anfs_items justifies ${JUSTIFIES[$p]:-}
    anfs_items supersedes ${D_SUPERSEDES[$p]}
    anfs_items superseded_by ${D_SUPBYD[$p]:-}
    anfs_items linked_from ${LINKED_FROM[$p]:-}
    anfs_items links_to ${LINKS_TO[$p]:-}
    anfs_items tags ${D_TAGS[$p]}
  }
  # what it names and what names it, across stores (FORMAT.md 2.11): a document is a record a
  # {store, id} names (a notice's document, an item's refs:), as an item or a unit is
  _fmt_show_refs "$p" "$FMT_SRC/$p"
  _fmt_body_of "$FMT_SRC/$p"
  anfs_block body "$REPLY"
  anfs_detail
}

# --- chorus new doc, new item --attach --------------------------------------------------------

# The next ADR's file name for <slug> into REPLY: the project's pattern's numbering (docs.adr's
# pattern: 0008-<slug>.md), else <prefix>-NNN-<slug>.md, one past the highest there
_doc_adr_name() {
  local slug="$1" dir="$2" f base n max=0 width=3 pre=""
  _fmt_prefix
  if [[ -n "${CFG_ADR_PATTERN:-}" && "$CFG_ADR_PATTERN" =~ ^((\[0-9\])+) ]]; then
    width=$(( ${#BASH_REMATCH[1]} / 5 ))
  else
    pre="$FMT_PREFIX-"
  fi
  shopt -s nullglob
  for f in "$FMT_SRC/$dir"/*.md; do
    base="${f##*/}"
    if [[ -n "$pre" ]]; then [[ "$base" =~ ^$pre([0-9]+)- ]] || continue
    else [[ "$base" =~ ^([0-9]+)[-_] ]] || continue
    fi
    n=$(( 10#${BASH_REMATCH[1]} ))
    (( n <= max )) || max=$n
  done
  shopt -u nullglob
  printf -v REPLY '%s%0*d-%s.md' "$pre" "$width" $(( max + 1 )) "$slug"
}

# chorus new doc --type adr|standard|guide|note <title...>: the document at its type's home, its
# front matter written (an ADR: the next number, status proposed, and MADR's sections)
_fmt_cmd_new_doc() {
  local title="$*" type="${CLI_OPT[type]:-}" unit="${CLI_OPT[unit]:-}" ids="${CLI_OPT[items]:-}"
  local desc="${CLI_OPT[description]:-}" dir file today body q a name
  [[ -n "${title//[[:space:]]/}" ]] || cli_usage_err "a document needs a title"
  [[ -n "$type" ]] || cli_usage_err "--type: one of $FMT_DOC_NEW"
  _fmt_source "${CLI_OPT[source]:-}"
  _fmt_require_v2
  _fmt_load
  _fmt_config
  _doc_homes
  _fmt_in "$type" "$FMT_DOC_NEW ${CFG_TYPES:-}" || cli_usage_err "--type: one of $FMT_DOC_NEW${CFG_TYPES:+ (or of the project: $CFG_TYPES)}"
  [[ -z "$unit" || -n "${U_FILE[$unit]:-}" ]] || anfs_fail_next 1 "chorus units list" "$unit: no such unit"
  ids="${ids//,/ }"
  for a in $ids; do [[ -n "${I_FILE[$a]:-}" || -n "${AKA[$a]:-}" ]] || anfs_fail_next 1 "chorus list" "--items $a: no such item"; done
  case "$type" in
    adr) dir="$DOC_ADR_DIR" ;;
    standard) dir="$DOC_STD_DIR" ;;
    guide) dir=guides ;;
    note) dir=notes ;;
    *) dir="${CFG_HOME[$type]:-notes}" ;;
  esac
  _fmt_slug "$title"
  if [[ "$type" == adr ]]; then _doc_adr_name "$REPLY" "$dir"; name="$REPLY"; else name="$REPLY.md"; fi
  file="$FMT_SRC/$dir/$name"
  [[ ! -e "$file" ]] || anfs_fail 73 "$(anfs_display "$file") exists"
  _now; printf -v today '%(%Y-%m-%d)T' "$REPLY"
  q="${title//\\/\\\\}"; q="${q//\"/\\\"}"
  body="---"$'\n'"type: $type"$'\n'"title: \"$q\""$'\n'
  if [[ -n "$desc" ]]; then q="${desc//\\/\\\\}"; q="${q//\"/\\\"}"; body+="description: \"$q\""$'\n'; fi
  case "$type" in
    adr) body+="date: $today"$'\n'"status: proposed"$'\n' ;;
    standard|guide) body+="status: draft"$'\n' ;;
  esac
  [[ -z "$unit" ]] || body+="unit: $unit"$'\n'
  [[ -z "$ids" ]] || body+="items: [${ids// /, }]"$'\n'
  if [[ -n "${CHORUS_AGENT:-}" ]]; then
    _now; _rp_iso_now "$REPLY"
    body+="generated: {by: $CHORUS_AGENT, at: \"$REPLY\"}"$'\n'
  fi
  body+="---"$'\n\n'"# $title"$'\n'
  case "$type" in
    adr) body+=$'\n'"## Context and Problem Statement"$'\n\n'"## Considered Options"$'\n\n'"## Decision Outcome"$'\n\n'"### Consequences"$'\n' ;;
    standard) body+=$'\n'"For <who follows it>: <what it rules, in one line>."$'\n' ;;
  esac
  mkdir -p -- "$FMT_SRC/$dir"
  anfs_write_atomic "$file" "$body" || anfs_fail 1 "cannot write $(anfs_display "$file")"
  _fmt_url doc "$dir/$name"
  if anfs_json_on; then anfs_result path "$file" type "$type" url "$REPLY"; return 0; fi
  printf '%s\n' "$(anfs_display "$file")"
  [[ -z "$REPLY" ]] || printf '%s\n' "$REPLY"
  anfs_next "git add -- $(anfs_display "$file") && git commit --only -m \"...\" -- <paths>"
}

# chorus new item --attach research|review|findings <id> [description...]: a typed attachment of
# an item, items/<id>-<slug>.<type>.md, its front matter written (type, date, the description: what
# it concluded)
_fmt_cmd_new_attach() {
  local type="${CLI_OPT[attach]}" ref="${1:-}" id file today body q desc
  shift || true
  desc="$*"
  _fmt_in "$type" "$FMT_ATTACH_TYPES" || cli_usage_err "--attach: one of $FMT_ATTACH_TYPES"
  [[ -n "$ref" ]] || cli_usage_err "--attach $type <id>: the item it is an attachment of"
  _fmt_source "${CLI_OPT[source]:-}"
  _fmt_require_v2
  _fmt_load
  _fmt_find "$ref" && [[ "$FOUND" == item ]] || anfs_fail_next 1 "chorus list" "$ref: no such item"
  id="$REPLY"
  file="${I_FILE[$id]%.md}.$type.md"
  [[ ! -e "$FMT_SRC/$file" ]] || anfs_fail 73 "$(anfs_display "$FMT_SRC/$file") exists: add to it, or write a second one dated (a later review)"
  _now; printf -v today '%(%Y-%m-%d)T' "$REPLY"
  body="---"$'\n'"type: $type"$'\n'"date: $today"$'\n'
  if [[ -n "${desc//[[:space:]]/}" ]]; then q="${desc//\\/\\\\}"; q="${q//\"/\\\"}"; body+="description: \"$q\""$'\n'; fi
  if [[ -n "${CHORUS_AGENT:-}" ]]; then
    _now; _rp_iso_now "$REPLY"
    body+="generated: {by: $CHORUS_AGENT, at: \"$REPLY\"}"$'\n'
  fi
  local word="${type^}"
  [[ "$type" != findings ]] || word="Findings"
  body+="---"$'\n\n'"# $word: ${I_TITLE[$id]}"$'\n\n'"For [$id](${I_FILE[$id]#items/})."$'\n'
  anfs_write_atomic "$FMT_SRC/$file" "$body" || anfs_fail 1 "cannot write $(anfs_display "$FMT_SRC/$file")"
  _fmt_url doc "$file"
  if anfs_json_on; then anfs_result id "$id" path "$FMT_SRC/$file" type "$type" url "$REPLY"; return 0; fi
  printf '%s\n' "$(anfs_display "$FMT_SRC/$file")"
  [[ -z "$REPLY" ]] || printf '%s\n' "$REPLY"
  [[ -n "${desc//[[:space:]]/}" ]] || anfs_note "its description: one sentence, what it concluded (the ui lists it)"
  anfs_next "git add -- $(anfs_display "$FMT_SRC/$file") && git commit --only -m \"...\" -- <paths> (Chorus-Item: $id)"
}
