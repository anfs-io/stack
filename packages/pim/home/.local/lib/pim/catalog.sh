#!/usr/bin/env bash
# pim: blueprints/ and targets/, the kinds pim declares to core's kinds register (package.yml
# meta: kinds; anfs_kind_marker names each one's manifest). Core resolves them: <org>/<name> across an
# organisation's sources, the higher organisation winning a bare name, a name two of one
# organisation's sources define refused (resolve.sh). pim declares them to resource.sh.
#
#   pim_kind <kind>             load <kind>'s sources (ANFS_SRC_*, resolve.sh)
#   pim_rows <kind>             every resource, "<id>\t<dir>\t<source>\t<shadowed>" in priority order
#   pim_find <kind> <spec>      the resource a spec names: PIM_ID, PIM_DIR, PIM_SRC (its source),
#                               PIM_INDEX; 1 with PIM_ERR
#   pim_impls <blueprint dir>   its implementations, one folder name per line (a folder with .tf)
#   pim_categories <index>      the categories a blueprint of source entry <index> may name, from
#                               blueprints/categories.yml in that source and the lower ones:
#                               "<name>\t<description>" lines

_PIM_KIND=""

pim_kind() {
  [[ "$_PIM_KIND" != "$1" ]] || return 0
  anfs_kind_marker "$1" || anfs_die "pim: $1 is not a kind of this anfs (anfs catalog kinds; is anfs/pim installed?)"
  ANFS_RESOLVE_MARKER="$REPLY" ANFS_NAME_NEST=false
  anfs_sources "$1"
  _PIM_KIND="$1"
}

pim_rows() {
  local kind="$1" i org entry name id
  local -A ok=() seen=() done=()
  pim_kind "$kind"
  while IFS= read -r id; do ok[$id]=1; done < <(anfs_list "$kind")
  for i in "${!ANFS_SRC_NAMES[@]}"; do
    org="${ANFS_SRC_NAMES[$i]}"
    for entry in "${ANFS_SRC_KDIRS[$i]}"/*/; do
      [[ -f "$entry$ANFS_RESOLVE_MARKER" ]] || continue
      name="${entry%/}" name="${name##*/}" id="$org/$name"
      [[ -n "${ok[$id]:-}" && -z "${done[$id]:-}" ]] || continue
      done[$id]=1
      local shadowed=false
      [[ -z "${seen[$name]:-}" || "${seen[$name]}" == "$org" ]] || shadowed=true
      [[ -n "${seen[$name]:-}" ]] || seen[$name]="$org"
      printf '%s\t%s\t%s\t%s\n' "$id" "${entry%/}" "${ANFS_SRC_SOURCES[$i]}" "$shadowed"
    done
  done
}

pim_find() {
  local kind="$1" spec="$2" m word
  PIM_ID="" PIM_DIR="" PIM_SRC="" PIM_INDEX="" PIM_ERR=""
  pim_kind "$kind"
  word=$(anfs_kind "$kind")
  # a name two of an organisation's sources define: resolve.sh's warning says so, on stderr
  if ! m=$(anfs_find "$kind" "$spec"); then
    PIM_ERR="$word '$spec' not found$(anfs_explicit_hint "$spec")"
    return 1
  fi
  m="${m%%$'\n'*}"
  PIM_INDEX="${m%%$'\t'*}" PIM_DIR="${m##*$'\t'}"
  m="${m#*$'\t'}"
  PIM_ID="${m%%$'\t'*}/${spec##*/}"
  PIM_SRC="${ANFS_SRC_SOURCES[$PIM_INDEX]}"
  PIM_DIR=$(cd -- "$PIM_DIR" && pwd)
}

pim_impls() {
  local d
  for d in "$1"/*/; do
    compgen -G "$d*.tf" >/dev/null || compgen -G "$d*.tf.json" >/dev/null || continue
    d="${d%/}"
    printf '%s\n' "${d##*/}"
  done
}

