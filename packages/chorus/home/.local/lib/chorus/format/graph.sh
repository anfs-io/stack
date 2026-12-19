#!/usr/bin/env bash
# shellcheck disable=SC2034,SC2153 # the globals are chorus's, format.sh's, refs.sh's and index.sh's (I_*, P_*, FMT_*, RR_*, IDX_*)
# The dependency graph of a store's items (anfs-rbv2c; FORMAT.md 2.3's after:, 7.1): what is
# blocked, what can start, how deep each open item sits and how much finishing it unblocks.
# Derived at every read, never written, like progress: from each item's state and after:, and for
# an after: entry of another store (2.11: <store id>:<id>, or an id whose prefix is another
# store's) that store's item's state, read from its clone. Sourced by format.sh.
#
#   _gr_from_items        GR_* from _fmt_load's I_* (the files)
#   _gr_from_index        GR_* from the source's index (brought current); 1 when it cannot be read
#   _gr_load              the index's, else the files'
#   _gr_derive            what GR_* say: DV_BLOCKED, DV_BY, DV_DEPTH, DV_UNBLOCKS, DV_CYCLE, GR_CYCLES
#   _gr_lint              [lint: cycle] and [lint: after] (after _gr_derive)
#   _gr_cmd_next          chorus next
#   _gr_cmd_graph         chorus graph
#
# THE RULES. An item is open while its state is draft or ready. An after: entry is satisfied when
# the item it names is done or dropped; an entry that names no item, or one whose bare id is
# found in several stores (ambiguous), or of a store not on this machine, is never satisfied
# (Backlog.md's rule: unknown is not done). blocked_by: an item's unsatisfied entries;
# blocked: an open item with any. depth (an open item's): the longest chain of open items before
# it, 0 when none (an unsatisfied entry of another store, or a missing one, counts as one step);
# the item can start at depth 0. unblocks (an open item's): how many open items wait on it,
# directly or through others, in its own store. A cycle is a loop of after: edges among the
# store's items, whatever their states.
#
#   GR_IDS (in file order), GR_STATE GR_AFTER (as written, space-separated) GR_TITLE GR_PRIO
#   GR_UNIT GR_KIND GR_CREATED GR_PATH (relative)
#   DV_BLOCKED[id] (true, false) DV_BY[id] (space-separated) DV_DEPTH[id] DV_UNBLOCKS[id] ("" for
#   a closed item) DV_CYCLE[id] (true, false); GR_WHY[entry] what an unsatisfied entry is (open:
#   <state>, missing, ambiguous, nostore: not on this machine); GR_EXT[entry] the item of another
#   store it names (<store label>:<id>); GR_CYCLES: each cycle once, its ids in order (each after
#   the next, the last after the first)

_gr_reset() {
  GR_IDS=()
  declare -gA GR_STATE=() GR_AFTER=() GR_TITLE=() GR_PRIO=() GR_UNIT=() GR_KIND=() GR_CREATED=() GR_PATH=()
}

_gr_from_items() {
  local id
  _gr_reset
  for id in ${ITEMS[@]+"${ITEMS[@]}"}; do
    GR_IDS+=("$id")
    GR_STATE[$id]="${I_STATE[$id]}" GR_AFTER[$id]="${I_AFTER[$id]}" GR_TITLE[$id]="${I_TITLE[$id]}"
    GR_PRIO[$id]="${I_PRIORITY[$id]}" GR_UNIT[$id]="${I_UNIT[$id]}" GR_KIND[$id]="${I_KIND[$id]}"
    GR_CREATED[$id]="${I_CREATED[$id]}" GR_PATH[$id]="${I_FILE[$id]}"
  done
}

