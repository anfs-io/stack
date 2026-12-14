#!/usr/bin/env bash
# The fake backend: vsm's test plugin (type fake), backed by files in the test's temp HOME
# ($VSM_TEST_BACKEND), so every command runs with no backend. The same files back stack/1password's
# stubbed `op`, so vsm's suites run unchanged against the 1password plugin (tests/helper.bash):
#   accounts.tsv      id url email plan          the accounts the backend sees (read with vsm_tsv, vsm's)
#   vaults/<id>.tsv   name description kind      an account's vaults (kind: private, shared or empty)
#   items/<id>/<vault>.tsv   id title category updated, then label value per field: a vault's items
#   next-id           the last item id given (ITEM<n>)
#   down-accounts, down-vaults, down-info, down-items   present: listing them, or reading one, fails
#   argv.log          every item operation's arguments, one call a line (tests: no value in them)
vsm_plugin fake

_fake_b() { REPLY=${VSM_TEST_BACKEND:?VSM_TEST_BACKEND is the fake backend}; }

vsm_fake_capabilities() { printf 'vault_stamp\nitem_move\n'; }

vsm_fake_accounts() {
  _fake_b
  [[ ! -e "$REPLY/down-accounts" ]] || { echo "fake: the backend is down" >&2; return 1; }
  [[ -f "$REPLY/accounts.tsv" ]] || return 0
  local id url email plan
  while vsm_tsv id url email plan; do
    printf '%s\t%s\t%s\tunknown\n' "$id" "$url" "$email"
  done < "$REPLY/accounts.tsv"
}

vsm_fake_account_info() {
  _fake_b
  [[ ! -e "$REPLY/down-info" ]] || { echo "fake: the backend is down" >&2; return 1; }
  local id url email plan
  while vsm_tsv id url email plan; do
    [[ "$id" == "$1" ]] || continue
    case "$plan" in
      business|teams) printf 'true\t%s\n' "$plan" ;;
      *) printf 'false\t%s\n' "$plan" ;;
    esac
    return 0
  done < "$REPLY/accounts.tsv"
  echo "fake: no account $1" >&2
  return 1
}

vsm_fake_vault_list() {
  _fake_b
  [[ ! -e "$REPLY/down-vaults" ]] || { echo "fake: the backend is down" >&2; return 1; }
  local name desc kind
  [[ -f "$REPLY/vaults/$1.tsv" ]] || return 0
  while vsm_tsv name desc kind; do
    printf '%s\t%s\n' "$name" "$desc"
  done < "$REPLY/vaults/$1.tsv"
}

vsm_fake_vault_create() {
  _fake_b
  local f="$REPLY/vaults/$1.tsv" name desc kind
  if [[ -f "$f" ]]; then
    while vsm_tsv name desc kind; do
      [[ "$name" != "$2" ]] || { echo "fake: vault $2 exists" >&2; return 73; }
    done < "$f"
  fi
  mkdir -p "${f%/*}"
  printf '%s\t%s\t\n' "$2" "$3" >> "$f"
}

vsm_fake_vault_stamp() {
  _fake_b
  local f="$REPLY/vaults/$1.tsv" name desc kind out="" found=false
  while vsm_tsv name desc kind; do
    if [[ "$name" == "$2" ]]; then desc=$3; found=true; fi
    out+="$name"$'\t'"$desc"$'\t'"$kind"$'\n'
  done < "$f"
  $found || { echo "fake: no vault $2" >&2; return 1; }
  printf '%s' "$out" > "$f"
}

vsm_fake_private_vaults() {
  _fake_b
  local name desc kind
  [[ -f "$REPLY/vaults/$1.tsv" ]] || return 0
  while vsm_tsv name desc kind; do
    [[ "$kind" != private ]] || printf '%s\n' "$name"
  done < "$REPLY/vaults/$1.tsv"
}

