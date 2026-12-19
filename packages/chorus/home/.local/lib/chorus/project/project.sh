#!/usr/bin/env bash
# chorus's docs stores, found (chorus 0.26.0, anfs-49apq; before it, projects: chorus 0.11.0,
# anfs-daqw). A docs store is a space's repository with `role: docs` in its space.yml (wsm role
# ls); it governs the code repositories of its space's tree (each code repo by the nearest store
# up the tree, as wsm resolves `docs`) and what the space's `policy.governs` names beyond it, at
# the space's `policy.guard` (block, warn, off). The store's own settings are its chorus.yml
# (FORMAT.md 2.6): `prefix` (its items' ids and its label), `report.repos`, `planned`,
# `priorities`, `docs`. Its id is the repository's (lib/anfs/repo.sh's anfs_repo_id: .anfs/id).
#
# For a while (deprecated, said by chorus lint): a chorus.yml's `name:`, `level:` and `repos:`, the
# project keys of chorus 0.11-0.25, are read where the space does not say (a store's chorus.yml
# with `repos:` and a space with no `policy.governs` keeps exactly those repos), and a repo with a
# chorus.yml that names a project and that no space calls a docs store is still found, as before.
#
# A repo a store names is an id, never a path: a source's alias (`core`) or a wsm repository id
# (`anfs-dev/runtime`), resolved through `anfs src ls --json` and `wsm repo list --json`.
#
#   _pj_lists               the lists, into PJ_DIR[id] (its clone here; "" not cloned), PJ_SRC
#                           (the source aliases), PJ_WSM (the wsm ids), PJ_ID_OF[canonical dir],
#                           PJ_ROLE[id], PJ_SPACE[id] (a wsm repo's), PJ_SPDIR[space] (installed)
#   _pj_roles               PJ_DOCS_OF[space]: the docs store each space resolves to (wsm role ls);
#                           PJ_PARENT[space]: its parent (wsm 0.21's parent; "" at the top)
#   _pj_space_dirs          PJ_SPACE_LINES: each installed space's directory and its store (#d)
#   _pj_discover            the cache's content (bin/chorus's _projects_load: CACHE_HEAD, the
#                           watched paths, a line per store), on stdout
#
# Sourced by bin/chorus only when the cache is stale, and by the commands that write: never on
# check's and brief's path while the cache is fresh. Needs chorus's own functions (_canon,
# _common_of, _name_ok, _expand, ...), yq and jq. The bash floor.

PJ_FILE=chorus.yml

declare -gA PJ_DIR=() PJ_ID_OF=() PJ_KNOWN=() PJ_ROLE=() PJ_SPACE=() PJ_SPDIR=() PJ_DOCS_OF=() PJ_PARENT=()
declare -ga PJ_SRC=() PJ_WSM=() PJ_WATCH=() PJ_SPACE_LINES=()
_PJ_LISTED=false _PJ_ROLES=false
# The repository id of a docs store (lib/anfs/repo.sh, core/anfs 0.46.0): an older core has none
if ! declare -F anfs_repo_id >/dev/null && [[ -f "$ANFS_LIB_DIR/repo.sh" ]]; then
  # shellcheck source=/dev/null
  source "$ANFS_LIB_DIR/repo.sh"
fi

