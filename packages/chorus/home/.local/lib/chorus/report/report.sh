#!/usr/bin/env bash
# chorus report: what was done over a period, for three readers (anfs-io/docs,
# units/workflow/01-report). Sourced by chorus for its report commands; it belongs to the workflow
# package (units/chorus.md decision 14, its name open question 6) and moves there when that exists.
#
#   facts      gathered with no AI, for a period, from this machine's checkouts: the project's
#              governed repos (their default branch's commits, version bumps, unmerged branches),
#              its source (the docs: plans whose status changed, ROADMAP lines ticked, BACKLOG
#              entries added and done, decisions, notes and reviews, what waits on the person,
#              DELIVERABLE.md's milestones) and the event log (anfs events ls). No bus.
#   narrative  CHORUS_REPORT_NARRATIVE (a shell command line: the prompt on stdin, the report's
#              body in Markdown on stdout), by default Claude Code headless (claude -p), with the
#              facts, the kind's spec (report/<kind>.md here) and the previous report of the kind
#              as the example of its format.
#   checks     no internals in the summary and direction reports (tools, hosts, addresses, paths,
#              commits, versions, plans, against the facts' identifiers); every commit, version
#              and plan a report names is in the facts; direction: no percentages, every milestone.
#
# The period: [start, end). The start is the end of the previous report of the same kind of the
# same project (reports.jsonl, STATE), so there is no gap and no overlap; --since and --until
# override it. Times are local (TZ); the file name carries the end.
#
# Needs chorus's own functions (_projects_load, _locate, _now, ...), git and jq. The bash floor.

REPORT_KINDS="tech summary direction"
REPORT_STATE="$CHORUS_STATE_HOME/reports.jsonl"
REPORT_SPECS="${CHORUS_LIB:-$ANFS_LIB_ROOT/chorus}/report"
REPORT_DEFAULT_NARRATIVE='claude -p --safe-mode --tools "" --no-session-persistence'

# --- Time -------------------------------------------------------------------------------------

