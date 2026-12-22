#!/usr/bin/env bash
# pim: the deployments. A deployment is deployments/<name>.yml in a repository of the space that
# owns it (anfs-mnbg's layout, 5): found through the spaces' repositories (`wsm repo list
# --json`: each installed repository's space and directory), addressed <space>/<name> (<org>/<space
# path>/<name>). Two repositories of one space defining one name: refused, said, both left out.
#
#   blueprint: <org>/<name>       the blueprint (a bare name: the catalog's rule)
#   target: <org>/<name>          the target, whose provider picks the implementation
#   implementation: <folder>      the implementation, where the provider cannot choose
#   description: one line
#   inputs: {<name>: <value>}     its tfvars: a value <deployment>.<output> is that deployment's
#                                 output (a deployment of the same space, or <space>/<name>.<output>)
#
#   pim_deployments_load         read them (once per process; call it in the shell that uses them)
#   pim_deployments              every deployment, "<address>\t<space>\t<file>" lines, sorted
#   pim_deployment <address>     one deployment's file read into PIM_D_* (1 with PIM_ERR):
#       PIM_D_ADDR, PIM_D_SPACE, PIM_D_NAME, PIM_D_FILE, PIM_D_BLUEPRINT, PIM_D_TARGET,
#       PIM_D_IMPL, PIM_D_DESC, PIM_D_INPUTS (JSON), PIM_D_STATE (its state folder)
#   pim_deployment_spec <spec>   an address or a bare name into REPLY (one deployment has it); 1
#       with PIM_ERR
#   pim_status <state dir>       the deployment's status from its record, into REPLY: planned,
#       validated, applied, failed; empty: never planned

PIM_D_KEYS="blueprint target implementation description inputs"
_PIM_DEPLOYMENTS=""
_PIM_DEPLOYMENTS_READ=false

# The spaces' repositories: "<space>\t<dir>" for each installed one
_pim_space_repos() {
  local out
  command -v wsm >/dev/null 2>&1 || { anfs_warn "wsm is not installed: no spaces, so no deployments (ppm install anfs/wsm)"; return 0; }
  out=$(wsm repo list --json --columns=repository,space,dir 2>/dev/null) || { anfs_warn "wsm repo list failed: no deployments read"; return 0; }
  yq -p json -r '.[] | select(.dir != null and .dir != "") | .space + "	" + .dir' <<< "$out" 2>/dev/null || true
}

pim_deployments() {
  pim_deployments_load
  [[ -z "$_PIM_DEPLOYMENTS" ]] || printf '%s\n' "$_PIM_DEPLOYMENTS"
}

