#!/usr/bin/env bash
# The fake backend: vsm's test plugin (type fake), backed by files in the test's temp HOME
# ($VSM_TEST_BACKEND), so every command runs with no backend. The same files back stack/op's
# stubbed `op`, so vsm's suites run unchanged against the 1password plugin (tests/helper.bash):
#   accounts.tsv      id url email plan          the accounts the backend sees (read with vsm_tsv, vsm's)
#   vaults/<id>.tsv   name description kind      an account's vaults (kind: private, shared or empty)
#   down-accounts, down-vaults, down-info        present: listing them, or reading one, fails
vsm_plugin fake

_fake_b() { REPLY=${VSM_TEST_BACKEND:?VSM_TEST_BACKEND is the fake backend}; }

vsm_fake_capabilities() { printf 'vault_stamp\n'; }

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

vsm_fake_provider() { printf 'type = "plain"\n'; }