# Days from 1970-01-01 to <y> <m> <d> (proleptic Gregorian) into REPLY
_rp_days() {
  local y=$1 m=$2 d=$3 era yoe doy doe
  (( m <= 2 )) && y=$(( y - 1 ))
  era=$(( (y >= 0 ? y : y - 399) / 400 ))
  yoe=$(( y - era * 400 ))
  doy=$(( (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1 ))
  doe=$(( yoe * 365 + yoe / 4 - yoe / 100 + doy ))
  REPLY=$(( era * 146097 + doe - 719468 ))
}

# The local zone's offset from UTC at <epoch>, in seconds, into REPLY
_rp_offset() {
  local z
  printf -v z '%(%z)T' "$1"
  _rp_zone_secs "$z"
}

# A zone written Z, +08, +0800 or +08:00 as seconds east of UTC into REPLY
_rp_zone_secs() {
  local z="${1//:/}" sign=1
  if [[ "$z" == Z || "$z" == z ]]; then REPLY=0; return 0; fi
  [[ "$z" == -* ]] && sign=-1
  z="${z#[+-]}"
  [[ ${#z} -eq 2 ]] && z+="00"
  REPLY=$(( sign * (10#${z:0:2} * 3600 + 10#${z:2:2} * 60) ))
}

# The local zone at <epoch> as a report writes it (+08, +05:30, -03) into REPLY
_rp_tz() {
  local z
  printf -v z '%(%z)T' "$1"
  if [[ "${z:3:2}" == 00 ]]; then REPLY="${z:0:3}"; else REPLY="${z:0:3}:${z:3:2}"; fi
}

# <text> as epoch seconds into REPLY; 1 when it is no time this reads:
#   now; 30m, 12h, 2d, 1w (that long ago); YYYY-MM-DD (local midnight); YYYY-MM-DD[T ]HH:MM[:SS];
#   either followed by a zone (Z, +08, +0800, +08:00; a space before it allowed), else local time;
#   and a Period line's "15 Dec 2026, 13:05" with an optional "(+08)"
_rp_when() {
  local t="$1" now n u y mo d h=0 mi=0 s=0 z="" re utc
  _now; now="$REPLY"
  if [[ "$t" == now ]]; then REPLY="$now"; return 0; fi
  if [[ "$t" =~ ^([0-9]+)([mhdw])$ ]]; then
    n="${BASH_REMATCH[1]}"
    case "${BASH_REMATCH[2]}" in m) u=60 ;; h) u=3600 ;; d) u=86400 ;; w) u=604800 ;; esac
    REPLY=$(( now - 10#$n * u )); return 0
  fi
  re='^([0-9]{4})-([0-9]{2})-([0-9]{2})([T ]([0-9]{2}):([0-9]{2})(:([0-9]{2}))?)?[ ]*(Z|[+-][0-9]{2}(:?[0-9]{2})?)?$'
  if [[ "$t" =~ $re ]]; then
    y="${BASH_REMATCH[1]}" mo=$(( 10#${BASH_REMATCH[2]} )) d=$(( 10#${BASH_REMATCH[3]} ))
    [[ -z "${BASH_REMATCH[5]}" ]] || h=$(( 10#${BASH_REMATCH[5]} )) mi=$(( 10#${BASH_REMATCH[6]} ))
    [[ -z "${BASH_REMATCH[8]}" ]] || s=$(( 10#${BASH_REMATCH[8]} ))
    z="${BASH_REMATCH[9]}"
  else
    re='^([0-9]{1,2}) ([A-Z][a-z]{2}) ([0-9]{4}), ([0-9]{2}):([0-9]{2})( \(([+-][0-9]{2}(:?[0-9]{2})?|Z)\))?$'
    [[ "$t" =~ $re ]] || return 1
    local months=" Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec" rest
    rest="${months%% "${BASH_REMATCH[2]}"*}"
    [[ "$rest" != "$months" ]] || return 1
    mo=$(( (${#rest} + 4) / 4 ))
    d=$(( 10#${BASH_REMATCH[1]} )) y="${BASH_REMATCH[3]}"
    h=$(( 10#${BASH_REMATCH[4]} )) mi=$(( 10#${BASH_REMATCH[5]} )) z="${BASH_REMATCH[7]}"
  fi
  (( mo >= 1 && mo <= 12 && d >= 1 && d <= 31 && h < 24 && mi < 60 && s < 60 )) || return 1
  _rp_days "$((10#$y))" "$mo" "$d"
  utc=$(( REPLY * 86400 + h * 3600 + mi * 60 + s ))
  if [[ -n "$z" ]]; then
    _rp_zone_secs "$z"; REPLY=$(( utc - REPLY ))
  else
    # local: the offset at the guess, then at the answer (a change of offset between them)
    _rp_offset "$utc"; local g=$(( utc - REPLY ))
    _rp_offset "$g"; REPLY=$(( utc - REPLY ))
  fi
}

# <epoch> in <strftime format>, local, C locale, into REPLY
_rp_fmt() {
  local LC_ALL=C
  printf -v REPLY "%($2)T" "$1"
}

# The Period line of [<start>, <end>) into REPLY: **Period: 15 Dec 2026, 13:05 → 15 Dec 2026, 18:00 (+08)**
_rp_period_line() {
  local a b
  _rp_fmt "$1" '%d %b %Y, %H:%M'; a="${REPLY#0}"
  _rp_fmt "$2" '%d %b %Y, %H:%M'; b="${REPLY#0}"
  _rp_tz "$2"
  REPLY="**Period: $a → $b ($REPLY)**"
}

# <epoch> as ISO 8601 with the local offset into REPLY
_rp_iso() {
  local z
  _rp_fmt "$1" '%Y-%m-%dT%H:%M:%S%z'
  z="${REPLY: -5}"
  REPLY="${REPLY%?????}${z:0:3}:${z:3:2}"
}

# --- The project and the state ----------------------------------------------------------------

# The store a report is for into RP_I (its index), RP_NAME, RP_DOCS (its source): --store's,
# else the current directory's, else the only one
_rp_project() {
  local name="${1:-}" i n=0 only=""
  _projects_load
  if [[ -n "$name" ]]; then
    _project_index "$name" || anfs_fail_next "$EX_NOTFOUND" "chorus store list" "$name: no such store"
    RP_I="$REPLY"
  elif _project_here; then
    RP_I="$REPLY"
  else
    for i in "${!P_NAME[@]}"; do
      [[ "${P_STATUS[$i]}" == ok ]] || continue
      n=$(( n + 1 )) only="$i"
    done
    [[ $n -eq 1 ]] || {
      [[ $n -eq 0 ]] && anfs_fail_next 69 "chorus store list" "chorus finds no docs store here (a space's repository of role docs): a report is of a store"
      cli_usage_err "which store? --store NAME (chorus store list)"
    }
    RP_I="$only"
  fi
  RP_NAME="${P_NAME[$RP_I]}" RP_DOCS="${P_SCANON[$RP_I]}"
}

# The directory reports are written to into RP_REPORTS: CHORUS_REPORT_DIR, relative to the
# project's source unless absolute
_rp_dir() {
  if _expand "${CHORUS_REPORT_DIR:-reports}"; then RP_REPORTS="$REPLY"; else RP_REPORTS="$RP_DOCS/$REPLY"; fi
}

# The end (epoch) of the last report of <kind> of the project into REPLY; 1 when there is none
_rp_last_end() {
  local kind="$1" out
  REPLY=""
  [[ -f "$REPORT_STATE" ]] || return 1
  out=$(jq -r --arg p "$RP_NAME" --arg k "$kind" \
    'select(.project == $p and .kind == $k) | .end_epoch' "$REPORT_STATE" 2>/dev/null | sort -n | tail -1)
  [[ "$out" =~ ^[0-9]+$ ]] || return 1
  REPLY="$out"
}

# The period of <kind> into RP_START, RP_END: --since/--until's, else the last report's end → now
_rp_period() {
  local kind="$1" since="${CLI_OPT[since]:-}" until="${CLI_OPT[until]:-}"
  if [[ -n "$until" ]]; then
    _rp_when "$until" || cli_usage_err "--until $until: not a time (now, 2d, 2026-12-15, 2026-12-15 13:05 +08)"
    RP_END="$REPLY"
  else
    _now; RP_END=$(( REPLY - REPLY % 60 ))
  fi
  if [[ -n "$since" ]]; then
    _rp_when "$since" || cli_usage_err "--since $since: not a time (now, 2d, 2026-12-15, 2026-12-15 13:05 +08)"
    RP_START="$REPLY"
  elif [[ -n "$kind" ]] && _rp_last_end "$kind"; then
    RP_START="$REPLY"
  else
    anfs_fail_next 64 "chorus report ${kind:-facts} --since 2026-12-15 (or -i)" \
      "no previous ${kind:+$kind }report of $RP_NAME to start from: give --since"
  fi
  (( RP_START < RP_END )) || anfs_fail 64 "the period is empty: its start is not before its end"
}

# --- Facts ------------------------------------------------------------------------------------

# One repo's facts as a JSON object on stdout: <label> <dir> <start> <end> <units json>
_rp_repo_facts() {
  local label="$1" dir="$2" start="$3" end="$4" units="$5" ref commits versions branches b t ahead subj
  if [[ ! -d "$dir" ]] || ! _locate "$dir" || [[ "$L_TOP" != "$(cd -P "$dir" && pwd -P)" ]]; then
    jq -n --arg r "$label" --arg p "$dir" '{repo:$r, path:$p, status:"missing", commits:[], versions:[], branches:[]}'
    return 0
  fi
  ref="$L_DEFAULT"
  git -C "$dir" show-ref -q --verify "refs/heads/$ref" 2>/dev/null || ref=HEAD
  commits=$(git -C "$dir" log "$ref" --since="@$(( start - 1 ))" --until="@$end" --no-color \
    --format='%x1e%H%x1f%h%x1f%ct%x1f%an%x1f%s%x1f%b%x1f' --name-only 2>/dev/null |
    jq -Rs --arg repo "$label" --argjson s "$start" --argjson e "$end" --argjson units "$units" "$_RP_JQ_COMMITS")
  versions=$(git -C "$dir" log "$ref" --since="@$(( start - 1 ))" --until="@$end" --no-color --no-ext-diff \
    --no-renames -U0 -p --format='%x1e%H%x1f%ct' -- '*package.yml' '*stack.yml' 2>/dev/null | awk "$_RP_AWK_VERSIONS" |
    jq -Rn --arg repo "$label" --argjson s "$start" --argjson e "$end" '[inputs | split("\t") |
      select((.[1]|tonumber) >= $s and (.[1]|tonumber) < $e) |
      {repo:$repo, sha:.[0][0:7], file:.[2], package:(.[2] | if test("^stacks/") then sub("/stack.yml$";"") else (split("/") | .[-2] // .[0]) end),
       from:(if .[3] == "" then null else .[3] end), to:.[4]}] | reverse')
  branches="[]"
  while IFS=$'\t' read -r b t; do
    [[ -n "$b" && "$b" != "$ref" && "$t" =~ ^[0-9]+$ ]] && (( t >= start )) || continue
    ahead=$(git -C "$dir" rev-list --count "$ref..$b" 2>/dev/null) || continue
    [[ "$ahead" -gt 0 ]] || continue
    subj=$(git -C "$dir" log --format=%s "$ref..$b" -n 10 2>/dev/null)
    branches=$(jq -c --arg b "$b" --argjson a "$ahead" --arg s "$subj" --argjson t "$t" \
      '. + [{branch:$b, ahead:$a, last:($t|strflocaltime("%Y-%m-%dT%H:%M")), commits:($s|split("\n")|map(select(length>0)))}]' <<< "$branches")
  done < <(git -C "$dir" for-each-ref refs/heads --format='%(refname:short)%09%(committerdate:unix)' 2>/dev/null)
  jq -n --arg r "$label" --arg p "$dir" --arg b "$ref" --argjson c "$commits" --argjson v "$versions" \
    --argjson br "$branches" '{repo:$r, path:$p, branch:$b, status:"ok", commits:$c, versions:$v, branches:$br}'
}

# Commits from git log's records (\x1e, fields \x1f), in the period, grouped by item or unit:
# its Chorus-Item trailer; else (inferred) an item's id in the message, an old name of an item
# (aka: machines/09) or a unit/NN in the message, an item's file (or format 1's plan directory),
# a unit's file, a unit's name before "decision", "plan" or "unit"
# shellcheck disable=SC2016
_RP_JQ_COMMITS='
def clean: gsub("\r"; "") | split("\n") | map(select(test("^(Co-Authored-By|Claude-Session|Signed-off-by|Chorus-[A-Za-z]+|Dsm-[A-Za-z]+):"; "i") | not)) | join("\n") | sub("^\\s+"; "") | sub("\\s+$"; "");
($units.names | sort_by(-length) | join("|")) as $alt |
($units.aka // {}) as $aka |
(($units.items // []) | map({key:.id, value:true}) | from_entries) as $isid |
def toid: if . == null then null else ($aka[.] // .) end;
split("\u001e")[1:] | map(split("\u001f")) |
map({repo:$repo, sha:.[0], short:.[1], time:(.[2]|tonumber), author:.[3], subject:.[4],
     trailer:([(.[5] // "") | scan("(?m)^(?:Dsm|Chorus)-Item: *([a-z][a-z0-9]*-[0-9a-z]+)")] | map(.[0]) | first),
     body:(.[5] | clean | .[0:1500]),
     files:((.[6] // "") | split("\n") | map(select(length > 0)) | .[0:40])}) |
map(select(.time >= $s and .time < $e)) |
map(. as $c | ($c.subject + "\n" + $c.body) as $msg |
  ([$msg | scan("(?<![A-Za-z0-9_/.-])([a-z][a-z0-9]{0,11}-[0-9a-z]{4,8})(?![A-Za-z0-9_-])")] | map(.[0]) | map(select($isid[.])) | first) as $byid |
  ( if $alt == "" then null
    else ([$msg | scan("(?<![A-Za-z0-9_/.-])(" + $alt + ")/([0-9]{2}[a-z0-9]?)(?![0-9])")] | first | if . then "\(.[0])/\(.[1])" | toid else null end) end ) as $byref |
  ( [$c.files[] | capture("^items/(?<i>[a-z][a-z0-9]*-[0-9a-z]+)[-.]") | .i | select($isid[.])] | first ) as $byitem |
  ( [$c.files[] | capture("^units/(?<u>[^/]+)/(?<p>[0-9]{2}[a-z0-9]?)[^/]*/") | "\(.u)/\(.p)" | toid] | first ) as $bypath |
  ( [$c.files[] | capture("^units/(?<u>[^/.]+)\\.md$") | .u] | first ) as $byunit |
  ( if $alt == "" then null
    else ([$msg | scan("(?<![A-Za-z0-9_/.-])(" + $alt + ") (decision|plan|unit)s? ")] | first | if . then .[0] else null end) end ) as $byword |
  ($c.trailer // $byid // $byref // $byitem // $bypath // $byunit // $byword) as $g |
  $c + {time:($c.time|strflocaltime("%Y-%m-%dT%H:%M")), group:$g, inferred:($c.trailer == null and $g != null)} | del(.trailer))
'

# git log -p -U0 of package.yml and stack.yml → sha TAB time TAB file TAB from TAB to, per bump
# shellcheck disable=SC2016
_RP_AWK_VERSIONS='
function val(s) { sub(/^[-+]version:[ \t]*/, "", s); sub(/[ \t]+#.*$/, "", s); gsub(/["'\'']/, "", s); sub(/[ \t\r]+$/, "", s); return s }
index($0, "\036") == 1 { split(substr($0, 2), a, "\037"); sha = a[1]; t = a[2]; file = ""; from = ""; next }
/^diff --git / { file = ""; from = ""; next }
/^\+\+\+ b\// { file = substr($0, 7); next }
/^\+\+\+ / { file = ""; next }
/^-version:/ && file != "" { from = val($0); next }
/^\+version:/ && file != "" { to = val($0); if (to != from) printf "%s\t%s\t%s\t%s\t%s\n", sha, t, file, from, to; from = ""; next }
'

# A git diff -U0 of the docs → records, tab-separated (tabs in text made spaces):
#   F file status(A|M|D) · S file sign value (a front matter state: line, format 2) · E file sign text (an
#   entry: a bullet, a numbered item or a heading, with the lines that go on under it in the same
#   hunk, at most 600 characters)
# shellcheck disable=SC2016
_RP_AWK_DIFF='
function flush() { if (etext != "") { gsub(/\t/, " ", etext); printf "E\t%s\t%s\t%s\n", file, esign, substr(etext, 1, 600) } etext = ""; esign = "" }
function indent(s) { match(s, /^[ \t]*/); return RLENGTH }
/^diff --git / { flush(); file = ""; st = "M"; next }
/^new file mode/ { st = "A"; next }
/^deleted file mode/ { st = "D"; next }
/^\+\+\+ b\// { file = substr($0, 7); printf "F\t%s\t%s\n", file, st; next }
/^\+\+\+ \/dev\/null/ { next }
/^--- / { if (st == "D") { file = substr($0, 7); printf "F\t%s\tD\n", file } next }
/^@@/ { flush(); next }
/^[-+]/ {
  if (file == "") next
  sign = substr($0, 1, 1); line = substr($0, 2)
  if (line ~ /^state:/ && !(file SUBSEP sign in seen)) { seen[file, sign] = 1; v = line; sub(/^state:[ \t]*/, "", v); gsub(/\t/, " ", v); printf "S\t%s\t%s\t%s\n", file, sign, v }
  if (line ~ /^[ \t]*([-*] |[0-9]+\. |#+ )/ && !(etext != "" && sign == esign && indent(line) > eind)) {
    flush(); etext = line; esign = sign; eind = indent(line); sub(/^[ \t]+/, "", etext); next
  }
  if (etext != "" && sign == esign && line !~ /^[ \t]*$/) { l = line; sub(/^[ \t]+/, "", l); etext = etext " " l; next }
  flush(); next
}
{ flush() }
END { flush() }
'

# DELIVERABLE.md table rows → id TAB name TAB criteria TAB status
# shellcheck disable=SC2016
_RP_AWK_MILESTONES='
/^\|[ \t]*M[0-9]+[ \t]*\|/ {
  n = split($0, c, "|"); for (i = 2; i <= n; i++) { gsub(/^[ \t]+|[ \t]+$/, "", c[i]); gsub(/\t/, " ", c[i]) }
  name = c[3]; gsub(/\*\*/, "", name); st = c[5]
  printf "%s\t%s\t%s\t%s\n", c[2], name, c[4], st
}
'

# The docs' facts as a JSON object on stdout: <dir> <start> <end> <units json> <kind>. The
# units and items are <units json>'s (the docs at their newest commit, FORMAT.md); the period's
# changes come from the diff of the docs between its start and its end
_rp_docs_facts() {
  local dir="$1" start="$2" end="$3" units="$4" kind="$5" ref base head
  local tmp
  if ! _locate "$dir"; then
    jq -n --arg p "$dir" '{path:$p, status:"not a git repository"}'
    return 0
  fi
  ref="$L_DEFAULT"
  git -C "$dir" show-ref -q --verify "refs/heads/$ref" 2>/dev/null || ref=HEAD
  base=$(git -C "$dir" rev-list -1 --before="@$(( start - 1 ))" "$ref" 2>/dev/null) || base=""
  head=$(git -C "$dir" rev-list -1 --before="@$(( end - 1 ))" "$ref" 2>/dev/null) || head=""
  [[ -n "$base" ]] || base=$(git -C "$dir" hash-object -t tree /dev/null)
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/chorus-report.XXXXXX")
  : > "$tmp/diff"; : > "$tmp/ms-head"; : > "$tmp/ms-base"; : > "$tmp/deliv-diff"; : > "$tmp/deliverable"
  if [[ -n "$head" ]]; then
    [[ "$base" == "$head" ]] || git -C "$dir" diff -U0 --no-color --no-ext-diff --no-renames "$base" "$head" -- \
      '*.md' ':(exclude)reports/' 2>/dev/null | awk "$_RP_AWK_DIFF" > "$tmp/diff"
    git -C "$dir" show "$head:DELIVERABLE.md" 2>/dev/null | awk "$_RP_AWK_MILESTONES" > "$tmp/ms-head" || true
    git -C "$dir" show "$base:DELIVERABLE.md" 2>/dev/null | awk "$_RP_AWK_MILESTONES" > "$tmp/ms-base" || true
    git -C "$dir" show "$head:DELIVERABLE.md" > "$tmp/deliverable" 2>/dev/null || : > "$tmp/deliverable"
    if [[ "$kind" == direction && "$base" != "$head" ]]; then
      git -C "$dir" diff -U0 --no-color --no-ext-diff "$base" "$head" -- DELIVERABLE.md 2>/dev/null |
        awk '/^(\+\+\+|---) / { next } /^[-+]/ && length($0) > 1 { gsub(/\t/, " "); print substr($0, 1, 1) "\t" substr($0, 2, 400) }' > "$tmp/deliv-diff" || true
    fi
  fi
  local uncommitted=0
  _now
  if (( end >= REPLY - 60 )); then
    uncommitted=$(git -C "$dir" status --porcelain 2>/dev/null | grep -vc ' reports/' || true)
  fi
  # the decision records' directory: chorus.yml's adr.dir (FORMAT.md 2.6), else adr/
  local adrdir=adr
  [[ ! -f "$dir/chorus.yml" ]] || adrdir=$(yq -r '.adr.dir // "adr"' "$dir/chorus.yml" 2>/dev/null) || adrdir=adr
  adrdir="${adrdir%/}"
  jq -n --arg p "$dir" --arg base "${base:0:7}" --arg head "${head:0:7}" --argjson unc "${uncommitted:-0}" \
    --argjson units "$units" --arg kind "$kind" --arg adr "${adrdir:-adr}/" \
    --rawfile diff "$tmp/diff" --rawfile msh "$tmp/ms-head" \
    --rawfile msb "$tmp/ms-base" --rawfile deliv "$tmp/deliverable" \
    --rawfile ddiff "$tmp/deliv-diff" "$_RP_JQ_DOCS"
  rm -rf -- "$tmp"
}

# shellcheck disable=SC2016
_RP_JQ_DOCS='
def rows($s): $s | split("\n") | map(select(length > 0) | split("\t"));
def norm: gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "");
def boldtitle: (capture("\\*\\*(?<t>[^*]+)\\*\\*") | .t) // null;
def kindof: if test("^notes/") then "note" elif test("^reviews/") or test("review[^/]*\\.md$") then "review"
  elif test("^adr/") or startswith($adr) then "adr" elif test("^items/[^/]+\\.log\\.md$") then "log" elif test("^items/[^/.]+\\.md$") then "item"
  elif test("^items/") then "attachment" elif test("^units/[^/.]+\\.md$") then "unit" else "doc" end;
def itemid: capture("^items/(?<i>[a-z][a-z0-9]*-[0-9a-z]+)") | .i;
rows($diff) as $R |
(($units.items // []) | map({key:.id, value:.}) | from_entries) as $I |
($R | map(select(.[0] == "E") | {file:.[1], sign:.[2], text:.[3]})) as $E |
($E | map(select(.sign == "-") | .text | norm)) as $minus |
($E | map(select(.sign == "+" and ((.text | norm) as $t | $minus | index([$t]) | not)))) as $plus |
($units.names | sort_by(-length) | join("|")) as $alt |
($R | map(select(.[0] == "S" and (.[1] | test("^items/[^/.]+\\.md$")))) | group_by(.[1]) |
   map({path:.[0][1], from:(map(select(.[2] == "-"))[0][3] // null), to:(map(select(.[2] == "+"))[0][3] // null)}) |
   map(select(.from != .to and .to != null)) | map(. + {id:(.path | itemid)} | . + {title:($I[.id].title // null), kind:($I[.id].kind // null), unit:($I[.id].unit // null), aka:($I[.id].aka // [])})) as $changed |
{
  path: $p, status: "ok", base: $base, head: $head, uncommitted_files: $unc,
  items_changed: ($changed | map(select(.from != null))),
  items_added: ($R | map(select(.[0] == "F" and .[2] == "A" and (.[1] | test("^items/[^/.]+\\.md$")))) | map(.[1] | itemid) |
                map({id:., title:($I[.].title // null), kind:($I[.].kind // null), state:($I[.].state // null), unit:($I[.].unit // null), aka:($I[.].aka // [])})),
  items_closed: ($changed | map(select(.to == "done" or .to == "dropped")) | map({id, title, kind, unit, aka, state:.to})),
  roadmap_ticked: ($plus | map(select((.file | test("^ROADMAP")) and (.text | test("\\[x\\]|~~")))) | map({file, text})),
  decisions: ($plus | map(select((.file | test("^reports/") | not) and (
                 (.text | test("^### D[0-9]+\\. "))
              or (.text[0:160] | test("(Decided|Decision [0-9]+|Agreed)[^.]{0,40}\\(the person"))
              or ((.text | test("^#+ .*(Decided|Decision|Agreed)")) and (.text | test("^#+ Decisions?$") | not))))) | map({file, text})),
  documents: ($R | map(select(.[0] == "F")) | map({path:.[1], change:({"A":"added","M":"changed","D":"deleted"}[.[2]]), kind:(.[1] | kindof)})
              | map(select(.path | test("^reports/") | not))),
  open_items: (($units.items // []) | map(select(.kind == "plan" and (.state == "draft" or .state == "ready"))) |
               map({id, title, unit, state, progress, aka})),
  open_counts: (($units.items // []) | map(select(.state == "draft" or .state == "ready")) | group_by(.kind) | map({key:.[0].kind, value:length}) | from_entries),
  waits: (($units.items // []) | map(select(.wait != null)) | map({file:.path, line:.wait.line, entry:.title, text:.wait.text, marked:true, id})),
  milestones: (rows($msb) as $B | rows($msh) | map(. as $m |
      ([$m[1], $m[2], $m[3]] | join(" ")) as $all |
      { id:$m[0], name:$m[1], criteria:$m[2], status:$m[3],
        was:(($B | map(select(.[0] == $m[0])) | first // null) | if . == null then null else .[3] end),
        units:(if $alt == "" then [] else [$all | scan("(?<![A-Za-z0-9_.-])(" + $alt + ")(?![A-Za-z0-9_-])")] | map(.[0]) | unique end) } |
      .changed = (.was != null and .was != .status))),
  milestones_added: ((rows($msh) | map(.[0])) - (rows($msb) | map(.[0]))),
  milestones_dropped: ((rows($msb) | map(.[0])) - (rows($msh) | map(.[0]))),
  deliverable: (if ($kind == "direction" or $kind == "") and $deliv != "" then $deliv else null end),
  deliverable_changes: (if ($R | map(select(.[0] == "F" and .[1] == "DELIVERABLE.md" and .[2] == "M")) | length) > 0
                        then rows($ddiff) | map({sign:.[0], text:(.[1] // "")}) else [] end),
  statuses: ((($units.unit_states // {}) | to_entries | map({key:"units/\(.key).md", value:.value})) +
             (($units.items // []) | map({key:.path, value:(.state + (if .progress then ", " + .progress else "" end))})) | from_entries)
}
'

# The units and items the docs hold at their newest commit (FORMAT.md), with what git says of
# each item (its progress), as {names, unit_states, items: [{id, path, kind, state, unit, title,
# aka, log, wait, progress}], aka: {old name: id}, plans: [{ref, dir}] (an item by its id and by
# each old name), logs}
_rp_units() {
  local dir="$1" tmp f base
  local -a files=()
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/chorus-units.XXXXXX")
  git -C "$dir" archive HEAD -- units items 2>/dev/null | tar -x -C "$tmp" 2>/dev/null || true
  shopt -s nullglob
  for f in "$tmp"/units/*.md "$tmp"/items/*.md; do
    base="${f##*/}"; base="${base%.md}"
    [[ "$base" != *.* ]] && files+=("$f")
  done
  shopt -u nullglob
  : > "$tmp/fm"; : > "$tmp/extra"; : > "$tmp/progress"
  if [[ ${#files[@]} -gt 0 ]]; then
    _frontmatter "${files[@]}" > "$tmp/fm"
    for f in "${files[@]}"; do
      [[ "$f" == "$tmp/items/"* ]] || continue
      local rel="${f#"$tmp"/}" log=0 wait=""
      [[ ! -f "${f%.md}.log.md" ]] || log=1
      grep -q '^## Log' "$f" && log=1
      wait=$(grep -n -m1 'Needs the person:' "$f" 2>/dev/null || true)
      printf '%s\t%s\t%s\n' "$rel" "$log" "${wait//$'\t'/ }" >> "$tmp/extra"
    done
  fi
  # progress, from the project's repos (format.sh)
  if declare -F _fmt_progress >/dev/null; then
    FMT_SRC="$dir" FMT_PI="${RP_I:-}" FMT_PG_DONE=""
    _fmt_load
    _fmt_progress
    local id
    for id in "${ITEMS[@]}"; do _fmt_progress_of "$id"; [[ "$REPLY" == - ]] || printf '%s\t%s\n' "$id" "$REPLY" >> "$tmp/progress"; done
  fi
  jq -Rn --arg root "$tmp/" --rawfile extra "$tmp/extra" --rawfile prog "$tmp/progress" '
    def rows($s): $s | split("\n") | map(select(length > 0) | split("\t"));
    (rows($extra) | map({key:.[0], value:{log:(.[1] == "1"), wait:(if (.[2] // "") == "" then null else
       (.[2] | capture("^(?<l>[0-9]+):(?<t>.*)$") | {line:(.l | tonumber), text:(.t | sub("^[ \t]*([-*] )?"; "") | .[0:300])}) end)}}) | from_entries) as $X |
    (rows($prog) | map({key:.[0], value:.[1]}) | from_entries) as $P |
    [inputs | split("\u001f") | select(.[1] != "") | {file:(.[0] | ltrimstr($root)), key:.[1], kind:.[2], val:(.[3] // "")}] |
    group_by(.file) | map({file:.[0].file, f:(map({key, value:(if .kind == "l" then (.val | split("\u001e")) elif .kind == "n" then null else .val end)}) | from_entries)}) as $docs |
    ($docs | map(select(.file | startswith("units/")))) as $U |
    ($docs | map(select(.file | startswith("items/"))) | map(.file as $path | .f as $f |
       ($X[$path] // {}) as $x |
       {id:($f.id // ($path | capture("^items/(?<i>[a-z][a-z0-9]*-[0-9a-z]+)") | .i)), path:$path, kind:($f.kind // null), state:($f.state // null),
        unit:($f.unit // null), title:($f.title // null), aka:($f.aka // [] | if type == "array" then . else [.] end),
        needs:($f.needs // null), log:($x.log // false)} as $i |
       $i + {progress:($P[$i.id] // null),
             wait:(if (($i.needs // "") | tostring | test("person")) and ($i.state != "done" and $i.state != "dropped")
                   then ($x.wait // {line:1, text:""}) else null end)})) as $items |
    {names:($U | map(.file | ltrimstr("units/") | rtrimstr(".md"))),
     unit_states:($U | map({key:(.file | ltrimstr("units/") | rtrimstr(".md")), value:(.f.state // null)}) | from_entries),
     items:$items,
     aka:($items | map(.id as $id | .aka[] | {key:., value:$id}) | from_entries),
     plans:($items | map(.path as $d | ([.id] + .aka)[] | {ref:., dir:$d})),
     logs:($items | map(select(.log)) | map(.path))}' < "$tmp/fm"
  rm -rf -- "$tmp"
}

# Notable events in the period from the event log (anfs events ls), as a JSON object
_rp_events() {
  local start="$1" end="$2" since
  if ! command -v anfs >/dev/null 2>&1; then
    jq -n '{status:"anfs is not installed", counts:{}, items:[]}'
    return 0
  fi
  TZ=UTC printf -v since '%(%Y-%m-%dT%H:%M:%S)T' "$start"
  anfs events ls --all --since "$since" --json 2>/dev/null |
    jq -s --argjson s "$start" --argjson e "$end" '
      map(select((.time // "") | sub("\\.[0-9]+"; "") | (fromdateiso8601? // 0) | . >= $s and . < $e)) |
      map({time:(.time | sub("\\.[0-9]+"; "") | fromdateiso8601 | strflocaltime("%Y-%m-%dT%H:%M")),
           type:(.type | sub("^io\\.anfs\\."; "")), subject, actor,
           version:(.data.version? // null), from:(.data.from? // null)}) |
      {status:"ok", counts:(group_by(.type) | map({key:.[0].type, value:length}) | from_entries), items:(.[0:300])}' ||
    jq -n '{status:"anfs events ls failed", counts:{}, items:[]}'
}

# The store's extra repos, reported on and never governed (its chorus.yml's `report: {repos:
# [...]}`, the ids resolved with the guard: guard.sh), into RP_EXTRA
_rp_extra() {
  local u id k=0 why
  local -a us=() rids=() paths=()
  RP_EXTRA=()
  _guard_load
  [[ -z "${P_REPORT[$RP_I]:-}" ]] || IFS="$RS" read -ra paths <<< "${P_REPORT[$RP_I]}"
  [[ -z "${P_RIDS[$RP_I]:-}" ]] || IFS="$RS" read -ra rids <<< "${P_RIDS[$RP_I]}"
  # what did not resolve: the store's (dsm's finder) and the guard's (report.repos among them)
  local un="${P_UNRES[$RP_I]}${P_UNRES[$RP_I]:+${P_GUNRES[$RP_I]:+$RS}}${P_GUNRES[$RP_I]:-}"
  [[ -z "$un" ]] || IFS="$RS" read -ra us <<< "$un"
  # in the file's order; an id that did not resolve here is a repo missing (missing:<id>), and a
  # warning when it names nothing (not when it is only not cloned here)
  for id in ${rids[@]+"${rids[@]}"}; do
    why=""
    for u in ${us[@]+"${us[@]}"}; do
      [[ "${u#* }" == "$id report.repos: "* ]] || continue
      why="${u#* "$id" report.repos: }"
      [[ "$u" != error* ]] || anfs_warn "$(anfs_display "${P_FILE[$RP_I]}"): report.repos: $id: $why"
      break
    done
    if [[ -n "$why" ]]; then RP_EXTRA+=("missing:$id"); else RP_EXTRA+=("${paths[$k]}"); k=$(( k + 1 )); fi
  done
  for u in ${us[@]+"${us[@]}"}; do
    [[ "$u" != "warning - "* ]] || anfs_warn "$(anfs_display "${P_FILE[$RP_I]}"): ${u#warning - }"
  done
}

# Every fact of the period, as one JSON object on stdout: <kind or ""> <start> <end>
_rp_facts() {
  local kind="$1" start="$2" end="$3" units repos=() r i label tmp n=0 host
  local -a rs
  units=$(_rp_units "$RP_DOCS")
  [[ -n "$units" ]] || units='{"names":[],"plans":[],"items":[],"aka":{}}'
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/chorus-facts.XXXXXX")
  # the governed repos in their chorus.yml's order, an id that did not resolve here a repo missing
  # (its id the label: "missing:<id>")
  local -a canon=() ids=() us=()
  local k=0 id u miss
  IFS="$RS" read -ra canon <<< "${P_RCANON[$RP_I]}"
  IFS="$RS" read -ra ids <<< "${P_IDS[$RP_I]}"
  IFS="$RS" read -ra us <<< "${P_UNRES[$RP_I]}"
  for id in ${ids[@]+"${ids[@]}"}; do
    miss=false
    for u in ${us[@]+"${us[@]}"}; do
      u="${u#* }"
      [[ "${u%% *}" != "$id" || "${u#* }" == report.repos:* ]] || { miss=true; break; }
    done
    if $miss; then rs+=("missing:$id"); else rs+=("${canon[$k]}"); k=$(( k + 1 )); fi
  done
  # the governed repos, the docs and the extra repos reported on (by their git common directory:
  # a repo listed twice, once; an extra repo is read, never governed)
  local seen=" " governed=true
  _rp_extra
  for r in ${rs[@]+"${rs[@]}"} "$RP_DOCS" "" ${RP_EXTRA[@]+"${RP_EXTRA[@]}"}; do
    if [[ -z "$r" ]]; then governed=false; continue; fi
    if [[ "$r" == missing:* ]]; then
      n=$(( n + 1 ))
      label="${r#missing:}" label="${label##*/}"
      jq -n --arg r "$label" --argjson g "$governed" '{repo:$r, path:"", status:"missing", commits:[], versions:[], branches:[], governed:$g}' \
        > "$tmp/repo-$(printf %03d "$n").json"
      continue
    fi
    if _common_of "$r"; then [[ "$seen" != *" $REPLY "* ]] || continue; seen+="$REPLY "; fi
    label="${r##*/}"
    [[ "$r" != "$RP_DOCS" ]] || label=docs
    n=$(( n + 1 ))
    _rp_repo_facts "$label" "$r" "$start" "$end" "$units" | jq -c --argjson g "$governed" '. + {governed:$g}' > "$tmp/repo-$(printf %03d "$n").json"
  done
  _rp_docs_facts "$RP_DOCS" "$start" "$end" "$units" "$kind" > "$tmp/docs.json"
  _rp_events "$start" "$end" > "$tmp/events.json"
  host="${CHORUS_REPORT_HOST:-$(hostname -s 2>/dev/null || hostname 2>/dev/null || echo "")}"
  _rp_iso "$start"; local s_iso="$REPLY"
  _rp_iso "$end"; local e_iso="$REPLY"
  _rp_tz "$end"; local tz="$REPLY"
  jq -n --arg project "$RP_NAME" --arg kind "$kind" --arg s "$s_iso" --arg e "$e_iso" --arg tz "$tz" \
    --argjson se "$start" --argjson ee "$end" --arg host "$host" --argjson units "$units" \
    --slurpfile repos <(cat "$tmp"/repo-*.json) --slurpfile docs "$tmp/docs.json" \
    --slurpfile events "$tmp/events.json" '
    ($repos | map(.commits[]) | sort_by(.time)) as $commits |
    (($units.items // []) | map({key:.id, value:{id, path, title, kind, state, unit, aka, progress}}) | from_entries) as $items |
    {
      project:$project, kind:(if $kind == "" then null else $kind end), host:$host,
      period:{start:$s, end:$e, tz:$tz, start_epoch:$se, end_epoch:$ee},
      sources:($repos | map({repo, path, branch:(.branch // null), status, governed, commits:(.commits | length)})),
      groups:($commits | group_by(.group // "") | map({group:(.[0].group // null), item:($items[.[0].group // ""] // null),
                inferred:(map(.inferred) | all), commits:map("\(.repo) \(.short)")}) | sort_by(.group == null)),
      commits:$commits,
      versions:($repos | map(.versions[]) ),
      branches:[$repos[] | .repo as $r | .branches[] | {repo:$r} + .],
      docs:($docs[0] | del(.milestones, .milestones_added, .milestones_dropped, .deliverable, .deliverable_changes, .statuses, .waits)),
      waits:$docs[0].waits,
      events:$events[0]
    } + (if $kind == "direction" or $kind == "" then
      {milestones:(($docs[0].milestones // []) | map(. as $m |
          $m + {moved:{groups:([$commits[] | select(.group != null and (($items[.group].unit? // null) // (.group | split("/")[0])) as $u | $m.units | index([$u]))] | group_by(.group) | map({group:.[0].group, commits:map("\(.repo) \(.short)")})),
                       items:([$docs[0].items_changed[] | select(.unit != null and (.unit as $u | $m.units | index([$u])))])}})),
       milestones_added:($docs[0].milestones_added // []), milestones_dropped:($docs[0].milestones_dropped // []),
       deliverable:$docs[0].deliverable, deliverable_changes:($docs[0].deliverable_changes // [])}
      else {} end) + (if $kind == "direction" then {statuses:($docs[0].statuses // {})} else {} end)' > "$tmp/facts.json"
  if [[ "$kind" == direction ]]; then
    jq --argjson units "$units" "$_RP_JQ_DIRECTION" "$tmp/facts.json"
  else
    cat -- "$tmp/facts.json"
  fi
  rm -rf -- "$tmp"
}

# The direction report's facts, from every fact of the period: what DELIVERABLE.md's milestones
# need, and no commit's subject, body or file, no version, branch or event.
#   milestones: each with the units and plans it names and their status at the end, what moved
#     it (their status changes in the period, its commits counted by unit or plan);
#   commits: counted, per milestone and outside them; roadmap_ticked; decisions (the person's);
#   deliverable: the document, whether it changed in the period and how; waits;
#   identifiers: the facts' names the no-internals check refuses (repos, packages, events).
# A milestone names a plan by its reference (cli/03, ranges as machines/06-08), and a unit by a
# plan of it, by its name in the milestone's name, or by its name anywhere in the row (not in
# backticks: a command, `ppm vm`, is not its unit); a unit's
# commits go to the milestones that name it most closely (a plan of it, else its name in the
# milestone's name, else anywhere), a plan's to those that name the plan. A commit's unit is its
# group's, else the unit a package it changes is named after.
# shellcheck disable=SC2016
_RP_JQ_DIRECTION='
. as $F |
($units.names | sort_by(-length) | join("|")) as $alt |
($units.plans | map({key:.ref, value:.dir}) | from_entries) as $plandir |
($F.statuses // {}) as $st |
($units.aka // {}) as $aka |
(($units.items // []) | map({key:.id, value:.}) | from_entries) as $item |
def two: if . < 10 then "0\(.)" else "\(.)" end;
def refs($t): if $alt == "" then [] else
  [$t | scan("(?<![A-Za-z0-9_/.-])(" + $alt + ")/([0-9]{2})(?:-([0-9]{2}))?(?![0-9])")] |
  map(. as $m | if $m[2] != null then [range(($m[1] | tonumber); ($m[2] | tonumber) + 1)] | map("\($m[0])/\(two)")
               else ["\($m[0])/\($m[1])"] end) | add // [] | unique end +
  [$t | scan("(?<![A-Za-z0-9_/.-])([a-z][a-z0-9]{0,11}-[0-9a-z]{4,8})(?![A-Za-z0-9_-])") | .[0] | select($item[.])] | unique;
def words($t): if $alt == "" then [] else
  [$t | gsub("`[^`]*`"; "") | ascii_downcase | scan("(?<![A-Za-z0-9_/.-])(" + $alt + ")(?![A-Za-z0-9_/-])") | .[0]] | unique end;
# the unit of a plan name (cli/03), of an item id, or a unit
def unitof: ($item[.].unit // $item[$aka[.] // ""].unit // split("/")[0]);
# the names of an item: its id and old names
def names($a): ($aka[$a] // $a) as $id | [$a, $id] + ($item[$id].aka // []) | unique;
(($F.milestones // []) | map(. as $m | ([$m.name, $m.criteria, $m.status] | join(" ")) as $row |
   refs($row) as $plans |
   {id:$m.id, plans:$plans,
    prio:(($units.names | map({key:., value:0}) | from_entries)
          + (words($row) | map({key:., value:1}) | from_entries)
          + (words($m.name) | map({key:., value:2}) | from_entries)
          + ($plans | map(unitof) | unique | map({key:., value:3}) | from_entries))})) as $ms |
# the milestones that own a unit (the closest naming) and a plan (named)
($units.names | map(. as $u | ($ms | map(.prio[$u] // 0) | max // 0) as $top |
   {key:$u, value:(if $top == 0 then [] else $ms | map(select((.prio[$u] // 0) == $top) | .id) end)}) | from_entries) as $uown |
($ms | map(.plans[] as $p | {p:$p, id:.id}) | group_by(.p) | map({key:.[0].p, value:map(.id)}) | from_entries) as $pown |
($units.names | map({key:., value:true}) | from_entries) as $isunit |
def area: (.group // ([(.files // [])[] | capture("(^|/)packages/(?<u>[^/]+)/") | .u | select($isunit[.])] | first) // null);
def owners($a): if $a == null then [] else
  (names($a) | map($pown[.] // []) | add // [] | unique) as $p | if ($p | length) > 0 then $p else $uown[$a | unitof] // [] end end;
(($F.commits // []) | map(area as $a | {area:$a, ms:owners($a)})) as $C |
def counts: group_by(.area) | map({key:.[0].area, value:length}) | from_entries;
def short: if . == null then null else .[0:160] end;
{
  project:$F.project, kind:$F.kind, host:$F.host, period:$F.period,
  sources:($F.sources | map({repo, status, governed, commits})),
  deliverable:{
    text:$F.deliverable,
    in_period:((($F.docs.documents // []) | map(select(.path == "DELIVERABLE.md")) | first | .change) // "unchanged"),
    changes:($F.deliverable_changes // []),
    milestones_added:($F.milestones_added // []), milestones_dropped:($F.milestones_dropped // [])},
  milestones:(($F.milestones // []) | map(. as $m | ($ms | map(select(.id == $m.id)) | first) as $x |
    ($uown | to_entries | map(select(.value | index([$m.id]))) | map(.key)) as $mine |
    {id:$m.id, name:$m.name, criteria:$m.criteria, status:$m.status, was:$m.was, changed:$m.changed,
     units:($mine | map({unit:., status:($st["units/\(.).md"] | short)})),
     plans:($x.plans | map(. as $p | $plandir[$p] as $d |
                if $d == null then {plan:$p, exists:false}
                else {plan:$p, id:($aka[$p] // $p), status:($st[$d] | short),
                      log:(if ($units.logs // [] | index([$d])) then "written" else null end)} end)),
     moved:{
       status_changes:(($F.docs.items_changed // []) | map(select(owners(.id) | index([$m.id]))) |
           map({id, path, title:(.title | short), from:(.from | short), to:(.to | short)})),
       commits:($C | map(select(.ms | index([$m.id]))) | length),
       commits_by_area:($C | map(select(.ms | index([$m.id]))) | counts)}})),
  commits:{
    total:($C | length),
    outside_milestones:($C | map(select((.ms | length) == 0 and .area != null)) | counts),
    ungrouped:($C | map(select(.area == null)) | length)},
  roadmap_ticked:(($F.docs.roadmap_ticked // []) | map(.text[0:300])),
  decisions:(($F.docs.decisions // []) | map(select(.text[0:200] | test("\\(the person"))) | map({file, text:.text[0:400]})),
  documents_changed:(($F.docs.documents // []) | length),
  events:(($F.events.items // []) | length),
  waits:(($F.waits // []) | map({file, entry, text:.text[0:200], marked})),
  identifiers:((($F.sources | map(.repo)) + (($F.versions // []) | map(.package | split("/") | .[-1])) +
    (($F.events.items // []) | map(.subject // "" | split("/") | .[-1] | select(test("^[a-z][a-z0-9-]+$")))) +
    ["anfs", "chorus", "git"]) | unique | map(select(length > 1)))
}
'

# The facts' counts, either form (every fact; direction's): {commits, versions, documents, waits, events}
_RP_JQ_COUNTS='{commits:(.commits | if type == "array" then length else .total end), versions:(.versions // [] | length),
  documents:(.documents_changed // (.docs.documents // [] | length)), waits:(.waits // [] | length),
  events:(.events | if type == "number" then . else (.items // [] | length) end)}'

# True when the facts hold nothing that was done (no commit, no docs change, no event)
_rp_nothing() {
  jq -e "$_RP_JQ_COUNTS"' | .commits == 0 and .documents == 0 and .events == 0' <<< "$1" >/dev/null
}

# The facts as text, for a person (report facts without --json)
# shellcheck disable=SC2016
_RP_JQ_FACTS_TEXT='
def p($k): "\n" + $k;
"Project: \(.project)\(if .kind then " (" + .kind + ")" else "" end)",
"Period: \(.period.start) → \(.period.end)",
"Sources: " + ([.sources[] | "\(.repo)\(if .governed == false then " (reported)" else "" end) \(if .status == "ok" then (.commits|tostring) + " commits" else .status end)"] | join(", ")),
(if (.groups | length) > 0 then p("Commits by item or unit:"), (.groups[] | "  \(.group // "other")\(if .inferred then " (inferred)" else "" end): \(.commits | join(" "))") else empty end),
(if (.commits | length) > 0 then p("Commits:"), (.commits[] | "  \(.repo) \(.short) \(.subject[0:64])") else empty end),
(if (.versions | length) > 0 then p("Versions:"), (.versions[] | "  \(.repo)/\(.package) \(.from // "new") → \(.to) (\(.sha))") else empty end),
(if (.branches | length) > 0 then p("Unmerged branches:"), (.branches[] | "  \(.repo) \(.branch): \(.ahead) ahead, last \(.last)") else empty end),
(if (.docs.items_changed // [] | length) > 0 then p("Items whose state changed:"), (.docs.items_changed[] | "  \(.id) \(.from // "new") → \(.to): \((.title // "")[0:50])") else empty end),
(if (.docs.roadmap_ticked // [] | length) > 0 then p("ROADMAP ticked:"), (.docs.roadmap_ticked[] | "  \(.text[0:76])") else empty end),
(if (.docs.items_added // [] | length) > 0 then p("Items added:"), (.docs.items_added[] | "  \(.id) \(.kind // "?"), \(.state // "?"): \((.title // "")[0:56])") else empty end),
(if (.docs.items_closed // [] | length) > 0 then p("Items closed:"), (.docs.items_closed[] | "  \(.id) \(.state): \((.title // "")[0:60])") else empty end),
(if (.docs.decisions // [] | length) > 0 then p("Decisions:"), (.docs.decisions[] | "  \(.file): \(.text[0:60])") else empty end),
(if (.docs.documents // [] | length) > 0 then p("Documents:"), (.docs.documents[] | "  \(.change) \(.kind) \(.path)") else empty end),
(if (.docs.open_items // [] | length) > 0 then p("Open plans:"), (.docs.open_items[] | "  \(.id) \(.state)\(if .progress then ", " + .progress else "" end): \((.title // "")[0:56])") else empty end),
(if (.waits | length) > 0 then p("Waits on the person:"), (.waits[] | "  \(.id) \(.entry[0:40]): \(.text[0:60])") else empty end),
(if (.events.items // [] | length) > 0 then p("Events:"), (.events.counts | to_entries[] | "  \(.key) \(.value)") else empty end),
(if .milestones then p("Milestones:"), (.milestones[] | "  \(.id) \(.name): \(.status[0:50])\(if .changed then " (changed)" else "" end)") else empty end)
'

# The direction report's facts as text (report facts direction without --json)
# shellcheck disable=SC2016
_RP_JQ_FACTS_TEXT_DIRECTION='
def p($k): "\n" + $k;
"Project: \(.project) (direction)",
"Period: \(.period.start) → \(.period.end)",
"Sources: " + ([.sources[] | "\(.repo)\(if .governed then "" else " (reported, not governed)" end) \(if .status == "ok" then (.commits|tostring) + " commits" else .status end)"] | join(", ")),
"Deliverable: \(.deliverable.in_period) in the period\(if (.deliverable.milestones_added | length) > 0 then "; milestones added: " + (.deliverable.milestones_added | join(" ")) else "" end)\(if (.deliverable.milestones_dropped | length) > 0 then "; dropped: " + (.deliverable.milestones_dropped | join(" ")) else "" end)",
p("Milestones:"),
(.milestones[] | "  \(.id) \(.name): \(.status[0:60])\(if .changed then " (was: \(.was[0:40]))" else "" end)",
   "    units: \(.units | map(.unit) | join(", ")); commits: \(.moved.commits)\(if (.moved.commits_by_area | length) > 0 then " (" + (.moved.commits_by_area | to_entries | map("\(.key) \(.value)") | join(", ")) + ")" else "" end)",
   (.plans[] | "    \(.plan): \(if .exists == false then "no such item" else (.status // "no state")[0:50] + (if .log then "; log written" else "" end) end)"),
   (.moved.status_changes[] | "    changed \(.id): \((.from // "new")[0:30]) → \(.to[0:40])")),
p("Commits: \(.commits.total); outside the milestones: \(.commits.outside_milestones | to_entries | map("\(.key) \(.value)") | join(", ")); ungrouped \(.commits.ungrouped)"),
(if (.roadmap_ticked | length) > 0 then p("ROADMAP ticked:"), (.roadmap_ticked[] | "  \(.[0:76])") else empty end),
(if (.decisions | length) > 0 then p("Decisions:"), (.decisions[] | "  \(.file): \(.text[0:60])") else empty end),
(if (.waits | length) > 0 then p("Waits on the person:"), (.waits[] | "  \(if .marked then "[marked] " else "" end)\(.file): \(.text[0:60])") else empty end)
'

# --- The narrative ----------------------------------------------------------------------------

# The title of <kind> into REPLY
_rp_title() {
  case "$1" in
    tech) REPLY="Report, technical" ;;
    summary) REPLY="Summary" ;;
    direction) REPLY="Direction" ;;
  esac
}

# The newest report of <kind> in the reports directory (the format's example) into REPLY
_rp_example() {
  local f
  REPLY=""
  for f in "$RP_REPORTS"/*-"$1".md; do
    [[ -f "$f" ]] && REPLY="$f"
  done
  [[ -n "$REPLY" ]]
}

# The prompt for <kind> from <facts file>, on stdout
_rp_prompt() {
  local kind="$1" facts="$2" findings="${3:-}" title
  _rp_title "$kind"; title="$REPLY"
  cat "$REPORT_SPECS/common.md" "$REPORT_SPECS/$kind.md"
  if _rp_example "$kind"; then
    printf '\n## The format: the previous %s report of this project\n\nFollow its sections, order and tone (not its facts, which are of another period):\n\n<example>\n' "$kind"
    # its front matter (FORMAT.md 2.9: type report) is chorus's, not the format's
    awk 'NR == 1 && /^---[ \t]*$/ { fm = 1; next } fm && /^---[ \t]*$/ { fm = 0; next } !fm' "$REPLY"
    printf '\n</example>\n'
  fi
  printf '\n## The report you write\n\nIts title is "# %s" and its first line is the Period line; chorus writes both. You write the body: start at its first "## " heading.\n' "$title"
  if [[ -n "$findings" ]]; then
    printf '\n## Your previous draft failed these checks: fix every one\n\n%s\n' "$findings"
  fi
  printf '\n## The facts (JSON)\n\n<facts>\n'
  cat "$facts"
  printf '\n</facts>\n'
}

# Run the narrative command: the prompt on stdin (<prompt file>), its stdout into <out file>;
# CHORUS_REPORT_TIMEOUT seconds at most. Its stderr into <err file>. Returns its status (124:
# timed out)
_rp_narrate() {
  local prompt="$1" out="$2" err="$3" cmd="${CHORUS_REPORT_NARRATIVE:-$REPORT_DEFAULT_NARRATIVE}"
  local limit="${CHORUS_REPORT_TIMEOUT:-900}" pid w rc=0 dir
  [[ "$limit" =~ ^[0-9]+$ ]] || limit=900
  dir=$(mktemp -d "${TMPDIR:-/tmp}/chorus-narrative.XXXXXX")
  # in an empty directory, so a harness finds no project there (no brief, no CLAUDE.md)
  ( cd "$dir" && exec sh -c "$cmd" ) < "$prompt" > "$out" 2> "$err" &
  pid=$!
  # the watchdog: its sleep is killed with it, and it holds none of our output open
  (
    trap 'kill "$s" 2>/dev/null; exit 0' TERM
    sleep "$limit" & s=$!
    wait "$s"
    kill -TERM "$pid" 2>/dev/null && echo "chorus: timed out after ${limit}s" >> "$err"
  ) >/dev/null 2>&1 &
  w=$!
  wait "$pid" || rc=$?
  kill "$w" 2>/dev/null || true
  wait "$w" 2>/dev/null || true
  rm -rf -- "$dir"
  grep -q '^chorus: timed out after' "$err" 2>/dev/null && rc=124
  return "$rc"
}

# The narrative's body, cleaned (a fence around it, a title or a Period line it wrote anyway,
# anything before its first ## heading taken out), from <file> on stdout
_rp_body() {
  awk '
    NR == 1 && /^```/ { fence = 1; next }
    { lines[++n] = $0 }
    END {
      if (fence) { while (n > 0 && lines[n] ~ /^[ \t]*$/) n--; if (lines[n] ~ /^```/) n-- }
      start = 0
      for (i = 1; i <= n; i++) if (lines[i] ~ /^## /) { start = i; break }
      if (!start) for (i = 1; i <= n; i++) if (lines[i] !~ /^# / && lines[i] !~ /^\*\*Period:/ && lines[i] !~ /^[ \t]*$/) { start = i; break }
      if (!start) exit
      while (n >= start && lines[n] ~ /^[ \t]*$/) n--
      for (i = start; i <= n; i++) print lines[i]
    }' "$1"
}

# --- Checks -----------------------------------------------------------------------------------

# The findings for the report <file> of <kind> against <facts file>: check TAB detail per line
# (none: it passed). summary and direction: no internals; every kind: what it names is in the
# facts; direction: no percentages, every milestone named.
_rp_check() {
  local file="$1" kind="$2" facts="$3"
  local plain="${CHORUS_REPORT_PLAIN_WORDS-core stack system docs dev events setup ui base}"
  jq -rn --rawfile text "$file" --slurpfile f "$facts" --arg kind "$kind" --arg plain "$plain" "$_RP_JQ_CHECK"
}

# shellcheck disable=SC2016
_RP_JQ_CHECK='
$f[0] as $F |
($F | tostring) as $FT |
($text | sub("\\A---\\n[\\s\\S]*?\\n---\\n"; "") | split("\n") | map(select(test("^\\*\\*Period:") | not)) | join("\n")) as $body |
($F.commits | if type == "array" then map(.sha) else [] end) as $shas |
($plain | split(" ") | map(select(length > 0))) as $plainw |
(($F.sources | map(.repo)) + ($F.identifiers // []) + (($F.versions // []) | map(.package | split("/") | .[-1])) +
 (($F.events | if type == "object" then .items else null end) // [] | map(.subject // "" | split("/") | .[-1] | select(test("^[a-z][a-z0-9-]+$")))) +
 ["anfs", "chorus", "git"] + (if ($F.host // "") != "" then [$F.host | ascii_downcase] else [] end)
 | unique | map(select(length > 1)) - $plainw) as $ids |
def tokens($re): [$body | scan($re)] | map(if type == "array" then .[0] else . end) | unique;
# the items the facts know (format 2 ids: anfs-7k3q), and their prefixes
([$FT | scan("(?<![A-Za-z0-9_/.-])([a-z][a-z0-9]{0,11}-[0-9a-z]{4,8})(?![A-Za-z0-9_-])") | .[0] | select(test("[0-9]"))] | unique) as $fids |
($fids | map(split("-")[0]) | unique) as $prefixes |
def itemtokens: tokens("(?<![A-Za-z0-9_/.-])([a-z][a-z0-9]{0,11}-[0-9a-z]{4,8})(?![A-Za-z0-9_-])") | map(select(test("[0-9]") and ((split("-")[0]) as $p | $prefixes | index([$p]))));
def finding($c; $d): "\($c)\t\($d)";
def inner: $kind == "summary" or $kind == "direction";
# trace: what a report names is in the facts
(tokens("(?<![0-9A-Za-z_-])[0-9a-f]{7,40}(?![0-9A-Za-z_-])") | map(select(test("[a-f]") and test("[0-9]"))) |
   map(. as $s | select(($shas | map(startswith($s)) | any) | not)) | .[] | finding("commit"; "\(.) is no commit of the period")),
(tokens("(?<![0-9A-Za-z.])v?([0-9]+\\.[0-9]+\\.[0-9]+)(?![0-9.])") |
   map(select(. as $v | $FT | test("(?<![0-9.])" + ($v | gsub("\\."; "\\.")) + "(?![0-9])") | not)) | .[] | finding("version"; "\(.) is in no fact")),
(tokens("(?<![A-Za-z0-9_/.-])([a-z][a-z0-9-]+/[0-9]{2}[a-z]?)(?![0-9A-Za-z])") |
   map(select((split("/")[0]) as $u | ($F.sources | map(.repo) | index([$u]) | not))) |
   map(select(. as $r | $FT | contains($r) | not)) | .[] | finding("plan"; "\(.) is in no fact")),
(itemtokens | map(select(. as $i | $fids | index([$i]) | not)) | .[] | finding("item"; "\(.) is in no fact")),
# internals: the summary and direction name no tool, host, address, path, commit or version
(if inner then
   (tokens("`[^`\n]+`") | .[] | finding("internals"; "code: \(.)")),
   (tokens("(?<![A-Za-z0-9])(?:~|/Users|/home|/etc|/var|/opt|/tmp)/[^\\s)]+") | .[] | finding("internals"; "path: \(.)")),
   (tokens("(?<![A-Za-z0-9])[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]*\\.(?:md|sh|yml|yaml|json|bats|rb|ts|go|toml|env|plist)(?![A-Za-z0-9])") | .[] | finding("internals"; "path: \(.)")),
   (tokens("https?://[^\\s)>]+") | .[] | finding("internals"; "address: \(.)")),
   (tokens("(?<![0-9.])[0-9]{1,3}(?:\\.[0-9]{1,3}){3}(?![0-9.])") | .[] | finding("internals"; "address: \(.)")),
   (tokens("(?<![A-Za-z0-9-])[a-z0-9-]+\\.(?:local|lan|internal|home\\.arpa|ts\\.net)(?![A-Za-z0-9])") | .[] | finding("internals"; "host: \(.)")),
   (tokens("(?<![0-9A-Za-z_-])[0-9a-f]{7,40}(?![0-9A-Za-z_-])") |
      map(select((test("[a-f]") and test("[0-9]")) or (. as $s | $shas | map(startswith($s)) | any))) | .[] | finding("internals"; "commit: \(.)")),
   (tokens("(?<![0-9A-Za-z.])v?[0-9]+\\.[0-9]+\\.[0-9]+(?![0-9.])") | .[] | finding("internals"; "version: \(.)")),
   (tokens("(?<![A-Za-z0-9_/.-])[a-z][a-z0-9-]+/[0-9]{2}[a-z]?(?![0-9A-Za-z])") | .[] | finding("internals"; "plan: \(.)")),
   (itemtokens | .[] | finding("internals"; "item: \(.)")),
   ($ids | map(. as $id | select($body | test("(?<![A-Za-z0-9_/.@-])" + ($id | gsub("(?<c>[.+*?()\\[\\]{}|^$\\\\])"; "\\\(.c)")) + "(?![A-Za-z0-9_@-])"))) | .[] | finding("internals"; "tool or host: \(.)"))
 else empty end),
(if $kind == "direction" then
   (tokens("[0-9]+(?:\\.[0-9]+)? ?(?:%|percent)") | .[] | finding("percent"; "\(.): a milestone is measured by its criteria, in words")),
   (($F.milestones // []) | map(.id) | map(select(. as $m | $body | test("(?<![A-Za-z0-9])" + $m + "(?![0-9])") | not)) | .[] | finding("milestone"; "\(.) is not named"))
 else empty end)
'

# --- Delivery ---------------------------------------------------------------------------------

# An OS notification: <title> <message>. macOS: osascript; Linux: notify-send. Nothing elsewhere.
_rp_notify() {
  local title="$1" msg="$2"
  case "${CHORUS_TEST_OS:-$OSTYPE}" in
    darwin*|macos)
      command -v osascript >/dev/null 2>&1 || return 0
      title="${title//\"/\'}" msg="${msg//\"/\'}"
      osascript -e "display notification \"$msg\" with title \"$title\"" >/dev/null 2>&1 || true ;;
    *)
      command -v notify-send >/dev/null 2>&1 || return 0
      notify-send "$title" "$msg" >/dev/null 2>&1 || true ;;
  esac
}

# Append a report's record to the state: <kind> <start> <end> <file> <findings>
_rp_record() {
  local line
  _now; _iso "$REPLY"
  line=$(jq -cn --arg at "$REPLY" --arg p "$RP_NAME" --arg k "$1" --argjson s "$2" --argjson e "$3" \
    --arg f "$4" --argjson n "$5" \
    '{at:$at, project:$p, kind:$k, start_epoch:$s, end_epoch:$e, file:$f, findings:$n}')
  mkdir -p -- "$CHORUS_STATE_HOME" || anfs_fail 1 "cannot make $(anfs_display "$CHORUS_STATE_HOME")"
  printf '%s\n' "$line" >> "$REPORT_STATE"
}