# The repositories anfs knows here (see the header). Each list's failure is a warning (outside
# check and brief) and that list is empty: a project naming its ids has them unresolved
_pj_lists() {
  local out id dir space path c home sh
  $_PJ_LISTED && return 0
  _PJ_LISTED=true
  PJ_DIR=() PJ_ID_OF=() PJ_KNOWN=() PJ_SRC=() PJ_WSM=() PJ_WATCH=() PJ_ROLE=() PJ_SPACE=() PJ_SPDIR=()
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
      local role
      while IFS=$'\t' read -r id dir space path role; do
        [[ -n "$id" ]] || continue
        [[ -n "$dir" && -d "$dir" ]] || dir=""
        PJ_WSM+=("$id") PJ_KNOWN[$id]=wsm PJ_DIR[$id]="$dir" PJ_ROLE[$id]="${role:-code}" PJ_SPACE[$id]="$space"
        [[ -n "$dir" ]] || continue
        _canon "$dir"; PJ_ID_OF[$REPLY]="${PJ_ID_OF[$REPLY]:-$id}"
        PJ_WATCH+=("$dir")
        # the space's directory and those above it, up to the spaces' (a repo cloned, a space installed)
        home="${dir%/"$path"}"
        [[ -n "$path" && "$home" != "$dir" ]] || continue
        if [[ -n "$space" && -z "${PJ_SPDIR[$space]:-}" ]]; then
          PJ_SPDIR[$space]="$home"
          # its space.yml: roles and policy (followed: a link into the source)
          PJ_WATCH+=("$home/space.yml")
        fi
        c="$home"
        while [[ -n "$c" && "$c" != "$sh" && "$c" != / && "$c" == "$sh"/* ]]; do
          PJ_WATCH+=("$c")
          c="${c%/*}"
        done
        [[ "$home" == "$sh"/* ]] || PJ_WATCH+=("$home")
      done < <(jq -r '.[] | [.repository // "", .dir // "", .space // "", .path // "", .role // ""] | @tsv' <<< "$out" 2>/dev/null)
    else
      $_CHORUS_HOT || anfs_warn "wsm repo list failed: the spaces' repos are not found"
    fi
  fi
  return 0
}

# The docs store each space resolves to, up the tree (wsm role ls --role=docs: a space with none
# asks its parent), into PJ_DOCS_OF[space] (a wsm repository id), and each space's parent into
# PJ_PARENT[space] (wsm 0.21.0's parent; an older wsm says none: every store is then at the top).
# _PJ_ROLES_OK false when wsm cannot say (a wsm before 0.20.0): a store then governs its own
# space's code repos only
_PJ_ROLES_OK=false
_pj_roles() {
  local out space repo parent
  $_PJ_ROLES && return 0
  _PJ_ROLES=true
  PJ_DOCS_OF=() PJ_PARENT=()
  command -v wsm >/dev/null 2>&1 || return 0
  out=$(wsm role list --json --role=docs </dev/null 2>/dev/null) || return 0
  _PJ_ROLES_OK=true
  while IFS=$'\t' read -r space repo parent; do
    [[ -n "$space" ]] || continue
    PJ_PARENT[$space]="$parent"
    [[ -n "$repo" ]] || continue
    PJ_DOCS_OF[$space]="$repo"
  done < <(jq -r '.[] | select(.role == "docs") | [.space // "", .repository // "", .parent // ""] | @tsv' <<< "$out" 2>/dev/null)
}

# The store above store <sid> (a wsm repository id) into REPLY: the docs its space's parent
# resolves to (the nearest store up the tree past its own space), "" at the top (anfs-hw0r8). A
# store never names itself (a parent that resolves back to it), so a walk up always ends
_pj_up() {
  local sid="$1" sp parent
  REPLY=""
  _pj_roles
  sp="${PJ_SPACE[$sid]:-}"
  [[ -n "$sp" ]] || return 0
  parent="${PJ_PARENT[$sp]:-}"
  [[ -n "$parent" ]] || return 0
  REPLY="${PJ_DOCS_OF[$parent]:-}"
  [[ "$REPLY" != "$sid" ]] || REPLY=""
}

# The code repositories store <sid> (a wsm repository id) governs by the tree, RS-joined into REPLY:
# each wsm repository of role code whose space resolves its docs to <sid>
_pj_tree_ids() {
  local sid="$1" r sp="${PJ_SPACE[$1]:-}" out=""
  _pj_roles
  for r in ${PJ_WSM[@]+"${PJ_WSM[@]}"}; do
    [[ "${PJ_ROLE[$r]:-code}" == code ]] || continue
    if $_PJ_ROLES_OK; then [[ "${PJ_DOCS_OF[${PJ_SPACE[$r]:-}]:-}" == "$sid" ]] || continue
    else [[ -n "$sp" && "${PJ_SPACE[$r]:-}" == "$sp" ]] || continue
    fi
    out+="${out:+$RS}$r"
  done
  REPLY="$out"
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

# A label for a store whose settings give none, from its space's id (anfs-dev: anfsdev) into REPLY
_pj_label() {
  local l="${1##*/}"
  l="${l,,}" l="${l//[^a-z0-9]/}"
  while [[ -n "$l" && ! "$l" =~ ^[a-z] ]]; do l="${l#?}"; done
  REPLY="${l:0:12}"
}

# Read a store (or a project of chorus 0.11-0.25: <mode> project) into the cache's line, printed
# (bin/chorus's _projects_load reads its fields): <the store's chorus.yml> <the repo's id> <its
# dir> [store|project]. Its status is ok, or why it is skipped. A store's guard and governs come
# from its space's policy (space.yml), its prefix and report.repos from its chorus.yml; the old
# keys where the space does not say, each named in the line's deprecated field
_pj_line() {
  local file="$1" sid="$2" sdir="$3" mode="${4:-project}" json='{}' name="" status="" level="" prefix="" scanon scommon=""
  local kind id rest r space="" spfile="" pol='{}' guard="" hasrepos=false hasgov=false store="" dep=""
  local -a ids=() rpaths=() rcanon=() rcommon=() unres=() rids=() report=() gov=()
  _canon "$sdir"; scanon="$REPLY"
  _common_of "$sdir" && scommon="$REPLY"
  if [[ -f "$file" ]] && ! json=$(yq -o=json -I=0 '.' "$file" 2>/dev/null); then status="not YAML"; json='{}'; fi
  [[ -n "$json" && "$json" != null ]] || json='{}'
  # one jq: what each key of chorus.yml is
  # shellcheck disable=SC2016
  local prog='
    def t: type;
    if t != "object" then "E\tnot a map (prefix:, report:, ...)"
    else
      ("N\t" + (if (.name|t) == "string" then .name elif .name == null then "" else "!" end)),
      ("P\t" + (if (.prefix|t) == "string" then .prefix elif .prefix == null then "" else "!" end)),
      ("L\t" + (if (.level|t) == "string" then .level elif .level == null then "" else "!" end)),
      (if .repos == null then empty elif (.repos|t) != "array" then "E\trepos: not a list of ids"
       else ("K\t", (.repos[] | if t == "string" then "R\t" + . else "X\trepos: an item is not an id" end)) end),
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
      K) hasrepos=true ;;
      R) ids+=("$rest") ;;
      O) rids+=("$rest") ;;
      W) unres+=("warning - $rest") ;;
    esac
  done < <(jq -r "$prog" <<< "$json" 2>/dev/null)
  if [[ "$mode" == store ]]; then
    # the space's policy (every document of its space.yml, merged: anfs-a14pw)
    space="${PJ_SPACE[$sid]:-}" spfile="${PJ_SPDIR[$space]:-}"
    [[ -z "$spfile" ]] || spfile="$spfile/space.yml"
    if [[ -n "$spfile" && -f "$spfile" ]]; then
      pol=$(yq ea -o=json -I=0 '. as $d ireduce ({}; . * ($d // {})) | .policy // {}' "$spfile" 2>/dev/null) || pol='{}'
    fi
    # shellcheck disable=SC2016
    while IFS=$'\t' read -r kind rest; do
      case "$kind" in
        E) [[ -n "$status" ]] || status="$rest" ;;
        G) guard="$rest" ;;
        Y) hasgov=true ;;
        V) gov+=("$rest") ;;
      esac
    done < <(jq -r '
      def t: type;
      if t != "object" then "E\tspace.yml policy: not a map"
      else
        (if .guard == null then empty elif (.guard|t) == "string" then "G\t" + .guard else "G\t!" end),
        (if .governs == null then empty elif (.governs|t) != "array" then "E\tspace.yml policy.governs: not a list of ids"
         else ("Y\t", (.governs[] | if t == "string" then "V\t" + . else "E\tspace.yml policy.governs: an item is not an id" end)) end)
      end' <<< "$pol" 2>/dev/null)
    # the guard: the space's policy, else chorus.yml's level: (deprecated), else block
    if [[ -n "$guard" ]]; then level="$guard"
    elif [[ -n "$level" ]]; then dep+="${dep:+ }level"
    fi
    [[ -z "$name" ]] || dep+="${dep:+ }name"
    # what it governs: a chorus.yml's repos: while the space says nothing (exactly those, as
    # before); else its tree's code repos and policy.governs
    if $hasrepos && ! $hasgov; then
      dep+="${dep:+ }repos"
    else
      $hasrepos && dep+="${dep:+ }repos-ignored"
      ids=()
      _pj_tree_ids "$sid"
      [[ -z "$REPLY" ]] || IFS="$RS" read -ra ids <<< "$REPLY"
      for id in ${gov[@]+"${gov[@]}"}; do
        [[ " ${ids[*]} " == *" $id "* ]] || ids+=("$id")
      done
    fi
  fi
  [[ -n "$level" ]] || level=block
  if [[ -z "$status" ]]; then
    if [[ "$mode" != store && -z "$name" ]]; then status="name: missing (the project's name)"
    elif [[ "$name" == "!" ]] || [[ -n "$name" ]] && ! _name_ok "$name"; then status="name: not a plain name (letters, digits, . _ -)"
    elif [[ "$prefix" == "!" ]] || [[ -n "$prefix" && ! "$prefix" =~ ^[a-z][a-z0-9]{0,11}$ ]]; then
      status="prefix: not an id prefix (lowercase letters and digits, a letter first, at most 12)"
    elif [[ "$level" != block && "$level" != warn && "$level" != off ]]; then
      if [[ -n "$guard" ]]; then status="space.yml policy.guard: ${level/#!/it} is not block, warn or off"
      else status="level: ${level/#!/it} is not block, warn or off"; fi
    fi
  fi
  # the label: the prefix, else the old name, else the space's
  if [[ "$mode" == store ]]; then
    if [[ -n "$prefix" && "$prefix" != "!" ]]; then name="$prefix"
    elif [[ -z "$name" || "$name" == "!" ]]; then _pj_label "${space:-$sid}"; name="${REPLY:-${sid//\//-}}"
    fi
  elif [[ -z "$name" || "$name" == "!" ]]; then name="${sid//\//-}"
  fi
  # the store's id: the repository's (lib/anfs/repo.sh), "" when it has none (chorus lint says so)
  if declare -F anfs_repo_id >/dev/null && anfs_repo_id "$sdir"; then store="$REPLY"; fi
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
  [[ "$mode" == store ]] || dep="project"
  # the store above it (its parent space's docs: anfs-hw0r8), a store's only
  local up=""
  if [[ "$mode" == store ]]; then _pj_up "$sid"; up="$REPLY"; fi
  local deffile="$file"
  [[ "$mode" != store || -z "$spfile" ]] || deffile="$spfile"
  local IFS="$RS"
  printf '%s\n' "$name$US$deffile$US${status:-ok}$US$level${US}chorus$US$sdir$US$scanon$US$scommon$US${rpaths[*]}$US${rcanon[*]}$US${rcommon[*]}$US$prefix$US$sid$US${ids[*]}$US${unres[*]}$US${report[*]}$US${rids[*]}$US$store$US$space$US$dep$US$up"
}

