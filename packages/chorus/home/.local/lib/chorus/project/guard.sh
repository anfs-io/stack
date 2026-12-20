#!/usr/bin/env bash
# The guard's settings (chorus's), beside dsm's store finder (core/dsm: ~/.local/lib/dsm/stores.sh).
# For each store the finder found: the level its space's space.yml sets, the repos the guard covers
# and the repos its reports read, into the guard's cache (bin/chorus's _guard_load: GUARD_HEAD, the
# watched paths, a line per store).
#
#   guard: {level: block, except: [events], also: [core, anfs-admin/website]}
#
# `level` block, warn or off (default block; CHORUS_LEVEL is this machine's); `except` the repos
# of the store's tree it does not cover (by name: <name> in the store's space, <space>/<name>
# beyond it; was role: reference); `also` the repos beyond the tree it covers too (a source's
# alias, or <space>/<name>). So the guard covers the store's repos (the finder's: its tree and its
# space's stores.also) but `except`, and `also`. The old shape is read for a while, each named in
# the line's deprecated field (chorus lint says what to move): the space's policy.guard (level) and
# policy.governs (also), and a chorus.yml's level:.
#
# The store's chorus.yml (beside its .anfs/store.yml, dsm's) keeps what is chorus's: report.repos,
# the repos its reports read and the guard never covers.
#
# Sourced by bin/chorus only when the guard's cache is stale, and by chorus lint (_gd_lint).
# Needs the store finder's P_* (dsm's _stores_load), its resolver (_pj_lists, _pj_resolve), yq and
# jq. The bash floor.

# <id> resolved into the guard's lists of store line: GR, GC, GM, GI (its clone, canonical, its git
# common directory, the id), once by its clone; else a line in UNRES ("<sev> <id> <key>: <why>")
_gd_add() {
  local id="$1" key="$2" c m
  if ! _pj_resolve "$id"; then _pj_sev "$PJ_WHY"; unres+=("$REPLY $id $key: $PJ_WHY"); return 0; fi
  _canon "$REPLY"; c="$REPLY"
  [[ -z "${seen[$c]:-}" ]] || return 0
  seen[$c]=1
  m=""; ! _common_of "$c" || m="$REPLY"
  gr+=("$c") gc+=("$c") gm+=("$m") gi+=("$id")
}