# From the index: an item's first file by path, as the list reads it (index.sh's it)
_gr_from_index() {
  local out id state after title prio unit kind created path
  # nofresh: the caller brought it current
  if [[ "${1:-}" != nofresh ]]; then
    _index_lib || return 1
    _idx_usable || return 1
    _idx_refresh 2>/dev/null || return 1
  fi
  out=$(_idx_sql -noheader -list -separator "$US" -nullvalue '' \
    "SELECT id, state, after, title, priority, unit, kind, created, path FROM items i WHERE i.path = (SELECT min(j.path) FROM items j WHERE j.id = i.id) ORDER BY path;" 2>/dev/null) || return 1
  _gr_reset
  while IFS="$US" read -r id state after title prio unit kind created path; do
    [[ -n "$id" ]] || continue
    GR_IDS+=("$id")
    GR_STATE[$id]="$state" GR_AFTER[$id]="$after" GR_TITLE[$id]="$title" GR_PRIO[$id]="$prio"
    GR_UNIT[$id]="$unit" GR_KIND[$id]="$kind" GR_CREATED[$id]="$created" GR_PATH[$id]="$path"
  done <<< "$out"
}

_gr_load() {
  _gr_from_index && return 0
  _fmt_load
  _gr_from_items
}

# Whether after: entry <e> (not one of the store's ids) is satisfied: 0 when it names a done or
# dropped item of another store. GR_WHY[e] says why not; GX_OWN the id it is in this store when it
# is this store's own, qualified (<this store's id>:<id>), else ""
_gr_ext() {
  local e="$1" home="${FMT_PI:-}" st="" file key kind val
  GX_OWN=""
  _ref_entry "$e" || { GR_WHY[$e]=missing; return 1; }
  if [[ -n "$RE_Q" && -n "$home" ]] && [[ "$RE_Q" == "${P_STORE[$home]:-}" || "$RE_Q" == "${P_SID[$home]:-}" ]]; then
    GX_OWN="$RE_T"
    return 1
  fi
  [[ "$RE_T" =~ $FMT_ID_RE ]] || { GR_WHY[$e]=missing; return 1; }
  if ! _ref_resolve "$RE_Q" "$RE_T" "$home"; then
    case "$RR_STATUS" in
      nostore) GR_WHY[$e]=nostore ;;
      *) GR_WHY[$e]=missing ;;
    esac
    return 1
  fi
  if [[ "$RR_I" == "$home" ]]; then GX_OWN="$RE_T"; return 1; fi
  [[ "$RR_TYPE" == item ]] || { GR_WHY[$e]=missing; return 1; }
  if [[ -n "$RR_ALSO" ]]; then GR_WHY[$e]=ambiguous; return 1; fi
  GR_EXT[$e]="${P_NAME[$RR_I]}:$RE_T"
  while IFS="$US" read -r file key kind val; do
    [[ "$key" != state ]] || { st="$val"; break; }
  done < <(_frontmatter "${P_SCANON[$RR_I]}/$RR_PATH")
  case "$st" in
    done|dropped) return 0 ;;
    *) GR_WHY[$e]="open: ${st:-no state}"; return 1 ;;
  esac
}

