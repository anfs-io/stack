#!/usr/bin/env bash
# chorus's projects, found (chorus 0.11.0, anfs-daqw): a project is defined by the file chorus.yml
# at the root of its docs repo (its source; FORMAT.md 2.6), versioned with the work. chorus finds
# them among the repositories anfs knows here: the sources (`anfs src ls --json`) and the
# installed spaces' repositories (`wsm repo list --json`). A repo the file names is an id, never a
# path: a source's alias (`core`) or a wsm repository id (`anfs-dev/runtime`), resolved through
# those two lists, never by guessing paths.
#
#   _pj_lists               the two lists, into PJ_DIR[id] (its clone here; "" not cloned), PJ_SRC
#                           (the source aliases), PJ_WSM (the wsm ids), PJ_ID_OF[canonical dir]
#   _pj_discover            the projects cache's content (bin/chorus's _projects_load: CACHE_HEAD,
#                           the watched paths, a line per project), on stdout
#   _pj_cmd_add, _pj_cmd_remove, _pj_cmd_import   the writers of a repo's chorus.yml
#
# Sourced by bin/chorus only when the cache is stale, and by the project commands that write: never
# on check's and brief's path while the cache is fresh. Needs chorus's own functions (_canon,
# _common_of, _name_ok, _expand, ...), yq and jq. The bash floor.

PJ_FILE=chorus.yml

declare -gA PJ_DIR=() PJ_ID_OF=() PJ_KNOWN=()
declare -ga PJ_SRC=() PJ_WSM=() PJ_WATCH=()
_PJ_LISTED=false

# The repositories anfs knows here (see the header). Each list's failure is a warning (outside
# check and brief) and that list is empty: a project naming its ids has them unresolved
_pj_lists() {
  local out id dir space path c home sh
  $_PJ_LISTED && return 0
  _PJ_LISTED=true
  PJ_DIR=() PJ_ID_OF=() PJ_KNOWN=() PJ_SRC=() PJ_WSM=() PJ_WATCH=()
  # what the lists are made from, for the cache: the source lists and their clones' directory,
  # the spaces' directory and, below, each installed space's and each clone
  sh="${WSM_SPACES_HOME:-}"
  if [[ -z "$sh" ]] && declare -F anfs_conf_value >/dev/null && anfs_conf_value wsm WSM_SPACES_HOME; then sh="$REPLY"; fi
  [[ -n "$sh" ]] || sh="$HOME/spaces"
  PJ_WATCH+=("$ANFS_USER_LIST" "$ANFS_SYSTEM_LIST" "$ANFS_SOURCES_HOME" "$sh")
  if command -v anfs >/dev/null 2>&1; then
    if out=$(anfs src ls --json </dev/null 2>/dev/null); then
      while IFS=$'\t' read -r id dir; do
        [[ -n "$id" ]] || continue
        [[ -n "$dir" && -d "$dir" ]] || dir=""
        PJ_SRC+=("$id") PJ_KNOWN[$id]=src PJ_DIR[$id]="$dir"
        if [[ -n "$dir" ]]; then _canon "$dir"; PJ_ID_OF[$REPLY]="${PJ_ID_OF[$REPLY]:-$id}"; PJ_WATCH+=("$dir"); fi
      done < <(jq -r '.[] | [.source // "", .path // ""] | @tsv' <<< "$out" 2>/dev/null)
    else
      $_CHORUS_HOT || anfs_warn "anfs src ls failed: the sources' repos are not found"
    fi
  fi
  if command -v wsm >/dev/null 2>&1; then
    if out=$(wsm repo list --json </dev/null 2>/dev/null); then
      while IFS=$'\t' read -r id dir space path; do
        [[ -n "$id" ]] || continue
        [[ -n "$dir" && -d "$dir" ]] || dir=""
        PJ_WSM+=("$id") PJ_KNOWN[$id]=wsm PJ_DIR[$id]="$dir"
        [[ -n "$dir" ]] || continue
        _canon "$dir"; PJ_ID_OF[$REPLY]="${PJ_ID_OF[$REPLY]:-$id}"
        PJ_WATCH+=("$dir")
        # the space's directory and those above it, up to the spaces' (a repo cloned, a space installed)
        home="${dir%/"$path"}"
        [[ -n "$path" && "$home" != "$dir" ]] || continue
        c="$home"
        while [[ -n "$c" && "$c" != "$sh" && "$c" != / && "$c" == "$sh"/* ]]; do
          PJ_WATCH+=("$c")
          c="${c%/*}"
        done
        [[ "$home" == "$sh"/* ]] || PJ_WATCH+=("$home")
      done < <(jq -r '.[] | [.repository // "", .dir // "", .space // "", .path // ""] | @tsv' <<< "$out" 2>/dev/null)
    else
      $_CHORUS_HOT || anfs_warn "wsm repo list failed: the spaces' repos are not found"
    fi
  fi
  return 0
}

# Resolve one id into REPLY (its clone's directory); 1 and PJ_WHY (unknown, not cloned here, a
# path) when it does not resolve. An id with a / is a wsm repository's, else a source's alias
_pj_resolve() {
  local id="$1"
  REPLY="" PJ_WHY=""
  if [[ "$id" == /* || "$id" == "~"* || "$id" == .* ]]; then PJ_WHY="a path, not an id"; return 1; fi
  if [[ -z "${PJ_KNOWN[$id]:-}" ]]; then
    if [[ "$id" == */* ]]; then PJ_WHY="no such wsm repository (wsm repo list)"
    else PJ_WHY="no such source (anfs src ls)"; fi
    return 1
  fi
  if [[ -z "${PJ_DIR[$id]}" ]]; then
    if [[ "${PJ_KNOWN[$id]}" == wsm ]]; then PJ_WHY="not cloned here (wsm repo install $id)"
    else PJ_WHY="not cloned here (anfs src update $id)"; fi
    return 1
  fi
  REPLY="${PJ_DIR[$id]}"
}

