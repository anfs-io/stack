#!/usr/bin/env bash
# chorus format 2: an item changed by a command, not by hand (anfs-zr85): chorus state, promote
# and set. Sourced by chorus for those commands only, after format.sh.
#
# Each one: reads the source (_fmt_source: --repo, --space), changes the one item's file (front matter
# and, for state and promote, its ## Log), written atomically; rewrites the generated list of the
# units whose list changed (chorus units sync's, those units only); commits the files with
# `git commit --only` and the trailer Chorus-Item: <id> (and --trailer's), unless --no-commit;
# then prints what it did, or with --json the result object (anfs_result). Exit 64 used wrongly,
# 1 otherwise (no such item, a refusal, git failing).

# The order keys are written in, for one that is added: after the last of those before it here
# that the item has, else before the front matter's end
# An item of a list set (after, tags): no space, quote, bracket, brace or #
FMT_WORD_RE='^[^][:space:]"'"'"'[{}#,]+$'
FMT_KEY_ORDER="type id title kind state unit priority assignee after needs repos tags created closed"

# <value> as a YAML scalar on stdout: plain when it is a plain word, else double-quoted
_fmt_yaml_scalar() {
  local v="$1"
  if [[ "$v" =~ ^[A-Za-z0-9_][A-Za-z0-9_./@+-]*$ && ! "${v,,}" =~ ^(true|false|null|yes|no|on|off)$ ]]; then
    printf '%s' "$v"
  else
    v="${v//\\/\\\\}"; v="${v//\"/\\\"}"
    printf '"%s"' "$v"
  fi
}