# The graph's awk: lines X<US>entry (an entry of another store that is satisfied), then
# I<US>id<US>state<US>after (the store's items); out D<US>id<US>blocked<US>by<US>depth<US>unblocks<US>cycle
# per item and C<US>ids per cycle
# shellcheck disable=SC2016
_GR_AWK='
BEGIN { FS = US }
$1 == "X" { ext[$2] = 1; next }
$1 == "I" { n++; ids[n] = $2; st[$2] = $3; af[$2] = $4; known[$2] = 1; next }
function dfs(x, d,   j, y, i, path, key, m, a, s) {
  color[x] = 1; stack[d] = x; pos[x] = d
  for (j = 1; j <= ne[x]; j++) {
    y = edge[x, j]
    if (color[y] == 1) {
      path = ""
      for (i = pos[y]; i <= d; i++) { path = path (path == "" ? "" : " ") stack[i]; incyc[stack[i]] = 1 }
      # the same loop found from another start: one key, its ids sorted
      m = split(path, a, " "); key = sortw(a, m)
      if (!(key in seen)) { seen[key] = 1; ncyc++; cyc[ncyc] = path }
    } else if (!color[y]) dfs(y, d + 1)
  }
  color[x] = 2
}
function sortw(a, m,   i, j, t, s) {
  for (i = 2; i <= m; i++) { t = a[i]; for (j = i - 1; j >= 1 && a[j] > t; j--) a[j + 1] = a[j]; a[j + 1] = t }
  s = ""; for (i = 1; i <= m; i++) s = s " " a[i]
  return s
}
function depthof(x,   j, p, d, best) {
  if (x in dep) return dep[x]
  if (onp[x]) return 0
  onp[x] = 1
  best = xd[x] ? 1 : 0
  for (j = 1; j <= np[x]; j++) { p = pred[x, j]; d = depthof(p) + 1; if (d > best) best = d }
  onp[x] = 0; dep[x] = best
  return best
}
END {
  for (k = 1; k <= n; k++) { x = ids[k]; open[x] = (st[x] != "done" && st[x] != "dropped") }
  for (k = 1; k <= n; k++) {
    x = ids[k]; m = split(af[x], a, " "); by = ""; np[x] = 0; xd[x] = 0; ne[x] = 0
    delete got
    for (j = 1; j <= m; j++) {
      e = a[j]
      if (e == "" || (e in got)) continue
      got[e] = 1
      if (e in known) {
        ne[x]++; edge[x, ne[x]] = e
        if (open[e]) {
          by = by (by == "" ? "" : " ") e
          if (open[x] && e != x) { np[x]++; pred[x, np[x]] = e; ns[e]++; succ[e, ns[e]] = x }
        }
      } else if (!(e in ext)) { by = by (by == "" ? "" : " ") e; xd[x] = 1 }
    }
    blk[x] = by
  }
  for (k = 1; k <= n; k++) if (!color[ids[k]]) dfs(ids[k], 0)
  for (k = 1; k <= n; k++) {
    x = ids[k]
    d = ""; u = ""
    if (open[x]) {
      d = depthof(x)
      gen++; u = 0; h = 1; t = 1; q[1] = x; mark[x] = gen
      while (h <= t) {
        y = q[h++]
        for (j = 1; j <= ns[y]; j++) { z = succ[y, j]; if (mark[z] != gen) { mark[z] = gen; u++; q[++t] = z } }
      }
    }
    printf "D%s%s%s%s%s%s%s%s%s%s%s%s\n", US, x, US, (open[x] && blk[x] != "") ? "true" : "false", US, blk[x], US, d, US, u, US, (x in incyc) ? "true" : "false"
  }
  for (k = 1; k <= ncyc; k++) printf "C%s%s\n", US, cyc[k]
}
'

# What GR_* say, into DV_* and GR_CYCLES (above)
_gr_derive() {
  local id e t by blocked depth unblocks cycle
  local -a ext=() words=()
  declare -gA DV_BLOCKED=() DV_BY=() DV_DEPTH=() DV_UNBLOCKS=() DV_CYCLE=() GR_WHY=() GR_EXT=()
  local -A said=() rew=()
  GR_CYCLES=()
  # each entry that is not one of the store's ids, once: another store's item, or this store's
  # qualified (rewritten to its id), else never satisfied
  for id in ${GR_IDS[@]+"${GR_IDS[@]}"}; do
    for e in ${GR_AFTER[$id]}; do
      [[ -z "${GR_STATE[$e]+x}" && -z "${said[$e]:-}" ]] || continue
      said[$e]=1
      if _gr_ext "$e"; then ext+=("$e")
      elif [[ -n "$GX_OWN" ]]; then rew[$e]="$GX_OWN"
      fi
    done
  done
  {
    for e in ${ext[@]+"${ext[@]}"}; do printf 'X%s%s\n' "$US" "$e"; done
    for id in ${GR_IDS[@]+"${GR_IDS[@]}"}; do
      words=()
      for e in ${GR_AFTER[$id]}; do words+=("${rew[$e]:-$e}"); done
      printf 'I%s%s%s%s%s%s\n' "$US" "$id" "$US" "${GR_STATE[$id]}" "$US" "${words[*]}"
    done
  } > "${TMPDIR:-/tmp}/chorus-graph.$$"
  while IFS="$US" read -r t id blocked by depth unblocks cycle; do
    case "$t" in
      D) DV_BLOCKED[$id]="$blocked" DV_BY[$id]="$by" DV_DEPTH[$id]="$depth" DV_UNBLOCKS[$id]="$unblocks" DV_CYCLE[$id]="$cycle" ;;
      C) GR_CYCLES+=("$id") ;;
    esac
  done < <(LC_ALL=C awk -v US="$US" "$_GR_AWK" "${TMPDIR:-/tmp}/chorus-graph.$$")
  rm -f "${TMPDIR:-/tmp}/chorus-graph.$$"
  # why each unsatisfied entry of the store's own is: its state
  for id in ${GR_IDS[@]+"${GR_IDS[@]}"}; do
    for e in ${DV_BY[$id]:-}; do
      [[ -z "${GR_STATE[$e]+x}" ]] || GR_WHY[$e]="open: ${GR_STATE[$e]:-no state}"
    done
  done
}