# Severity of an unresolved id's reason: error (the source names something that is no repo),
# warning (a repo this host has not cloned)
_pj_sev() { case "$1" in "not cloned here"*) REPLY=warning ;; *) REPLY=error ;; esac; }

# Read one chorus.yml (of the repo <id> at <dir>) into the cache's line, printed (bin/chorus's
# _projects_load reads its fields). Its status is ok, or why the project is skipped
_pj_line() {
  local file="$1" sid="$2" sdir="$3" json name="" status="" level="" prefix="" scanon scommon=""
  local kind id rest r
  local -a ids=() rpaths=() rcanon=() rcommon=() unres=() rids=() report=()
  _canon "$sdir"; scanon="$REPLY"
  _common_of "$sdir" && scommon="$REPLY"
  # one yq: the file as JSON; jq says what each key is
  if ! json=$(yq -o=json -I=0 '.' "$file" 2>/dev/null); then status="not YAML"
  else
    # shellcheck disable=SC2016
    local prog='
      def t: type;
      if t != "object" then "E\tnot a map (name:, repos:, level:)"
      else
        ("N\t" + (if (.name|t) == "string" then .name elif .name == null then "" else "!" end)),
        ("P\t" + (if (.prefix|t) == "string" then .prefix elif .prefix == null then "" else "!" end)),
        ("L\t" + (if (.level|t) == "string" then .level elif .level == null then "block" else "!" end)),
        (if .repos == null then empty elif (.repos|t) != "array" then "E\trepos: not a list of ids"
         else (.repos[] | if t == "string" then "R\t" + . else "X\trepos: an item is not an id" end) end),
        (if (.report|t) == "object" and .report.repos != null then
           (if (.report.repos|t) != "array" then "W\treport.repos: not a list of ids; none is read"
            else (.report.repos[] | if t == "string" then "O\t" + . else "W\treport.repos: an item is not an id; left out" end) end)
         elif .report != null and (.report|t) != "object" then "W\treport: not a map ({repos: [...]}); none is read"
         else empty end)
      end'
    while IFS=$'\t' read -r kind rest; do
      case "$kind" in
        E) status="$rest" ;;
        X) [[ -n "$status" ]] || status="$rest" ;;
        N) name="$rest" ;;
        P) prefix="$rest" ;;
        L) level="$rest" ;;
        R) ids+=("$rest") ;;
        O) rids+=("$rest") ;;
        W) unres+=("warning - $rest") ;;
      esac
    done < <(jq -r "$prog" <<< "$json" 2>/dev/null)
    if [[ -z "$status" ]]; then
      if [[ -z "$name" ]]; then status="name: missing (the project's name)"
      elif [[ "$name" == "!" ]] || ! _name_ok "$name"; then status="name: not a plain name (letters, digits, . _ -)"
      elif [[ "$prefix" == "!" ]] || [[ -n "$prefix" && ! "$prefix" =~ ^[a-z][a-z0-9]{0,11}$ ]]; then
        status="prefix: not an id prefix (lowercase letters and digits, a letter first, at most 12)"
      elif [[ "$level" != block && "$level" != warn && "$level" != off ]]; then
        status="level: ${level/#!/it} is not block, warn or off"
      fi
    fi
  fi
  if [[ -z "$name" || "$name" == "!" ]]; then name="${sid//\//-}"; fi
  for id in ${ids[@]+"${ids[@]}"}; do
    if _pj_resolve "$id"; then
      rpaths+=("$REPLY")
      _canon "$REPLY"; rcanon+=("$REPLY")
      if _common_of "$REPLY"; then rcommon+=("$REPLY"); else rcommon+=(""); fi
    else
      _pj_sev "$PJ_WHY"
      unres+=("$REPLY $id $PJ_WHY")
    fi
  done
  for id in ${rids[@]+"${rids[@]}"}; do
    if _pj_resolve "$id"; then report+=("$REPLY")
    else _pj_sev "$PJ_WHY"; unres+=("$REPLY $id report.repos: $PJ_WHY"); fi
  done
  local IFS="$RS"
  printf '%s\n' "$name$US$file$US${status:-ok}$US$level${US}chorus$US$sdir$US$scanon$US$scommon$US${rpaths[*]}$US${rcanon[*]}$US${rcommon[*]}$US$prefix$US$sid$US${ids[*]}$US${unres[*]}$US${report[*]}$US${rids[*]}"
}

