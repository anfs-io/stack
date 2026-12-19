#!/usr/bin/env bash
# shellcheck disable=SC2034,SC2153 # the globals are chorus's, format.sh's and index.sh's (P_*, FMT_*, IDX_*)
# References across stores (anfs-ivt4w; anfs-ici0c "References across stores"; FORMAT.md 2.11): a
# reference is a store and an id, `{store: <store id>, id: <item id or doc path>}`, as a foreign
# key across databases. Front matter names them in `refs:` (or any key, in that shape); prose names
# an item by its id alone (`lgat-x1y2`), resolved by its prefix through every store on the machine
# (the docs stores wsm's roles give: chorus store list), or qualified (`<store id>:<id>`) when the
# prefix is several stores'; a Markdown link to an item's file is a reference too. Nothing is
# written on the other side: backlinks are computed from the index (index.sh's links table), each
# store's own, ATTACHed. Sourced by format.sh.
#
#   _ref_stores                 REF_PFX[prefix] (the stores with it), REF_BYID[store id or wsm id]
#   _ref_entry <text>           one written reference into RE_Q (its store, "" bare) and RE_T
#   _ref_resolve <q> <t> [home] where it is: RR_I (the store), RR_PATH, RR_TYPE, RR_STATUS, RR_AMBIG
#   _ref_scan <home> <file>...  every reference the files make (front matter and bodies), as records
#   _ref_lint                   [lint: xref] over the source
#   _ref_show <id> <file>       chorus show's refs (out) and backlinks (in)

