#!/usr/bin/env bash
# The store finder (anfs-hgiui step 1: what dsm will own): the docs stores here, their ids, the
# tree each one reads, and each space's stores. Nothing of the guard: that is guard.sh's (chorus).
#
# A docs store is the repository a space's space.yml names in `stores: {docs: <name>}` (a name as
# `wsm repo list --json` gives it; anfs-pvkbg), else, for a while, the one its repositories: entry
# marks `role: docs` (the old shape, read through wsm's role field; chorus lint says to migrate).
# A space with none reads its parent's, up the tree; `stores.register` likewise (absent: the
# parent's; at the top, the top's docs). The store's own settings are its chorus.yml (FORMAT.md
# 2.6): `prefix`, `report.repos`, `planned`, `priorities`, `docs`. Its id is the repository's
# (lib/anfs/repo.sh's anfs_repo_id: .anfs/id).
#
# The store's repos (whose commits count for its items: _fmt_progress, the index) are its tree:
# every repository of the spaces that resolve their docs to it, but the stores themselves (and,
# in the old shape, role: reference ones), and the repos its space names beyond the tree. Those
# are, for now, `guard.also` (the old `policy.governs`): the one key read here that is not a
# store's (a question for dsm's own key, anfs-hgiui phase 2). A chorus.yml's old `repos:` (chorus
# 0.11-0.25) is exactly the store's repos while its space names none beyond the tree.
#
# A repo a store names is an id, never a path: a source's alias (`core`), a wsm repository id
# (`anfs-dev/runtime`) or `<space>/<name>`, resolved through `anfs src ls --json` and `wsm repo
# list --json`.
#
#   _pj_lists               the lists, into PJ_DIR[id] (its clone here; "" not cloned), PJ_SRC
#                           (the source aliases), PJ_WSM (the wsm ids), PJ_ID_OF[canonical dir],
#                           PJ_ROLE[id] (wsm's role, the old shape's), PJ_SPACE[id], PJ_NAME[id]
#                           (its name in its space), PJ_SPDIR[space] (installed)
#   _pj_roles               PJ_DOCS_OF[space] and PJ_REG_OF[space]: the stores each space resolves
#                           to; PJ_PARENT[space]: its parent ("" at the top); PJ_STORE_OF[id] (1: a
#                           space's own docs); PJ_SPFILE[space] (its space.yml); PJ_OLD[space] (its
#                           stores are the old shape's role:)
#   _pj_space_dirs          PJ_SPACE_LINES: each installed space's directory and its store (#d)
#   _pj_discover            the cache's content (bin/chorus's _stores_load: STORES_HEAD, the
#                           watched paths, a line per store), on stdout
#
# Sourced by bin/chorus only when the cache is stale, and by the commands that write: never on
# check's and brief's path while the cache is fresh. Needs chorus's own functions (_canon,
# _common_of, _name_ok, _expand, ...), yq and jq. The bash floor.

PJ_FILE=chorus.yml

