#!/usr/bin/env bash
# vsm's 1Password plugin (stack/1password): the 1password type, through the `op` CLI.
#
# Sourced by vsm (~/.local/lib/vsm.d/1password/, one link); stack/vsm's README has the contract. What
# opm knows about 1Password that holds here too (this package's AGENTS.md, the invariants):
#   - every op call runs as the human: env -u OP_SERVICE_ACCOUNT_TOKEN, so a token a linked
#     directory resolves never stands in for desktop auth (invariant 6);
#   - every call but `account list` names the account, op --account <account uuid>: two accounts
#     can have vaults of one name, and without it op uses whichever signed in last (vsm's
#     decision 4);
#   - output is --format json, read with yq (core always installs it; no jq). Mind mikefarah yq
#     4.52: a literal after an empty `select` still comes out, so filter first (`[.[] |
#     select(...)] | map(...)`), and there is no if/then;
#   - nothing secret is an argument (invariant 5): a vault's name, its stamp, an item's title and
#     id are the only values passed. A new item's value goes to `op item create` on stdin, in its
#     JSON template; what op prints back (an item, values and all) is read for its id only.
# A vault's stamp is its description (op vault create/edit --description): 1Password cannot tag a
# vault, and vsm's vaults.yml stays the authority.
vsm_plugin 1password

# op as the human, for one account. Usage: _vsm_1password_op <account id> <op args...>
_vsm_1password_op() {
  local id="$1"
  shift
  env -u OP_SERVICE_ACCOUNT_TOKEN op --account "$id" "$@"
}

_vsm_1password_need() {
  command -v op >/dev/null 2>&1 || { echo "1password: op is not installed (ppm install 1password)" >&2; return 69; }
  command -v yq >/dev/null 2>&1 || { echo "1password: yq is needed to read op's JSON (core/anfs installs it)" >&2; return 69; }
}

# op's JSON on stdin, as one array: op prints an array, or a stream of objects (`op vault get -`,
# `op item get -`, by version)
_vsm_1password_array() {
  yq -p json -o json -I0 ea '[.] | flatten(1) | [.[] | select(. != null)]'
}

vsm_1password_capabilities() { printf 'vault_stamp\nitem_move\n'; }

# The accounts the CLI knows on this device (op account list: no unlock, so remote is unknown)
vsm_1password_accounts() {
  _vsm_1password_need || return
  local json
  json=$(env -u OP_SERVICE_ACCOUNT_TOKEN op account list --format json) || return 1
  yq -p json -o yaml -r '(. // [])[] | [(.account_uuid // ""), (.url // ""), (.email // ""), "unknown"] | join("\t")' <<< "$json"
}

# Whether the account can have service accounts: its plan, from op account get (an unlock)
vsm_1password_account_info() {
  _vsm_1password_need || return
  local json type
  json=$(_vsm_1password_op "$1" account get --format json) || return 1
  type=$(yq -p json -o yaml -r '.type // ""' <<< "$json")
  case "${type^^}" in
    # Every 1Password plan can have service accounts: a FAMILY account here has them (2026-12-12)
    *BUSINESS*|*TEAM*|*ENTERPRISE*|*INDIVIDUAL*|*FAMIL*|*PERSONAL*) printf 'true\t%s\n' "$type" ;;
    *)
      echo "1password: account $1 has plan type '${type:-none}', which this plugin does not know: remote false" >&2
      printf 'false\t%s\n' "$type" ;;
  esac
}

# Every vault of the account with its details (op vault list piped to op vault get -), one JSON
# array on stdout
_vsm_1password_vaults() {
  local id="$1" list
  list=$(_vsm_1password_op "$id" vault list --format json) || return 1
  if [[ "$(yq -p json -o yaml '. // [] | length' <<< "$list")" == 0 ]]; then printf '[]\n'; return 0; fi
  _vsm_1password_op "$id" vault get - --format json <<< "$list" | _vsm_1password_array
}

vsm_1password_vault_list() {
  _vsm_1password_need || return
  local json
  json=$(_vsm_1password_vaults "$1") || return 1
  yq -p json -o yaml -r '.[] | [.name, (.description // "")] | join("\t")' <<< "$json"
}

vsm_1password_vault_create() {
  _vsm_1password_need || return
  local id="$1" name="$2" stamp="$3"
  if _vsm_1password_op "$id" vault get "$name" --format json >/dev/null 2>&1; then
    echo "1password: vault $name exists already in account $id" >&2
    return 73
  fi
  _vsm_1password_op "$id" vault create "$name" --description "$stamp" --format json >/dev/null
}

vsm_1password_vault_stamp() {
  _vsm_1password_need || return
  _vsm_1password_op "$1" vault edit "$2" --description "$3" >/dev/null
}

# The vaults working secrets must not be in: Private and Personal (the names 1Password gives
# the person's own vault), every vault op marks PERSONAL, and every EVERYONE one (Shared: shared
# with the account's people). Without op's answer, the two names.
vsm_1password_private_vaults() {
  local json
  printf 'Private\nPersonal\n'
  _vsm_1password_need 2>/dev/null || return 0
  json=$(_vsm_1password_vaults "$1" 2>/dev/null) || return 0
  yq -p json -o yaml -r '[.[] | select((.type // "" | upcase) == "PERSONAL" or (.type // "" | upcase) == "EVERYONE")]
    | map(.name) | .[] | select(. != "Private" and . != "Personal")' <<< "$json"
}