# What a body's references are, one record a line: <kind>, <file>, <line>, <store>,
# <target>, US-separated. kind B a bare id (its prefix one of PFX's), Q a qualified one (<store
# id>:<id>), L a relative link to what may be an item's file (_ref_scan checks it is one; store "b"
# when it is backticked from the source's root, as lint's link check reads it). Front matter and
# fenced code are skipped
# shellcheck disable=SC2016
_REFS_AWK='
BEGIN { n = split(PFX, a, " "); for (i = 1; i <= n; i++) pfx[a[i]] = 1 }
function idok(t,   p, h) {
  if (t !~ /^[a-z][a-z0-9]*-[0-9a-z]+$/) return 0
  p = t; sub(/-.*$/, "", p); h = t; sub(/^[^-]*-/, "", h)
  return length(p) <= 12 && length(h) >= 4 && length(h) <= 8
}
function out(k, s, t) { printf "%s%s%s%s%s%s%s%s%s\n", k, US, FILENAME, US, FNR, US, s, US, t }
function link(target, b,   base, id) {
  sub(/#.*$/, "", target); sub(/^<|>$/, "", target)
  if (target !~ /\.md$/) return
  base = target; sub(/^.*\//, "", base); sub(/\.md$/, "", base)
  if (base ~ /\./) return
  id = base
  while (id != "" && !idok(id)) { if (id !~ /-[^-]*$/) { id = ""; break } sub(/-[^-]*$/, "", id) }
  if (id != "") out("L", b, target US id)
}
FNR == 1 { fm = ($0 ~ /^---[ \t]*$/); fence = 0; if (fm) next }
fm { if ($0 ~ /^(---|\.\.\.)[ \t]*$/) fm = 0; next }
/^[ \t]*(```|~~~)/ { fence = !fence; next }
fence { next }
{
  line = $0
  t = line
  while (match(t, /\]\([^) \t]+\)/)) {
    target = substr(t, RSTART + 2, RLENGTH - 3); t = substr(t, RSTART + RLENGTH)
    if (target ~ /^[a-zA-Z][a-zA-Z0-9+.-]*:/ || target ~ /^#/ || target ~ /^\//) continue
    link(target, "")
  }
  t = line
  while (match(t, /`items\/[A-Za-z0-9_.\/#-]+`/)) {
    target = substr(t, RSTART + 1, RLENGTH - 2); t = substr(t, RSTART + RLENGTH)
    link(target, "b")
  }
  # ids: a token that is a whole word (not a path, not part of a longer word)
  t = line; off = 0
  while (match(t, /[a-z0-9]+:[a-z][a-z0-9]*-[0-9a-z]+|[a-z][a-z0-9]*-[0-9a-z]+/)) {
    tok = substr(t, RSTART, RLENGTH)
    st = off + RSTART; en = st + RLENGTH
    pre = (st > 1) ? substr(line, st - 1, 1) : ""
    post = substr(line, en, 1); post2 = substr(line, en + 1, 1)
    off = en - 1; t = substr(line, en)
    if (pre ~ /[A-Za-z0-9_\/.:@-]/ || post ~ /[A-Za-z0-9_\/-]/) continue
    if (post == "." && post2 ~ /[A-Za-z0-9]/) continue
    if (tok ~ /:/) {
      q = tok; sub(/:.*$/, "", q); id = tok; sub(/^[^:]*:/, "", id)
      if (idok(id) && length(q) == 10) out("Q", q, id)
      else if (idok(id)) { p = id; sub(/-.*$/, "", p); if (p in pfx) out("B", "", id) }
      continue
    }
    if (!idok(tok)) continue
    p = tok; sub(/-.*$/, "", p)
    if (p in pfx) out("B", "", tok)
  }
}
'

# Every store on the machine by prefix and by id, once: REF_PFX[<prefix>] (their indices, in
# chorus store list's order), REF_BYID[<store id>] and REF_BYID[<wsm repository id>] (its index)
_ref_stores() {
  local i p
  [[ -z "${_REF_STORES_DONE:-}" ]] || return 0
  _projects_load
  declare -gA REF_PFX=() REF_BYID=()
  for i in "${!P_NAME[@]}"; do
    [[ "${P_STATUS[$i]}" == ok ]] || continue
    p="${P_PREFIX[$i]:-${P_NAME[$i]}}"
    REF_PFX[$p]+="${REF_PFX[$p]:+ }$i"
    [[ -z "${P_STORE[$i]}" ]] || REF_BYID[${P_STORE[$i]}]="$i"
    [[ -z "${P_SID[$i]}" ]] || REF_BYID[${P_SID[$i]}]="$i"
  done
  _REF_STORES_DONE=1
}

# The prefixes known here, sorted, one line (the index's links depend on them: meta's prefixes)
_ref_prefixes() {
  _ref_stores
  REPLY=$(printf '%s\n' "${!REF_PFX[@]}" | LC_ALL=C sort | tr '\n' ' ')
  REPLY="${REPLY% }"
}

# A store's label (its prefix, as chorus store list names it) and its key (its id, else its wsm id)
_ref_label() { REPLY="${P_NAME[$1]}"; }
_ref_key() { REPLY="${P_STORE[$1]:-${P_SID[$1]}}"; }

# One written reference into RE_Q (its store as written: a store id, a wsm repository id; "" bare)
# and RE_T (an item id, a unit, a document's path): `{store: S, id: X}`, `S:X` or `X`. 1 when it is
# none of them
_ref_entry() {
  local s="$1" part k v
  local -a parts=()
  RE_Q="" RE_T=""
  s="${s#"${s%%[![:space:]]*}"}" s="${s%"${s##*[![:space:]]}"}"
  [[ -n "$s" ]] || return 1
  if [[ "$s" == \{*\} ]]; then
    s="${s:1:${#s}-2}"
    IFS=, read -ra parts <<< "$s"
    for part in "${parts[@]}"; do
      [[ "$part" == *:* ]] || return 1
      k="${part%%:*}" v="${part#*:}"
      k="${k//[[:space:]]/}"
      v="${v#"${v%%[![:space:]]*}"}" v="${v%"${v##*[![:space:]]}"}"
      v="${v#[\"\']}" v="${v%[\"\']}"
      case "$k" in
        store) RE_Q="$v" ;;
        id) RE_T="$v" ;;
        *) return 1 ;;
      esac
    done
    [[ -n "$RE_Q" && -n "$RE_T" ]]
    return
  fi
  [[ "$s" != *[[:space:]]* ]] || return 1
  if [[ "$s" == *:* ]]; then
    RE_Q="${s%:*}" RE_T="${s##*:}"
    [[ -n "$RE_Q" && -n "$RE_T" ]]
    return
  fi
  RE_T="$s"
}

# Whether store <i> has <target>: an item (its own file, items/<id>[-<slug>].md), a notice of
# its register (notices/<id>.yml, FORMAT.md 2.12), a unit (units/<id>.md) or a document's path.
# REPLY its path (relative), RR_TYPE item, notice, unit or doc
_ref_exists() {
  local src="${P_SCANON[$1]}" t="$2" f b
  REPLY="" RR_TYPE=""
  [[ -n "$src" && -n "$t" ]] || return 1
  if [[ "$t" =~ $FMT_ID_RE ]]; then
    for f in "$src/items/$t.md" "$src/items/$t"-*.md; do
      [[ -f "$f" ]] || continue
      b="${f##*/}"
      [[ "${b%.md}" != *.* ]] || continue
      REPLY="items/$b" RR_TYPE=item
      return 0
    done
    if [[ -f "$src/notices/$t.yml" ]]; then REPLY="notices/$t.yml" RR_TYPE=notice; return 0; fi
    return 1
  fi
  if [[ "$t" == */* || "$t" == *.md ]]; then
    [[ "$t" != *..* && -f "$src/$t" ]] || return 1
    REPLY="$t" RR_TYPE=doc
    [[ ! "$t" =~ ^items/($FMT_ID_PAT)(-[^./]*)?\.md$ ]] || RR_TYPE=item
    [[ ! "$t" =~ ^units/[^/.]+\.md$ ]] || RR_TYPE=unit
    return 0
  fi
  [[ -f "$src/units/$t.md" ]] || return 1
  REPLY="units/$t.md" RR_TYPE=unit
}

# Where reference <q> <t> is, from store <home> ("" none): RR_I (the store's index), RR_PATH,
# RR_TYPE, RR_STATUS (ok; missing: the store has no such id; nostore: <q> names no store here;
# noprefix: no store has the bare id's prefix), RR_AMBIG (true: the bare id's prefix is several
# stores'), RR_ALSO (the other stores that have it). A bare id: the home store first when it has
# the prefix, then each store with it; a bare path or unit: the home store's. <q> "." is the home
# store. 1 when it is not ok
_ref_resolve() {
  local q="$1" t="$2" home="${3:-}" p c ty=""
  local -a order=()
  RR_I="" RR_PATH="" RR_TYPE="" RR_STATUS="" RR_AMBIG=false RR_ALSO=""
  _ref_stores
  if [[ -n "$q" ]]; then
    if [[ "$q" == . ]]; then RR_I="$home"; else RR_I="${REF_BYID[$q]:-}"; fi
    [[ -n "$RR_I" ]] || { RR_STATUS=nostore; return 1; }
    if _ref_exists "$RR_I" "$t"; then RR_PATH="$REPLY" RR_STATUS=ok; return 0; fi
    RR_STATUS=missing
    return 1
  fi
  if [[ ! "$t" =~ $FMT_ID_RE ]]; then
    [[ -n "$home" ]] || { RR_STATUS=nostore; return 1; }
    RR_I="$home"
    if _ref_exists "$RR_I" "$t"; then RR_PATH="$REPLY" RR_STATUS=ok; return 0; fi
    RR_STATUS=missing
    return 1
  fi
  p="${t%-*}"
  [[ -n "${REF_PFX[$p]:-}" ]] || { RR_STATUS=noprefix; return 1; }
  [[ "${REF_PFX[$p]}" != *" "* ]] || RR_AMBIG=true
  [[ -z "$home" || " ${REF_PFX[$p]} " != *" $home "* ]] || order=("$home")
  for c in ${REF_PFX[$p]}; do [[ "$c" == "$home" ]] || order+=("$c"); done
  for c in "${order[@]}"; do
    _ref_exists "$c" "$t" || continue
    if [[ -z "$RR_I" ]]; then
      RR_I="$c" RR_PATH="$REPLY" ty="$RR_TYPE"
      $RR_AMBIG || break
    else
      RR_ALSO+="${RR_ALSO:+ }$c"
    fi
  done
  if [[ -n "$RR_I" ]]; then RR_TYPE="${ty:-item}" RR_STATUS=ok; return 0; fi
  RR_I="${order[0]}" RR_STATUS=missing
  return 1
}

# <path> made absolute (against <dir>) with its . and .. segments folded, into REPLY
_ref_norm() {
  local p="$1" dir="$2" seg
  local -a out=() segs=()
  [[ "$p" == /* ]] || p="$dir/$p"
  IFS=/ read -ra segs <<< "$p"
  for seg in "${segs[@]}"; do
    case "$seg" in
      ""|.) ;;
      ..) [[ ${#out[@]} -eq 0 ]] || unset 'out[${#out[@]}-1]' ;;
      *) out+=("$seg") ;;
    esac
  done
  REPLY="/$(IFS=/; printf '%s' "${out[*]}")"
}

# The store a file at <abs> is in, into REPLY (its index; "" none): the longest source it is under
_ref_store_at() {
  local abs="$1" i best=""
  REPLY=""
  for i in "${!P_NAME[@]}"; do
    [[ "${P_STATUS[$i]}" == ok && -n "${P_SCANON[$i]}" ]] || continue
    [[ "$abs" == "${P_SCANON[$i]}"/* ]] || continue
    [[ -n "$best" && ${#P_SCANON[$best]} -ge ${#P_SCANON[$i]} ]] || best="$i"
  done
  REPLY="$best"
}

# Every reference <file>... make (absolute paths, of the source <src>, store <home>; "" none), one
# record a line: <file> US <line> US <via> US <store> US <target>. via refs (a front matter `refs:`
# entry; its store as written, "" bare; a malformed one: store "!" and the text as target), prose
# (an id in the body: a bare one's store "", a qualified one's as written), link (a link to an
# item's file: store "." when it is the source's own, else that store's key)
_ref_scan() {
  local home="$1" src="$2" file key kind val e ln k s t rest dir
  shift 2
  [[ $# -gt 0 ]] || return 0
  _ref_stores
  local -a es=()
  while IFS="$US" read -r file key kind val; do
    [[ "$key" == refs ]] || continue
    es=()
    if [[ "$kind" == l ]]; then IFS="$RS" read -ra es <<< "$val"; elif [[ "$kind" == s ]]; then es=("$val"); fi
    for e in "${es[@]}"; do
      ln=$(grep -n -m1 -F -- "$e" "$file" 2>/dev/null) && ln="${ln%%:*}" || ln=1
      if _ref_entry "$e"; then printf '%s\n' "$file$US$ln${US}refs$US$RE_Q$US$RE_T"
      else printf '%s\n' "$file$US$ln${US}refs$US!$US${e//$GS/ }"
      fi
    done
  done < <(_frontmatter "$@" | grep -F -- "${US}refs$US" || true)
  _ref_prefixes
  # REF_SCAN_PFX: the prefixes whose bare ids are wanted, when not all of them (lint: the ambiguous)
  [[ -z "${REF_SCAN_PFX+x}" ]] || REPLY="$REF_SCAN_PFX"
  while IFS="$US" read -r k file ln s t rest; do
    case "$k" in
      B) printf '%s\n' "$file$US$ln${US}prose$US$US$t" ;;
      Q) printf '%s\n' "$file$US$ln${US}prose$US$s$US$t" ;;
      L)
        [[ -z "${REF_SCAN_NOLINKS:-}" ]] || continue
        if [[ "$s" == b ]]; then dir="$src"; else dir="${file%/*}"; fi
        _ref_norm "$t" "$dir"
        # an item's own file: <a store>/items/<id>[-<slug>].md
        local abs="$REPLY"
        if [[ "$abs" == "$src"/items/* ]]; then s=.
        else
          _ref_store_at "$abs"
          [[ -n "$REPLY" && "$abs" == "${P_SCANON[$REPLY]}"/items/* ]] || continue
          _ref_key "$REPLY"; s="$REPLY"
        fi
        [[ "${abs##*/items/}" != */* ]] || continue
        printf '%s\n' "$file$US$ln${US}link$US$s$US$rest"
        ;;
    esac
  done < <(printf '%s\0' "$@" | xargs -0 awk -v PFX="$REPLY" -v US="$US" "$_REFS_AWK")
}

# [lint: xref] (FORMAT.md 2.11): every `refs:` entry is a reference and resolves (a store not on
# this machine: a warning); a qualified id in prose resolves; a bare id whose prefix is several
# stores' is a warning (qualify it)
_ref_lint() {
  local file ln via q t rel key home="${FMT_PI:-}" what
  local -a files=()
  local -A seen=() said=()
  _ref_stores
  while IFS= read -r -d '' file; do files+=("$file"); done < <(
    find "$FMT_SRC" \( -name '.*' -o -name node_modules -o -path "$FMT_SRC/reports" \) -prune -o \
      -type f -name '*.md' ! -path "$FMT_SRC/MIGRATION.md" -print0 2>/dev/null)
  [[ ${#files[@]} -gt 0 ]] || return 0
  while IFS="$US" read -r file ln via q t; do
    rel="${file#"$FMT_SRC"/}"
    [[ "$via" != link ]] || continue
    if [[ "$q" == "!" ]]; then
      _lint "$rel" "$ln" xref error "refs: $t is no reference: {store: <store id>, id: <item id or path>}, <store id>:<id>, or an id"
      continue
    fi
    # a bare id in prose whose prefix is one store's: nothing to say of it (a word, or an id)
    [[ "$via" != prose || -n "$q" || "${REF_PFX[${t%-*}]:-}" == *" "* ]] || continue
    key="$q$US$t"
    if [[ -z "${seen[$key]+x}" ]]; then
      _ref_resolve "$q" "$t" "$home" || true
      seen[$key]="$RR_STATUS $RR_AMBIG $RR_I"
    fi
    RR_STATUS="${seen[$key]%% *}" RR_I="${seen[$key]##* }" RR_AMBIG="${seen[$key]#* }" RR_AMBIG="${RR_AMBIG%% *}"
    what="$via"; [[ "$via" != refs ]] || what="refs:"
    case "$RR_STATUS" in
      nostore) _lint "$rel" "$ln" xref warning "$what $q:$t: store $q is not on this machine (chorus store list)" ;;
      missing)
        if [[ "$via" == refs || -n "$q" ]]; then
          _ref_label "$RR_I"
          _lint "$rel" "$ln" xref error "$what $t is no item, unit or document of store $REPLY"
        fi ;;
      noprefix) [[ "$via" != refs ]] || _lint "$rel" "$ln" xref error "refs: $t: no store on this machine has the prefix ${t%-*}" ;;
    esac
    if [[ -z "$q" && "$RR_AMBIG" == true && -z "${said[$rel$US$t]:-}" ]]; then
      said[$rel$US$t]=1
      local c names=""
      for c in ${REF_PFX[${t%-*}]}; do names+="${names:+, }${P_NAME[$c]} (${P_STORE[$c]:-${P_SID[$c]}})"; done
      _lint "$rel" "$ln" xref warning "$t: the prefix ${t%-*} is several stores' ($names): qualify it, <store id>:$t or {store: <store id>, id: $t}"
    fi
  done < <(
    # only the bare ids that can be said anything of: those of a prefix several stores have
    REF_SCAN_PFX="" REF_SCAN_NOLINKS=1
    for t in "${!REF_PFX[@]}"; do [[ "${REF_PFX[$t]}" != *" "* ]] || REF_SCAN_PFX+="${REF_SCAN_PFX:+ }$t"; done
    _ref_scan "$home" "$FMT_SRC" "${files[@]}")
}

# One reference's record for chorus show: <id> US <type> US <store> US <store key> US <repo> US
# <path> US <title> US <state> US <via> US <resolved> US <ambiguous> US <url>, of store <i>
_ref_record() {
  local i="$1" id="$2" type="$3" path="$4" via="$5" ok="$6" amb="$7" asked="${8:-}" title="" state="" url=""
  local file key kind val
  if [[ -n "$i" && -n "$path" && "$ok" == true ]]; then
    if [[ "$type" == notice ]]; then
      # a notice is YAML chorus writes: its title and its state as written (FORMAT.md 2.12)
      IFS=$'\t' read -r title state < <(yq -r '[.title // "", .state // ""] | @tsv' "${P_SCANON[$i]}/$path" 2>/dev/null) || true
    else
      while IFS="$US" read -r file key kind val; do
        case "$key" in
          title) title="${val//$GS/ }" ;;
          objective) [[ -n "$title" ]] || title="${val//$GS/ }" ;;
          state|status) [[ -n "$state" ]] || state="$val" ;;
        esac
      done < <(_frontmatter "${P_SCANON[$i]}/$path")
    fi
    local pi="${FMT_PI:-}"
    FMT_PI="$i"
    case "$type" in
      item) _fmt_url item "$id" ;;
      notice) _fmt_url notice "$id" ;;
      unit) _fmt_url unit "$id" ;;
      *) _fmt_url doc "$path" ;;
    esac
    url="$REPLY" FMT_PI="$pi"
  fi
  local label="" skey="$asked" repo=""
  if [[ -n "$i" ]]; then label="${P_NAME[$i]}" skey="${P_STORE[$i]}" repo="${P_SID[$i]}"; fi
  [[ -z "$i" || -z "$path" ]] || path="${P_SCANON[$i]}/$path"
  printf '%s\n' "$id$US$type$US$label$US$skey$US$repo$US$path$US$title$US$state$US$via$US$ok$US$amb$US$url"
}