declare -gA PJ_DIR=() PJ_ID_OF=() PJ_KNOWN=() PJ_ROLE=() PJ_SPACE=() PJ_NAME=() PJ_SPDIR=() PJ_DOCS_OF=() PJ_REG_OF=()
declare -gA PJ_PARENT=() PJ_STORE_OF=() PJ_SPFILE=() PJ_OLD=() PJ_BYNAME=() PJ_REG_FROM=()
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
  local out id dir space path name c home sh
  $_PJ_LISTED && return 0
  _PJ_LISTED=true
  PJ_DIR=() PJ_ID_OF=() PJ_KNOWN=() PJ_SRC=() PJ_WSM=() PJ_WATCH=() PJ_ROLE=() PJ_SPACE=() PJ_NAME=() PJ_SPDIR=() PJ_BYNAME=()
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
      # fields joined by US, not a tab: an empty one (a repository not cloned has no dir) is kept
      while IFS="$US" read -r id dir space path role name; do
        [[ -n "$id" ]] || continue
        [[ -n "$dir" && -d "$dir" ]] || dir=""
        # its name (wsm 0.23's name:; an older wsm's path, the same by default)
        [[ -n "$name" ]] || name="$path"
        PJ_WSM+=("$id") PJ_KNOWN[$id]=wsm PJ_DIR[$id]="$dir" PJ_ROLE[$id]="${role:-code}" PJ_SPACE[$id]="$space" PJ_NAME[$id]="$name"
        [[ -z "$space" || -z "$name" ]] || PJ_BYNAME["$space/$name"]="$id"
        [[ -n "$dir" ]] || continue
        _canon "$dir"; PJ_ID_OF[$REPLY]="${PJ_ID_OF[$REPLY]:-$id}"
        PJ_WATCH+=("$dir")
        # the space's directory and those above it, up to the spaces' (a repo cloned, a space installed)
        home="${dir%/"$path"}"
        [[ -n "$path" && "$home" != "$dir" ]] || continue
        if [[ -n "$space" && -z "${PJ_SPDIR[$space]:-}" ]]; then
          PJ_SPDIR[$space]="$home"
          # its space.yml: its stores (followed: a link into the source)
          PJ_WATCH+=("$home/space.yml")
        fi
        c="$home"
        while [[ -n "$c" && "$c" != "$sh" && "$c" != / && "$c" == "$sh"/* ]]; do
          PJ_WATCH+=("$c")
          c="${c%/*}"
        done
        [[ "$home" == "$sh"/* ]] || PJ_WATCH+=("$home")
      done < <(jq -r '.[] | [.repository // "", .dir // "", .space // "", .path // "", .role // "", .name // ""] | map(tostring) | join("\u001f")' <<< "$out" 2>/dev/null)
    else
      $_CHORUS_HOT || anfs_warn "wsm repo list failed: the spaces' repos are not found"
    fi
  fi
  return 0
}

# A repo a space names by name, into REPLY (a wsm repository id): <name> of space <space>, or
# <space>/<name> beyond it, or a wsm repository id as it is; 1 when wsm lists none of those
_pj_by_name() {
  local space="$1" ref="$2"
  REPLY=""
  if [[ "$ref" != */* && -n "${PJ_BYNAME["$space/$ref"]:-}" ]]; then REPLY="${PJ_BYNAME["$space/$ref"]}"; return 0; fi
  if [[ -n "${PJ_BYNAME[$ref]:-}" ]]; then REPLY="${PJ_BYNAME[$ref]}"; return 0; fi
  if [[ "${PJ_KNOWN[$ref]:-}" == wsm ]]; then REPLY="$ref"; return 0; fi
  return 1
}