pim_categories() {
  local i f
  pim_kind blueprints
  for (( i = $1; i < ${#ANFS_SRC_NAMES[@]}; i++ )); do
    f="${ANFS_SRC_KDIRS[$i]}/categories.yml"
    [[ -f "$f" ]] || continue
    yq -r '.categories // {} | to_entries[] | .key + "	" + (.value // "" | tostring)' "$f" 2>/dev/null || true
  done | awk -F'\t' '!seen[$1]++'
}

# --- Targets ------------------------------------------------------------------------------------
#
# A target is a place and how to reach it (targets/<name>/target.yml):
#   description: one line
#   provider: <name>                the provider's local name (cloudflare, digitalocean): it picks a
#                                   blueprint's implementation folder, and its provider block
#   account: <id>                   the account, team or project, for a person (shown, not passed)
#   config: {<argument>: <value>}   the provider block's arguments (never a secret)
#   inputs: {<name>: <value>}       values for every deployment on it whose implementation has the
#                                   variable (Cloudflare's account_id); a deployment's own win
#   credentials: {<NAME>: <ref>}    the environment the provider reads, each a vault reference
#                                   (safe in git), resolved for the one tofu process
#
#   pim_target <spec>   into PIM_T_ID, PIM_T_DIR, PIM_T_FILE, PIM_T_SRC, PIM_T_PROVIDER, PIM_T_ACCOUNT,
#                       PIM_T_DESC, PIM_T_CONFIG and PIM_T_INPUTS (JSON), PIM_T_CREDS (names, array)
#                       and PIM_T_REFS (assoc: name -> reference); 1 with PIM_ERR
#   pim_target_file <file>   the same, from a file (the rows of a list)

PIM_T_KEYS="description provider account config inputs credentials"

pim_target() {
  pim_find targets "$1" || return 1
  PIM_T_ID="$PIM_ID" PIM_T_DIR="$PIM_DIR" PIM_T_SRC="$PIM_SRC"
  pim_target_file "$PIM_DIR/target.yml"
}

pim_target_file() {
  local f="$1" out extra name ref
  PIM_T_FILE="$f" PIM_T_PROVIDER="" PIM_T_ACCOUNT="" PIM_T_DESC="" PIM_T_CONFIG="{}" PIM_T_INPUTS="{}" PIM_T_CREDS=() PIM_ERR=""
  declare -gA PIM_T_REFS=()
  out=$(yq -o json -I0 '.' "$f" 2>&1) || { PIM_ERR="$(anfs_display "$f"): ${out%%$'\n'*}"; return 1; }
  [[ "$out" == "{"* ]] || { PIM_ERR="$(anfs_display "$f"): not a map"; return 1; }
  extra=$(K="$PIM_T_KEYS" yq -p json -r 'keys - (strenv(K) | split(" ")) | join(", ")' <<< "$out")
  [[ -z "$extra" ]] || { PIM_ERR="$(anfs_display "$f"): not a key pim reads: $extra"; return 1; }
  PIM_T_PROVIDER=$(yq -p json -r '.provider // ""' <<< "$out")
  PIM_T_ACCOUNT=$(yq -p json -r '.account // "" | tostring' <<< "$out")
  PIM_T_DESC=$(yq -p json -r '.description // ""' <<< "$out")
  PIM_T_CONFIG=$(yq -p json -o json -I0 '.config // {}' <<< "$out")
  PIM_T_INPUTS=$(yq -p json -o json -I0 '.inputs // {}' <<< "$out")
  while IFS=$'\t' read -r name ref; do
    [[ -n "$name" ]] || continue
    [[ "$name" =~ ^[A-Z_][A-Z0-9_]*$ ]] || { PIM_ERR="$(anfs_display "$f"): credential '$name' is no environment variable's name"; return 1; }
    PIM_T_CREDS+=("$name") PIM_T_REFS[$name]="$ref"
  done < <(yq -p json -r '.credentials // {} | to_entries[] | .key + "	" + (.value | tostring)' <<< "$out")
  [[ -n "$PIM_T_PROVIDER" ]] || { PIM_ERR="$(anfs_display "$f"): no provider"; return 1; }
  [[ "$PIM_T_CONFIG" == "{"* && "$PIM_T_INPUTS" == "{"* ]] || { PIM_ERR="$(anfs_display "$f"): config and inputs are maps"; return 1; }
}
