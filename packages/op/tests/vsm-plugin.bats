#!/usr/bin/env bats
# vsm's 1Password plugin (~/.local/lib/vsm.d/op/1password.sh), against a stubbed `op`
# (vsm-plugin.bash) serving canned op 2.39 JSON from files in a temp HOME. No 1Password account,
# no network: the real op is never on PATH (stack/vsm's tests/helper.bash builds it).
# Run: bats packages/op/tests/vsm-plugin.bats </dev/null

load ../../vsm/tests/helper

setup() {
  VSM_TEST_PLUGIN="$BATS_TEST_DIRNAME/vsm-plugin.bash"
  # the anfs libraries, as the person's HOME has them, before vsm_setup moves HOME
  REAL_LIB=$(cd "${ANFS_TEST_LIB:-$HOME/.local/lib/anfs}" 2>/dev/null && pwd -P) || skip "no anfs libraries"
  # and the PATH the nested run of vsm's suites starts from (its helper builds its own from it)
  OUTER_PATH=$PATH
  vsm_setup
  PLUGIN="$OP_PKG/home/.local/lib/vsm.d/op/1password.sh"
  two_accounts
}

# Run one of the plugin's functions, as vsm would: sourced, under bash 5 with set -euo pipefail
plug() {
  run "$BASH5" -c 'set -euo pipefail; vsm_plugin() { :; }; source "$1"; shift; "$@"' _ "$PLUGIN" "$@"
}

BASH5=/bin/bash
for _b in "${HOMEBREW_PREFIX:-/opt/homebrew}/bin/bash" /opt/homebrew/bin/bash /usr/local/bin/bash; do
  [[ -x "$_b" ]] && { BASH5=$_b; break; }
done

@test "vsm's own suites pass unchanged with the 1password plugin in place of the fake one" {
  local bats
  bats=$(PATH="$OUTER_PATH" command -v bats) || skip "no bats"
  run env VSM_TEST_PLUGIN="$VSM_TEST_PLUGIN" ANFS_TEST_LIB="$REAL_LIB" PATH="$OUTER_PATH" \
    "$bats" "$STACK/packages/vsm/tests" </dev/null
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" | grep -v '^ok'; return 1; }
  [[ "$output" == 1..* ]]
  # every test ran: none skipped (the libraries, the plugin and the stub were all found)
  not grep -q '# skip' <<< "$output"
}

@test "every op call names the account, and runs without OP_SERVICE_ACCOUNT_TOKEN" {
  export OP_SERVICE_ACCOUNT_TOKEN=ops_SECRET_FORWARDED
  run "$VSM" init -y --add roteoh,personal=ACC2PERSONAL --default roteoh
  [ "$status" -eq 0 ]
  vsm_link_files
  backend_vault ACC1ROTEOH by-hand "old"
  run "$VSM" vault add rj-dev --purpose dev -y
  [ "$status" -eq 0 ]
  run "$VSM" vault add by-hand --purpose ops -y
  [ "$status" -eq 0 ]
  run "$VSM" vault ls
  run "$VSM" status
  # every call but account list has --account <a known id>
  local line n=0
  while IFS= read -r line; do
    case $line in
      token=*) [ "$line" = "token=" ] || { echo "the token reached: $line"; return 1; } ;;
      "op account list --format json") ;;
      *) [[ "$line" =~ ^op\ --account\ (ACC1ROTEOH|ACC2PERSONAL)\  ]] || { echo "no --account: $line"; return 1; }
         n=$((n + 1)) ;;
    esac
  done < "$OPLOG"
  (( n > 5 ))
  # nothing secret in argv: the token never, and only names and stamps besides
  not grep -q SECRET "$OPLOG"
  grep -qx 'op --account ACC1ROTEOH vault create rj-dev --description anfs: user, dev --format json' "$OPLOG"
  grep -qx 'op --account ACC1ROTEOH vault edit by-hand --description anfs: user, ops' "$OPLOG"
}