# The parent of space <s> among the spaces known (the nearest whose id is a proper prefix of its
# own), into REPLY; "" at the top
_pj_parent_of() {
  local p="$1"
  REPLY=""
  while [[ "$p" == */* ]]; do
    p="${p%/*}"
    if [[ -n "${_PJ_SPACES[$p]+x}" ]]; then REPLY="$p"; return 0; fi
  done
}

# Each space's stores (see the header). With a wsm that says each space's space.yml (wsm ls
# --json's file, wsm 0.23), read here, one yq for them all: `stores:` (docs, register: names),
# else the old shape's role: (wsm's role field). An older wsm: wsm role list --json --role=docs, as
# before. _PJ_ROLES_OK false when neither can say (a wsm before 0.20.0): a store then reads its
# own space's code repos only
_PJ_ROLES_OK=false
declare -gA _PJ_SPACES=()
_pj_roles() {
  local out space repo parent f i d r k v
  $_PJ_ROLES && return 0
  _PJ_ROLES=true
  PJ_DOCS_OF=() PJ_REG_OF=() PJ_REG_FROM=() PJ_PARENT=() PJ_STORE_OF=() PJ_SPFILE=() PJ_OLD=() _PJ_SPACES=()
  _pj_lists
  command -v wsm >/dev/null 2>&1 || return 0
  local -a files=() fspaces=()
  if out=$(wsm ls --json </dev/null 2>/dev/null) && jq -e 'any(.[]?; has("file"))' >/dev/null 2>&1 <<< "$out"; then
    while IFS=$'\t' read -r space f; do
      [[ -n "$space" ]] || continue
      _PJ_SPACES[$space]=1
      [[ -n "$f" && -f "$f" ]] || continue
      PJ_SPFILE[$space]="$f" files+=("$f") fspaces+=("$space")
      PJ_WATCH+=("$f")
    done < <(jq -r '.[]? | [.space // "", .file // ""] | @tsv' <<< "$out" 2>/dev/null)
    _PJ_ROLES_OK=true
    local -A own_docs=() own_reg=() has_stores=()
    if [[ ${#files[@]} -gt 0 ]]; then
      # every document of each file, merged (anfs-a14pw's two-document files)
      while IFS=$'\t' read -r i k v; do
        [[ "$i" =~ ^[0-9]+$ && -n "${fspaces[$i]:-}" ]] || continue
        space="${fspaces[$i]}"
        case "$k" in
          S) has_stores[$space]=1 ;;
          D) [[ -n "$v" ]] && _pj_by_name "$space" "$v" && own_docs[$space]="$REPLY" ;;
          R) [[ -n "$v" ]] && _pj_by_name "$space" "$v" && own_reg[$space]="$REPLY" ;;
        esac
      done < <(yq ea -o=json -I=0 'select(tag == "!!map") | {"i": fileIndex, "s": has("stores"), "st": .stores}' "${files[@]}" 2>/dev/null |
        jq -r '.i as $i | (select(.s) | [.i, "S", ""]), (select(.st | type == "object") | .st |
          ((.docs // "" | select(type == "string" and . != "") | [$i, "D", .]), (.register // "" | select(type == "string" and . != "") | [$i, "R", .])))
          | @tsv' 2>/dev/null)
    fi
    # the old shape: a repository of the space with role: docs (register), as wsm says it
    for r in ${PJ_WSM[@]+"${PJ_WSM[@]}"}; do
      space="${PJ_SPACE[$r]:-}"
      [[ -n "$space" && -z "${has_stores[$space]:-}" ]] || continue
      case "${PJ_ROLE[$r]:-code}" in
        docs) [[ -n "${own_docs[$space]:-}" ]] || { own_docs[$space]="$r"; PJ_OLD[$space]=1; } ;;
        register) [[ -n "${own_reg[$space]:-}" ]] || { own_reg[$space]="$r"; PJ_OLD[$space]=1; } ;;
        reference) PJ_OLD[$space]=1 ;;
      esac
    done
    for r in "${own_docs[@]}"; do PJ_STORE_OF[$r]=1; done
    # each space's, up the tree
    for space in "${!_PJ_SPACES[@]}"; do
      _pj_parent_of "$space"; PJ_PARENT[$space]="$REPLY"
    done
    local top s n
    for space in "${!_PJ_SPACES[@]}"; do
      s="$space" n=0 top="$space"
      while [[ -n "$s" ]] && (( n++ < 64 )); do
        if [[ -n "${own_docs[$s]:-}" ]]; then PJ_DOCS_OF[$space]="${own_docs[$s]}"; break; fi
        top="$s" s="${PJ_PARENT[$s]:-}"
      done
      s="$space" n=0 top="$space"
      while [[ -n "$s" ]] && (( n++ < 64 )); do
        if [[ -n "${own_reg[$s]:-}" ]]; then
          PJ_REG_OF[$space]="${own_reg[$s]}"
          if [[ "$s" == "$space" ]]; then PJ_REG_FROM[$space]=own; else PJ_REG_FROM[$space]="$s"; fi
          break
        fi
        top="$s" s="${PJ_PARENT[$s]:-}"
      done
      [[ -n "${PJ_REG_OF[$space]:-}" || -z "${own_docs[$top]:-}" ]] || { PJ_REG_OF[$space]="${own_docs[$top]}"; PJ_REG_FROM[$space]=default; }
    done
    return 0
  fi
  # an older wsm: the stores are its repos of role docs (the old shape)
  for r in ${PJ_WSM[@]+"${PJ_WSM[@]}"}; do
    [[ "${PJ_ROLE[$r]:-code}" != docs ]] || PJ_STORE_OF[$r]=1
    [[ "${PJ_ROLE[$r]:-code}" == code || -z "${PJ_SPACE[$r]:-}" ]] || PJ_OLD[${PJ_SPACE[$r]}]=1
  done
  out=$(wsm role list --json --role=docs </dev/null 2>/dev/null) || return 0
  _PJ_ROLES_OK=true
  while IFS="$US" read -r space repo parent; do
    [[ -n "$space" ]] || continue
    _PJ_SPACES[$space]=1
    PJ_PARENT[$space]="$parent"
    [[ -n "$repo" ]] || continue
    PJ_DOCS_OF[$space]="$repo"
  done < <(jq -r '.[] | select(.role == "docs") | [.space // "", .repository // "", .parent // ""] | map(tostring) | join("\u001f")' <<< "$out" 2>/dev/null)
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

# The repositories of store <sid>'s tree (a wsm repository id), RS-joined into REPLY: each wsm
# repository whose space resolves its docs to <sid>, but a store (a space's docs or register) and,
# in the old shape, a role: reference one
_pj_tree_ids() {
  local sid="$1" r sr sp="${PJ_SPACE[$1]:-}" out=""
  local -A regs=()
  _pj_roles
  for r in "${PJ_REG_OF[@]}"; do regs[$r]=1; done
  for r in ${PJ_WSM[@]+"${PJ_WSM[@]}"}; do
    [[ -z "${PJ_STORE_OF[$r]:-}" && -z "${regs[$r]:-}" ]] || continue
    # a role is read only in a space of the old shape (none in one with stores:)
    sr="${PJ_SPACE[$r]:-}"
    if [[ -n "$sr" && -n "${PJ_OLD[$sr]:-}" ]]; then
      case "${PJ_ROLE[$r]:-code}" in docs|register|reference) continue ;; esac
    fi
    if $_PJ_ROLES_OK; then [[ "${PJ_DOCS_OF[${PJ_SPACE[$r]:-}]:-}" == "$sid" ]] || continue
    else [[ -n "$sp" && "${PJ_SPACE[$r]:-}" == "$sp" ]] || continue
    fi
    out+="${out:+$RS}$r"
  done
  REPLY="$out"
}

# Resolve one id into REPLY (its clone's directory); 1 and PJ_WHY (unknown, not cloned here, a
# path) when it does not resolve. An id with a / is a wsm repository's (or <space>/<name>), else
# a source's alias
_pj_resolve() {
  local id="$1"
  REPLY="" PJ_WHY=""
  if [[ "$id" == /* || "$id" == "~"* || "$id" == .* ]]; then PJ_WHY="a path, not an id"; return 1; fi
  if [[ -z "${PJ_KNOWN[$id]:-}" && -n "${PJ_BYNAME[$id]:-}" ]]; then id="${PJ_BYNAME[$id]}"; fi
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

# The repos space <space>'s space.yml names beyond the tree (guard.also, else the old
# policy.governs), into PJ_ALSO (ids) and PJ_ALSO_SET (true when the space says, even []); a
# status in PJ_ALSO_ERR when it is not a list of ids
_pj_also() {
  local f="$1" kind rest
  PJ_ALSO=() PJ_ALSO_SET=false PJ_ALSO_ERR="" PJ_ALSO_OLD=false PJ_HAS_STORES=false
  [[ -n "$f" && -f "$f" ]] || return 0
  # shellcheck disable=SC2016
  while IFS=$'\t' read -r kind rest; do
    case "$kind" in
      E) [[ -n "$PJ_ALSO_ERR" ]] || PJ_ALSO_ERR="$rest" ;;
      Y) PJ_ALSO_SET=true ;;
      O) PJ_ALSO_OLD=true ;;
      H) PJ_HAS_STORES=true ;;
      V) PJ_ALSO+=("$rest") ;;
    esac
  done < <(yq ea -o=json -I=0 '. as $d ireduce ({}; . * ($d // {}))' "$f" 2>/dev/null | jq -r '
    def t: type;
    def ids($k): if t != "array" then "E\tspace.yml \($k): not a list of ids"
      else ("Y\t", (.[] | if t == "string" then "V\t" + . else "E\tspace.yml \($k): an item is not an id" end)) end;
    if t != "object" then empty else
    (if has("stores") then "H\t" else empty end),
    (if (.guard|t) == "object" and .guard.also != null then (.guard.also | ids("guard.also"))
    elif (.policy|t) == "object" and .policy.governs != null then ("O\t", (.policy.governs | ids("policy.governs")))
    else empty end) end' 2>/dev/null)
}

# Read a store (or a project of chorus 0.11-0.25: <mode> project) into the cache's line, printed
# (bin/chorus's _stores_load reads its fields): <the store's chorus.yml> <the repo's id> <its
# dir> [store|project]. Its status is ok, or why it is skipped. Its prefix and report.repos come
# from its chorus.yml, its tree from the spaces, the repos beyond it from its space's space.yml;
# the old keys where the space does not say, each named in the line's deprecated field
_pj_line() {
  local file="$1" sid="$2" sdir="$3" mode="${4:-project}" json='{}' name="" status="" prefix="" scanon scommon=""
  local kind id rest space="" spfile="" hasrepos=false store="" dep=""
  local -a ids=() inames=() rpaths=() rcanon=() rcommon=() unres=() rids=() report=() kept=() away=()
  local -A intree=()
  _canon "$sdir"; scanon="$REPLY"
  _common_of "$sdir" && scommon="$REPLY"
  if [[ -f "$file" ]] && ! json=$(yq -o=json -I=0 '.' "$file" 2>/dev/null); then status="not YAML"; json='{}'; fi
  [[ -n "$json" && "$json" != null ]] || json='{}'
  # one jq: what each key of chorus.yml is (level: is the guard's: guard.sh reads it)
  # shellcheck disable=SC2016
  local prog='
    def t: type;
    if t != "object" then "E\tnot a map (prefix:, report:, ...)"
    else
      ("N\t" + (if (.name|t) == "string" then .name elif .name == null then "" else "!" end)),
      ("P\t" + (if (.prefix|t) == "string" then .prefix elif .prefix == null then "" else "!" end)),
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
      K) hasrepos=true ;;
      R) ids+=("$rest") ;;
      O) rids+=("$rest") ;;
      W) unres+=("warning - $rest") ;;
    esac
  done < <(jq -r "$prog" <<< "$json" 2>/dev/null)
  if [[ "$mode" == store ]]; then
    space="${PJ_SPACE[$sid]:-}" spfile="${PJ_SPFILE[$space]:-}"
    if [[ -z "$spfile" ]]; then spfile="${PJ_SPDIR[$space]:-}"; [[ -z "$spfile" ]] || spfile="$spfile/space.yml"; fi
    _pj_also "$spfile"
    [[ -z "$PJ_ALSO_ERR" || -n "$status" ]] || status="$PJ_ALSO_ERR"
    # its stores named by role: (the old shape), not stores:
    $PJ_HAS_STORES || [[ -z "${PJ_OLD[$space]:-}" && "${PJ_ROLE[$sid]:-code}" != docs ]] || dep+="${dep:+ }roles"
    ! $PJ_ALSO_OLD || dep+="${dep:+ }governs"
    [[ -z "$name" ]] || dep+="${dep:+ }name"
    # its repos: a chorus.yml's repos: while the space names none beyond the tree (exactly those,
    # as before); else its tree's and those beyond it
    if $hasrepos && ! $PJ_ALSO_SET; then
      dep+="${dep:+ }repos"
    else
      $hasrepos && dep+="${dep:+ }repos-ignored"
      ids=()
      _pj_tree_ids "$sid"
      [[ -z "$REPLY" ]] || IFS="$RS" read -ra ids <<< "$REPLY"
      # a repo of the tree not cloned here is the host's: left out, not said (one named is said)
      for id in ${ids[@]+"${ids[@]}"}; do intree[$id]=1; done
      for id in ${PJ_ALSO[@]+"${PJ_ALSO[@]}"}; do
        [[ " ${ids[*]} " == *" $id "* ]] || ids+=("$id")
      done
    fi
  fi
  if [[ -z "$status" ]]; then
    if [[ "$mode" != store && -z "$name" ]]; then status="name: missing (the project's name)"
    elif [[ "$name" == "!" ]] || [[ -n "$name" ]] && ! _name_ok "$name"; then status="name: not a plain name (letters, digits, . _ -)"
    elif [[ "$prefix" == "!" ]] || [[ -n "$prefix" && ! "$prefix" =~ ^[a-z][a-z0-9]{0,11}$ ]]; then
      status="prefix: not an id prefix (lowercase letters and digits, a letter first, at most 12)"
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
    if [[ -n "${intree[$id]:-}" && -z "${PJ_DIR[$id]:-}" ]]; then
      [[ "${PJ_KNOWN[$id]:-}" != wsm ]] || away+=("${PJ_SPACE[$id]}/${PJ_NAME[$id]}")
      continue
    fi
    kept+=("$id")
    if _pj_resolve "$id"; then
      rpaths+=("$REPLY")
      _canon "$REPLY"; rcanon+=("$REPLY")
      if _common_of "$REPLY"; then rcommon+=("$REPLY"); else rcommon+=(""); fi
    else
      _pj_sev "$PJ_WHY"
      unres+=("$REPLY $id $PJ_WHY")
    fi
    # its name, as a space names it: <space>/<name> for a wsm repository, the id itself else
    local nid="$id"
    [[ -z "${PJ_BYNAME[$nid]:-}" || -n "${PJ_KNOWN[$nid]:-}" ]] || nid="${PJ_BYNAME[$nid]}"
    if [[ "${PJ_KNOWN[$nid]:-}" == wsm ]]; then inames+=("${PJ_SPACE[$nid]}/${PJ_NAME[$nid]}"); else inames+=("$id"); fi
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
  printf '%s\n' "$name$US$deffile$US${status:-ok}${US}chorus$US$sdir$US$scanon$US$scommon$US${rpaths[*]}$US${rcanon[*]}$US${rcommon[*]}$US$prefix$US$sid$US${kept[*]}$US${inames[*]}$US${unres[*]}$US${report[*]}$US${rids[*]}$US$store$US$space$US$dep$US$up$US$file$US${away[*]}"
}

# The cache's content (see the header): every space's docs store cloned here is a store; then,
# for a while, every repo with a chorus.yml naming a project that no space calls a store. Two of
# one label: the second is skipped, naming the first
_pj_discover() {
  local id dir f line name w mode
  local -a found=() cands=()
  local -A seen_dir=() names=()
  _pj_lists
  _pj_roles
  for id in ${PJ_WSM[@]+"${PJ_WSM[@]}"}; do
    [[ -n "${PJ_STORE_OF[$id]:-}" && -n "${PJ_DIR[$id]}" ]] && cands+=("store$US$id")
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
  printf '%s\n' "$STORES_HEAD"
  for w in ${PJ_WATCH[@]+"${PJ_WATCH[@]}"}; do
    [[ -n "$w" ]] || continue
    if [[ -e "$w" ]]; then printf '#w %s\n' "$w"; else printf '#a %s\n' "$w"; fi
  done
  [[ ${#PJ_SPACE_LINES[@]} -eq 0 ]] || printf '%s\n' "${PJ_SPACE_LINES[@]}" | LC_ALL=C sort
  [[ ${#found[@]} -eq 0 ]] || printf '%s\n' "${found[@]}" | LC_ALL=C sort
}

# Each installed space's directory and the docs store it resolves to (wsm ls, the stores), for
# the cache: PJ_SPACE_LINES, "#d <dir> US <the store's wsm id> US <space> US <its register's>" each, and each one's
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
    PJ_SPACE_LINES+=("#d $REPLY$US${PJ_DOCS_OF[$s]}$US$s$US${PJ_REG_OF[$s]:-}")
  done
}
