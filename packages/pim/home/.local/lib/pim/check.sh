#!/usr/bin/env bash
# pim blueprint check: a blueprint's contract (its blueprint.yml) against each implementation
# folder beside it (anfs-mnbg, the blueprint's shape).
#
# The contract:
#   description: one line
#   categories: [<name>...]          each on the source's list (blueprints/categories.yml, and the
#                                    lower sources'), else a failure with the nearest name
#   inputs:  {<name>: {description, required: true|false, sensitive: true, path: true}}
#   outputs: {<name>: {description}}
# Each implementation (a folder with .tf) must have a variable for every input, one with a default
# for every optional input, sensitive for a sensitive one, and every output. Its other variables
# are its extras: one with no default is a warning (a deployment must give it, and is tied to the
# implementation's provider).
#
#   pim_contract <blueprint dir>     blueprint.yml read into PIM_C_* (1 with PIM_ERR):
#       PIM_C_DESC, PIM_C_CATS (array), PIM_C_IN (array of names), PIM_C_OUT (array), and
#       PIM_C_REQ, PIM_C_SENS, PIM_C_PATH (assoc: name -> true)
#   pim_check_rows <id> <dir> <index>   the check's rows, "<id>\t<impl>\t<status>\t<detail>";
#       PIM_CHECK_FAILED=true when any failed

PIM_C_KEYS="description required sensitive path"

