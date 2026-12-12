#!/usr/bin/env bash
# vsm's 1Password plugin (stack/op): the 1password type, through the `op` CLI.
#
# Sourced by vsm (~/.local/lib/vsm.d/op/, one link); stack/vsm's README has the contract. What
# opm knows about 1Password that holds here too (this package's AGENTS.md, the invariants):
#   - every op call runs as the human: env -u OP_SERVICE_ACCOUNT_TOKEN, so a token a linked
#     directory resolves never stands in for desktop auth (invariant 6);
#   - every call but `account list` names the account, op --account <account uuid>: two accounts
#     can have vaults of one name, and without it op uses whichever signed in last (vsm's
#     decision 4);
#   - output is --format json, read with jq; nothing secret is an argument (invariant 5): a vault's
#     name and its stamp are the only values passed.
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
  command -v op >/dev/null 2>&1 || { echo "1password: op is not installed (ppm install op)" >&2; return 69; }
  command -v jq >/dev/null 2>&1 || { echo "1password: jq is needed to read op's JSON" >&2; return 69; }
}

vsm_1password_capabilities() { printf 'vault_stamp\n'; }

# The accounts the CLI knows on this device (op account list: no unlock, so remote is unknown)
vsm_1password_accounts() {
  _vsm_1password_need || return
  local json
  json=$(env -u OP_SERVICE_ACCOUNT_TOKEN op account list --format json) || return 1
  jq -r '.[]? | [(.account_uuid // ""), (.url // ""), (.email // ""), "unknown"] | @tsv' <<< "$json"
}

# Whether the account can have service accounts: its plan, from op account get (an unlock).
# Business and Teams can; Individual and Families cannot.
vsm_1password_account_info() {
  _vsm_1password_need || return
  local json type
  json=$(_vsm_1password_op "$1" account get --format json) || return 1
  type=$(jq -r '.type // ""' <<< "$json")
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
  if [[ "$(jq 'length' <<< "$list")" == 0 ]]; then printf '[]\n'; return 0; fi
  # op vault get - prints an array or a stream of objects, by version: one array either way
  _vsm_1password_op "$id" vault get - --format json <<< "$list" | jq -s 'flatten(1)'
}

vsm_1password_vault_list() {
  _vsm_1password_need || return
  local json
  json=$(_vsm_1password_vaults "$1") || return 1
  jq -r '.[] | [.name, (.description // "")] | @tsv' <<< "$json"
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
  jq -r '.[] | select((.type // "" | ascii_upcase) == "PERSONAL" or (.type // "" | ascii_upcase) == "EVERYONE")
    | .name | select(. != "Private" and . != "Personal")' <<< "$json"
}

# op://<vault>/<item>[/<section>]/<field>[?attribute=...]: the vault
vsm_1password_ref_vault() {
  local ref="$1" rest
  [[ "$ref" == op://* ]] || return 1
  rest=${ref#op://}
  rest=${rest%%\?*}
  [[ "$rest" == ?*/?*/?* ]] || return 1
  printf '%s\n' "${rest%%/*}"
}

# fnox 1.52's 1password provider: type and account (it rejects keys it does not know)
vsm_1password_provider() {
  local id="${1//\\/\\\\}"
  id=${id//\"/\\\"}
  printf 'type = "1password"\naccount = "%s"\n' "$id"
}