@test "accounts: op account list's account_uuid, url and email; remote unknown" {
  plug vsm_1password_accounts
  [ "$status" -eq 0 ]
  [ "$output" = "ACC1ROTEOH	roteoh.1password.com	me@roteoh.example	unknown
ACC2PERSONAL	my.1password.com	me@personal.example	unknown" ]
}

@test "account_info: every 1Password plan can have remote identities (Business, Teams, Individual, Families)" {
  backend_account ACC3TEAM team.1password.com t@x.example teams
  backend_account ACC4FAM fam.1password.com f@x.example families
  plug vsm_1password_account_info ACC1ROTEOH
  [ "$output" = "true	BUSINESS" ]
  plug vsm_1password_account_info ACC3TEAM
  [ "$output" = "true	TEAM" ]
  plug vsm_1password_account_info ACC2PERSONAL
  [ "$output" = "true	INDIVIDUAL" ]
  plug vsm_1password_account_info ACC4FAM
  [ "$output" = "true	FAMILY" ]
  plug vsm_1password_account_info NOSUCH
  [ "$status" -ne 0 ]
}

@test "vault_list: each vault's name and description, through op vault get -" {
  backend_vault ACC1ROTEOH Private "" private
  backend_vault ACC1ROTEOH "rj dev" "anfs: user, dev"
  plug vsm_1password_vault_list ACC1ROTEOH
  [ "$status" -eq 0 ]
  [ "$output" = $'Private\t\nrj dev\tanfs: user, dev' ]
  grep -qx 'op --account ACC1ROTEOH vault get - --format json' "$OPLOG"
  # an account with no vault
  plug vsm_1password_vault_list ACC2PERSONAL
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "vault_create stamps the description; an existing name is 73, saying so" {
  plug vsm_1password_vault_create ACC1ROTEOH rj-ops "anfs: user, ops"
  [ "$status" -eq 0 ]
  [ "$(backend_desc ACC1ROTEOH rj-ops)" = "anfs: user, ops" ]
  plug vsm_1password_vault_create ACC1ROTEOH rj-ops "anfs: user, ops"
  [ "$status" -eq 73 ]
  [[ "$output" == *"vault rj-ops exists already"* ]]
  [ "$(grep -c 'vault create' "$OPLOG")" = 1 ]
}

@test "vault_stamp edits the description" {
  backend_vault ACC1ROTEOH rj-dev "mine"
  plug vsm_1password_vault_stamp ACC1ROTEOH rj-dev "anfs: user, dev"
  [ "$status" -eq 0 ]
  [ "$(backend_desc ACC1ROTEOH rj-dev)" = "anfs: user, dev" ]
  grep -qx 'op --account ACC1ROTEOH vault edit rj-dev --description anfs: user, dev' "$OPLOG"
}

@test "private_vaults: Private and Personal by name, and what op marks PERSONAL or EVERYONE" {
  backend_vault ACC1ROTEOH Private "" private
  backend_vault ACC1ROTEOH "Mine Only" "" private
  backend_vault ACC1ROTEOH Shared "" shared
  backend_vault ACC1ROTEOH rj-dev "anfs: user, dev"
  plug vsm_1password_private_vaults ACC1ROTEOH
  [ "$status" -eq 0 ]
  [ "$output" = "Private
Personal
Mine Only
Shared" ]
  # op cannot answer: the two names
  backend_down vaults
  plug vsm_1password_private_vaults ACC1ROTEOH
  [ "$output" = "Private
Personal" ]
}

@test "ref_vault: with and without a section, a vault with spaces, an attribute; other shapes refused" {
  plug vsm_1password_ref_vault "op://Private/avante/credential"
  [ "$output" = Private ]
  plug vsm_1password_ref_vault "op://rj-dev/github/section one/token"
  [ "$output" = rj-dev ]
  plug vsm_1password_ref_vault "op://My Vault/item/field?attribute=otp"
  [ "$output" = "My Vault" ]
  for ref in "fake://V/i/f" "op://V" "op://V/i" "op:///i/f" "plain"; do
    plug vsm_1password_ref_vault "$ref"
    [ "$status" -ne 0 ] || { echo "took $ref"; return 1; }
  done
}

@test "provider: fnox's 1password provider for the account" {
  plug vsm_1password_provider ACC1ROTEOH
  [ "$output" = 'type = "1password"
account = "ACC1ROTEOH"' ]
}