# op://<vault>/<item>[/<section>]/<field>[?attribute=...]
# _vsm_1password_ref_split <ref>: the vault, the item and the rest into _VSM_OP_V _VSM_OP_I _VSM_OP_R
_vsm_1password_ref_split() {
  local ref="$1" rest
  [[ "$ref" == op://* ]] || return 1
  rest=${ref#op://}
  [[ "${rest%%\?*}" == ?*/?*/?* ]] || return 1
  _VSM_OP_V=${rest%%/*} rest=${rest#*/}
  _VSM_OP_I=${rest%%/*} _VSM_OP_R=${rest#*/}
}

vsm_1password_ref_vault() {
  _vsm_1password_ref_split "$1" || return 1
  printf '%s\n' "$_VSM_OP_V"
}

# TSV vault item rest (rest: [<section>/]<field>[?attribute=...], as written)
vsm_1password_ref_parse() {
  _vsm_1password_ref_split "$1" || return 1
  printf '%s\t%s\t%s\n' "$_VSM_OP_V" "$_VSM_OP_I" "$_VSM_OP_R"
}

# The reference to a field of an item (default: an API Credential's credential)
vsm_1password_ref() { printf 'op://%s/%s/%s\n' "$1" "$2" "${3:-credential}"; }

# fnox 1.52's 1password provider: type and account (it rejects keys it does not know), and the
# cache lifetimes vsm resolved (empty: none, fnox's default). Usage: <id> [cache_ttl] [max_cache_ttl]
vsm_1password_provider() {
  local id="${1//\\/\\\\}"
  id=${id//\"/\\\"}
  printf 'type = "1password"\naccount = "%s"\n' "$id"
  [[ -z "${2:-}" ]] || printf 'cache_ttl = "%s"\n' "$2"
  [[ -z "${3:-}" ]] || printf 'max_cache_ttl = "%s"\n' "$3"
}

# --- items ---------------------------------------------------------------------------------------

# A vault's items, one JSON array: id, title, category, fields (the labels of the fields that hold
# something), updated. op item list has no fields, so its list goes to op item get - (1Password's
# way to fetch many items in one call), whose items carry their values: they go from op straight
# into yq, which keeps the labels, and no value is in a variable, the output or an argument.
vsm_1password_item_list() {
  _vsm_1password_need || return
  local id="$1" vault="$2" list
  list=$(_vsm_1password_op "$id" item list --vault "$vault" --format json) || return 1
  if [[ "$(yq -p json -o yaml '. // [] | length' <<< "$list")" == 0 ]]; then printf '[]\n'; return 0; fi
  _vsm_1password_op "$id" item get - --format json <<< "$list" | _vsm_1password_array |
    yq -p json -o json -I0 'map({"id": .id, "title": (.title // ""), "category": (.category // ""),
      "fields": ([(.fields // [])[] | select((.value // "") != "")] | map(.label // .id) | map(select(. != null and . != ""))),
      "updated": (.updated_at // "")})'
}

# A JSON string for <text>, quotes included (bash only: the value never reaches a process's argv)
_vsm_1password_json() {
  local s="$1" c out="" i
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}
  # Any other control character, as \u00XX
  for (( i = 0; i < ${#s}; i++ )); do
    c=${s:i:1}
    [[ "$c" != [[:cntrl:]] ]] || printf -v c '\\u%04x' "'$c"
    out+=$c
  done
  printf '"%s"' "$out"
}

# The value on stdin; an API Credential titled <title>, the value in <field> (default credential).
# It goes to op in the item's JSON template, on op's stdin; prints the new item's id.
vsm_1password_item_create() {
  _vsm_1password_need || return
  local id="$1" vault="$2" title="$3" field="${4:-credential}" value out
  IFS= read -r -d '' value || true
  [[ -n "$value" ]] || { echo "1password: no value on stdin" >&2; return 1; }
  out=$(printf '{"title":%s,"category":"API_CREDENTIAL","fields":[{"id":%s,"label":%s,"type":"CONCEALED","value":%s}]}\n' \
      "$(_vsm_1password_json "$title")" "$(_vsm_1password_json "$field")" "$(_vsm_1password_json "$field")" \
      "$(_vsm_1password_json "$value")" |
    _vsm_1password_op "$id" item create --vault "$vault" --format json -) || { value=""; return 1; }
  value=""
  # What op prints back is the item, its value included: only the id is kept
  yq -p json -o yaml -r '.id // ""' <<< "$out"
}

# op item move: a copy in <to>, the original deleted (to Recently Deleted), and a new id, printed.
# The item's title is read first (op item get, piped into yq: the title only), so that when op's
# answer to the move has no id the new one is looked up in <to> by it.
vsm_1password_item_move() {
  _vsm_1password_need || return
  local id="$1" item="$2" from="$3" to="$4" out newid title
  title=$(_vsm_1password_op "$id" item get "$item" --vault "$from" --format json | yq -p json -o yaml -r '.title // ""') || return 1
  [[ -n "$title" ]] || { echo "1password: no item $item in vault $from" >&2; return 1; }
  out=$(_vsm_1password_op "$id" item move "$item" --current-vault "$from" --destination-vault "$to" --format json) || return 1
  newid=$(yq -p json -o yaml -r '.id // ""' <<< "${out:-null}" 2>/dev/null || true)
  if [[ -z "$newid" || "$newid" == "$item" ]]; then
    newid=$(_vsm_1password_op "$id" item get "$title" --vault "$to" --format json | yq -p json -o yaml -r '.id // ""') || return 1
  fi
  printf '%s\n' "$newid"
}
