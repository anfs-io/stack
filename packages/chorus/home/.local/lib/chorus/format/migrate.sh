#!/usr/bin/env bash
# chorus migrate: a source from chorus format 1 to 2 (FORMAT.md). Sourced by chorus for its
# migrate command only, after format.sh.
#
# The steps, each a commit with --commit (only the paths it changed):
#   1. plans: each units/<unit>/<NN>-<name>/ to items/<id>-<slug>.md by git mv (its plan.md; a
#      sub-plan NNx-<name>.md its own item; log.md to .log.md; other files to .<part>), the front
#      matter mapped (status → state, the old sentence kept as v1_status, aka: [<unit>/<NN>]);
#      a unit's loose files to units/<unit>.<part>
#   2. the backlog: each entry of BACKLOG.md (a top-level bullet; an anfs report's ## r-... section)
#      an item, kind bug, idea or task by its content, done entries state: done; BACKLOG.md a pointer
#   3. units: their front matter (type, id, state; the old status as v1_status) and their lists
#   4. links: every path to a moved file or directory, in every document, rewritten to where it
#      went; a moved document's relative paths to others made relative to its new place
#   5. MIGRATION.md (old path → id, what the person should review), README's chorus-format line
# Idempotent: a step finds nothing left to do on a migrated source, and a plan or entry
# MIGRATION.md maps keeps its id. -n prints what it would do and changes nothing.

MG_TODAY=""

# --- Helpers ----------------------------------------------------------------------------------

# <text> as a double-quoted YAML scalar into REPLY
_mg_q() {
  local s="$1"
  s="${s//\\/\\\\}" s="${s//\"/\\\"}" s="${s//$'\t'/ }" s="${s//$'\n'/ }"
  REPLY="\"$s\""
}

# A title of at most 100 characters, cut at a word, into REPLY
_mg_title() {
  local t="$1"
  t="${t//$'\t'/ }"
  while [[ "$t" == *"  "* ]]; do t="${t//  / }"; done
  t="${t#"${t%%[![:space:]]*}"}" t="${t%"${t##*[![:space:]]}"}"
  t="${t%:}"
  if (( ${#t} > 100 )); then t="${t:0:99}"; t="${t% *}…"; fi
  REPLY="$t"
}

# Old status sentence → state into REPLY; MG_REVIEW=1 when the mapping is a guess. <status>
# <has a log: 1|0>
_mg_state() {
  local s="${1,,}" log="$2"
  MG_REVIEW=0
  s="${s#"${s%%[![:space:]]*}"}"
  case "$s" in
    *superseded*|*replaced*|dropped*|abandoned*|*"moved to"*|*"moved 20"*) REPLY=dropped ;;
    *"half done"*|*partial*|in_progress*|*"not merged"*|*"macos half not"*) REPLY=ready MG_REVIEW=1 ;;
    complete*|done*|merged*|*merged*|verified*|installed*|closed*|fixed*) REPLY=done ;;
    built*) REPLY=done MG_REVIEW=1 ;;
    draft*|idea*|placeholder*|proposed*|sketch*) REPLY=draft ;;
    decided*|pending*|ready*|written*|reviewed*|designed*) REPLY=ready ;;
    "") if [[ "$log" == 1 ]]; then REPLY=done MG_REVIEW=1; else REPLY=ready; fi ;;
    *) if [[ "$log" == 1 ]]; then REPLY=done; else REPLY=ready; fi; MG_REVIEW=1 ;;
  esac
}

# A unit's old status → its state into REPLY
_mg_unit_state() {
  local s="${1,,}"
  case "$s" in
    idea*|placeholder*|pending*|"") REPLY=idea ;;
    deferred*|paused*) REPLY=paused ;;
    dropped*|superseded*|abandoned*) REPLY=dropped ;;
    *) REPLY=active ;;
  esac
}

# The body of <file> (after its front matter, when it has one) on stdout
_mg_body() {
  awk 'NR == 1 && /^---[ \t]*$/ { fm = 1; next } fm && /^(---|\.\.\.)[ \t]*$/ { fm = 0; body = 1; next } fm { next } { print }' "$1" |
    awk 'BEGIN { s = 0 } !s && /^[ \t]*$/ { next } { s = 1; print }'
}

# The first # heading of <file>'s body, cleaned of "Plan 09 — " and the like, into REPLY
_mg_heading() {
  local h
  h=$(_mg_body "$1" | awk '!d && /^# / { sub(/^# +/, ""); print; d = 1 }')
  h=$(LC_ALL=C sed -E 's/^(Log: *)?(Plan +)?[0-9]{2}[a-z0-9]*( *[—–:-]+ *| +)//; s/^Plan [0-9]+[a-z]? *[—–:-]+ *//' <<< "$h")
  REPLY="$h"
}