# The cache's content (see the header): every repo anfs knows here with a chorus.yml at its root
# is a project's source. Two of one name: the second is skipped, naming the first
_pj_discover() {
  local id dir f line name w
  local -a lines=() found=()
  local -A seen_dir=() names=()
  _pj_lists
  for id in ${PJ_SRC[@]+"${PJ_SRC[@]}"} ${PJ_WSM[@]+"${PJ_WSM[@]}"}; do
    dir="${PJ_DIR[$id]}"
    [[ -n "$dir" ]] || continue
    _canon "$dir"
    [[ -z "${seen_dir[$REPLY]:-}" ]] || continue
    seen_dir[$REPLY]=1
    f="$dir/$PJ_FILE"
    [[ -f "$f" ]] || continue
    PJ_WATCH+=("$f")
    line=$(_pj_line "$f" "$id" "$dir")
    name="${line%%"$US"*}"
    if [[ -n "${names[$name]:-}" ]]; then
      local rest="${line#*"$US"}"; rest="${rest#*"$US"}"; rest="${rest#*"$US"}"
      line="$name$US$f${US}the name $name is $(anfs_display "${names[$name]}")'s too$US$rest"
    else
      names[$name]="$f"
    fi
    found+=("$line")
  done
  printf '%s\n' "$CACHE_HEAD"
  for w in ${PJ_WATCH[@]+"${PJ_WATCH[@]}"}; do
    [[ -n "$w" ]] || continue
    if [[ -e "$w" ]]; then printf '#w %s\n' "$w"; else printf '#a %s\n' "$w"; fi
  done
  [[ ${#found[@]} -eq 0 ]] || printf '%s\n' "${found[@]}" | LC_ALL=C sort
}

# --- Writing a repo's chorus.yml ------------------------------------------------------------------

# The file's text, into REPLY: <name> <level> <prefix or ""> <repo ids, RS> <report ids, RS>
_pj_text() {
  local name="$1" level="$2" prefix="$3" id
  local -a ids=() rids=()
  [[ -z "$4" ]] || IFS="$RS" read -ra ids <<< "$4"
  [[ -z "$5" ]] || IFS="$RS" read -ra rids <<< "$5"
  REPLY="# chorus project $name: found by chorus in this repo (chorus FORMAT.md 2.6). Repos are ids,"$'\n'
  REPLY+="# never paths: a source's alias (anfs src ls) or a wsm repository id (wsm repo list)."$'\n'
  REPLY+="name: $name"$'\n'
  [[ -z "$prefix" ]] || REPLY+="prefix: $prefix"$'\n'
  REPLY+="level: $level"$'\n'
  if [[ ${#ids[@]} -eq 0 ]]; then REPLY+="repos: []"$'\n'
  else
    REPLY+="repos:"$'\n'
    for id in "${ids[@]}"; do REPLY+="  - $id"$'\n'; done
  fi
  if [[ ${#rids[@]} -gt 0 ]]; then
    REPLY+="report:"$'\n'"  repos:"$'\n'
    for id in "${rids[@]}"; do REPLY+="    - $id"$'\n'; done
  fi
}

# The id of the repo at <dir> into REPLY (a source's alias or a wsm repository id; the clone's
# canonical directory, or its work tree's, matched); 1 when it is none anfs knows here
_pj_id_of_dir() {
  local d
  _pj_lists
  _canon "$1"; d="$REPLY"
  REPLY="${PJ_ID_OF[$d]:-}"
  [[ -n "$REPLY" ]]
}

# The source's repo, named by <id or directory>, into PJ_SID and PJ_SDIR; a failure naming it
_pj_source() {
  local s="$1"
  _pj_lists
  if [[ -d "$s" ]]; then
    _pj_id_of_dir "$s" || anfs_fail_next "$EX_NOTFOUND" "wsm repo list; anfs src ls" "$(anfs_display "$s"): not a repository anfs knows here (a source, or a space's repository)"
    PJ_SID="$REPLY" PJ_SDIR="${PJ_DIR[$REPLY]}"
  else
    _pj_resolve "$s" || anfs_fail "$EX_NOTFOUND" "$s: $PJ_WHY"
    PJ_SID="$s" PJ_SDIR="$REPLY"
  fi
}

# Write <file> with <text>, saying what to commit
_pj_write() {
  local file="$1" text="$2"
  anfs_write_atomic "$file" "$text" 644 || anfs_fail 1 "cannot write $(anfs_display "$file")"
  rm -f -- "$PROJECTS_CACHE" 2>/dev/null || true
}

# chorus project add <name> [--source id|dir] --repo id... [--level] [--prefix]
_pj_cmd_add() {
  local name="$1" level="${CLI_OPT[level]:-block}" prefix="${CLI_OPT[prefix]:-}" file id ids=""
  local -a repos=()
  _name_ok "$name" || cli_usage_err "$name: a project's name is a plain name (letters, digits, . _ -)"
  [[ "$level" == block || "$level" == warn || "$level" == off ]] || cli_usage_err "--level: block, warn or off, not $level"
  [[ -z "$prefix" || "$prefix" =~ ^[a-z][a-z0-9]{0,11}$ ]] ||
    cli_usage_err "--prefix: lowercase letters and digits, a letter first, at most 12"
  [[ -z "${CLI_OPT[repo]:-}" ]] || mapfile -t repos <<< "${CLI_OPT[repo]}"
  _pj_source "${CLI_OPT[source]:-.}"
  file="$PJ_SDIR/$PJ_FILE"
  [[ ! -e "$file" ]] || anfs_fail "$EX_EXISTS" "$(anfs_display "$file"): the repo defines a project already: edit it, or chorus project remove it first"
  for id in ${repos[@]+"${repos[@]}"}; do
    [[ -n "$id" ]] || continue
    _pj_resolve "$id" || {
      _pj_sev "$PJ_WHY"
      [[ "$REPLY" == warning ]] || anfs_fail "$EX_NOTFOUND" "--repo $id: $PJ_WHY"
      anfs_warn "--repo $id: $PJ_WHY: written anyway"
    }
    ids+="${ids:+$RS}$id"
  done
  _pj_text "$name" "$level" "$prefix" "$ids" ""
  _pj_write "$file" "$REPLY"
  if anfs_json_on; then anfs_result project "$name" file "$file"; return 0; fi
  echo "chorus: project $name written ($(anfs_display "$file")); commit it in that repo: git add $PJ_FILE && git commit --only -- $PJ_FILE"
}

# chorus project remove <name>: its source's chorus.yml, deleted (nothing else)
_pj_cmd_remove() {
  local name="$1" i file
  _project_index_any "$name" || anfs_fail_next "$EX_NOTFOUND" "chorus project list" "$name: no such project"
  i="$REPLY" file="${P_FILE[$i]}"
  anfs_confirm "This deletes $(anfs_display "$file") (chorus no longer finds project $name; nothing else is touched)" "Remove project $name?"
  rm -f -- "$file" || anfs_fail 1 "cannot remove $(anfs_display "$file")"
  rm -f -- "$PROJECTS_CACHE" 2>/dev/null || true
  if anfs_json_on; then anfs_result project "$name" status removed file "$file"; return 0; fi
  echo "chorus: project $name removed ($(anfs_display "$file")); commit it in that repo: git commit --only -- $PJ_FILE"
}

# chorus project import <name> [-y] [--keep] [--force]: ~/.config/chorus/projects/<name>.yml (the
# hand-written file of chorus 0.10 and before) written as its source's chorus.yml, each path an
# id; then the old file removed once the person confirms (-y), or kept (--keep)
_pj_cmd_import() {
  local name="$1" old="$PROJECTS_DIR/$1.yml" out kind rest spath level="" prefix="" p file
  local ids="" rids="" missing=""
  local -a repos=() reps=()
  _name_ok "$name" || cli_usage_err "$name: a project's name is a plain name (letters, digits, . _ -)"
  [[ -f "$old" ]] || anfs_fail_next "$EX_NOTFOUND" "ls $(anfs_display "$PROJECTS_DIR")" "$(anfs_display "$old"): no such file"
  # shellcheck disable=SC2016
  out=$(yq -r '"S\t" + ((.source.path | select(tag == "!!str")) // ""),
    "L\t" + ((.level | select(tag == "!!str")) // "block"),
    "P\t" + ((.prefix | select(tag == "!!str")) // ""),
    ((.repos // []) | .[] | select(tag == "!!str") | "R\t" + .),
    ((.report.repos // []) | select(tag == "!!seq") | .[] | select(tag == "!!str") | "O\t" + .)' "$old" 2>/dev/null) ||
    anfs_fail 1 "$(anfs_display "$old"): not YAML, or not a project's file"
  while IFS=$'\t' read -r kind rest; do
    case "$kind" in
      S) spath="$rest" ;; L) level="$rest" ;; P) prefix="$rest" ;;
      R) repos+=("$rest") ;; O) reps+=("$rest") ;;
    esac
  done <<< "$out"
  [[ -n "${spath:-}" ]] || anfs_fail 1 "$(anfs_display "$old"): source: no path"
  [[ "$level" == block || "$level" == warn ]] || anfs_fail 1 "$(anfs_display "$old"): level: $level is not block or warn"
  _pj_lists
  # every path an id, or refused naming each that has none
  _expand "$spath" || anfs_fail 1 "$(anfs_display "$old"): source: $spath is not an absolute path"
  spath="$REPLY"
  if [[ -d "$spath" ]] && _pj_id_of_dir "$spath"; then PJ_SID="$REPLY" PJ_SDIR="${PJ_DIR[$REPLY]}"
  else missing+="${missing:+, }source $(anfs_display "$spath")"; fi
  for p in ${repos[@]+"${repos[@]}"}; do
    if _expand "$p" && [[ -d "$REPLY" ]] && _pj_id_of_dir "$REPLY"; then ids+="${ids:+$RS}$REPLY"
    else missing+="${missing:+, }$p"; fi
  done
  for p in ${reps[@]+"${reps[@]}"}; do
    if _expand "$p" && [[ -d "$REPLY" ]] && _pj_id_of_dir "$REPLY"; then rids+="${rids:+$RS}$REPLY"
    else missing+="${missing:+, }report.repos $p"; fi
  done
  [[ -z "$missing" ]] || anfs_fail_next 1 "wsm repo list; anfs src ls" \
    "$(anfs_display "$old"): no id for $missing: a repo is named by a source's alias or a wsm repository id; clone it through anfs (anfs src add, wsm repo install), or take it out of the file"
  file="$PJ_SDIR/$PJ_FILE"
  _pj_text "$name" "$level" "$prefix" "$ids" "$rids"
  local text="$REPLY" said
  if [[ -f "$file" ]]; then
    if [[ "$(< "$file")"$'\n' == "$text" ]]; then said="unchanged"
    elif ${CLI_OPT[force]:-false}; then _pj_write "$file" "$text"; said="written (replaced)"
    else anfs_fail "$EX_EXISTS" "$(anfs_display "$file") is there and says otherwise: compare, or --force to replace it"
    fi
  else
    _pj_write "$file" "$text"; said="written"
  fi
  anfs_item "$(anfs_display "$file")" "$said" "project $name, from $(anfs_display "$old")"
  [[ "$said" == unchanged ]] || echo "chorus: commit it in that repo: git -C $(anfs_display "$PJ_SDIR") add $PJ_FILE && git -C $(anfs_display "$PJ_SDIR") commit --only -m 'chorus: project $name defined here' -- $PJ_FILE"
  if ${CLI_OPT[keep]:-false}; then
    echo "chorus: $(anfs_display "$old") kept (no longer read): chorus project import $name -y removes it"
    return 0
  fi
  anfs_confirm "This deletes $(anfs_display "$old"), no longer read: project $name is found in $(anfs_display "$file")" "Remove $(anfs_display "$old")?"
  rm -f -- "$old" || anfs_fail 1 "cannot remove $(anfs_display "$old")"
  rmdir -- "$PROJECTS_DIR" 2>/dev/null || true
  rm -f -- "$PROJECTS_CACHE" 2>/dev/null || true
  echo "chorus: $(anfs_display "$old") removed"
}