# The guard of store <i> (an index of P_*), its line printed: sid status level grepos gcanon
# gcommon gids dep unres
_gd_line() {
  local i="$1" f="${P_FILE[$i]}" cf="${P_SPATH[$i]}/chorus.yml" kind rest level="" from="" status="" dep="" e n gov=false
  local -a except=() also=() ids=() names=() rs=() cs=() ms=() gr=() gc=() gm=() gi=() unres=() us=() rr=() ri=()
  local -A seen=()
  local json='{}'
  if [[ "$f" == */space.yml && -f "$f" ]]; then
    json=$(yq ea -o=json -I=0 '. as $d ireduce ({}; . * ($d // {}))' "$f" 2>/dev/null) || json='{}'
  fi
  [[ -n "$json" && "$json" != null ]] || json='{}'
  # shellcheck disable=SC2016
  while IFS=$'\t' read -r kind rest; do
    case "$kind" in
      E) [[ -n "$status" ]] || status="$rest" ;;
      L) level="$rest" from=guard ;;
      P) [[ -n "$level" ]] || { level="$rest" from=policy; } ;;
      X) except+=("$rest") ;;
      A) also+=("$rest") ;;
      G) also+=("$rest") gov=true ;;
    esac
  done < <(jq -r '
    def t: type;
    if t != "object" then empty else
      (if .guard == null then empty
       elif (.guard|t) == "string" then "E\tspace.yml guard: a map ({level: block, except: [...], also: [...]}), not a word"
       elif (.guard|t) != "object" then "E\tspace.yml guard: not a map"
       else
         (if .guard.level == null then empty elif (.guard.level|t) == "string" then "L\t" + .guard.level else "L\t!" end),
         (if .guard.except == null then empty elif (.guard.except|t) != "array" then "E\tspace.yml guard.except: not a list of names"
          else (.guard.except[] | if t == "string" then "X\t" + . else "E\tspace.yml guard.except: an item is not a name" end) end),
         (if .guard.also == null then empty elif (.guard.also|t) != "array" then "E\tspace.yml guard.also: not a list of ids"
          else (.guard.also[] | if t == "string" then "A\t" + . else "E\tspace.yml guard.also: an item is not an id" end) end)
       end),
      (if (.policy|t) == "object" and .policy.guard != null then
         (if (.policy.guard|t) == "string" then "P\t" + .policy.guard else "P\t!" end) else empty end),
      (if (.policy|t) == "object" and (.policy.governs|t) == "array" and (.guard|t) != "object" then
         (.policy.governs[] | select(t == "string") | "G\t" + .) else empty end)
    end' <<< "$json" 2>/dev/null)
  [[ "$from" != policy ]] || dep+="${dep:+ }policy"
  ! $gov || dep+="${dep:+ }governs"
  # a chorus.yml's level: (chorus 0.11-0.25), where the space says none
  if [[ -z "$level" && -n "$cf" && -f "$cf" ]]; then
    level=$(yq -r '.level // "" | select(tag == "!!str")' "$cf" 2>/dev/null) || level=""
    [[ -z "$level" ]] || dep+="${dep:+ }level"
  fi
  [[ -n "$level" ]] || level=block
  if [[ -z "$status" && "$level" != block && "$level" != warn && "$level" != off ]]; then
    case "$from" in
      guard) status="space.yml guard.level: ${level/#!/it} is not block, warn or off" ;;
      policy) status="space.yml policy.guard: ${level/#!/it} is not block, warn or off" ;;
      *) status="level: ${level/#!/it} is not block, warn or off" ;;
    esac
  fi
  # the store's repos (the finder's), but those except names
  IFS="$RS" read -ra ids <<< "${P_IDS[$i]}"
  IFS="$RS" read -ra names <<< "${P_INAMES[$i]}"
  IFS="$RS" read -ra rs <<< "${P_REPOS[$i]}"
  IFS="$RS" read -ra cs <<< "${P_RCANON[$i]}"
  IFS="$RS" read -ra ms <<< "${P_RCOMMON[$i]}"
  local -A ex=() hit=()
  for e in ${except[@]+"${except[@]}"}; do
    [[ "$e" == */* ]] || e="${P_SPACE[$i]}/$e"
    ex[$e]=1
  done
  local k=0 nm u
  local -A un=()
  # an id that did not resolve has no clone (the finder says why: "<severity> <id> <why>")
  IFS="$RS" read -ra us <<< "${P_UNRES[$i]}"
  for u in ${us[@]+"${us[@]}"}; do u="${u#* }"; un[${u%% *}]=1; done
  for n in "${!ids[@]}"; do
    [[ -z "${un[${ids[$n]}]:-}" ]] || continue
    nm="${names[$n]:-${ids[$n]}}"
    if [[ -n "${ex[$nm]:-}" || -n "${ex[${ids[$n]}]:-}" ]]; then
      hit[$nm]=1 hit[${ids[$n]}]=1
    else
      gr+=("${rs[$k]:-}") gc+=("${cs[$k]:-}") gm+=("${ms[$k]:-}") gi+=("${ids[$n]}")
      [[ -z "${cs[$k]:-}" ]] || seen[${cs[$k]}]=1
    fi
    k=$(( k + 1 ))
  done
  # a repository of the tree not cloned here is not guarded here anyway: no warning
  local -a away=()
  IFS="$RS" read -ra away <<< "${P_AWAY[$i]:-}"
  for e in ${away[@]+"${away[@]}"}; do hit[$e]=1; done
  for e in "${!ex[@]}"; do
    [[ -n "${hit[$e]:-}" ]] || unres+=("warning $e guard.except: no repository of the store's tree has that name")
  done
  # guard.also: covered too, whether or not the space's stores.also names them (dsm's)
  for e in ${also[@]+"${also[@]}"}; do _gd_add "$e" guard.also; done
  # report.repos (the store's chorus.yml): read by its reports, never covered
  if [[ -f "$cf" ]]; then
    if ! yq -e '.report.repos == null or (.report.repos | tag == "!!seq")' "$cf" >/dev/null 2>&1; then
      unres+=("warning - report.repos: not a list of ids; none is read")
    fi
    while IFS= read -r e; do
      [[ -n "$e" ]] || continue
      ri+=("$e")
      if _pj_resolve "$e"; then rr+=("$REPLY"); else _pj_sev "$PJ_WHY"; unres+=("$REPLY $e report.repos: $PJ_WHY"); fi
    done < <(yq -r '.report.repos // [] | .[] | select(tag == "!!str")' "$cf" 2>/dev/null)
  fi
  local IFS="$RS"
  printf '%s\n' "${P_SID[$i]}$US${status:-ok}$US$level$US${gr[*]}$US${gc[*]}$US${gm[*]}$US${gi[*]}$US$dep$US${unres[*]}$US${rr[*]}$US${ri[*]}"
}

# The guard cache's content: GUARD_HEAD, what it watches (the stores' cache, the source lists the
# ids resolve through, each store's space.yml and chorus.yml), a line per store
_gd_discover() {
  local i w
  printf '%s\n' "$GUARD_HEAD"
  printf '#w %s\n' "$STORES_CACHE"
  _project_lib
  _pj_lists
  for i in "${!P_NAME[@]}"; do
    for w in "${P_FILE[$i]}" "${P_SPATH[$i]:+${P_SPATH[$i]}/chorus.yml}"; do
      [[ -n "$w" ]] || continue
      if [[ -e "$w" ]]; then printf '#w %s\n' "$w"; else printf '#a %s\n' "$w"; fi
    done
  done
  for i in "${!P_NAME[@]}"; do _gd_line "$i"; done
}

# The guard's part of chorus lint (bin/chorus's cmd_lint hooks it into format.sh's _fmt_lint as
# FMT_LINT_HOOKS): the old keys the guard is still read from, and its settings that are wrong,
# for store <pi> (FMT_SRC's)
_gd_lint() {
  local pi="${FMT_PI:-}" d ln u sev id why f
  local -a us
  [[ -n "$pi" ]] || return 0
  _guard_load
  f="${P_FILE[$pi]}"
  # an old project (name: in its chorus.yml): dsm says what to move; the guard only what it reads
  if [[ "${P_DEP[$pi]}" == project ]]; then
    [[ "${P_GSTATUS[$pi]:-ok}" == ok ]] || _lint "$f" 0 project error "${P_GSTATUS[$pi]}: the store is skipped"
    [[ -n "${P_GUNRES[$pi]:-}" ]] || return 0
    IFS="$RS" read -ra us <<< "${P_GUNRES[$pi]}"
    for u in "${us[@]}"; do
      sev="${u%% *}" u="${u#* }" id="${u%% *}" why="${u#* }"
      [[ "$why" == report.repos:* ]] || continue
      ln=$(grep -n -m1 -F -- "$id" "$FMT_SRC/chorus.yml" 2>/dev/null) && ln="${ln%%:*}" || ln=0
      _lint chorus.yml "$ln" project "$sev" "$id: $why"
    done
    return 0
  fi
  _gd_key_line() { ln=$(grep -n -m1 -E "^ *$1:" "$2" 2>/dev/null) && ln="${ln%%:*}" || ln=0; }
  for d in ${P_GDEP[$pi]:-}; do
    case "$d" in
      level)  _gd_key_line level "$FMT_SRC/chorus.yml"
              _lint chorus.yml "$ln" project warning "level: is deprecated: the guard is the space's guard.level (space.yml); move it there" ;;
      policy) _gd_key_line policy "$f"
              _lint "$f" "$ln" project warning "policy.guard is deprecated: the guard is guard: {level: ...} at the top of space.yml (wsm migrate)" ;;
    esac
  done
  for d in ${P_GDEP[$pi]:-}; do
    [[ "$d" == governs ]] || continue
    _gd_key_line governs "$f"
    _lint "$f" "$ln" project warning "policy.governs is deprecated: it is guard: {also: [...]} at the top of space.yml (wsm migrate)"
  done
  [[ "${P_GSTATUS[$pi]:-ok}" == ok ]] || _lint "$f" 0 project error "${P_GSTATUS[$pi]}: the guard is skipped"
  [[ -n "${P_GUNRES[$pi]:-}" ]] || return 0
  IFS="$RS" read -ra us <<< "${P_GUNRES[$pi]}"
  for u in "${us[@]}"; do
    sev="${u%% *}" u="${u#* }" id="${u%% *}" why="${u#* }"
    if [[ "$why" == report.repos:* ]]; then
      ln=$(grep -n -m1 -F -- "$id" "$FMT_SRC/chorus.yml" 2>/dev/null) && ln="${ln%%:*}" || ln=0
      _lint chorus.yml "$ln" project "$sev" "$id: $why"
      continue
    fi
    ln=$(grep -n -m1 -F -- "$id" "$f" 2>/dev/null) && ln="${ln%%:*}" || ln=0
    _lint "$f" "$ln" project "$sev" "$id: $why"
  done
}
