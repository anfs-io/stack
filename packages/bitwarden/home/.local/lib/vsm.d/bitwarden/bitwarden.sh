#!/usr/bin/env bash
# vsm's Bitwarden plugin (stack/bitwarden): the bitwarden type, through the `bw` CLI.
#
# Sourced by vsm (~/.local/lib/vsm.d/bitwarden/, one link); stack/vsm's README has the contract,
# anfs-dev's units/vsm/05-bitwarden the decisions:
#   - an account is one of bw's logins on this machine, by its profile (default: bw's own data
#     directory; any other: "<bw's directory> <profile>", fnox's `profile`): bw keeps one login
#     per directory;
#   - a vault is a shared folder: what bw (2026.11) still calls an organization's collection.
#     fnox's bitwarden reference names no vault (`<item>[/<field>]`, the field `password` by
#     default), its provider does (`collection = "<id>"`): so this type says vault_provider, vsm
#     writes one provider per declared vault, and vaults.yml keeps the vault's `collection`;
#   - "My vault" (the items in no organization) is the person's own: private_vaults;
#   - every bw call runs with the session `bitwarden unlock` keeps (or a shell's own BW_SESSION)
#     in bw's environment, never as an argument, and with --nointeraction (bw never asks);
#   - bw's JSON is read with yq; an item's values go from bw straight into yq (item_list, the
#     move's lookup), and a new value reaches bw on its stdin, base64 as bw takes it: never an
#     argument or a variable a trace could print, beyond the one the value arrives in.
# No stamp (a collection shows nothing a person sees for it: vaults.yml alone says what it is).
vsm_plugin bitwarden

# shellcheck source=/dev/null
source "${BASH_SOURCE[0]%/*}/../../bitwarden/session.sh"

_vsm_bitwarden_need() {
  bitwarden_need_bw || return
  command -v yq >/dev/null 2>&1 || { echo "bitwarden: yq is needed to read bw's JSON (core/anfs installs it)" >&2; return 69; }
}

# bw for an account, unlocked: its session in bw's environment. Usage: _vsm_bitwarden_bw <id> <args>
_vsm_bitwarden_bw() {
  local id="$1"
  shift
  if ! bitwarden_session "$id"; then
    case "$BW_S_WHY" in
      other*) echo "bitwarden: account $id is locked (${BW_S_WHY#other (}: bitwarden unlock --profile $id" >&2 ;;
      ended*) echo "bitwarden: account $id's session has ${BW_S_WHY%% *} (${BW_S_WHY#ended (}: bitwarden unlock" >&2 ;;
      *) echo "bitwarden: account $id is locked: bitwarden unlock${id:+$([[ "$id" == default ]] || printf ' --profile %s' "$id")}" >&2 ;;
    esac
    return 1
  fi
  BW_SESSION="$REPLY" bitwarden_bw "$id" --nointeraction "$@"
}

# base64 of stdin on one line (bw's encodedJson)
_vsm_bitwarden_b64() { base64 | tr -d '\n'; }

vsm_bitwarden_capabilities() { printf 'item_move\nvault_provider\n'; }

vsm_bitwarden_vault_keys() { printf 'collection\n'; }

# The logins on this machine, one per profile: bw status (no unlock); the server's host as the url.
# bw failing for one: 1 (vsm says unreachable)
vsm_bitwarden_accounts() {
  _vsm_bitwarden_need || return
  local p json fields
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    json=$(bitwarden_bw "$p" --nointeraction status) || { echo "bitwarden: bw status failed for profile $p" >&2; return 1; }
    fields=$(yq -p json -o yaml -r '[(.status // ""), (.serverUrl // "" | sub("^[a-z]+://"; "") | sub("/.*$"; "")), (.userEmail // "")] | join("\t")' <<< "$json") || continue
    local st url email
    vsm_tsv st url email <<< "$fields"
    [[ "$st" == locked || "$st" == unlocked ]] || continue
    printf '%s\t%s\t%s\ttrue\n' "$p" "${url:-bitwarden.com}" "$email"
  done < <(bitwarden_profiles)
}

