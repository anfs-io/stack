#!/usr/bin/env bash
# pim: a target's credentials, and a deployment's sensitive inputs, resolved for the one tofu
# process (anfs-mnbg: credentials are the target's; nothing machine-wide, never another
# organisation's run). This is the seam: a reference (op://..., a vault path) goes to the resolver
# and its value comes back into this process, kept in an array, exported only inside the subshell
# that runs tofu (tofu.sh), masked in everything it prints, never written to a file.
#
# The resolver is PIM_RESOLVER: a command given one reference as its argument, printing the value
# on stdout, exit 0; anything else is "did not resolve". Empty (the default): fnox's, which cannot
# resolve one reference for one process yet (fnox and vsm's part, anfs-mnbg), so nothing resolves
# and pim plan stops before planning, saying so. The tests' resolver is a fake.
#
#   pim_resolve <NAME> <ref>...   each pair resolved into PIM_ENV (NAME=value entries, an array);
#                                 1 when any did not, with PIM_UNRESOLVED (the names) and PIM_WHY
#   pim_env_names                 the names in PIM_ENV, one per line (for masking)

PIM_ENV=() PIM_UNRESOLVED=() PIM_WHY=""

pim_resolve() {
  local name ref value rc=0
  local -a cmd=()
  PIM_ENV=() PIM_UNRESOLVED=() PIM_WHY=""
  [[ $# -gt 0 ]] || return 0
  if [[ -n "${PIM_RESOLVER:-}" ]]; then
    read -r -a cmd <<< "$PIM_RESOLVER"
  else
    PIM_WHY="no resolver: fnox cannot resolve a target's references for one process yet (PIM_RESOLVER)"
  fi
  while [[ $# -ge 2 ]]; do
    name="$1" ref="$2"
    shift 2
    if [[ ${#cmd[@]} -eq 0 ]]; then PIM_UNRESOLVED+=("$name"); rc=1; continue; fi
    if value=$("${cmd[@]}" "$ref" </dev/null 2>/dev/null) && [[ -n "$value" ]]; then
      PIM_ENV+=("$name=$value")
    else
      PIM_UNRESOLVED+=("$name") rc=1
      PIM_WHY="the resolver ($(anfs_display "${cmd[0]}")) did not resolve $(_pim_join ", " "${PIM_UNRESOLVED[@]}")"
    fi
  done
  value=""
  return "$rc"
}

pim_env_names() {
  local e
  for e in ${PIM_ENV[@]+"${PIM_ENV[@]}"}; do printf '%s\n' "${e%%=*}"; done
}
