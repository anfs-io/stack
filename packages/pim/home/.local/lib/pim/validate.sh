#!/usr/bin/env bash
# pim validate blueprint: a blueprint's contract (its blueprint.yml) against each implementation
# folder beside it (anfs-mnbg, the blueprint's shape), in the validate group's rows (core's
# lib/anfs/validate.sh, anfs-g2buy): cli_validate_blueprint, the kind blueprints' (the group's
# default: `pim validate anfs/static-site`). Static: the HCL read by `tofu show -json -module`
# (no init, no network), the pinned OpenTofu only when it is installed already (never fetched:
# a skip row says how); no target, no credential, no state.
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
# THE ROWS: the blueprint (<org>/<name>, or its directory for one outside the catalog) for its
# contract: blueprint.yml (fail: none, it does not parse, a key pim does not read), description,
# category, outputs, implementations (fail each), else one contract ok; <blueprint>/<impl> for each
# implementation: hcl (fail: tofu could not read it; skip: no OpenTofu here), input,
# input.optional, input.sensitive, output, providers (fail each), extras (warn), else one
# implementation ok.
#
# WHICH: those named (a name, <org>/<name>; one the catalog does not have fails), a directory (a
# path: /, ., ~: a blueprint in a checkout, its categories its own blueprints/categories.yml and
# the sources'), the staged ones (--staged, the hook runner's: their paths), or every blueprint.
#
#   pim_contract <blueprint dir>     blueprint.yml read into PIM_C_* (1 with PIM_ERR):
#       PIM_C_DESC, PIM_C_CATS (array), PIM_C_IN (array of names), PIM_C_OUT (array), and
#       PIM_C_REQ, PIM_C_SENS, PIM_C_PATH (assoc: name -> true)
#   cli_validate_blueprint [blueprint|dir...]   the rows (anfs_finding)
#   pim_validate_blueprint <thing> <dir> <index>   one blueprint's rows (index: its source's entry,
#       pim_categories'; -1: a directory outside the catalog)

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