# Every account can have a personal API key (Settings, Security, Keys): its remote identity
vsm_bitwarden_account_info() {
  _vsm_bitwarden_need || return
  bitwarden_bw "$1" --nointeraction login --check >/dev/null 2>&1 ||
    { echo "bitwarden: no login for profile $1 (bitwarden login)" >&2; return 1; }
  printf 'true\tAPI key\n'
}

# The account's collections: TSV id organizationId name, into REPLY (one bw call per process)
_vsm_bitwarden_collections() {
  local id="$1" json
  if [[ -n "${_VSM_BW_COLS_OK[$id]:-}" ]]; then REPLY=${_VSM_BW_COLS[$id]}; return 0; fi
  json=$(_vsm_bitwarden_bw "$id" list collections) || return 1
  REPLY=$(yq -p json -o yaml -r '(. // [])[] | [(.id // ""), (.organizationId // ""), (.name // "")] | join("\t")' <<< "$json") || return 1
  _VSM_BW_COLS[$id]=$REPLY _VSM_BW_COLS_OK[$id]=1
}
declare -gA _VSM_BW_COLS=() _VSM_BW_COLS_OK=()

# A vault (a collection's name) of the account, into BW_COL_ID and BW_COL_ORG; 1 (said) when it
# has none, or two of that name. Usage: _vsm_bitwarden_col <id> <name>
_vsm_bitwarden_col() {
  local cid org name n=0
  BW_COL_ID="" BW_COL_ORG=""
  _vsm_bitwarden_collections "$1" || return 1
  while vsm_tsv cid org name; do
    [[ -n "$cid" && "$name" == "$2" ]] || continue
    BW_COL_ID=$cid BW_COL_ORG=$org n=$((n + 1))
  done <<< "$REPLY"
  (( n == 1 )) && return 0
  if (( n == 0 )); then echo "bitwarden: no shared folder (collection) $2 in account $1" >&2
  else echo "bitwarden: account $1 has $n shared folders named $2" >&2; fi
  return 1
}

vsm_bitwarden_vault_list() {
  _vsm_bitwarden_need || return
  local cid org name
  _vsm_bitwarden_collections "$1" || return 1
  while vsm_tsv cid org name; do
    [[ -z "$name" ]] || printf '%s\t\n' "$name"
  done <<< "$REPLY"
}

# A shared folder in the account's one organization, its maker a member who manages it (else
# bw would make it and the maker not see it). The stamp has nowhere to go.
vsm_bitwarden_vault_create() {
  _vsm_bitwarden_need || return
  local id="$1" name="$2" orgs n org me cid org2 nm
  _vsm_bitwarden_collections "$id" || return 1
  while vsm_tsv cid org2 nm; do
    [[ "$nm" != "$name" ]] || { echo "bitwarden: shared folder $name exists already in account $id" >&2; return 73; }
  done <<< "$REPLY"
  orgs=$(_vsm_bitwarden_bw "$id" list organizations | yq -p json -o yaml -r '(. // [])[] | .id') || return 1
  n=$(grep -c . <<< "$orgs" || true)
  if (( n != 1 )); then
    echo "bitwarden: account $id has $n organizations (shared vaults); make shared folder $name in the web vault, then vsm vault add it" >&2
    return 1
  fi
  org=$orgs
  # the maker's membership: bw status's userId among the organization's members
  me=$(bitwarden_bw "$id" --nointeraction status | yq -p json -o yaml -r '.userId // ""') || return 1
  me=$(_vsm_bitwarden_bw "$id" list org-members --organizationid "$org" |
    BW_ME="$me" yq -p json -o yaml -r '[(. // [])[] | select(.userId == strenv(BW_ME))] | map(.id) | .[0] // ""') || me=""
  local json
  if [[ -n "$me" ]]; then
    json=$(BW_N="$name" BW_O="$org" BW_M="$me" yq -n -o json -I0 '{"organizationId": strenv(BW_O), "name": strenv(BW_N), "externalId": null, "groups": [], "users": [{"id": strenv(BW_M), "readOnly": false, "hidePasswords": false, "manage": true}]}')
  else
    json=$(BW_N="$name" BW_O="$org" yq -n -o json -I0 '{"organizationId": strenv(BW_O), "name": strenv(BW_N), "externalId": null, "groups": [], "users": []}')
  fi
  printf '%s' "$json" | _vsm_bitwarden_b64 | _vsm_bitwarden_bw "$id" create org-collection --organizationid "$org" >/dev/null || return 1
  _VSM_BW_COLS_OK[$id]=""
  _vsm_bitwarden_bw "$id" sync >/dev/null 2>&1 || true
}