# A value of <file>'s front matter (format 1's: status, objective) into REPLY
_mg_fm() {
  DOC_FILES=() DOC_KEYS=() OPEN_FILES=() DOC_VAL=() DOC_KIND=()
  _read_docs "$1"
  if [[ ${#DOC_FILES[@]} -gt 0 ]]; then _val "${!DOC_FILES[*]}" "$2"; REPLY="${REPLY//$'\n'/ }"; else REPLY=""; fi
}

# Move <old> to <new> (both relative to the source): git mv when git tracks it, else mv. Records
# it in MG_MOVED (old → new). Nothing under -n
_mg_mv() {
  local old="$1" new="$2"
  MG_MOVED[$old]="$new"
  MG_MOVES+=("$old$US$new")
  $MG_DRY && return 0
  mkdir -p -- "$FMT_SRC/$(dirname "$new")"
  if git -C "$FMT_SRC" ls-files --error-unmatch -- "$old" >/dev/null 2>&1; then
    git -C "$FMT_SRC" mv -- "$old" "$new" || anfs_fail 1 "git mv $old $new failed"
  else
    mv -- "$FMT_SRC/$old" "$FMT_SRC/$new" || anfs_fail 1 "mv $old $new failed"
  fi
}

# Write <text> to <rel> in the source (git add when new). Nothing under -n
_mg_write() {
  local rel="$1" text="$2" new=0
  $MG_DRY && return 0
  [[ -e "$FMT_SRC/$rel" ]] || new=1
  mkdir -p -- "$FMT_SRC/$(dirname "$rel")"
  printf '%s' "$text" > "$FMT_SRC/$rel" || anfs_fail 1 "cannot write $rel"
  (( new == 0 )) || git -C "$FMT_SRC" add -- "$rel" 2>/dev/null || true
}

# A fresh id not used in this run into REPLY
_mg_id() {
  while :; do
    _fmt_new_id
    [[ -n "${MG_TAKEN[$REPLY]:-}" ]] || break
  done
  MG_TAKEN[$REPLY]=1
  FMT_NEW_COUNT=$(( ${FMT_NEW_COUNT:-0} + 1 ))
}

# The id MIGRATION.md maps <old> to, else a fresh one, into REPLY
_mg_id_for() {
  if [[ -n "${MG_MAP[$1]:-}" ]]; then REPLY="${MG_MAP[$1]}"; MG_TAKEN[$REPLY]=1; return 0; fi
  _mg_id
}

# An item's front matter, from MG_F_* (set by the caller), on stdout
_mg_item_fm() {
  printf -- '---\ntype: item\nid: %s\n' "$MG_F_ID"
  _mg_q "$MG_F_TITLE"; printf 'title: %s\n' "$REPLY"
  printf 'kind: %s\nstate: %s\n' "$MG_F_KIND" "$MG_F_STATE"
  [[ -z "${MG_F_UNIT:-}" ]] || printf 'unit: %s\n' "$MG_F_UNIT"
  [[ -z "${MG_F_NEEDS:-}" ]] || printf 'needs: person\n'
  [[ -z "${MG_F_AKA:-}" ]] || printf 'aka: [%s]\n' "$MG_F_AKA"
  [[ -z "${MG_F_REPORT:-}" ]] || printf 'report: %s\n' "$MG_F_REPORT"
  [[ -z "${MG_F_TAGS:-}" ]] || printf 'tags: [%s]\n' "$MG_F_TAGS"
  [[ -z "${MG_F_CREATED:-}" ]] || printf 'created: %s\n' "$MG_F_CREATED"
  [[ -z "${MG_F_CLOSED:-}" ]] || printf 'closed: %s\n' "$MG_F_CLOSED"
  if [[ -n "${MG_F_OBJ:-}" ]]; then _mg_q "$MG_F_OBJ"; printf 'objective: %s\n' "$REPLY"; fi
  if [[ -n "${MG_F_V1:-}" ]]; then _mg_q "$MG_F_V1"; printf 'v1_status: %s\n' "$REPLY"; fi
  printf -- '---\n\n'
}

# The date each file under units/ was added to git (the oldest add), into MG_ADDED[path]
_mg_added_dates() {
  local line d=""
  declare -gA MG_ADDED=()
  while IFS= read -r line; do
    if [[ "$line" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then d="$line"; continue; fi
    [[ -n "$line" ]] || continue
    MG_ADDED[$line]="$d"   # git log is newest first: the last seen is the oldest
  done < <(git -C "$FMT_SRC" log --diff-filter=A --format=%as --name-only -- units BACKLOG.md 2>/dev/null)
}

# --- Step 1: plans ----------------------------------------------------------------------------

_mg_plans() {
  local udir u d dir num name base f stem main sub slug id rel n other
  local -a subs=() others=()
  shopt -s nullglob
  for udir in "$FMT_SRC"/units/*/; do
    udir="${udir%/}" u="${udir##*/}"
    for d in "$udir"/*/; do
      d="${d%/}" dir="${d##*/}"
      if [[ "$dir" =~ ^([0-9]{2}[a-z0-9]*)-(.+)$ ]]; then num="${BASH_REMATCH[1]}" name="${BASH_REMATCH[2]}"
      else num="$dir" name="$dir"; fi
      rel="units/$u/$dir"
      # sub-plans: NNx-<name>.md that is no log
      subs=() others=()
      for f in "$d"/*; do
        base="${f##*/}"
        [[ "$base" != plan.md && "$base" != log.md ]] || continue
        if [[ -f "$f" && "$base" =~ ^([0-9]{2}[a-z][0-9a-z]*)-(.+)\.md$ && "${BASH_REMATCH[2]}" != log ]]; then
          subs+=("$base")
        else
          others+=("$base")
        fi
      done
      # the main file: plan.md, else the one document that is no log, else a new one
      main=""
      if [[ -f "$d/plan.md" ]]; then main=plan.md
      elif [[ ${#subs[@]} -eq 0 ]]; then
        n=0 other=""
        for f in "${others[@]}"; do
          [[ "$f" == *.md && "$f" != *log.md && -f "$d/$f" ]] || continue
          n=$(( n + 1 )) other="$f"
        done
        [[ $n -ne 1 ]] || main="$other"
      fi
      _fmt_slug "$name"; slug="$REPLY"
      _mg_id_for "$rel/"; id="$REPLY"
      _mg_plan_item "$u" "$rel" "$num" "$slug" "$id" "$main" "$([[ -f "$d/log.md" ]] && echo log.md)"
      local parent="$id"
      local -A subid=()
      for f in "${subs[@]}"; do
        [[ "$f" =~ ^([0-9]{2}[a-z][0-9a-z]*)-(.+)\.md$ ]]
        local snum="${BASH_REMATCH[1]}" sname="${BASH_REMATCH[2]}"
        _fmt_slug "$sname"; local sslug="$REPLY"
        _mg_id_for "$rel/$f"; subid[$snum]="$REPLY"
        local slog=""
        [[ ! -f "$d/$snum-log.md" ]] || slog="$snum-log.md"
        _mg_plan_item "$u" "$rel" "$snum" "$sslug" "${subid[$snum]}" "$f" "$slog" "$parent"
      done
      # the rest: attachments of the main item (a sub-plan's log went with it)
      for f in "${others[@]}"; do
        [[ "$f" != "$main" ]] || continue
        if [[ "$f" =~ ^([0-9]{2}[a-z][0-9a-z]*)-log\.md$ && -n "${subid[${BASH_REMATCH[1]}]:-}" ]]; then continue; fi
        stem="$f"
        [[ "$stem" != *.md ]] || stem="${stem%.md}"
        stem="${stem,,}"
        if [[ -d "$d/$f" ]]; then
          _mg_mv "$rel/$f" "items/$id-$slug.$stem"
        elif [[ "$f" == *.md ]]; then
          _mg_mv "$rel/$f" "items/$id-$slug.$stem.md"
        else
          _mg_mv "$rel/$f" "items/$id-$slug.$f"
        fi
      done
      MG_DIRS[$rel]="items/$id-$slug.md"
      $MG_DRY || rmdir -- "$d" 2>/dev/null || true
    done
    # a unit's loose files
    for f in "$udir"/*; do
      [[ -f "$f" ]] || continue
      base="${f##*/}" stem="${base%.md}" stem="${stem,,}"
      if [[ "$base" == *.md ]]; then _mg_mv "units/$u/$base" "units/$u.$stem.md"
      else _mg_mv "units/$u/$base" "units/$u.$base"; fi
    done
    $MG_DRY || rmdir -- "$udir" 2>/dev/null || true
  done
  shopt -u nullglob
}

# One plan's item: <unit> <dir rel> <num> <slug> <id> <main file or ""> <log file or ""> [parent id]
_mg_plan_item() {
  local u="$1" rel="$2" num="$3" slug="$4" id="$5" main="$6" log="$7" parent="${8:-}"
  local new="items/$id-$slug.md" st obj title body haslog=0 lst
  [[ -z "$log" ]] || haslog=1
  st="" obj="" title=""
  if [[ -n "$main" ]]; then
    _mg_fm "$FMT_SRC/$rel/$main" status; st="$REPLY"
    _mg_fm "$FMT_SRC/$rel/$main" objective; obj="$REPLY"
    _mg_heading "$FMT_SRC/$rel/$main"; title="$REPLY"
  fi
  if [[ -z "$st" && -n "$log" ]]; then _mg_fm "$FMT_SRC/$rel/$log" status; lst="$REPLY"; st="$lst"; fi
  if [[ -z "$title" && -n "$log" ]]; then _mg_heading "$FMT_SRC/$rel/$log"; title="$REPLY"; fi
  [[ -n "$title" ]] || title="${slug//-/ }"
  _mg_title "$title"; title="$REPLY"
  _mg_state "$st" "$haslog"
  MG_F_ID="$id" MG_F_TITLE="$title" MG_F_KIND=plan MG_F_STATE="$REPLY" MG_F_UNIT="$u" MG_F_AKA="$u/$num"
  MG_F_REPORT="" MG_F_TAGS="" MG_F_CLOSED="" MG_F_OBJ="$obj" MG_F_V1="$st" MG_F_NEEDS=""
  MG_F_CREATED="${MG_ADDED[$rel/${main:-${log:-plan.md}}]:-}"
  (( MG_REVIEW == 0 )) || MG_REVIEWS+=("$id$US$u/$num$US${st:-(none)}$US$MG_F_STATE")
  if [[ -n "$main" ]]; then
    body=$(_mg_body "$FMT_SRC/$rel/$main")
  else
    body="# $title"$'\n\n'"No plan was written for this work before chorus format 2; what was done is in [its log]($id-$slug.log.md)."
  fi
  [[ -z "$parent" ]] || body="Part of [$parent]($parent-${MG_SLUG[$parent]}.md)."$'\n\n'"$body"
  if [[ "$MG_F_STATE" != done && "$MG_F_STATE" != dropped ]] && grep -q 'Needs the person:' <<< "$body"; then MG_F_NEEDS=1; fi
  MG_SLUG[$id]="$slug"
  MG_ROWS+=("$rel/${parent:+$main}$US$id$US$new$US$MG_F_KIND$US$MG_F_STATE")
  MG_COUNT_PLANS=$(( MG_COUNT_PLANS + 1 ))
  MG_KIND[plan]=$(( ${MG_KIND[plan]:-0} + 1 ))
  if [[ -n "$main" ]]; then _mg_mv "$rel/$main" "$new"; else MG_MOVED[$rel]="$new"; fi
  [[ -z "$log" ]] || _mg_mv "$rel/$log" "items/$id-$slug.log.md"
  MG_NEWFILES+=("$new")
  _mg_write "$new" "$(_mg_item_fm)"$'\n\n'"$body"$'\n'
}

# --- Step 2: the backlog ----------------------------------------------------------------------

# BACKLOG.md's entries: start TAB end TAB section, one per line. An entry is a top-level bullet
# (to the next one, a heading, or the end), or an ## r-... section (an anfs report)
# shellcheck disable=SC2016
_MG_AWK_ENTRIES='
function close_entry(e) { if (start) { while (e > start && blank[e]) e--; printf "%d\t%d\t%s\n", start, e, sect } start = 0 }
{ blank[NR] = ($0 ~ /^[ \t]*$/) }
/^## / { close_entry(NR - 1); sect = substr($0, 4); if (sect ~ /^r-[0-9]+-[0-9]+ /) { start = NR; sect = "report" } next }
/^# / { close_entry(NR - 1); next }
sect == "report" { next }
/^[-*] / { close_entry(NR - 1); start = NR; next }
/^[^ \t]/ && start && blank[NR - 1] { close_entry(NR - 1); next }
END { close_entry(NR) }
'

_mg_backlog() {
  local file="$FMT_SRC/BACKLOG.md" s e sect first title body id slug kind st closed unit tags needs key report
  local -a lines=()
  [[ -f "$file" ]] || return 0
  grep -q '^\(- \|\* \|## r-\)' "$file" || return 0
  mapfile -t lines < "$file"
  # each line's first commit date (git blame), for created
  local -a bdate=()
  local ln=0 t
  while IFS= read -r t; do
    case "$t" in
      author-time\ *) printf -v "bdate[$ln]" '%(%Y-%m-%d)T' "${t#author-time }" ;;
      $'\t'*) ln=$(( ln + 1 )) ;;
    esac
  done < <(git -C "$FMT_SRC" blame --line-porcelain -- BACKLOG.md 2>/dev/null)
  local units_alt
  units_alt=$(printf '%s\n' "${UNITS[@]}" | awk '{ print length, $0 }' | sort -rn | cut -d' ' -f2- | paste -sd'|' -)
  while IFS=$'\t' read -r s e sect; do
    first="${lines[$((s - 1))]}"
    report="" tags="" unit="" closed=""
    if [[ "$sect" == report ]]; then
      local h="${first#\#\# }"
      report="${h%% *}" title="${h#* }"
      kind=bug
      body=$(printf '%s\n' "${lines[@]:$s:$((e - s))}" | sed -E 's/^### /## /')
      local stl
      stl=$(grep -m1 -i '^Status:' <<< "$body" || true)
      if [[ "${stl,,}" =~ fixed|closed|done ]]; then
        st=done
        [[ ! "$stl" =~ ([0-9]{4}-[0-9]{2}-[0-9]{2}) ]] || closed="${BASH_REMATCH[1]}"
      elif [[ "${stl,,}" =~ "won't"|dropped|invalid ]]; then st=dropped
      else st=ready; fi
      body=$(awk 'BEGIN { s = 0 } !s && /^[ \t]*$/ { next } { s = 1; print }' <<< "$body")
    else
      # the first line: "- " off, the rest of the entry de-indented by 2
      body="${first#[-*] }"$'\n'
      if (( e > s )); then
        body+=$(printf '%s\n' "${lines[@]:$s:$((e - s))}" | sed -E 's/^  //')$'\n'
      fi
      # the first lines joined: a bold title may go on to the next line
      local joined="${first#[-*] }" k2
      for (( k2 = s; k2 < e && k2 < s + 2; k2++ )); do joined+=" ${lines[$k2]#"${lines[$k2]%%[![:space:]]*}"}"; done
      _mg_entry_title "$joined"; title="$REPLY"
      [[ -n "${title//[[:space:]*~]/}" ]] || { _mg_entry_title_plain "$joined"; title="$REPLY"; }
      # nothing but a marker on the first line: the next line's
      if [[ -z "${title//[[:space:]*~]/}" ]] && (( e > s )); then
        local second="${lines[$s]#"${lines[$s]%%[![:space:]]*}"}"
        _mg_entry_title "$second"; title="$REPLY"
        [[ -n "${title//[[:space:]*~]/}" ]] || { _mg_entry_title_plain "$second"; title="$REPLY"; }
      fi
      _mg_title "$title"; title="$REPLY"
      local head="${first,,}"
      st=draft
      if [[ "$head" =~ ^[-*]\ (\*\*done|done|~~) || "$head" == *"~~**"*"**~~"* && "$head" == *"**done"* ]]; then st=done; fi
      if [[ "$head" =~ ^[-*]\ (~~[^~]*~~[^a-z]*)?(\*\*)?(superseded|dropped|won\'t) ]]; then st=dropped; fi
      if [[ "$st" == done || "$st" == dropped ]]; then
        [[ ! "$first" =~ ([0-9]{4}-[0-9]{2}-[0-9]{2}) ]] || closed="${BASH_REMATCH[1]}"
        [[ -n "$closed" ]] || closed="${bdate[$((s - 1))]:-}"
      fi
      local l="${title,,} ${first,,}"
      if [[ "$l" =~ (broken|fails|failed|failing|wrong|error|crash|misleading|regression|does\ not|doesn\'t|cannot|can\'t|not\ reproduced|is\ gone|bug) ]]; then kind=bug
      elif [[ "$sect" == "Now units" || "$st" == done || "$l" =~ (what\ is\ left|left:|follow-up|after\ [a-z-]+/[0-9]) ]]; then kind=task
      else kind=idea; fi
      body="# $title"$'\n\n'"$body"
    fi
    # the unit: its section, else the first unit the entry's first line names, else its body's
    if [[ -n "$sect" && -n "${U_FILE[${sect,,}]:-}" ]]; then unit="${sect,,}"
    elif [[ -n "$units_alt" ]]; then
      unit=$(grep -oE "(^|[^a-z0-9/-])(units/)?($units_alt)(/[0-9]{2}|\.md)" <<< "$first" | head -1 | sed -E 's/^[^a-z]*//; s/^units\///; s/(\/[0-9]{2}|\.md)$//' || true)
      [[ -n "$unit" ]] || unit=$(grep -oE "units/($units_alt)(/|\.md)" <<< "$body" | head -1 | sed -E 's/^units\///; s/(\/|\.md)$//' || true)
    fi
    if [[ "$sect" != report && -n "$sect" && -z "${U_FILE[${sect,,}]:-}" ]]; then _fmt_slug "$sect"; tags="$REPLY"; fi
    needs=""
    if [[ "$st" != done && "$st" != dropped ]]; then
      grep -q 'Needs the person:' <<< "$body" && needs=1
      # retired markers in an open item: said in words
      body=$(LC_ALL=C sed -E 's/\*\*Done:\*\*/Done:/g; s/\*\*Done\*\*/Done/g; s/~~([^~]+)~~/\1 (done)/g' <<< "$body")
    fi
      _mg_title "$title"; title="$REPLY"
    key="BACKLOG.md:$s ${report:-$title}"
    [[ -z "$report" ]] || key="BACKLOG.md#$report"
    _mg_id_for "$key"; id="$REPLY"
    _fmt_slug "$title"; slug="$REPLY"
    MG_F_ID="$id" MG_F_TITLE="$title" MG_F_KIND="$kind" MG_F_STATE="$st" MG_F_UNIT="$unit" MG_F_AKA=""
    MG_F_REPORT="$report" MG_F_TAGS="$tags" MG_F_CLOSED="$closed" MG_F_OBJ="" MG_F_V1="" MG_F_NEEDS="$needs"
    MG_F_CREATED="${bdate[$((s - 1))]:-}"
    MG_ROWS+=("$key$US$id$US""items/$id-$slug.md$US$kind$US$st")
    MG_KIND[$kind]=$(( ${MG_KIND[$kind]:-0} + 1 ))
    MG_COUNT_BACKLOG=$(( MG_COUNT_BACKLOG + 1 ))
    MG_BACKLOG_FILES+=("items/$id-$slug.md")
    MG_NEWFILES+=("items/$id-$slug.md")
    MG_ORIGIN["items/$id-$slug.md"]=BACKLOG.md
    _mg_write "items/$id-$slug.md" "$(_mg_item_fm)"$'\n\n'"$body"$'\n'
  done < <(awk "$_MG_AWK_ENTRIES" "$file")
  _mg_write BACKLOG.md "# Backlog

Moved to \`items/\` on $MG_TODAY (chorus format 2): every entry is its own item, \`kind: bug\`,
\`idea\` or \`task\` (plans are items too). \`chorus list --state draft,ready\` lists what is open,
\`chorus new item --kind idea \"<title>\"\` adds one. [MIGRATION.md](MIGRATION.md) maps each entry
to its id.
"
}

# A backlog entry's title from its first line (without "- ") into REPLY: its first bold phrase
# that is no marker, else its words up to a colon or a full stop
_mg_entry_title() {
  local t="$1" b
  while [[ "$t" =~ \*\*([^*]+)\*\* ]]; do
    b="${BASH_REMATCH[1]}"
    t="${t#*\*\*"$b"\*\*}"
    case "${b,,}" in done|done:|done,*|"needs the person:"|superseded*) continue ;; esac
    b="${b#Done: }" b="${b#Done:}" b="${b//~~/}"
    REPLY="${b%:}"
    return 0
  done
  _mg_entry_title_plain "$1"
}

# A line's words up to a colon or a full stop, markers and emphasis taken out, into REPLY
_mg_entry_title_plain() {
  local t="$1"
  t="${t//\*\*/}" t="${t//~~/}"
  t=$(LC_ALL=C sed -E 's/^Done *\([^)]*\)[):.]* *//; s/^Done[^:]*: *//' <<< "$t")
  [[ "$t" != *": "* ]] || t="${t%%: *}"
  [[ "$t" != *". "* ]] || t="${t%%. *}"
  REPLY="$t"
}

# --- Step 3: units ----------------------------------------------------------------------------

_mg_units() {
  local f u st obj body text
  shopt -s nullglob
  for f in "$FMT_SRC"/units/*.md; do
    u="${f##*/}" u="${u%.md}"
    [[ "$u" != *.* ]] || continue
    _mg_fm "$f" type
    [[ "$REPLY" != unit ]] || continue
    _mg_fm "$f" status; st="$REPLY"
    _mg_fm "$f" objective; obj="$REPLY"
    [[ -n "$obj" ]] || { _mg_heading "$f"; obj="$REPLY"; }
    _mg_unit_state "$st"
    MG_COUNT_UNITS=$(( MG_COUNT_UNITS + 1 ))
    $MG_DRY && continue
    body=$(_mg_body "$f")
    text="---"$'\n'"type: unit"$'\n'"id: $u"$'\n'
    _mg_q "$obj"; text+="objective: $REPLY"$'\n'"state: ${REPLY:+}"
    _mg_unit_state "$st"; text+="$REPLY"$'\n'
    if [[ -n "$st" ]]; then _mg_q "$st"; text+="v1_status: $REPLY"$'\n'; fi
    text+="---"$'\n\n'"$body"$'\n'
    printf '%s' "$text" > "$f"
  done
  shopt -u nullglob
  $MG_DRY && return 0
  _fmt_load
  for u in "${UNITS[@]}"; do
    f="$FMT_SRC/${U_FILE[$u]}"
    _fmt_unit_block "$u"
    text=$(_fmt_unit_rewrite "$f" "$REPLY")
    printf '%s\n' "$text" > "$f"
  done
}

# --- Step 4: links ----------------------------------------------------------------------------

# Rewrite the paths in one document: <current file> <its old path> <its new path> (relative);
# the text on stdout, the count of paths changed appended to MG_LINKS_FILE
# shellcheck disable=SC2016
_MG_AWK_LINKS='
function norm(p,   n, a, i, o, k) {
  n = split(p, a, "/"); k = 0
  for (i = 1; i <= n; i++) {
    if (a[i] == "" || a[i] == ".") continue
    if (a[i] == "..") { if (k == 0) return ""; k--; continue }
    o[++k] = a[i]
  }
  p = ""; for (i = 1; i <= k; i++) p = p (i > 1 ? "/" : "") o[i]
  return p
}
function dirof(p) { if (index(p, "/") == 0) return ""; sub(/\/[^\/]*$/, "", p); return p }
function rel(from, to,   fa, ta, nf, nt, i, j, o) {
  nf = (from == "") ? 0 : split(from, fa, "/"); nt = split(to, ta, "/")
  i = 1; while (i <= nf && i <= nt && fa[i] == ta[i]) i++
  o = ""; for (j = i; j <= nf; j++) o = o "../"
  for (j = i; j <= nt; j++) o = o ta[j] (j < nt ? "/" : "")
  return o
}
# where an old path went: a moved file or directory, or a path inside a moved directory
function moved(p,   q, rest) {
  if (p in MV) return MV[p]
  q = p; rest = ""
  while (index(q, "/")) {
    rest = substr(q, length(dirof(q)) + 1) rest; q = dirof(q)
    if ((q in MV) && (q in MVDIR)) return MV[q] rest
  }
  return ""
}
BEGIN {
  while ((getline l < MAP) > 0) { split(l, f, "\t"); MV[f[1]] = f[2]; if (f[3] == "d") MVDIR[f[1]] = 1 }
  while ((getline l < EXISTS) > 0) EX[l] = 1
  od = dirof(OLD); nd = dirof(NEW); n = 0
}
NR == 1 && /^---[ \t]*$/ { fm = 1; print; next }
fm { if ($0 ~ /^(---|\.\.\.)[ \t]*$/) fm = 0; print; next }
/^<!-- chorus:items/ { gen = 1; print; next }
/^<!-- \/chorus:items/ { gen = 0; print; next }
gen { print; next }
{
  line = $0; out = ""
  while (match(line, /[A-Za-z0-9_.\/-]+/)) {
    pre = substr(line, 1, RSTART - 1); t = substr(line, RSTART, RLENGTH); line = substr(line, RSTART + RLENGTH)
    prev = (RSTART > 1) ? substr(pre, length(pre), 1) : ""
    tail = ""
    while (t ~ /[.,:;-]$/ && t !~ /\.md$/) { tail = substr(t, length(t)) tail; t = substr(t, 1, length(t) - 1) }
    slash = (t ~ /\/$/)
    r = ""
    if ((index(t, "/") || t ~ /\.md$/) && t !~ /^\// && prev != "~" && prev != ":" && prev != "@" && prev != "$" && t !~ /^https?/) {
      p = norm((od == "" ? "" : od "/") t)
      if (p != "" && (m = moved(p)) != "") r = rel(nd, m)
      else if (p != "" && OLD != NEW && (p in EX)) r = rel(nd, p)
      else {
        p = norm(t)
        if (p != "" && (m = moved(p)) != "") r = m
        else { p = norm("units/" t); if (p != "" && (m = moved(p)) != "") r = m }
        # the target of a Markdown link is relative to the document
        if (r != "" && prev == "(") r = rel(nd, r)
      }
      if (r != "") {
        if (slash && r !~ /\.md$/) r = r "/"
        if (r != t) { t = r; n++ }
      }
    }
    out = out pre t tail
  }
  print out line
}
END { print n >> COUNT }
'

_mg_links() {
  local f rel old new tmp n=0 changed=0
  local -a files=()
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/chorus-migrate.XXXXXX")
  : > "$tmp/map"
  local k
  for k in "${!MG_MOVED[@]}"; do
    printf '%s\t%s\t%s\n' "$k" "${MG_MOVED[$k]}" "$([[ -d "$FMT_SRC/${MG_MOVED[$k]}" || -d "$FMT_SRC/$k" ]] && echo d || echo f)" >> "$tmp/map"
  done
  for k in "${!MG_DIRS[@]}"; do printf '%s\t%s\tf\n' "$k" "${MG_DIRS[$k]}" >> "$tmp/map"; done
  printf '%s\n' "${MG_EXISTS[@]}" > "$tmp/exists"
  : > "$tmp/count"
  # every document but reports/ and MIGRATION.md; a moved one by its old path too
  local -A back=()
  for k in "${!MG_MOVED[@]}"; do back[${MG_MOVED[$k]}]="$k"; done
  for k in "${!MG_ORIGIN[@]}"; do back[$k]="${MG_ORIGIN[$k]}"; done
  while IFS= read -r -d '' f; do
    rel="${f#"$FMT_SRC"/}"
    files+=("$rel")
  done < <(find "$FMT_SRC" \( -name '.*' -o -name node_modules -o -path "$FMT_SRC/reports" \) -prune -o \
             -type f -name '*.md' ! -path "$FMT_SRC/MIGRATION.md" -print0 2>/dev/null)
  for rel in "${files[@]}"; do
    old="${back[$rel]:-$rel}" new="$rel"
    if $MG_DRY && [[ -n "${MG_MOVED[$rel]:-}" ]]; then old="$rel" new="${MG_MOVED[$rel]}"; fi
    awk -v MAP="$tmp/map" -v EXISTS="$tmp/exists" -v OLD="$old" -v NEW="$new" -v COUNT="$tmp/count" \
      "$_MG_AWK_LINKS" "$FMT_SRC/$rel" > "$tmp/out"
    if ! cmp -s "$tmp/out" "$FMT_SRC/$rel"; then
      changed=$(( changed + 1 ))
      MG_LINKED+=("$rel")
      $MG_DRY || cat "$tmp/out" > "$FMT_SRC/$rel"
    fi
  done
  while read -r k; do n=$(( n + k )); done < "$tmp/count"
  MG_COUNT_LINKS=$n MG_COUNT_LINKED=$changed
  rm -rf -- "$tmp"
}

# --- Step 5: MIGRATION.md, README ---------------------------------------------------------------

_mg_record() {
  local file="$FMT_SRC/MIGRATION.md" text row old id new kind st r a b c d
  local -a keep=()
  if [[ -f "$file" ]]; then
    mapfile -t keep < <(awk '/^\| `/ && !/^\| `[^`]*` \| `[^`]*` \|$/' "$file")
  fi
  text="---"$'\n'"type: note"$'\n'"title: \"Chorus format 2: the migration\""$'\n'"---"$'\n\n'
  text+="# The migration to chorus format 2"$'\n\n'
  text+="Written by \`chorus migrate\` ($MG_TODAY). Each plan's directory and each BACKLOG.md entry became an"$'\n'
  text+="item (FORMAT.md, beside chorus's README); its old name is its \`aka\`, so \`chorus show machines/09\`"$'\n'
  text+="finds it. Ids never change."$'\n\n'
  text+="## Items"$'\n\n'"| Was | Id | File | Kind | State |"$'\n'"|---|---|---|---|---|"$'\n'
  for row in "${keep[@]}"; do text+="$row"$'\n'; done
  for row in "${MG_ROWS[@]}"; do
    IFS="$US" read -r old id new kind st <<< "$row"
    old="${old//|/\\|}"
    text+="| \`$old\` | $id | [$new]($new) | $kind | $st |"$'\n'
  done
  if [[ ${#MG_MOVES[@]} -gt 0 ]]; then
    text+=$'\n'"## Files moved"$'\n\n'"| From | To |"$'\n'"|---|---|"$'\n'
    for row in "${MG_MOVES[@]}"; do text+="| \`${row%%"$US"*}\` | \`${row#*"$US"}\` |"$'\n'; done
  fi
  if [[ ${#MG_REVIEWS[@]} -gt 0 ]]; then
    text+=$'\n'"## For the person to review"$'\n\n'"The old status did not say plainly whether the work is done: each was given the state"$'\n'
    text+="in the last column. Correct an item's \`state\` where it is wrong."$'\n\n'"| Item | Was | Old status | State |"$'\n'"|---|---|---|---|"$'\n'
    for row in "${MG_REVIEWS[@]}"; do
      IFS="$US" read -r a b c d <<< "$row"
      c="${c//|/\\|}"
      text+="| $a | \`$b\` | ${c:0:160} | $d |"$'\n'
    done
  fi
  _mg_write MIGRATION.md "$text"
  if [[ -f "$FMT_SRC/README.md" ]] && ! grep -q '^chorus-format: ' "$FMT_SRC/README.md"; then
    $MG_DRY || printf '\nchorus-format: 2\n' >> "$FMT_SRC/README.md"
  fi
}

# --- Commits ----------------------------------------------------------------------------------

# Commit <message> with only <paths> (and the trailers given), when --commit and something there
# changed
_mg_commit() {
  local msg="$1"; shift
  $MG_COMMIT || return 0
  $MG_DRY && return 0
  [[ -n "$(git -C "$FMT_SRC" status --porcelain -- "$@" 2>/dev/null)" ]] || return 0
  git -C "$FMT_SRC" add -A -- "$@" || anfs_fail 1 "git add failed"
  local -a args=(-q -m "$msg")
  local t
  if [[ -n "${CLI_OPT[trailer]:-}" ]]; then
    local tr=""
    while IFS= read -r t; do [[ -z "$t" ]] || tr+="$t"$'\n'; done <<< "${CLI_OPT[trailer]}"
    args=(-q -m "$msg" -m "${tr%$'\n'}")
  fi
  git -C "$FMT_SRC" commit "${args[@]}" -- "$@" || anfs_fail 1 "git commit failed: $msg"
  anfs_item "$(git -C "$FMT_SRC" log -1 --format='%h %s' | cut -c1-90)" committed
}

# --- The command ------------------------------------------------------------------------------

_mg_cmd() {
  case "${CLI_OPT[to]:-2}" in
    2) ;;
    2.1) _mg21_cmd "$@"; return ;;
    *) cli_usage_err "--to: 2 (from format 1) or 2.1 (documents)" ;;
  esac
  [[ "${CLI_OPT[move]:-false}" != true ]] || cli_usage_err "--move: with --to 2.1"
  MG_DRY=${CLI_OPT[dry-run]:-false} MG_COMMIT=${CLI_OPT[commit]:-false}
  declare -gA MG_MOVED=() MG_DIRS=() MG_MAP=() MG_TAKEN=() MG_SLUG=() MG_KIND=() MG_ORIGIN=()
  MG_MOVES=() MG_ROWS=() MG_REVIEWS=() MG_NEWFILES=() MG_BACKLOG_FILES=() MG_LINKED=() MG_EXISTS=()
  MG_COUNT_PLANS=0 MG_COUNT_BACKLOG=0 MG_COUNT_UNITS=0 MG_COUNT_LINKS=0 MG_COUNT_LINKED=0
  _now; printf -v MG_TODAY '%(%Y-%m-%d)T' "$REPLY"
  _fmt_source "${1:-}"
  git -C "$FMT_SRC" rev-parse --git-dir >/dev/null 2>&1 ||
    anfs_fail 1 "$(anfs_display "$FMT_SRC"): not a git repository (the migration moves files with git mv)"
  [[ -d "$FMT_SRC/units" || -f "$FMT_SRC/BACKLOG.md" ]] ||
    anfs_fail 1 "$(anfs_display "$FMT_SRC"): no units/ or BACKLOG.md: nothing chorus format 1 to migrate"
  if $MG_COMMIT && ! $MG_DRY; then
    [[ -z "$(git -C "$FMT_SRC" status --porcelain -- units items BACKLOG.md MIGRATION.md 2>/dev/null)" ]] ||
      anfs_fail 1 "units/, items/, BACKLOG.md or MIGRATION.md have changes not committed: commit or put them aside first"
  fi
  # what MIGRATION.md maps keeps its id
  if [[ -f "$FMT_SRC/MIGRATION.md" ]]; then
    local old id
    while IFS=$'\t' read -r old id; do MG_MAP[$old]="$id"; MG_TAKEN[$id]=1; done < <(
      awk -F' \\| ' '/^\| `/ { o = $1; sub(/^\| `/, "", o); sub(/`$/, "", o); gsub(/\\\|/, "|", o); print o "\t" $2 }' "$FMT_SRC/MIGRATION.md")
  fi
  # the old tree, for paths relative to a moved document
  mapfile -t MG_EXISTS < <(cd "$FMT_SRC" && find . \( -name .git -o -path ./reports \) -prune -o -print | sed 's|^\./||' | grep -v '^\.$')
  _fmt_load
  FMT_PREFIX=""
  _fmt_prefix
  _mg_added_dates

  _mg_plans
  _mg_commit "chorus format 2: plans moved to items/ (git mv), their status mapped to state" units items
  _mg_backlog
  _mg_commit "chorus format 2: BACKLOG.md's entries split into items" items BACKLOG.md
  _mg_units
  _mg_commit "chorus format 2: units' front matter (type, id, state) and their generated item lists" units
  _mg_links
  [[ ${#MG_LINKED[@]} -eq 0 ]] || _mg_commit "chorus format 2: paths to moved plans and logs rewritten" "${MG_LINKED[@]}"
  local did=$(( MG_COUNT_PLANS + MG_COUNT_BACKLOG + MG_COUNT_UNITS + ${#MG_MOVES[@]} ))
  if (( did > 0 )); then
    _mg_record
    _mg_commit "chorus format 2: MIGRATION.md (old path → id) and README's format line" MIGRATION.md README.md
  fi

  local k kinds=""
  for k in plan bug idea task; do kinds+="${kinds:+, }${MG_KIND[$k]:-0} $k"; done
  if anfs_json_on; then
    anfs_result dry_run "$MG_DRY" units# "$MG_COUNT_UNITS" plans# "$MG_COUNT_PLANS" backlog# "$MG_COUNT_BACKLOG" \
      plan# "${MG_KIND[plan]:-0}" bug# "${MG_KIND[bug]:-0}" idea# "${MG_KIND[idea]:-0}" task# "${MG_KIND[task]:-0}" \
      moved# "${#MG_MOVES[@]}" links# "$MG_COUNT_LINKS" documents_linked# "$MG_COUNT_LINKED" review# "${#MG_REVIEWS[@]}"
    return 0
  fi
  if (( did == 0 && MG_COUNT_LINKS == 0 )); then
    anfs_info "$(anfs_display "$FMT_SRC"): nothing to migrate (chorus format 2 already)"
    return 0
  fi
  if $MG_DRY; then
    local row
    for row in "${MG_ROWS[@]}"; do
      IFS="$US" read -r old id k st _ <<< "$row"
      anfs_item "$old" "would be" "$k ${row##*"$US"}"
    done
  fi
  anfs_summary "$( $MG_DRY && echo "would migrate" || echo migrated) $(anfs_display "$FMT_SRC"): $MG_COUNT_UNITS units, $(( MG_COUNT_PLANS + MG_COUNT_BACKLOG )) items ($kinds; $MG_COUNT_PLANS from plans, $MG_COUNT_BACKLOG from BACKLOG.md), ${#MG_MOVES[@]} files moved, $MG_COUNT_LINKS paths rewritten in $MG_COUNT_LINKED documents, ${#MG_REVIEWS[@]} states to review (MIGRATION.md)"
  $MG_DRY || anfs_next "chorus lint $(anfs_display "$FMT_SRC")"
}

# --- To 2.1: documents typed by front matter (FORMAT.md 2.9) -------------------------------------

# A legacy status word of a living document (a note's, a guide's) as OKF's into REPLY: proposed, in
# progress and the like are draft; "" when it is one already, or says nothing chorus maps
_mg21_status_living() {
  local s="${1,,}"
  case "$s" in
    draft|stable|deprecated) REPLY="$s" ;;
    superseded*|deprecated*|obsolete*|historical*|replaced*|dropped*) REPLY=deprecated ;;
    done*|accepted*|adopted*|final*|current*) REPLY=stable ;;
    *) REPLY=draft ;;
  esac
}

# An ADR's status as MADR's into REPLY ("" none it could read)
_mg21_status_adr() {
  local s="${1,,}"
  s="${s#"${s%%[![:space:]]*}"}"
  case "$s" in
    accepted*|adopted*|decided*) REPLY=accepted ;;
    proposed*|draft*) REPLY=proposed ;;
    rejected*|declined*) REPLY=rejected ;;
    deprecated*) REPLY=deprecated ;;
    superseded*|replaced*) REPLY=superseded ;;
    *) REPLY="" ;;
  esac
}

# The date of <path>'s first commit (YYYY-MM-DD) into REPLY ("" none)
_mg21_first_date() {
  REPLY=$(git -C "$FMT_SRC" log --follow --diff-filter=A --format=%cs -- "$1" 2>/dev/null | tail -1)
}

# <file>'s text with its front matter made: ADD's lines (newline-separated, "key: value") first
# (after the --- of the front matter it has, or a new one), each key in DROP (space-separated)
# taken out, objective renamed description when RENAME=1; on stdout
_mg21_rewrite() {
  MG_ADD="$2" awk -v DROP=" $3 " -v RENAME="$4" '
    BEGIN { add = ENVIRON["MG_ADD"] }
    NR == 1 && /^---[ \t]*$/ { fm = 1; print; if (add != "") print add; next }
    NR == 1 { print "---"; if (add != "") print add; print "---"; print ""; print; next }
    fm && /^(---|\.\.\.)[ \t]*$/ { fm = 0; print; next }
    fm {
      if ($0 ~ /^[A-Za-z0-9_][A-Za-z0-9_.-]*[ \t]*:/) {
        k = $0; sub(/[ \t]*:.*$/, "", k); skip = (index(DROP, " " k " ") > 0)
        if (!skip && RENAME == 1 && k == "objective") { sub(/^objective/, "description") }
      }
      if (!skip) print
      next
    }
    { print }' "$1"
}

# chorus migrate --to 2.1 [dir] [-n] [--commit] [--move]
_mg21_cmd() {
  local p t i add drop rename v d st q n=0 moved=0 key mk sup date
  local dry=${CLI_OPT[dry-run]:-false} commit=${CLI_OPT[commit]:-false} move=${CLI_OPT[move]:-false}
  local -a changed=() rows=()
  _fmt_source "${1:-}"
  git -C "$FMT_SRC" rev-parse --git-dir >/dev/null 2>&1 ||
    anfs_fail 1 "$(anfs_display "$FMT_SRC"): not a git repository"
  _fmt_require_v2
  _fmt_load
  _doc_ready
  if $commit && ! $dry; then
    [[ -z "$(git -C "$FMT_SRC" status --porcelain 2>/dev/null)" ]] ||
      anfs_fail 1 "the source has changes not committed: commit or put them aside first (--commit commits only what it changes)"
  fi
  for p in ${DOCS[@]+"${DOCS[@]}"}; do
    t="${D_TYPE[$p]}" i="${D_DOC[$p]}"
    case "$t" in log|transcript) continue ;; esac
    add="" drop="" rename=0
    local -a what=()
    IFS="$US" read -r v st d mk sup <<< "${D_HEAD[$p]}"
    if [[ -z "${D_TYPED[$p]}" ]]; then add+="type: $t"$'\n'; what+=("type $t"); fi
    if [[ -z "${D_ATTKIND[$p]}" && -z "$(_doc_title_written "$p")" && -n "${D_H1[$p]}" ]]; then
      _mg_q "${D_H1[$p]}"; add+="title: $REPLY"$'\n'; what+=(title)
    fi
    if _fmt_in "$t" "$FMT_DOC_DATED" && [[ -z "${i:+$(_val "$i" date; printf '%s' "$REPLY")}" ]]; then
      if [[ "$t" == adr && -n "$d" ]]; then date="$d"
      elif [[ -n "$d" ]]; then date="$d"
      elif [[ -n "$v" ]]; then date="$v"
      else _mg21_first_date "$p"; date="$REPLY"
      fi
      if [[ -n "$date" ]]; then add+="date: $date"$'\n'; what+=("date $date"); fi
    fi
    # status: an ADR's from its lines; a living document's legacy words mapped; a snapshot's dropped
    local cur=""
    [[ -z "$i" ]] || { _val "$i" status; cur="$REPLY"; }
    if [[ "$t" == adr ]]; then
      if [[ -n "$cur" ]]; then _mg21_status_adr "$cur"; else _mg21_status_adr "$st"; fi
      if [[ -n "$REPLY" && "$REPLY" != "$cur" ]]; then
        [[ -z "$cur" ]] || drop+=" status"
        add+="status: $REPLY"$'\n'; what+=("status $REPLY")
      fi
      if [[ -n "$mk" && -z "${D_MAKERS[$p]}" ]]; then _mg_q "$mk"; add+="decision-makers: [$REPLY]"$'\n'; what+=(decision-makers); fi
      if [[ -n "$sup" && -z "${D_SUPERSEDES[$p]}" && "$sup" =~ \]\(([^\)#]+) ]]; then
        local s="${BASH_REMATCH[1]}" dir="${p%/*}"
        [[ "$s" == */* ]] || s="$dir/$s"
        if [[ -f "$FMT_SRC/$s" ]]; then add+="supersedes: [$s]"$'\n'; what+=(supersedes); fi
      fi
    elif [[ -n "$cur" ]]; then
      if _fmt_in "$t" "$FMT_DOC_SNAPSHOTS report"; then
        drop+=" status"; what+=("status dropped (was: $cur)")
      else
        _mg21_status_living "$cur"
        if [[ "$REPLY" != "$cur" ]]; then drop+=" status"; add+="status: $REPLY"$'\n'; what+=("status $REPLY (was: $cur)"); fi
      fi
    fi
    if [[ -n "$i" && -n "${DOC_VAL["$i$US"objective]+x}" ]]; then
      if [[ -z "${D_DESC[$p]}" ]]; then rename=1; what+=("objective made description"); else drop+=" objective"; what+=("objective dropped"); fi
    fi
    [[ ${#what[@]} -gt 0 ]] || continue
    n=$(( n + 1 ))
    changed+=("$p")
    local said
    said=$(IFS=,; printf '%s' "${what[*]}"); said="${said//,/, }"
    if $dry; then anfs_item "$p" "would write" "$said"; continue; fi
    _mg21_rewrite "$FMT_SRC/$p" "${add%$'\n'}" "$drop" "$rename" > "$FMT_SRC/$p.chorus-tmp" &&
      mv -- "$FMT_SRC/$p.chorus-tmp" "$FMT_SRC/$p" || anfs_fail 1 "cannot write $p"
    anfs_item "$p" written "$said"
  done
  # README: chorus-format: 2.1
  if [[ -f "$FMT_SRC/README.md" ]]; then
    _doc_declared
    if ! $FMT_V21; then
      if $dry; then anfs_item README.md "would write" "chorus-format: 2.1"
      else
        if grep -q '^chorus-format:' "$FMT_SRC/README.md"; then
          sed -i.chorus-bak 's/^chorus-format:.*$/chorus-format: 2.1/' "$FMT_SRC/README.md" && rm -f "$FMT_SRC/README.md.chorus-bak"
        else
          printf '\nchorus-format: 2.1\n' >> "$FMT_SRC/README.md"
        fi
        anfs_item README.md written "chorus-format: 2.1"
      fi
      changed+=(README.md)
    fi
  fi
  if $commit && ! $dry && [[ ${#changed[@]} -gt 0 ]]; then
    _mg21_commit "chorus format 2.1: documents typed by front matter" "${changed[@]}"
  fi
  # --move: a document whose type has a home, moved there (git mv), links to it rewritten
  if $move; then
    local home
    declare -gA MG_MOVED=() MG_DIRS=() MG_ORIGIN=()
    MG_MOVES=() MG_LINKED=() MG_EXISTS=() MG_DRY=$dry
    mapfile -t MG_EXISTS < <(cd "$FMT_SRC" && find . \( -name .git -o -path ./reports \) -prune -o -print | sed 's|^\./||' | grep -v '^\.$')
    for p in ${DOCS[@]+"${DOCS[@]}"}; do
      case "${D_TYPE[$p]}" in adr) home="$DOC_ADR_DIR" ;; standard) home="$DOC_STD_DIR" ;; *) continue ;; esac
      [[ "${p%/*}" != "$home" && -z "${D_ATTKIND[$p]}" ]] || continue
      [[ ! -e "$FMT_SRC/$home/${p##*/}" ]] || { anfs_warn "$p: $home/${p##*/} exists: not moved"; continue; }
      _mg_mv "$p" "$home/${p##*/}"
      moved=$(( moved + 1 ))
      anfs_item "$p" "$($dry && echo "would move" || echo moved)" "$home/${p##*/}"
    done
    if (( moved > 0 )); then
      _mg_links
      local l
      $dry || for l in ${MG_LINKED[@]+"${MG_LINKED[@]}"}; do anfs_item "$l" "links rewritten"; done
      if $commit && ! $dry; then
        local -a paths=()
        local row
        for row in "${MG_MOVES[@]}"; do paths+=("${row%%"$US"*}" "${row#*"$US"}"); done
        _mg21_commit "chorus format 2.1: documents moved to their type's home, links rewritten" "${paths[@]}" ${MG_LINKED[@]+"${MG_LINKED[@]}"}
      fi
    fi
  fi
  if anfs_json_on; then
    anfs_result dry_run "$dry" documents# "${#DOCS[@]}" written# "$n" moved# "$moved"
    return 0
  fi
  if (( n == 0 && moved == 0 )); then
    anfs_info "$(anfs_display "$FMT_SRC"): every document has its front matter (chorus format 2.1)"
    return 0
  fi
  anfs_summary "$($dry && echo "would migrate" || echo migrated) $(anfs_display "$FMT_SRC") to chorus format 2.1: $n of ${#DOCS[@]} documents given front matter$($move && printf ', %s moved' "$moved")"
  $dry || anfs_next "chorus lint $(anfs_display "$FMT_SRC"); a description (one sentence, what it concluded) on each over time"
}

# Commit <message> with only <paths> (git add -A of them; the trailers given)
_mg21_commit() {
  local msg="$1" t tr=""
  shift
  [[ -n "$(git -C "$FMT_SRC" status --porcelain -- "$@" 2>/dev/null)" ]] || return 0
  # a path moved away (git mv staged it) is not added again
  local -a here=()
  for t in "$@"; do [[ ! -e "$FMT_SRC/$t" ]] || here+=("$t"); done
  [[ ${#here[@]} -eq 0 ]] || git -C "$FMT_SRC" add -A -- "${here[@]}" || anfs_fail 1 "git add failed"
  local -a args=(-q -m "$msg")
  if [[ -n "${CLI_OPT[trailer]:-}" ]]; then
    while IFS= read -r t; do [[ -z "$t" ]] || tr+="$t"$'\n'; done <<< "${CLI_OPT[trailer]}"
    args+=(-m "${tr%$'\n'}")
  fi
  git -C "$FMT_SRC" commit "${args[@]}" -- "$@" || anfs_fail 1 "git commit failed: $msg"
  anfs_item "$(git -C "$FMT_SRC" log -1 --format='%h %s' | cut -c1-90)" committed
}