# What an unsatisfied entry is, in words, into REPLY
_gr_why() {
  case "${GR_WHY[$1]:-missing}" in
    open:*) REPLY="${GR_WHY[$1]#open: }"; [[ -z "${GR_EXT[$1]:-}" ]] || REPLY="${GR_EXT[$1]}, $REPLY" ;;
    nostore) REPLY="its store is not on this machine" ;;
    ambiguous) REPLY="found in several stores: qualify it" ;;
    *) REPLY="no such item" ;;
  esac
}

# [lint: cycle] each loop of after: once, on its first item's file (error); [lint: after] a done
# item with an open after: entry (a warning: done before what it was after)
_gr_lint() {
  local id c e rel
  local -a ids=()
  for c in ${GR_CYCLES[@]+"${GR_CYCLES[@]}"}; do
    read -ra ids <<< "$c"
    rel="${I_FILE[${ids[0]}]:-items/${ids[0]}.md}"
    _lint "$rel" 1 cycle error "after: a cycle: ${c// / → } → ${ids[0]} (each after the next): no order can finish it"
  done
  for id in ${GR_IDS[@]+"${GR_IDS[@]}"}; do
    [[ "${GR_STATE[$id]}" == done && -n "${DV_BY[$id]:-}" ]] || continue
    for e in ${DV_BY[$id]}; do
      _gr_why "$e"
      _lint "${I_FILE[$id]:-${GR_PATH[$id]}}" 1 after warning "done, but after: $e is not ($REPLY)"
    done
  done
}

# --- chorus next ------------------------------------------------------------------------------

# A priority's sort key: 0-4 as written, none after them
_gr_prio_key() { if [[ "$1" =~ ^[0-9]$ ]]; then REPLY="$1"; else REPLY=9; fi; }

# chorus next [dir]: the items that can start (state ready, not blocked), by priority (none last),
# then by how many open items each unblocks (most first), then the oldest
_gr_cmd_next() {
  local id url store="" p
  _fmt_source "${1:-}"
  _fmt_require_v2
  [[ -z "${FMT_PI:-}" ]] || store="${P_NAME[$FMT_PI]}"
  _gr_load
  _gr_derive
  {
    for id in ${GR_IDS[@]+"${GR_IDS[@]}"}; do
      [[ "${GR_STATE[$id]}" == ready && "${DV_BLOCKED[$id]}" == false ]] || continue
      _gr_prio_key "${GR_PRIO[$id]}"; p="$REPLY"
      _fmt_url item "$id"; url="$REPLY"
      printf '%s%s%05d%s%s%s%s\n' "$p" "$US" "$(( 99999 - ${DV_UNBLOCKS[$id]:-0} ))" "$US" "${GR_CREATED[$id]:-9999}" "$US" \
        "$(anfs_row "$id" "${GR_PRIO[$id]}" "${DV_UNBLOCKS[$id]}" "${GR_UNIT[$id]}" "${GR_TITLE[$id]}" "${GR_KIND[$id]}" \
           "${GR_STATE[$id]}" "${GR_CREATED[$id]}" "$FMT_SRC/${GR_PATH[$id]}" "$url" "$store")"
    done
  } | LC_ALL=C sort -t"$US" -k1,1 -k2,2 -k3,3 -s | cut -d"$US" -f4- | anfs_table
}

# --- chorus graph -----------------------------------------------------------------------------