# What vaults.yml keeps of a vault: its collection's id
vsm_bitwarden_vault_record() {
  _vsm_bitwarden_need || return
  _vsm_bitwarden_col "$1" "$2" || return 1
  printf 'collection\t%s\n' "$BW_COL_ID"
}

# The person's own vault: the items in no organization (Bitwarden's "My vault")
vsm_bitwarden_private_vaults() { printf 'My vault\n'; }

# A reference is fnox's `<item>[/<field>]`; it is this type's only through a vault's provider,
# whose vault vsm gives. Usage: ref_parse <reference> <provider> <vault>
vsm_bitwarden_ref_parse() {
  local ref="$1" vault="${3:-}" item rest=""
  [[ -n "$vault" && -n "$ref" ]] || return 1
  item=${ref%%/*}
  [[ "$ref" != */* ]] || rest=${ref#*/}
  [[ -n "$item" ]] || return 1
  printf '%s\t%s\t%s\n' "$vault" "$item" "$rest"
}

vsm_bitwarden_ref_vault() {
  local parsed
  parsed=$(vsm_bitwarden_ref_parse "$@") || return 1
  printf '%s\n' "${parsed%%$'\t'*}"
}

# The value fnox reads: <item>/<field>, the field password by default (fnox's)
vsm_bitwarden_ref() { printf '%s/%s\n' "$2" "${3:-password}"; }