# Read them once per process, in this shell (a caller in a subshell reads them again)
pim_deployments_load() {
  if ! $_PIM_DEPLOYMENTS_READ; then
    local space dir f name addr
    local -A at=() bad=()
    local -a rows=()
    while IFS=$'\t' read -r space dir; do
      [[ -n "$space" && -d "$dir/deployments" ]] || continue
      for f in "$dir"/deployments/*.yml; do
        [[ -f "$f" ]] || continue
        name="${f##*/}" name="${name%.yml}"
        [[ "$name" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || { anfs_warn "$f: a deployment's name is lower case letters, digits, - and _: left out"; continue; }
        addr="$space/$name"
        if [[ -n "${at[$addr]:-}" ]]; then
          [[ -n "${bad[$addr]:-}" ]] || anfs_warn "deployment $addr is defined by two of $space's repositories, $(anfs_display "${at[$addr]}") and $(anfs_display "$f"): refused until one of them drops it"
          bad[$addr]=1
          continue
        fi
        at[$addr]="$f"
        rows+=("$addr"$'\t'"$space"$'\t'"$f")
      done
    done < <(_pim_space_repos)
    _PIM_DEPLOYMENTS=""
    local r
    for r in ${rows[@]+"${rows[@]}"}; do
      [[ -n "${bad[${r%%$'\t'*}]:-}" ]] || _PIM_DEPLOYMENTS+="$r"$'\n'
    done
    _PIM_DEPLOYMENTS=$(printf '%s' "$_PIM_DEPLOYMENTS" | sort)
    _PIM_DEPLOYMENTS_READ=true
  fi
}

pim_deployment_spec() {
  local spec="$1" addr space f
  local -a hits=()
  PIM_ERR=""
  pim_deployments_load
  while IFS=$'\t' read -r addr space f; do
    [[ -n "$addr" ]] || continue
    [[ "$addr" != "$spec" && "${addr##*/}" != "$spec" ]] || hits+=("$addr")
  done <<< "$_PIM_DEPLOYMENTS"
  if [[ ${#hits[@]} -eq 1 ]]; then REPLY="${hits[0]}"; return 0; fi
  if [[ ${#hits[@]} -eq 0 ]]; then PIM_ERR="deployment '$spec' not found"; else PIM_ERR="deployment '$spec' is more than one: $(_pim_join ", " "${hits[@]}") (name it by its address)"; fi
  return 1
}

pim_deployment() {
  local want="$1" addr space f out extra
  PIM_D_ADDR="" PIM_D_SPACE="" PIM_D_NAME="" PIM_D_FILE="" PIM_D_BLUEPRINT="" PIM_D_TARGET=""
  PIM_D_IMPL="" PIM_D_DESC="" PIM_D_INPUTS="{}" PIM_D_STATE="" PIM_ERR=""
  pim_deployments_load
  while IFS=$'\t' read -r addr space f; do
    [[ "$addr" == "$want" ]] || continue
    PIM_D_ADDR="$addr" PIM_D_SPACE="$space" PIM_D_NAME="${addr##*/}" PIM_D_FILE="$f"
    break
  done <<< "$_PIM_DEPLOYMENTS"
  [[ -n "$PIM_D_ADDR" ]] || { PIM_ERR="deployment '$want' not found"; return 1; }
  PIM_D_STATE="$PIM_STATE_HOME/$PIM_D_ADDR"
  out=$(yq -o json -I0 '.' "$PIM_D_FILE" 2>&1) || { PIM_ERR="$(anfs_display "$PIM_D_FILE"): ${out%%$'\n'*}"; return 1; }
  [[ "$out" == "{"* ]] || { PIM_ERR="$(anfs_display "$PIM_D_FILE"): not a map"; return 1; }
  extra=$(K="$PIM_D_KEYS" yq -p json -r 'keys - (strenv(K) | split(" ")) | join(", ")' <<< "$out")
  [[ -z "$extra" ]] || { PIM_ERR="$(anfs_display "$PIM_D_FILE"): not a key pim reads: $extra"; return 1; }
  PIM_D_BLUEPRINT=$(yq -p json -r '.blueprint // ""' <<< "$out")
  PIM_D_TARGET=$(yq -p json -r '.target // ""' <<< "$out")
  PIM_D_IMPL=$(yq -p json -r '.implementation // ""' <<< "$out")
  PIM_D_DESC=$(yq -p json -r '.description // ""' <<< "$out")
  PIM_D_INPUTS=$(yq -p json -o json -I0 '.inputs // {}' <<< "$out")
  [[ "$PIM_D_INPUTS" == "{"* ]] || { PIM_ERR="$(anfs_display "$PIM_D_FILE"): inputs is not a map"; return 1; }
  [[ -n "$PIM_D_BLUEPRINT" ]] || { PIM_ERR="$(anfs_display "$PIM_D_FILE"): no blueprint"; return 1; }
  [[ -n "$PIM_D_TARGET" ]] || { PIM_ERR="$(anfs_display "$PIM_D_FILE"): no target"; return 1; }
}

pim_status() {
  REPLY=""
  [[ -f "$1/record.yml" ]] || return 0
  REPLY=$(yq -r '.status // ""' "$1/record.yml" 2>/dev/null) || REPLY=""
}