# The items <root> reaches both ways (what it waits on, and what waits on it, transitively), into
# GR_SEL[id]=1; every edge counts, whatever the states
_gr_reach() {
  local root="$1" x e
  local -a q=("$root")
  local -A back=()
  declare -gA GR_SEL=()
  for x in "${GR_IDS[@]}"; do for e in ${GR_AFTER[$x]}; do back[$e]+=" $x"; done; done
  GR_SEL[$root]=1
  # up: what it is after
  while [[ ${#q[@]} -gt 0 ]]; do
    x="${q[0]}" q=("${q[@]:1}")
    for e in ${GR_AFTER[$x]:-}; do
      [[ -n "${GR_STATE[$e]+x}" && -z "${GR_SEL[$e]:-}" ]] || continue
      GR_SEL[$e]=1 q+=("$e")
    done
  done
  # down: what is after it
  q=("$root")
  local -A down=([$root]=1)
  while [[ ${#q[@]} -gt 0 ]]; do
    x="${q[0]}" q=("${q[@]:1}")
    for e in ${back[$x]:-}; do
      [[ -z "${down[$e]:-}" ]] || continue
      down[$e]=1 GR_SEL[$e]=1 q+=("$e")
    done
  done
}

# A Mermaid node's id: the item's id, - made _
_gr_mid() { REPLY="${1//[^a-zA-Z0-9]/_}"; }

# chorus graph [<id>] [--unit u] [--all] [--format mermaid]: the graph as layers (a row per item,
# DEPTH first: depth 0 can start; a layer's items may run in parallel), or Mermaid. <id>: that
# item's graph both ways, closed items too (marked); --unit: the unit's open items with an after:
# edge, and the open items outside it they wait on; neither: every open item with an edge
_gr_cmd_graph() {
  # --unit is the table's list flag (its key unit): here it chooses the graph, so its rows are not
  # filtered by it again (what they wait on is outside the unit)
  local unit="${CLI_FILTER[unit]:-}"
  [[ "$unit" != *$'\n'* && "$unit" != *,* && "$unit" != ^* && "$unit" != *[\*\?\[]* ]] || cli_usage_err "--unit: one unit's id"
  unset 'CLI_FILTER[unit]'
  local ref="${1:-}" fmt="${CLI_OPT[format]:-text}" id e url store="" root=""
  case "$fmt" in text|mermaid) ;; *) cli_usage_err "--format $fmt: text or mermaid" ;; esac
  [[ -z "$ref" || -z "$unit" ]] || cli_usage_err "give an id or --unit, not both"
  _fmt_source "${CLI_OPT[source]:-}"
  _fmt_require_v2
  [[ -z "${FMT_PI:-}" ]] || store="${P_NAME[$FMT_PI]}"
  _gr_load
  _gr_derive
  local -A sel=() has=()
  for id in "${GR_IDS[@]}"; do
    for e in ${GR_AFTER[$id]}; do
      has[$id]=1
      [[ -z "${GR_STATE[$e]+x}" ]] || has[$e]=1
    done
  done
  if [[ -n "$ref" ]]; then
    root="$ref"
    if [[ -z "${GR_STATE[$root]+x}" ]]; then
      _fmt_load
      _fmt_find "$ref" && [[ "$FOUND" == item ]] || fail "$EX_NOTFOUND" "$ref: no item of $(anfs_display "$FMT_SRC") has that id or old name"
      root="$REPLY"
    fi
    _gr_reach "$root"
    for id in "${!GR_SEL[@]}"; do sel[$id]=1; done
  else
    if [[ -n "$unit" ]]; then
      local u=false
      for id in "${GR_IDS[@]}"; do [[ "${GR_UNIT[$id]}" != "$unit" ]] || { u=true; break; }; done
      $u || [[ -f "$FMT_SRC/units/$unit.md" ]] || fail "$EX_NOTFOUND" "$unit: no unit of $(anfs_display "$FMT_SRC")"
    fi
    for id in "${GR_IDS[@]}"; do
      [[ -n "${DV_DEPTH[$id]}" && -n "${has[$id]:-}" ]] || continue
      [[ -z "$unit" || "${GR_UNIT[$id]}" == "$unit" ]] || continue
      sel[$id]=1
      # what it waits on, outside the unit too
      for e in ${DV_BY[$id]}; do [[ -z "${GR_STATE[$e]+x}" ]] || sel[$e]=1; done
    done
  fi
  if [[ "$fmt" == mermaid ]]; then _gr_mermaid sel "$root"; return 0; fi
  # the rows: open items by depth, then what they unblock (most first); closed ones last
  {
    for id in "${GR_IDS[@]}"; do
      [[ -n "${sel[$id]:-}" ]] || continue
      local d="${DV_DEPTH[$id]}" k after="" e2
      if [[ -n "$d" ]]; then k=$(printf '%04d%s%05d' "$d" "$US" "$(( 99999 - ${DV_UNBLOCKS[$id]:-0} ))"); else k="9999${US}99999"; fi
      for e2 in ${GR_AFTER[$id]}; do after+="${after:+ }$e2"; done
      _fmt_url item "$id"; url="$REPLY"
      printf '%s%s%s\n' "$k" "$US" "$(anfs_row "$d" "$id" "${GR_STATE[$id]}" "${DV_UNBLOCKS[$id]}" "${GR_TITLE[$id]}" \
        "$after" "${DV_BY[$id]}" "${DV_BLOCKED[$id]}" "${DV_CYCLE[$id]}" "${GR_UNIT[$id]}" "${GR_PRIO[$id]}" \
        "$( [[ "$id" == "$root" ]] && echo true || echo false)" "$FMT_SRC/${GR_PATH[$id]}" "$url" "$store")"
    done
  } | LC_ALL=C sort -t"$US" -k1,1 -k2,2 -s | cut -d"$US" -f3- | anfs_table
}

# The selected items (the name of an assoc array: id -> 1) as a Mermaid flowchart: an edge from
# what is first to what is after it; a node's label its id and title, its class its state (open,
# blocked, done, the root: <root>), the depth and unblocks N in the label
_gr_mermaid() {
  local -n _s="$1"
  local root="${2:-}"
  local id e t m n lbl
  printf 'flowchart LR\n'
  for id in "${GR_IDS[@]}"; do
    [[ -n "${_s[$id]:-}" ]] || continue
    _gr_mid "$id"; m="$REPLY"
    t="${GR_TITLE[$id]}"
    (( ${#t} <= 48 )) || t="${t:0:47}…"
    t="${t//\"/#quot;}"
    lbl="$id: $t"
    if [[ -n "${DV_DEPTH[$id]}" ]]; then
      lbl+="<br/>${GR_STATE[$id]}, depth ${DV_DEPTH[$id]}"
      (( ${DV_UNBLOCKS[$id]:-0} == 0 )) || lbl+=", unblocks ${DV_UNBLOCKS[$id]}"
    else
      lbl+="<br/>${GR_STATE[$id]}"
    fi
    printf '  %s["%s"]\n' "$m" "$lbl"
  done
  for id in "${GR_IDS[@]}"; do
    [[ -n "${_s[$id]:-}" ]] || continue
    _gr_mid "$id"; m="$REPLY"
    for e in ${GR_AFTER[$id]}; do
      if [[ -n "${GR_STATE[$e]+x}" ]]; then
        [[ -n "${_s[$e]:-}" ]] || continue
        _gr_mid "$e"; n="$REPLY"
        printf '  %s --> %s\n' "$n" "$m"
      else
        # an entry of another store, or none: a node of its own, dashed
        _gr_mid "x_$e"; n="$REPLY"
        _gr_why "$e"
        [[ -n "${DV_BY[$id]}" && " ${DV_BY[$id]} " == *" $e "* ]] || REPLY=done
        printf '  %s(["%s: %s"]) -.-> %s\n' "$n" "${e//\"/#quot;}" "${REPLY//\"/#quot;}" "$m"
        printf '  class %s ext\n' "$n"
      fi
    done
  done
  local -a open=() blocked=() closed=() cyc=()
  for id in "${GR_IDS[@]}"; do
    [[ -n "${_s[$id]:-}" ]] || continue
    _gr_mid "$id"; m="$REPLY"
    if [[ -z "${DV_DEPTH[$id]}" ]]; then closed+=("$m")
    elif [[ "${DV_BLOCKED[$id]}" == true ]]; then blocked+=("$m")
    else open+=("$m")
    fi
    [[ "${DV_CYCLE[$id]}" != true ]] || cyc+=("$m")
  done
  printf '  classDef done stroke-dasharray:3 3,opacity:0.6\n  classDef blocked stroke-width:2px,stroke-dasharray:6 3\n  classDef ext stroke-dasharray:2 2,opacity:0.7\n  classDef cycle stroke-width:3px\n  classDef root stroke-width:3px\n'
  [[ ${#closed[@]} -eq 0 ]] || printf '  class %s done\n' "$(IFS=,; echo "${closed[*]}")"
  [[ ${#blocked[@]} -eq 0 ]] || printf '  class %s blocked\n' "$(IFS=,; echo "${blocked[*]}")"
  [[ ${#cyc[@]} -eq 0 ]] || printf '  class %s cycle\n' "$(IFS=,; echo "${cyc[*]}")"
  if [[ -n "$root" ]]; then _gr_mid "$root"; printf '  class %s root\n' "$REPLY"; fi
}

# --- Writing after: (chorus set, chorus new item --after) --------------------------------------

# An after: entry as given (an id or old name of the store's, <store id>:<id>, or an id whose
# prefix is another store's) as written into REPLY: the store's own id, a bare id of another store
# whose prefix is that store's alone, else <store id>:<id>. A failure for one that names no item
# here, or one found in several stores unqualified
_gr_after_entry() {
  local a="$1" home="${FMT_PI:-}"
  if [[ -n "${I_FILE[$a]:-}" ]]; then REPLY="$a"; return 0; fi
  if _fmt_find "$a" && [[ "$FOUND" == item ]]; then return 0; fi
  _ref_entry "$a" || anfs_fail_next 1 "chorus list" "after: $a: no such item"
  if [[ -n "$RE_Q" && -n "$home" ]] && [[ "$RE_Q" == "${P_STORE[$home]:-}" || "$RE_Q" == "${P_SID[$home]:-}" ]]; then
    [[ -n "${I_FILE[$RE_T]:-}" ]] || anfs_fail_next 1 "chorus list" "after: $a: no such item"
    REPLY="$RE_T"
    return 0
  fi
  [[ "$RE_T" =~ $FMT_ID_RE ]] && _ref_resolve "$RE_Q" "$RE_T" "$home" && [[ "$RR_I" != "$home" && "$RR_TYPE" == item ]] ||
    anfs_fail_next 1 "chorus list" "after: $a: no such item, here or in another store on this machine (chorus store list)"
  if [[ -n "$RR_ALSO" ]]; then
    anfs_fail_next 1 "chorus store list" "after: $a: in several stores; qualify it, <store id>:$RE_T"
  fi
  if [[ -z "$RE_Q" ]]; then REPLY="$RE_T"; else REPLY="${P_STORE[$RR_I]:-$RE_Q}:$RE_T"; fi
}

# Whether giving item <id> the after: entries <entries> (space-separated) makes a loop: one of them
# is, through the store's after: edges, after <id> already. REPLY the path found (<entry> ... <id>)
_gr_would_cycle() {
  local id="$1" e x n
  local -a q=()
  local -A from=() seen=()
  for e in $2; do
    [[ "$e" != "$id" ]] || { REPLY="$id"; return 0; }
    [[ -n "${I_FILE[$e]:-}" ]] || continue
    q+=("$e") seen[$e]=1
  done
  while [[ ${#q[@]} -gt 0 ]]; do
    x="${q[0]}" q=("${q[@]:1}")
    for n in ${I_AFTER[$x]:-}; do
      if [[ "$n" == "$id" ]]; then
        REPLY="$id"
        while [[ -n "$x" ]]; do REPLY="$x → $REPLY"; x="${from[$x]:-}"; done
        return 0
      fi
      [[ -n "${I_FILE[$n]:-}" && -z "${seen[$n]:-}" ]] || continue
      seen[$n]=1 from[$n]="$x" q+=("$n")
    done
  done
  return 1
}