cli_validate_blueprint() {
  local spec id dir src shadowed idx
  pim_kind blueprints
  if (( $# == 0 )); then
    while IFS=$'\t' read -r id dir src shadowed; do
      [[ -z "$id" ]] || pim_validate_blueprint "$id" "$dir" "$(anfs_source_index "${id%%/*}")"
    done < <(pim_rows blueprints)
    return 0
  fi
  for spec in "$@"; do
    case "$spec" in
      /*|.*|'~'*)
        dir="${spec/#\~/$HOME}" dir="${dir%/}"
        [[ "${dir##*/}" != blueprint.yml ]] || dir="${dir%/*}"
        if [[ ! -f "$dir/blueprint.yml" ]]; then
          anfs_finding "$spec" blueprint.yml fail "no blueprint.yml in $(anfs_display "$dir")" file="$dir/blueprint.yml"
          continue
        fi
        dir=$(cd -- "$dir" && pwd)
        pim_validate_blueprint "$dir" "$dir" -1
        ;;
      *)
        if ! pim_find blueprints "$spec" 2>/dev/null; then
          anfs_finding "$spec" blueprint fail "$PIM_ERR" fix="pim blueprint list"
          continue
        fi
        pim_validate_blueprint "$PIM_ID" "$PIM_DIR" "$PIM_INDEX"
        ;;
    esac
  done
}

# The categories a blueprint in <dir> may name, its source entry <index>'s (-1: the directory's own
# blueprints/categories.yml, or its repository's for a staged one, then every source's), one a line
_pim_validate_cats() {
  local dir="$1" index="$2" f
  if (( index >= 0 )); then pim_categories "$index" | cut -f1; return 0; fi
  f="${dir%/*}/categories.yml"
  [[ -f "$f" || -z "${ANFS_VALIDATE_TREE:-}" ]] || f="${f/#"$ANFS_VALIDATE_TREE"/$ANFS_VALIDATE_REAL}"
  { [[ ! -f "$f" ]] || yq -r '.categories // {} | keys | .[]' "$f" 2>/dev/null || true
    pim_categories 0 | cut -f1; } | awk '!seen[$0]++'
}

# The pinned OpenTofu's binary, never fetched (a validate is static): PIM_TOFU's, or mise's install
# of the pin; 1 when it is not installed
_pim_tofu_static() {
  local d b
  [[ ${#TOFU[@]} -eq 0 ]] || return 0
  if [[ -n "${PIM_TOFU:-}" ]]; then read -r -a TOFU <<< "$PIM_TOFU"; return 0; fi
  command -v mise >/dev/null 2>&1 && d=$(mise where "opentofu@$PIM_PIN_TOFU" 2>/dev/null) || return 1
  for b in "$d/bin/tofu" "$d/tofu"; do
    [[ ! -x "$b" ]] || { TOFU=("$b"); return 0; }
  done
  return 1
}

pim_validate_blueprint() {
  local id="$1" dir="$2" index="$3" f="$2/blueprint.yml" impl c name req sens provs bad=false
  local -a impls=() cats=() warns=() extras=()
  if ! pim_contract "$dir"; then
    anfs_finding "$id" blueprint.yml fail "$PIM_ERR" file="$f"; return 0
  fi
  # the contract itself
  [[ -n "$PIM_C_DESC" ]] || { bad=true; anfs_finding "$id" description fail "no description" file="$f" field=description; }
  mapfile -t cats < <(_pim_validate_cats "$dir" "$index")
  for c in ${PIM_C_CATS[@]+"${PIM_C_CATS[@]}"}; do
    [[ " ${cats[*]} " != *" $c "* ]] || continue
    _pim_nearest "$c" ${cats[@]+"${cats[@]}"}
    bad=true
    anfs_finding "$id" category fail "category '$c' is not on the list${REPLY:+ (did you mean $REPLY?)}" file="$f" field=categories
  done
  [[ ${#PIM_C_OUT[@]} -gt 0 ]] || { bad=true; anfs_finding "$id" outputs fail "no outputs: a contract guarantees at least one" file="$f" field=outputs; }
  mapfile -t impls < <(pim_impls "$dir")
  [[ ${#impls[@]} -gt 0 ]] || { bad=true; anfs_finding "$id" implementations fail "no implementation: a folder per provider beside blueprint.yml" file="$f"; }
  $bad || anfs_finding "$id" contract ok "contract: ${#PIM_C_IN[@]} inputs, ${#PIM_C_OUT[@]} outputs; categories on the list" file="$f"
  # each implementation against it
  for impl in ${impls[@]+"${impls[@]}"}; do
    local t="$id/$impl" d="$dir/$impl"
    bad=false warns=() extras=()
    if ! _pim_tofu_static; then
      anfs_finding "$t" hcl skip "OpenTofu $PIM_PIN_TOFU is not installed: its HCL not read" file="$d" fix="mise install opentofu@$PIM_PIN_TOFU"
      continue
    fi
    if ! pim_hcl "$d"; then
      anfs_finding "$t" hcl fail "$PIM_ERR" file="$d"; continue
    fi
    local -A vreq=() vsens=() outs=()
    while IFS=$'\t' read -r name req sens; do
      [[ -n "$name" ]] || continue
      vreq[$name]="$req" vsens[$name]="$sens"
    done < <(pim_hcl_vars)
    while IFS=$'\t' read -r name sens; do [[ -z "$name" ]] || outs[$name]=1; done < <(pim_hcl_outputs)
    for name in ${PIM_C_IN[@]+"${PIM_C_IN[@]}"}; do
      if [[ -z "${vreq[$name]+x}" ]]; then
        bad=true; anfs_finding "$t" input fail "no variable for input '$name'" file="$d" field="$name"; continue
      fi
      [[ -n "${PIM_C_REQ[$name]:-}" || "${vreq[$name]}" != true ]] ||
        { bad=true; anfs_finding "$t" input.optional fail "input '$name' is optional in the contract: its variable needs a default" file="$d" field="$name"; }
      [[ -z "${PIM_C_SENS[$name]:-}" || "${vsens[$name]}" == true ]] ||
        { bad=true; anfs_finding "$t" input.sensitive fail "input '$name' is sensitive in the contract: its variable needs sensitive = true" file="$d" field="$name"; }
    done
    for name in ${PIM_C_OUT[@]+"${PIM_C_OUT[@]}"}; do
      [[ -n "${outs[$name]:-}" ]] || { bad=true; anfs_finding "$t" output fail "no output '$name'" file="$d" field="$name"; }
    done
    for name in "${!vreq[@]}"; do
      [[ " ${PIM_C_IN[*]} " != *" $name "* ]] || continue
      extras+=("$name")
      [[ "${vreq[$name]}" != true ]] || warns+=("$name")
    done
    provs=$(pim_hcl_providers | paste -sd, -)
    [[ -n "$provs" ]] || { bad=true; anfs_finding "$t" providers fail "no required_providers: an implementation names its providers" file="$d"; }
    if $bad; then :
    elif [[ ${#warns[@]} -gt 0 ]]; then
      mapfile -t warns < <(printf '%s\n' "${warns[@]}" | sort)
      anfs_finding "$t" extras warn "providers ${provs//,/, }; extras with no default: $(_pim_join ", " "${warns[@]}") (a deployment, or its target's inputs, must give them)" file="$d"
    else
      anfs_finding "$t" implementation ok "providers ${provs//,/, }; every input and output${extras[0]:+, ${#extras[@]} extras}" file="$d"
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