# The lines of <file> into FL (no newlines), and its front matter's closing line's index into
# FL_END; 1 when it has none
_fmt_lines() {
  local j
  mapfile -t FL < "$1"
  FL_END=-1
  [[ "${FL[0]:-}" =~ ^---[[:space:]]*$ ]] || return 1
  for (( j = 1; j < ${#FL[@]}; j++ )); do
    if [[ "${FL[$j]}" =~ ^(---|\.\.\.)[[:space:]]*$ ]]; then FL_END=$j; return 0; fi
  done
  return 1
}

# FL with front matter key <key> set to <line> (the whole line: "priority: 1"), or taken out when
# <line> is empty; its lines that go on (a block list, a block scalar, an indented value) go too
_fmt_fm_set() {
  local key="$1" new="$2" j k cur="" at=-1 p
  local -A start=() stop=()
  for (( j = 1; j < FL_END; j++ )); do
    if [[ "${FL[$j]}" =~ ^([A-Za-z0-9_][A-Za-z0-9_.-]*)[[:space:]]*: ]]; then
      [[ -z "$cur" ]] || stop[$cur]=$j
      cur="${BASH_REMATCH[1]}"; start[$cur]=$j
    elif [[ "${FL[$j]}" == "#"* ]]; then
      [[ -z "$cur" ]] || stop[$cur]=$j
      cur=""
    fi
  done
  [[ -z "$cur" ]] || stop[$cur]=$FL_END
  local -a out=()
  if [[ -n "${start[$key]:-}" ]]; then
    out=("${FL[@]:0:${start[$key]}}")
    [[ -z "$new" ]] || out+=("$new")
    out+=("${FL[@]:${stop[$key]}}")
  else
    [[ -n "$new" ]] || return 0
    # after the last key before it in FMT_KEY_ORDER that the item has
    if _fmt_in "$key" "$FMT_KEY_ORDER"; then
      for k in $FMT_KEY_ORDER; do
        [[ "$k" != "$key" ]] || break
        [[ -z "${stop[$k]:-}" ]] || at="${stop[$k]}"
      done
    fi
    (( at >= 0 )) || at=$FL_END
    out=("${FL[@]:0:$at}" "$new" "${FL[@]:$at}")
  fi
  FL=("${out[@]}")
  for (( p = 1; p < ${#FL[@]}; p++ )); do
    if [[ "${FL[$p]}" =~ ^(---|\.\.\.)[[:space:]]*$ ]]; then FL_END=$p; break; fi
  done
}

# FL with a line added to its ## Log (FORMAT.md 2.5: ### <date> entries, newest first): under
# today's entry when it is the newest, else a new entry; a ## Log section at the end when it has
# none
_fmt_log_add() {
  local text="$1" today j k n=${#FL[@]} fence=false log=-1
  _now; printf -v today '%(%Y-%m-%d)T' "$REPLY"
  for (( j = FL_END + 1; j < n; j++ )); do
    if [[ "${FL[$j]}" =~ ^[[:space:]]*(\`\`\`|~~~) ]]; then if $fence; then fence=false; else fence=true; fi; continue; fi
    $fence || [[ ! "${FL[$j]}" =~ ^##[[:space:]]+Log[[:space:]]*$ ]] || { log=$j; break; }
  done
  local -a out=()
  if (( log < 0 )); then
    out=("${FL[@]}")
    while [[ ${#out[@]} -gt 0 && -z "${out[-1]//[[:space:]]/}" ]]; do unset 'out[-1]'; done
    out+=("" "## Log" "" "### $today" "" "$text")
  else
    k=$(( log + 1 ))
    while (( k < n )) && [[ -z "${FL[$k]//[[:space:]]/}" ]]; do k=$(( k + 1 )); done
    if (( k < n )) && [[ "${FL[$k]}" =~ ^###[[:space:]]+$today([[:space:]]|$) ]]; then
      k=$(( k + 1 ))
      while (( k < n )) && [[ -z "${FL[$k]//[[:space:]]/}" ]]; do k=$(( k + 1 )); done
      out=("${FL[@]:0:$k}" "$text" "${FL[@]:$k}")
    else
      out=("${FL[@]:0:$(( log + 1 ))}" "" "### $today" "" "$text" "")
      out+=("${FL[@]:$k}")
      (( k < n )) || unset 'out[-1]'
    fi
  fi
  FL=("${out[@]}")
}

# Who changes it: the agent (CHORUS_AGENT), else the person (human:<user>)
_fmt_actor() { REPLY="${CHORUS_AGENT:-human:${USER:-$(id -un)}}"; }

# The item <ref> names, into W_ID and W_FILE (absolute), its lines into FL; a failure when it is
# none, or a unit
_fmt_write_open() {
  _fmt_source
  _fmt_require_v2
  _fmt_load
  _fmt_find "$1" && [[ "$FOUND" == item ]] ||
    anfs_fail_next "$EX_NOTFOUND" "chorus list" "$1: no item of $(anfs_display "$FMT_SRC") has that id or old name"
  W_ID="$REPLY" W_FILE="$FMT_SRC/${I_FILE[$REPLY]}" W_UNITS=() W_EXTRA=() W_COMMIT=""
  _fmt_lines "$W_FILE" || anfs_fail 1 "$(anfs_display "$W_FILE"): its front matter does not close"
}

# Write FL to the item's file, rewrite the lists of units <unit>... whose list changed (W_UNITS:
# their files), and commit them all with <message> (W_COMMIT: its short hash)
_fmt_write_close() {
  local msg="$1" u file lines
  shift
  anfs_write_atomic "$W_FILE" "$(printf '%s\n' "${FL[@]}")"$'\n' || anfs_fail 1 "cannot write $(anfs_display "$W_FILE")"
  # the units' lists, read again from what was written
  _fmt_load
  local -A seen=()
  for u in "$@"; do
    [[ -n "$u" && -z "${seen[$u]:-}" && -n "${U_FILE[$u]:-}" ]] || continue
    seen[$u]=1
    file="$FMT_SRC/${U_FILE[$u]}"
    _fmt_unit_block "$u"; lines="$REPLY"
    if _fmt_unit_current "$file" && [[ "$REPLY" == "$lines" ]]; then continue; fi
    anfs_write_atomic "$file" "$(_fmt_unit_rewrite "$file" "$lines")"$'\n' || anfs_fail 1 "cannot write $(anfs_display "$file")"
    W_UNITS+=("$file")
  done
  [[ "${CLI_OPT[no-commit]:-false}" != true ]] || return 0
  if ! git -C "$FMT_SRC" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    anfs_warn "$(anfs_display "$FMT_SRC") is not a git repository: nothing committed"
    return 0
  fi
  local -a paths=("$W_FILE")
  for u in ${W_UNITS[@]+"${W_UNITS[@]}"} ${W_EXTRA[@]+"${W_EXTRA[@]}"}; do
    _fmt_in "$u" "${paths[*]}" || paths+=("$u")
  done
  local tr="Chorus-Item: $W_ID" t
  if [[ -n "${CLI_OPT[trailer]:-}" ]]; then
    while IFS= read -r t; do [[ -z "$t" ]] || tr+=$'\n'"$t"; done <<< "${CLI_OPT[trailer]}"
  fi
  [[ -z "${CLI_OPT[message]:-}" ]] || msg="${CLI_OPT[message]}"
  git -C "$FMT_SRC" add -- "${paths[@]}" || anfs_fail 1 "git add failed in $(anfs_display "$FMT_SRC")"
  git -C "$FMT_SRC" commit -q --only -m "$msg" -m "$tr" -- "${paths[@]}" >/dev/null ||
    anfs_fail 1 "git commit failed in $(anfs_display "$FMT_SRC"): the file is written, not committed"
  W_COMMIT=$(git -C "$FMT_SRC" rev-parse --short HEAD)
}

# What was done: the text (a line, the commit) or the result object
_fmt_write_said() {
  local what="$1" field="$2" from="$3" to="$4" u units=""
  for u in ${W_UNITS[@]+"${W_UNITS[@]}"}; do units+="$u"$'\n'; done
  if anfs_json_on; then
    anfs_result id "$W_ID" path "$W_FILE" field "$field" from "$from" to "$to" commit "$W_COMMIT" "units[]" "$units"
    return 0
  fi
  anfs_info "$W_ID: $what"
  [[ -z "$W_COMMIT" ]] || anfs_info "committed $W_COMMIT (Chorus-Item: $W_ID)"
}

# The branches holding item <id>'s commits not merged ("repo:branch", comma-separated) into REPLY
_fmt_unmerged_branches() {
  local id="$1" rec repo sha m r out="" b
  local -a recs=() repos=()
  local -A path=()
  IFS="$RS" read -ra repos <<< "${P_RCANON[$FMT_PI]}"
  for r in "${repos[@]}"; do path[${r##*/}]="$r"; done
  IFS="$GS" read -ra recs <<< "${PG_COMMITS[$id]:-}" || true
  for rec in "${recs[@]}"; do
    [[ -n "$rec" ]] || continue
    IFS="$US" read -r repo sha m _ <<< "$rec"
    [[ "$m" == open && -n "${path[$repo]:-}" ]] || continue
    while read -r b; do
      [[ -n "$b" && ", $out, " != *", $repo:$b, "* ]] || continue
      out+="${out:+, }$repo:$b"
    done < <(git -C "${path[$repo]}" branch --format='%(refname:short)' --contains "$sha" 2>/dev/null)
  done
  REPLY="$out"
}

# chorus state <id> <draft|ready|done|dropped> [--note TEXT]
_fmt_cmd_state() {
  local ref="$1" to="$2" note="${CLI_OPT[note]:-}" from today line
  _fmt_in "$to" "$FMT_STATES" || cli_usage_err "a state is one of: $FMT_STATES"
  [[ "$note" != *$'\n'* ]] || cli_usage_err "--note: one line"
  _fmt_write_open "$ref"
  from="${I_STATE[$W_ID]}"
  if [[ "$from" == "$to" ]]; then
    anfs_info "$W_ID is $to already: nothing changed"
    if anfs_json_on; then anfs_result id "$W_ID" path "$W_FILE" field state from "$from" to "$to" commit "" "units[]" ""; fi
    return 0
  fi
  if [[ "$to" == done ]]; then
    _fmt_progress
    if (( ${PG_OPEN[$W_ID]:-0} > 0 )); then
      _fmt_unmerged_branches "$W_ID"
      anfs_fail 1 "$W_ID: not done: ${PG_OPEN[$W_ID]} of its commits are on a branch not merged (${REPLY:-unknown}); merge it first (chorus lint's unmerged rule)"
    fi
  fi
  _now; printf -v today '%(%Y-%m-%d)T' "$REPLY"
  _fmt_fm_set state "state: $to"
  case "$to" in
    done|dropped) _fmt_fm_set closed "closed: $today" ;;
    *) _fmt_fm_set closed "" ;;
  esac
  _fmt_actor
  line="- state: ${from:-none} → $to ($REPLY)${note:+: $note}"
  _fmt_log_add "$line"
  _fmt_write_close "$W_ID: $to${note:+: $note}" "${I_UNIT[$W_ID]}"
  _fmt_write_said "state $from → $to" state "$from" "$to"
}

# chorus promote <id>: kind plan, and the plan's sections it lacks, below its body. A catalog's
# row (<unit>#<slug>) with no item: _fmt_promote_row
_fmt_cmd_promote() {
  local ref="$1" from j sec today
  if [[ "$ref" == *#* && "$ref" != */* ]]; then _fmt_promote_row "$ref"; return; fi
  _fmt_write_open "$ref"
  from="${I_KIND[$W_ID]}"
  local -A has=()
  for (( j = FL_END + 1; j < ${#FL[@]}; j++ )); do
    [[ ! "${FL[$j]}" =~ ^##[[:space:]]+(Spec|Plan|Tasks|Log)[[:space:]]*$ ]] || has[${BASH_REMATCH[1]}]=1
  done
  if [[ "$from" == plan && -n "${has[Spec]:-}" && -n "${has[Plan]:-}" && -n "${has[Tasks]:-}" ]]; then
    anfs_info "$W_ID is a plan already, with its sections: nothing changed"
    if anfs_json_on; then anfs_result id "$W_ID" path "$W_FILE" field kind from "$from" to plan commit "" "units[]" ""; fi
    return 0
  fi
  _fmt_fm_set kind "kind: plan"
  local -a add=()
  while [[ ${#FL[@]} -gt 0 && -z "${FL[-1]//[[:space:]]/}" ]]; do unset 'FL[-1]'; done
  # the sections go before an ## Log it has (a log stays last), else at the end
  local logat=-1
  for (( j = FL_END + 1; j < ${#FL[@]}; j++ )); do
    [[ ! "${FL[$j]}" =~ ^##[[:space:]]+Log[[:space:]]*$ ]] || { logat=$j; break; }
  done
  [[ -n "${has[Spec]:-}" ]] || add+=("## Spec" "" "Acceptance (to write): When ..., the tool shall ..." "")
  [[ -n "${has[Plan]:-}" ]] || add+=("## Plan" "" "(to write: the approach, the files to read first, the test spec)" "")
  [[ -n "${has[Tasks]:-}" ]] || add+=("## Tasks" "" "- [ ] T001 (to write)" "")
  if (( logat >= 0 )); then
    FL=("${FL[@]:0:$logat}" "${add[@]}" "${FL[@]:$logat}")
  else
    FL+=("" "${add[@]}")
    unset 'FL[-1]'
  fi
  _fmt_actor
  _fmt_log_add "- promoted: kind ${from:-none} → plan ($REPLY)"
  _fmt_write_close "$W_ID: promoted to a plan" "${I_UNIT[$W_ID]}"
  _fmt_write_said "promoted: kind $from → plan" kind "$from" plan
}

# chorus set <id> <field> <value>: priority, assignee, unit, after, tags. An empty value (or -)
# takes the field out
_fmt_cmd_set() {
  local ref="$1" field="$2" value="${3-}" from line a v units=()
  local -a list=()
  [[ "$value" != - ]] || value=""
  case "$field" in
    priority) [[ -z "$value" || "$value" =~ ^[0-4]$ ]] || cli_usage_err "priority: 0 (highest) to 4" ;;
    assignee) [[ "$value" != *$'\n'* ]] || cli_usage_err "assignee: one line" ;;
    unit) [[ -z "$value" || "$value" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || cli_usage_err "unit: a unit's id" ;;
    after|tags)
      IFS=',' read -ra list <<< "$value" || true
      value=""
      for a in "${list[@]}"; do
        a="${a#"${a%%[![:space:]]*}"}" a="${a%"${a##*[![:space:]]}"}"
        [[ -n "$a" ]] || continue
        [[ "$a" =~ $FMT_WORD_RE ]] || cli_usage_err "$field: '$a': no spaces, quotes, brackets or #"
        _fmt_in "$a" "$value" || value+="${value:+ }$a"
      done ;;
    *) cli_usage_err "a field set is one of: priority assignee unit after tags" ;;
  esac
  _fmt_write_open "$ref"
  case "$field" in
    priority) from="${I_PRIORITY[$W_ID]}" ;;
    assignee) from="${I_ASSIGNEE[$W_ID]}" ;;
    unit) from="${I_UNIT[$W_ID]}"
      [[ -z "$value" || -n "${U_FILE[$value]:-}" ]] || anfs_fail_next 1 "chorus units list" "unit $value: no such unit"
      units=("$from" "$value") ;;
    after) from="${I_AFTER[$W_ID]}"
      # each an item of the store (an old name resolved to its id) or of another store on this
      # machine (anfs-rbv2c: <store id>:<id>, or an id whose prefix is another store's)
      v=""
      for a in $value; do
        _gr_after_entry "$a"
        [[ "$REPLY" != "$W_ID" ]] || anfs_fail 1 "after: $a is the item itself"
        _fmt_in "$REPLY" "$v" || v+="${v:+ }$REPLY"
      done
      value="$v"
      # [lint: cycle], refused at write as beads refuses one
      ! _gr_would_cycle "$W_ID" "$value" ||
        anfs_fail 1 "after: a cycle: $W_ID after $REPLY: no order could finish them" ;;
    tags) from="${I_TAGS[$W_ID]}" ;;
  esac
  if [[ "$from" == "$value" ]]; then
    anfs_info "$W_ID: $field is ${value:-unset} already: nothing changed"
    if anfs_json_on; then anfs_result id "$W_ID" path "$W_FILE" field "$field" from "$from" to "$value" commit "" "units[]" ""; fi
    return 0
  fi
  line=""
  if [[ -n "$value" ]]; then
    case "$field" in
      priority|unit) line="$field: $value" ;;
      assignee) line="assignee: $(_fmt_yaml_scalar "$value")" ;;
      after|tags) line="$field: [${value// /, }]" ;;
    esac
  fi
  _fmt_fm_set "$field" "$line"
  _fmt_write_close "$W_ID: $field ${value:-unset}" ${units[@]+"${units[@]}"}
  _fmt_write_said "$field ${from:-unset} → ${value:-unset}" "$field" "$from" "$value"
}

# chorus promote <unit>#<slug>: the row becomes an item (FORMAT.md 2.7), a plan: its title the
# feature, its Spec the row's What, its unit, priority, area tag (one the unit declares), deferred,
# state done for a ✓ row, and aka the slug (so a Chorus-Item: <unit>#<slug> trailer stays its); the
# row's Item cell then names it. One commit: the item, the catalog, the unit's list
_fmt_promote_row() {
  local ref="$1" r u id file title today state tags="" line cat q
  _fmt_source
  _fmt_require_v2
  _fmt_load
  _fmt_rows_load
  r="${ROW_OF[$ref]:-}"
  [[ -n "$r" ]] || anfs_fail_next "$EX_NOTFOUND" "chorus features ${ref%%#*}" "$ref: no row of a feature catalog has that slug"
  if [[ -n "${R_ITEM[$r]}" ]]; then
    anfs_fail_next 1 "chorus promote ${R_ITEM[$r]}" "$ref is ${R_ITEM[$r]} already (its Item cell)"
  fi
  if [[ -n "${AKA[$ref]:-}" ]]; then
    anfs_fail_next 1 "chorus show ${AKA[$ref]}" "$ref is ${AKA[$ref]}'s old name already: name it in the row's Item cell"
  fi
  (( ${R_ITEMCOL[$r]:-0} > 0 )) ||
    anfs_fail 1 "${R_FILE[$r]}:${R_LINE[$r]}: its table has no Item column, where the item is named: add one (| Item |)"
  u="${R_UNIT[$r]}" title="${R_FEATURE[$r]}"
  [[ ${#title} -le 100 ]] || title="${title:0:97}..."
  _fmt_new_id; id="$REPLY"
  _fmt_slug "$title"
  file="$FMT_SRC/items/$id-$REPLY.md"
  _now; printf -v today '%(%Y-%m-%d)T' "$REPLY"
  state=draft
  [[ -z "${R_DONE[$r]}" ]] || state=done
  [[ -z "${R_AREATAG[$r]}" ]] || ! _fmt_in "${R_AREATAG[$r]}" "${U_TAGS[$u]:-}" || tags="${R_AREATAG[$r]}"
  [[ -z "${R_DEFER[$r]}" ]] || tags+="${tags:+ }deferred"
  q="${title//\\/\\\\}"; q="${q//\"/\\\"}"
  FL=("---" "type: item" "id: $id" "title: \"$q\"" "kind: plan" "state: $state" "unit: $u")
  [[ -z "${R_PRIO[$r]}" ]] || FL+=("priority: ${R_PRIO[$r]}")
  [[ -z "$tags" ]] || FL+=("tags: [${tags// /, }]")
  FL+=("aka: [\"$ref\"]" "created: $today")
  [[ "$state" != done ]] || FL+=("closed: $today")
  if [[ -n "${CHORUS_AGENT:-}" ]]; then _now; _rp_iso_now "$REPLY"; FL+=("generated: {by: $CHORUS_AGENT, at: \"$REPLY\"}"); fi
  FL+=("---" "" "# $title" "" "## Spec" "" "${R_WHAT[$r]:-(to write)}" "")
  [[ -z "${R_REF[$r]}" ]] || FL+=("Surveyed from: ${R_REF[$r]}." "")
  FL+=("Row ${R_N[$r]} of [$u's feature catalog](../${R_FILE[$r]}) (\`$ref\`)." ""
       "Acceptance (to write): When ..., the tool shall ..." "" "## Plan" "" "(to write: the approach, the files to read first, the test spec)" ""
       "## Tasks" "" "- [ ] T001 (to write)")
  _fmt_lines_end
  _fmt_actor
  _fmt_log_add "- promoted from the catalog's row $ref ($REPLY)"
  # the row's Item cell
  cat="$FMT_SRC/${R_FILE[$r]}"
  line=$(_fmt_row_with_item "$cat" "${R_LINE[$r]}" "${R_ITEMCOL[$r]}" "[$id](../items/${file##*/})") ||
    anfs_fail 1 "${R_FILE[$r]}:${R_LINE[$r]}: the row could not be read again"
  anfs_write_atomic "$cat" "$line"$'\n' || anfs_fail 1 "cannot write $(anfs_display "$cat")"
  W_ID="$id" W_FILE="$file" W_UNITS=() W_EXTRA=("$cat") W_COMMIT=""
  _fmt_write_close "$id: promoted from $ref" "$u"
  _fmt_write_said "promoted from $ref" kind "" plan
}

# FL_END for FL as built (its front matter's closing line)
_fmt_lines_end() {
  local j
  for (( j = 1; j < ${#FL[@]}; j++ )); do [[ "${FL[$j]}" != --- ]] || { FL_END=$j; return 0; }; done
}

# <file>'s text with line <n>'s cell <k> (a table row's, from 1) set to <text>, on stdout
_fmt_row_with_item() {
  FMT_T="$4" awk -v N="$2" -v K="$3" '
    BEGIN { T = ENVIRON["FMT_T"] }
    FNR == N {
      line = $0; gsub(/\\\|/, "\001", line)
      lead = line; sub(/\|.*/, "", lead)
      rest = substr(line, length(lead) + 2)
      n = split(rest, c, "|")
      if (K > n) exit 1
      c[K] = " " T " "
      out = lead "|" c[1]
      for (i = 2; i <= n; i++) out = out "|" c[i]
      gsub(/\001/, "\\|", out)
      print out; next
    }
    { print }' "$1"
}

# chorus verify <id> [--note text]: the person's review of an item (FORMAT.md 2.1's verified): a
# {by, at} entry added to its verified: list (a block list; one is begun when it has none). The
# person's, never an agent's: refused under CHORUS_AGENT (77), as chorus skip is. One commit
_fmt_cmd_verify() {
  local ref="$1" by at j start=-1 stop=-1 entry
  if [[ -n "${CHORUS_AGENT:-}" ]]; then
    anfs_fail 77 "verify is the person's review of what an agent wrote: an agent ($CHORUS_AGENT) does not verify; ask the person to run it"
  fi
  _fmt_write_open "$ref"
  by="${CLI_OPT[by]:-human:${USER:-$(id -un)}}"
  [[ "$by" =~ ^[A-Za-z0-9_][A-Za-z0-9_.:@/+-]*$ ]] || cli_usage_err "--by: an actor (human:<id>, <harness>/<version>)"
  _now; _rp_iso_now "$REPLY"; at="$REPLY"
  entry="  - {by: $by, at: \"$at\"}"
  for (( j = 1; j < FL_END; j++ )); do
    if (( start < 0 )); then
      [[ "${FL[$j]}" =~ ^verified[[:space:]]*: ]] && start=$j
      continue
    fi
    [[ "${FL[$j]}" =~ ^[[:space:]] ]] || { stop=$j; break; }
  done
  (( start < 0 || stop >= 0 )) || stop=$FL_END
  if (( start < 0 )); then
    FL=("${FL[@]:0:$FL_END}" "verified:" "$entry" "${FL[@]:$FL_END}")
  elif [[ "${FL[$start]}" =~ ^verified[[:space:]]*:[[:space:]]*$ ]]; then
    FL=("${FL[@]:0:$stop}" "$entry" "${FL[@]:$stop}")
  else
    anfs_fail 1 "$W_ID: its verified: is not a block list (verified:, then - {by, at} lines): change it by hand"
  fi
  _fmt_lines_end
  _fmt_write_close "$W_ID: verified by $by${CLI_OPT[note]:+: ${CLI_OPT[note]}}"
  _fmt_write_said "verified by $by" verified "" "$at"
}