# chorus show's references of item <id> (its file <file>, absolute), one record each
# (_ref_record's), "O" before those it makes, "I" before those that make it: the backlinks, from
# every store's index ATTACHed (index.sh's links), each source file once. Run in a subshell: it
# reads other stores' files and indexes (DOC_*, FMT_* are left as they were found only there)
_ref_show() {
  local id="$1" file="$2" home="${FMT_PI:-}" ln via q t key type
  local -A seen=()
  _ref_stores
  # out: what it names, each once (the first way it names it), itself left out
  while IFS="$US" read -r _ ln via q t; do
    [[ "$q" != "!" ]] || continue
    _ref_resolve "$q" "$t" "$home" || true
    if [[ "$RR_STATUS" != ok ]]; then
      # a bare id in prose that names nothing is a word, not a reference
      [[ "$via" == refs || -n "$q" ]] || continue
      [[ "$RR_STATUS" != noprefix && "$RR_STATUS" != nostore ]] || RR_I=""
    fi
    key="${RR_I}$US$t"
    [[ -z "${seen[$key]:-}" ]] || continue
    seen[$key]=1
    [[ ! ( "$RR_I" == "$home" && "$t" == "$id" ) ]] || continue
    type="$RR_TYPE"
    [[ -n "$type" ]] || { if [[ "$t" =~ $FMT_ID_RE ]]; then type=item; elif [[ "$t" == */* || "$t" == *.md ]]; then type=doc; else type=unit; fi; }
    if [[ "$type" == item && "$t" == */* ]]; then t="${RR_PATH##*/}"; [[ "$t" =~ ^($FMT_ID_PAT) ]] && t="${BASH_REMATCH[1]}"; fi
    printf 'O%s' "$US"
    _ref_record "$RR_I" "$t" "$type" "$RR_PATH" "$via" "$([[ "$RR_STATUS" == ok ]] && echo true || echo false)" "$RR_AMBIG" "$( [[ "$q" == . ]] || printf '%s' "$q")"
  done < <(_ref_scan "$home" "$FMT_SRC" "$file")
  # in: the backlinks
  _ref_backlinks "$home" "${file#"$FMT_SRC"/}" "$id" | while IFS= read -r rec; do printf 'I%s%s\n' "$US" "${rec#*"$US"}"; done
}

# What names <target>... (ids, units or paths of store <home>), from every store's index ATTACHed
# (index.sh's links, each refreshed; up to 10 stores, <home> first), each source file once a
# target: one record a line, <target> US _ref_record's. <exclude> is a path of <home> left out
# ("" none: a record does not name itself). Sets FMT_SRC and FMT_PI as it goes, and puts them back
_ref_backlinks() {
  local home="$1" rel0="$2" d dp n=0 sql="" out cond tc t p s ts tk tsid tq
  shift 2
  [[ -n "$home" && $# -gt 0 ]] || return 0
  _index_lib 2>/dev/null || return 0
  command -v sqlite3 >/dev/null 2>&1 || return 0
  local tp="${P_PREFIX[$home]:-${P_NAME[$home]}}" src0="$FMT_SRC" pi0="${FMT_PI:-}"
  local -a dbs=() ord=() targets=("$@")
  ord=("$home")
  for d in "${!P_NAME[@]}"; do [[ "$d" == "$home" || "${P_STATUS[$d]}" != ok ]] || ord+=("$d"); done
  _idx_q "${P_STORE[$home]}"; tk="$REPLY"
  _idx_q "${P_SID[$home]}"; tsid="$REPLY"
  for d in "${ord[@]}"; do
    (( ${#dbs[@]} < 10 )) || break
    FMT_SRC="${P_SCANON[$d]}" FMT_PI="$d"
    [[ -d "$FMT_SRC/items" ]] || continue
    _idx_usable || continue
    _idx_refresh 2>/dev/null || continue
    dp="${P_PREFIX[$d]:-${P_NAME[$d]}}"
    # each target: written with <home>'s id, or its own store's way (".", bare) in <home>, or bare
    # elsewhere when its prefix is <home>'s and not the reading store's
    cond=""
    for t in "${targets[@]}"; do
      p="${t%-*}"
      tc="l.store IN ($tk, $tsid)"
      if [[ "$d" == "$home" ]]; then
        tc+=" OR l.store = '.'"
        [[ "$t" =~ $FMT_ID_RE && "$p" != "$tp" ]] || tc+=" OR l.store = ''"
      elif [[ "$t" =~ $FMT_ID_RE && "$dp" != "$p" && "$tp" == "$p" ]]; then
        tc+=" OR l.store = ''"
      fi
      _idx_q "$t"; tq="$REPLY"
      cond+="${cond:+ OR }(l.target = $tq AND ($tc))"
    done
    s="main"
    (( ${#dbs[@]} == 0 )) || s="s${#dbs[@]}"
    _idx_q "$d"; ts="$REPLY"
    sql+="${sql:+$'\nUNION ALL\n'}SELECT $ts AS d, l.target AS target, l.path AS path, group_concat(DISTINCT l.via) AS via, COALESCE(i.id, u.id, '') AS rid, CASE WHEN i.id IS NOT NULL THEN 'item' WHEN u.id IS NOT NULL THEN 'unit' ELSE 'doc' END AS type FROM $s.links l LEFT JOIN $s.items i ON i.path = l.path LEFT JOIN $s.units u ON u.path = l.path WHERE ($cond)"
    if [[ "$d" == "$home" && -n "$rel0" ]]; then _idx_q "$rel0"; sql+=" AND l.path IS NOT $REPLY"; fi
    sql+=" GROUP BY l.target, l.path"
    dbs+=("$IDX_DB")
  done
  FMT_SRC="$src0" FMT_PI="$pi0"
  [[ ${#dbs[@]} -gt 0 ]] || return 0
  out=$({
    printf '.timeout 10000\n'
    for n in "${!dbs[@]}"; do
      (( n > 0 )) || continue
      _idx_q "${dbs[$n]}"; printf 'ATTACH %s AS s%d;\n' "$REPLY" "$n"
    done
    printf 'SELECT * FROM (\n%s\n) ORDER BY d = %s DESC, d, path, target;\n' "$sql" "'$home'"
  } | sqlite3 -batch -noheader -list -separator "$US" "${dbs[0]}" 2>/dev/null) || return 0
  local path vias rid rtype target
  while IFS="$US" read -r d target path vias rid rtype; do
    [[ -n "$path" ]] || continue
    if [[ "$rtype" == doc ]]; then rid="$path"; fi
    [[ "$rtype" != unit ]] || [[ -n "$rid" ]] || rid="${path##*/}"
    printf '%s%s' "$target" "$US"
    _ref_record "$d" "$rid" "$rtype" "$path" "$vias" true false
  done <<< "$out"
}