# The cache's content (see the header): every wsm repository of role docs cloned here is a store;
# then, for a while, every repo with a chorus.yml naming a project that no space calls a store.
# Two of one label: the second is skipped, naming the first
_pj_discover() {
  local id dir f line name w mode
  local -a found=() cands=()
  local -A seen_dir=() names=()
  _pj_lists
  _pj_roles
  for id in ${PJ_WSM[@]+"${PJ_WSM[@]}"}; do
    [[ "${PJ_ROLE[$id]:-code}" == docs && -n "${PJ_DIR[$id]}" ]] && cands+=("store$US$id")
  done
  for id in ${PJ_SRC[@]+"${PJ_SRC[@]}"} ${PJ_WSM[@]+"${PJ_WSM[@]}"}; do cands+=("project$US$id"); done
  for w in ${cands[@]+"${cands[@]}"}; do
    mode="${w%%"$US"*}" id="${w#*"$US"}"
    dir="${PJ_DIR[$id]}"
    [[ -n "$dir" ]] || continue
    _canon "$dir"
    [[ -z "${seen_dir[$REPLY]:-}" ]] || continue
    f="$dir/$PJ_FILE"
    if [[ "$mode" == project ]]; then
      [[ -f "$f" ]] || continue
      # a store's own settings (no name:) in a repo no space calls a store: not a project
      yq -e '.name != null' "$f" >/dev/null 2>&1 || { yq -e 'tag == "!!map"' "$f" >/dev/null 2>&1 && continue; }
    fi
    seen_dir[$REPLY]=1
    PJ_WATCH+=("$f" "$dir/.anfs/id")
    # an id written and not committed yet: found again at the repo's next commit (its index)
    if [[ -f "$dir/.anfs/id" ]] && declare -F anfs_repo_id >/dev/null && ! anfs_repo_id "$dir"; then
      _common_of "$dir" && PJ_WATCH+=("$REPLY/index")
    fi
    line=$(_pj_line "$f" "$id" "$dir" "$mode")
    name="${line%%"$US"*}"
    # a docs store whose prefix another store has (anfs-ivt4w: its bare ids are ambiguous, and
    # qualified by its id): named <prefix>.<space> ("/" made "."), its prefix kept
    if [[ -n "${names[$name]:-}" && "$mode" == store && -n "${PJ_SPACE[$id]:-}" && -f "$dir/.anfs/id" ]]; then
      local alt="$name.${PJ_SPACE[$id]//\//.}"
      if [[ -z "${names[$alt]:-}" ]]; then name="$alt" line="$alt$US${line#*"$US"}"; fi
    fi
    if [[ -n "${names[$name]:-}" ]]; then
      local rest="${line#*"$US"}"; rest="${rest#*"$US"}"; rest="${rest#*"$US"}"
      line="$name$US$f${US}the name $name is $(anfs_display "${names[$name]}")'s too$US$rest"
    else
      names[$name]="$f"
    fi
    found+=("$line")
  done
  _pj_space_dirs
  printf '%s\n' "$CACHE_HEAD"
  for w in ${PJ_WATCH[@]+"${PJ_WATCH[@]}"}; do
    [[ -n "$w" ]] || continue
    if [[ -e "$w" ]]; then printf '#w %s\n' "$w"; else printf '#a %s\n' "$w"; fi
  done
  [[ ${#PJ_SPACE_LINES[@]} -eq 0 ]] || printf '%s\n' "${PJ_SPACE_LINES[@]}" | LC_ALL=C sort
  [[ ${#found[@]} -eq 0 ]] || printf '%s\n' "${found[@]}" | LC_ALL=C sort
}

# Each installed space's directory and the docs store it resolves to (wsm ls, wsm role ls), for the
# cache: PJ_SPACE_LINES, "#d <dir> US <the store's wsm id> US <space>" each, and each one's
# space.yml watched. A space's directory is its store's even when no repo of it is in it (a space
# with no docs and no repos of its own reads its parent's: anfs-kkeka)
_pj_space_dirs() {
  local out s d
  local -A dirs=()
  PJ_SPACE_LINES=()
  for s in "${!PJ_SPDIR[@]}"; do dirs[$s]="${PJ_SPDIR[$s]}"; done
  if command -v wsm >/dev/null 2>&1 && out=$(wsm ls --json </dev/null 2>/dev/null); then
    while IFS=$'\t' read -r s d; do
      [[ -n "$s" && -n "$d" && -d "$d" ]] || continue
      dirs[$s]="$d"
    done < <(jq -r '.[]? | [.space // "", .dir // ""] | @tsv' <<< "$out" 2>/dev/null)
  fi
  for s in "${!dirs[@]}"; do
    [[ -n "${PJ_DOCS_OF[$s]:-}" ]] || continue
    _canon "${dirs[$s]}"
    PJ_WATCH+=("$REPLY/space.yml")
    PJ_SPACE_LINES+=("#d $REPLY$US${PJ_DOCS_OF[$s]}$US$s")
  done
}