pim_contract() {
  local f="$1/blueprint.yml" out line k
  PIM_C_DESC="" PIM_C_CATS=() PIM_C_IN=() PIM_C_OUT=() PIM_ERR=""
  declare -gA PIM_C_REQ=() PIM_C_SENS=() PIM_C_PATH=()
  [[ -f "$f" ]] || { PIM_ERR="no blueprint.yml"; return 1; }
  out=$(yq -o json -I0 '.' "$f" 2>&1) || { PIM_ERR="blueprint.yml: ${out%%$'\n'*}"; return 1; }
  [[ "$out" == "{"* ]] || { PIM_ERR="blueprint.yml is not a map"; return 1; }
  line=$(yq -p json -r '(keys - ["description","categories","inputs","outputs"]) | join(", ")' <<< "$out")
  [[ -z "$line" ]] || { PIM_ERR="blueprint.yml: not a key pim reads: $line"; return 1; }
  PIM_C_DESC=$(yq -p json -r '.description // ""' <<< "$out")
  mapfile -t PIM_C_CATS < <(yq -p json -r '.categories // [] | .[]' <<< "$out")
  while IFS=$'\t' read -r k req sens path extra; do
    [[ -n "$k" ]] || continue
    [[ -z "$extra" ]] || { PIM_ERR="blueprint.yml: input $k: not a key pim reads: $extra"; return 1; }
    PIM_C_IN+=("$k")
    [[ "$req" != true ]] || PIM_C_REQ[$k]=true
    [[ "$sens" != true ]] || PIM_C_SENS[$k]=true
    [[ "$path" != true ]] || PIM_C_PATH[$k]=true
  done < <(K="$PIM_C_KEYS" yq -p json -r '.inputs // {} | to_entries[] | .key + "	" +
    ((.value.required // false) | tostring) + "	" + ((.value.sensitive // false) | tostring) + "	" +
    ((.value.path // false) | tostring) + "	" + ((.value // {}) | keys - (strenv(K) | split(" ")) | join(","))' <<< "$out")
  mapfile -t PIM_C_OUT < <(yq -p json -r '.outputs // {} | keys | .[]' <<< "$out")
}

# The category nearest <word> on the list, into REPLY (empty: none near): cli.sh's edit distance
_pim_nearest() {
  local word="$1" c best="" bd=3
  shift
  for c in "$@"; do
    _cli_distance "$word" "$c"
    if (( REPLY < bd && REPLY < ${#word} )); then bd=$REPLY best="$c"; fi
  done
  REPLY="$best"
}

pim_check_rows() {
  local id="$1" dir="$2" index="$3" impl c name req sens
  local -a impls=() cats=() fails=() warns=() extras=()
  PIM_CHECK_FAILED=false
  if ! pim_contract "$dir"; then
    printf '%s\t-\tfail\t%s\n' "$id" "$PIM_ERR"; PIM_CHECK_FAILED=true; return 0
  fi
  # the contract itself
  [[ -n "$PIM_C_DESC" ]] || fails+=("no description")
  mapfile -t cats < <(pim_categories "$index" | cut -f1)
  for c in ${PIM_C_CATS[@]+"${PIM_C_CATS[@]}"}; do
    [[ " ${cats[*]} " != *" $c "* ]] || continue
    _pim_nearest "$c" ${cats[@]+"${cats[@]}"}
    fails+=("category '$c' is not on the list${REPLY:+ (did you mean $REPLY?)}")
  done
  [[ ${#PIM_C_OUT[@]} -gt 0 ]] || fails+=("no outputs: a contract guarantees at least one")
  mapfile -t impls < <(pim_impls "$dir")
  [[ ${#impls[@]} -gt 0 ]] || fails+=("no implementation: a folder per provider beside blueprint.yml")
  if [[ ${#fails[@]} -gt 0 ]]; then
    printf '%s\t-\tfail\t%s\n' "$id" "$(_pim_join "; " "${fails[@]}")"; PIM_CHECK_FAILED=true
  else
    printf '%s\t-\tok\t%s\n' "$id" "contract: ${#PIM_C_IN[@]} inputs, ${#PIM_C_OUT[@]} outputs; categories on the list"
  fi
  # each implementation against it
  for impl in ${impls[@]+"${impls[@]}"}; do
    fails=() warns=() extras=()
    if ! pim_hcl "$dir/$impl"; then
      printf '%s\t%s\tfail\t%s\n' "$id" "$impl" "$PIM_ERR"; PIM_CHECK_FAILED=true; continue
    fi
    local -A vreq=() vsens=() outs=()
    while IFS=$'\t' read -r name req sens; do
      [[ -n "$name" ]] || continue
      vreq[$name]="$req" vsens[$name]="$sens"
    done < <(pim_hcl_vars)
    while IFS=$'\t' read -r name sens; do [[ -z "$name" ]] || outs[$name]=1; done < <(pim_hcl_outputs)
    for name in ${PIM_C_IN[@]+"${PIM_C_IN[@]}"}; do
      if [[ -z "${vreq[$name]+x}" ]]; then fails+=("no variable for input '$name'"); continue; fi
      [[ -n "${PIM_C_REQ[$name]:-}" || "${vreq[$name]}" != true ]] ||
        fails+=("input '$name' is optional in the contract: its variable needs a default")
      [[ -z "${PIM_C_SENS[$name]:-}" || "${vsens[$name]}" == true ]] ||
        fails+=("input '$name' is sensitive in the contract: its variable needs sensitive = true")
    done
    for name in ${PIM_C_OUT[@]+"${PIM_C_OUT[@]}"}; do
      [[ -n "${outs[$name]:-}" ]] || fails+=("no output '$name'")
    done
    for name in "${!vreq[@]}"; do
      [[ " ${PIM_C_IN[*]} " != *" $name "* ]] || continue
      extras+=("$name")
      [[ "${vreq[$name]}" != true ]] || warns+=("$name")
    done
    local provs
    provs=$(pim_hcl_providers | paste -sd, -)
    [[ -n "$provs" ]] || fails+=("no required_providers: an implementation names its providers")
    if [[ ${#fails[@]} -gt 0 ]]; then
      printf '%s\t%s\tfail\t%s\n' "$id" "$impl" "$(_pim_join "; " "${fails[@]}")"; PIM_CHECK_FAILED=true
    elif [[ ${#warns[@]} -gt 0 ]]; then
      mapfile -t warns < <(printf '%s\n' "${warns[@]}" | sort)
      printf '%s\t%s\twarn\t%s\n' "$id" "$impl" "providers ${provs//,/, }; extras with no default: $(_pim_join ", " "${warns[@]}") (a deployment must give them: it is tied to $impl, or its target's inputs give them)"
    else
      printf '%s\t%s\tok\t%s\n' "$id" "$impl" "providers ${provs//,/, }; every input and output${extras[0]:+, ${#extras[@]} extras}"
    fi
    unset vreq vsens outs
  done
}

# <sep> <item>...: the items joined by <sep>
_pim_join() {
  local sep="$1" out="" i
  shift
  for i in "$@"; do out+="${out:+$sep}$i"; done
  printf '%s' "$out"
}