# fnox 1.52's bitwarden provider: type, profile (not for default: bw's own directory), and for a
# vault its collection; the cache lifetimes vsm resolved. Its session: the config secret
# BW_SESSION (stack/bitwarden's imports.d/bitwarden.toml). An account alone (no vault) has no
# provider here: vsm asks for one per vault (vault_provider).
# Usage: provider <id> <cache_ttl> <max_cache_ttl> <vault> collection=<id>
vsm_bitwarden_provider() {
  local id="$1" ttl="${2:-}" max="${3:-}" vault="${4:-}" kv col=""
  shift 4 2>/dev/null || shift $#
  for kv in "$@"; do [[ "$kv" != collection=* ]] || col=${kv#collection=}; done
  [[ -n "$vault" ]] || { echo "bitwarden: a provider is per vault" >&2; return 1; }
  [[ -n "$col" ]] || { echo "bitwarden: vault $vault has no collection in vaults.yml" >&2; return 1; }
  _q() { local s="${1//\\/\\\\}"; printf '"%s"' "${s//\"/\\\"}"; }
  printf 'type = "bitwarden"\n'
  [[ "$id" == default ]] || printf 'profile = %s\n' "$(_q "$id")"
  printf 'collection = %s\n' "$(_q "$col")"
  [[ -z "$ttl" ]] || printf 'cache_ttl = "%s"\n' "$ttl"
  [[ -z "$max" ]] || printf 'max_cache_ttl = "%s"\n' "$max"
}

# --- items ---------------------------------------------------------------------------------------

# yq: bw's items (on stdin) as vsm's list: id, title, category, the names of the fields that hold
# something (a login's username, password, totp, uri; notes; custom fields), updated
_VSM_BW_ITEMS='[(. // [])[] | {"id": .id, "title": (.name // ""),
  "category": ((.type // 0 | tostring) as $t | {"1": "login", "2": "secure_note", "3": "card", "4": "identity", "5": "ssh_key"} | .[$t] // ""),
  "fields": ([{"n": "username", "v": (.login.username // "")}, {"n": "password", "v": (.login.password // "")},
      {"n": "totp", "v": (.login.totp // "")}, {"n": "uri", "v": ((.login.uris // []) | map(.uri // "") | join(""))},
      {"n": "notes", "v": (.notes // "")}] + [(.fields // [])[] | {"n": (.name // ""), "v": (.value // "" | tostring)}]
    | [.[] | select(.v != "" and .n != "")] | map(.n)),
  "updated": (.revisionDate // "")}]'

vsm_bitwarden_item_list() {
  _vsm_bitwarden_need || return
  local id="$1"
  _vsm_bitwarden_col "$id" "$2" || return 1
  # bw's items carry their values: straight into yq, which keeps the names (mind yq 4.52: no
  # literal after a select, so each field is a name and its value, filtered)
  _vsm_bitwarden_bw "$id" list items --collectionid "$BW_COL_ID" | yq -p json -o json -I0 "$_VSM_BW_ITEMS"
}

# A JSON string for <text>, quotes included (bash only: the value never reaches a process's argv)
_vsm_bitwarden_json() {
  local s="$1" c out="" i
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}
  for (( i = 0; i < ${#s}; i++ )); do
    c=${s:i:1}
    [[ "$c" != [[:cntrl:]] ]] || printf -v c '\\u%04x' "'$c"
    out+=$c
  done
  printf '"%s"' "$out"
}

# The value on stdin; a Login titled <title> in the vault's collection, the value its password, its
# username or its notes, or else a hidden custom field named <field>. Prints the new item's id.
vsm_bitwarden_item_create() {
  _vsm_bitwarden_need || return
  local id="$1" vault="$2" title="$3" field="${4:-password}" value login notes="null" fields="[]" t f
  IFS= read -r -d '' value || true
  [[ -n "$value" ]] || { echo "bitwarden: no value on stdin" >&2; return 1; }
  _vsm_bitwarden_col "$id" "$vault" || { value=""; return 1; }
  t=$(_vsm_bitwarden_json "$title") f=$(_vsm_bitwarden_json "$field")
  login='{"username":null,"password":null,"totp":null,"uris":[]}'
  case "$field" in
    password) login="{\"username\":null,\"password\":$(_vsm_bitwarden_json "$value"),\"totp\":null,\"uris\":[]}" ;;
    username) login="{\"username\":$(_vsm_bitwarden_json "$value"),\"password\":null,\"totp\":null,\"uris\":[]}" ;;
    notes) notes=$(_vsm_bitwarden_json "$value") ;;
    *) fields="[{\"name\":$f,\"value\":$(_vsm_bitwarden_json "$value"),\"type\":1}]" ;;
  esac
  value=""
  printf '{"organizationId":"%s","collectionIds":["%s"],"folderId":null,"type":1,"name":%s,"notes":%s,"favorite":false,"fields":%s,"login":%s,"reprompt":0}' \
      "$BW_COL_ORG" "$BW_COL_ID" "$t" "$notes" "$fields" "$login" |
    _vsm_bitwarden_b64 | _vsm_bitwarden_bw "$id" create item | yq -p json -o yaml -r '.id // ""'
}

# Within one organization: the item's collections, <from>'s swapped for <to>'s (bw edit
# item-collections); its id stays. Across organizations bw cannot move an item (only into one).
vsm_bitwarden_item_move() {
  _vsm_bitwarden_need || return
  local id="$1" item="$2" fcol forg tcol torg cols
  _vsm_bitwarden_col "$id" "$3" || return 1
  fcol=$BW_COL_ID forg=$BW_COL_ORG
  _vsm_bitwarden_col "$id" "$4" || return 1
  tcol=$BW_COL_ID torg=$BW_COL_ORG
  [[ "$forg" == "$torg" ]] || { echo "bitwarden: shared folders $3 and $4 are in two organizations: bw cannot move an item between them" >&2; return 1; }
  # the item's collections, read from bw straight into yq (the item carries its values)
  cols=$(_vsm_bitwarden_bw "$id" get item "$item" |
    BW_F="$fcol" BW_T="$tcol" yq -p json -o json -I0 '[((.collectionIds // [])[] | select(. != strenv(BW_F))), strenv(BW_T)] | unique') || return 1
  printf '%s' "$cols" | _vsm_bitwarden_b64 | _vsm_bitwarden_bw "$id" edit item-collections "$item" >/dev/null || return 1
  printf '%s\n' "$item"
}