# fake://<vault>/<item>[/<field>]
vsm_fake_ref_vault() {
  [[ "$1" == fake://?*/* ]] || return 1
  local rest=${1#fake://}
  printf '%s\n' "${rest%%/*}"
}

# fake://<vault>/<item>[/<rest>]: TSV vault item rest
vsm_fake_ref_parse() {
  [[ "$1" == fake://?*/?* ]] || return 1
  local rest=${1#fake://} vault item
  vault=${rest%%/*} rest=${rest#*/}
  item=${rest%%/*}
  if [[ "$rest" == */* ]]; then rest=${rest#*/}; else rest=""; fi
  printf '%s\t%s\t%s\n' "$vault" "$item" "$rest"
}

vsm_fake_ref() { printf 'fake://%s/%s/%s\n' "$1" "$2" "${3:-credential}"; }

vsm_fake_provider() {
  printf 'type = "plain"\n'
  [[ -z "${2:-}" ]] || printf 'cache_ttl = "%s"\n' "$2"
  [[ -z "${3:-}" ]] || printf 'max_cache_ttl = "%s"\n' "$3"
}

# --- items ---

_fake_log() { printf 'fake %s\n' "$*" >> "$VSM_TEST_BACKEND/argv.log"; }

_fake_json() {
  local s="$1"
  s=${s//\\/\\\\} s=${s//\"/\\\"} s=${s//$'\t'/\\t} s=${s//$'\n'/\\n}
  printf '"%s"' "$s"
}

# The next item id, ITEM<n>, into REPLY
_fake_next_id() {
  local n=0
  [[ ! -f "$VSM_TEST_BACKEND/next-id" ]] || n=$(< "$VSM_TEST_BACKEND/next-id")
  n=$((n + 1))
  printf '%s\n' "$n" > "$VSM_TEST_BACKEND/next-id"
  REPLY="ITEM$n"
}

_fake_has_vault() {
  local name desc kind
  [[ -f "$VSM_TEST_BACKEND/vaults/$1.tsv" ]] || return 1
  while vsm_tsv name desc kind; do [[ "$name" != "$2" ]] || return 0; done < "$VSM_TEST_BACKEND/vaults/$1.tsv"
  return 1
}

# A JSON array: id, title, category, updated, fields (the labels of the fields with a value)
vsm_fake_item_list() {
  _fake_log item_list "$@"
  _fake_b
  [[ ! -e "$REPLY/down-items" ]] || { echo "fake: the backend is down" >&2; return 1; }
  _fake_has_vault "$1" "$2" || { echo "fake: no vault $2" >&2; return 1; }
  local f="$REPLY/items/$1/$2.tsv" line sep="" fsep i
  local -a c
  printf '['
  if [[ -f "$f" ]]; then
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      line=${line//$'\t'/$'\x1f'}
      IFS=$'\x1f' read -ra c <<< "$line"
      printf '%s{"id":%s,"title":%s,"category":%s,"updated":%s,"fields":[' "$sep" \
        "$(_fake_json "${c[0]}")" "$(_fake_json "${c[1]}")" "$(_fake_json "${c[2]}")" "$(_fake_json "${c[3]}")"
      fsep=""
      for (( i = 4; i < ${#c[@]}; i += 2 )); do
        [[ -n "${c[i+1]:-}" ]] || continue
        printf '%s%s' "$fsep" "$(_fake_json "${c[i]}")"
        fsep=,
      done
      printf ']}'
      sep=,
    done < "$f"
  fi
  printf ']\n'
}

# The value on stdin; prints the new item's id
vsm_fake_item_create() {
  _fake_log item_create "$@"
  local acct="$1" vault="$2" title="$3" field="${4:-credential}" value
  IFS= read -r -d '' value || true
  [[ -n "$value" ]] || { echo "fake: no value on stdin" >&2; return 1; }
  _fake_has_vault "$acct" "$vault" || { echo "fake: no vault $vault" >&2; return 1; }
  _fake_next_id
  mkdir -p "$VSM_TEST_BACKEND/items/$acct"
  printf '%s\t%s\tAPI_CREDENTIAL\t2026-12-12T00:00:00Z\t%s\t%s\n' "$REPLY" "$title" "$field" "$value" \
    >> "$VSM_TEST_BACKEND/items/$acct/$vault.tsv"
  printf '%s\n' "$REPLY"
}

# Moves it with a new id (as 1Password does); prints the new id
vsm_fake_item_move() {
  _fake_log item_move "$@"
  local acct="$1" id="$2" from="$3" to="$4" f line found="" rest=""
  f="$VSM_TEST_BACKEND/items/$acct/$from.tsv"
  _fake_has_vault "$acct" "$to" || { echo "fake: no vault $to" >&2; return 1; }
  [[ -f "$f" ]] || { echo "fake: no item $id in $from" >&2; return 1; }
  while IFS= read -r line; do
    if [[ "${line%%$'\t'*}" == "$id" ]]; then found=$line; else rest+="$line"$'\n'; fi
  done < "$f"
  [[ -n "$found" ]] || { echo "fake: no item $id in $from" >&2; return 1; }
  _fake_next_id
  printf '%s' "$rest" > "$f"
  printf '%s\t%s\n' "$REPLY" "${found#*$'\t'}" >> "$VSM_TEST_BACKEND/items/$acct/$to.tsv"
  printf '%s\n' "$REPLY"
}
