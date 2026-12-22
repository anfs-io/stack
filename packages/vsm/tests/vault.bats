#!/usr/bin/env bats
# account ls, vault ls, vault add, vault create and stamp, against the plugin under test.
# Run: bats packages/vsm/tests </dev/null

load helper

setup() {
  vsm_setup
  two_accounts
  std_accounts
  providers_current
}

@test "account ls: the columns, and --json's keys" {
  run "$VSM" account ls
  [ "$status" -eq 0 ]
  [ "$output" = "roteoh	signed in	$PT	roteoh.1password.com	true	true
personal	signed in	$PT	my.1password.com	false	false" ]
  run env -u ANFS_TABLE "$VSM" account ls --json
  [ "$status" -eq 0 ]
  [ "$(yq -p json -r '.[0] | keys | join(",")' <<< "$output")" = "account,status,type,url,remote,default,id" ]
  [ "$(yq -p json -r '.[1].id' <<< "$output")" = ACC2PERSONAL ]
}

@test "account ls: not signed in, unreachable" {
  # the backend no longer sees personal
  sed -i.bak '/ACC2PERSONAL/d' "$VSM_TEST_BACKEND/accounts.tsv"
  run "$VSM" account ls
  [ "$(field personal 2)" = "not signed in" ]
  backend_down accounts
  run "$VSM" account ls
  [ "$status" -eq 0 ]
  [ "$(field roteoh 2)" = unreachable ]
}

# bats test_tags=vsm:stamp
@test "vault ls: ok, missing, unstamped, unreachable; the columns and --json's keys" {
  backend_vault ACC1ROTEOH rj-dev "anfs: user, dev"
  backend_vault ACC1ROTEOH rj-ops "made by hand"
  vsm_file vaults.yml <<'EOF'
- name: rj-dev
  account: roteoh
  kind: user
  purpose: dev
- name: rj-ops
  account: roteoh
  kind: user
  purpose: ops
- name: rj-new
  account: roteoh
  kind: user
  purpose: dev
EOF
  run "$VSM" vault ls
  [ "$status" -eq 0 ]
  [ "$output" = "rj-dev	ok	roteoh	$PT	user	dev
rj-ops	unstamped	roteoh	$PT	user	ops
rj-new	missing	roteoh	$PT	user	dev" ]
  run env -u ANFS_TABLE "$VSM" vault ls --json --vault=rj-ops
  [ "$(yq -p json -r '.[0] | keys | join(",")' <<< "$output")" = "vault,status,account,type,kind,purpose,description" ]
  [ "$(yq -p json -r '.[0].description' <<< "$output")" = "made by hand" ]
  backend_down vaults
  run "$VSM" vault ls
  [ "$(field rj-dev 2)" = unreachable ]
}

# bats test_tags=vsm:stamp
@test "vault add: the entry in the source's vaults.yml (comments kept), the vault made with its stamp" {
  run "$VSM" vault add rj-dev --purpose dev -y
  [ "$status" -eq 0 ]
  [[ "$output" == *"ADD     ~/.local/share/anfs/sources/me/anfs/packages/vsm/home/.config/vsm/vaults.yml: rj-dev (account roteoh, user, dev)"* ]]
  [[ "$output" == *"CREATE  vault rj-dev in roteoh ($PT), stamped 'anfs: user, dev'"* ]]
  [[ "$output" == *"Commit it: git -C ~/.local/share/anfs/sources/me/anfs add packages/vsm"* ]]
  [ "$(backend_desc ACC1ROTEOH rj-dev)" = "anfs: user, dev" ]
  grep -q '^# my vaults' "$SRC_FILES/vaults.yml"
  [ "$(yq -r '.[] | [.name, .account, .kind, .purpose] | join(" ")' "$SRC_FILES/vaults.yml")" = "rj-dev roteoh user dev" ]
  run "$VSM" vault add rj-ops --purpose ops -y
  [ "$(backend_desc ACC1ROTEOH rj-ops)" = "anfs: user, ops" ]
  run "$VSM" vault ls
  [ "$(field rj-dev 2)" = ok ]
  [ "$(field rj-ops 2)" = ok ]
  # declared twice: 73
  run "$VSM" vault add rj-dev --purpose dev -y
  [ "$status" -eq 73 ]
}

@test "vault add: -n changes nothing; without a terminal it needs -y (77)" {
  run "$VSM" vault add rj-dev --purpose dev -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"-n: nothing changed"* ]]
  [ "$(yq -r 'length' "$SRC_FILES/vaults.yml")" = 0 ]
  not backend_desc ACC1ROTEOH rj-dev
  run "$VSM" vault add rj-dev --purpose dev
  [ "$status" -eq 77 ]
  [ "$(yq -r 'length' "$SRC_FILES/vaults.yml")" = 0 ]
}

# bats test_tags=vsm:stamp
@test "vault add: the rule, an account that cannot have remote identities, and -f" {
  run "$VSM" vault add p-dev --purpose dev --account personal -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"account personal cannot have remote identities"* && "$output" == *"-f"* ]]
  [ "$(yq -r 'length' "$SRC_FILES/vaults.yml")" = 0 ]
  run "$VSM" vault add p-dev --purpose dev --account personal -y -f
  [ "$status" -eq 0 ]
  [ "$(yq -r '.[0].account' "$SRC_FILES/vaults.yml")" = personal ]
  [ "$(backend_desc ACC2PERSONAL p-dev)" = "anfs: user, dev" ]
}

@test "vault add: the account is --account, else VSM_ACCOUNT, else the default" {
  yq -i '.[1].remote = true' "$SRC_FILES/accounts.yml"
  VSM_ACCOUNT=personal run "$VSM" vault add a --purpose dev -y
  [ "$status" -eq 0 ]
  [ "$(yq -r '.[0].account' "$SRC_FILES/vaults.yml")" = personal ]
  run "$VSM" vault add b --purpose dev -y
  [ "$(yq -r '.[1].account' "$SRC_FILES/vaults.yml")" = roteoh ]
  run "$VSM" vault add c --purpose dev -y --account nosuch
  [ "$status" -eq 1 ]
  [[ "$output" == *"no account nosuch"* ]]
  # no default among several: --account is needed
  yq -i 'del(.[0].default)' "$SRC_FILES/accounts.yml"
  run "$VSM" vault add d --purpose dev -y
  [ "$status" -eq 64 ]
  [[ "$output" == *"which account?"* ]]
}

# bats test_tags=vsm:stamp
@test "vault add: a vault already in the backend is stamped, not made again" {
  backend_vault ACC1ROTEOH rj-dev "made by hand"
  run "$VSM" vault add rj-dev --purpose dev -y
  [ "$status" -eq 0 ]
  [[ "$output" == *"STAMP   vault rj-dev, there already: 'anfs: user, dev'"* ]]
  [[ "$output" != *"CREATE  vault"* ]]
  [ "$(backend_desc ACC1ROTEOH rj-dev)" = "anfs: user, dev" ]
}

# bats test_tags=vsm:stamp
@test "vault create: a declared vault that is missing; 73 when it is there; 1 when undeclared" {
  vsm_file vaults.yml <<'EOF'
# mine
- name: rj-ops
  account: roteoh
  kind: user
  purpose: ops
EOF
  run "$VSM" vault create rj-ops -n
  [ "$status" -eq 0 ]
  not backend_desc ACC1ROTEOH rj-ops
  run "$VSM" vault create rj-ops -y
  [ "$status" -eq 0 ]
  [ "$(backend_desc ACC1ROTEOH rj-ops)" = "anfs: user, ops" ]
  run "$VSM" vault create rj-ops -y
  [ "$status" -eq 73 ]
  [[ "$output" == *"already exists, stamped"* ]]
  run "$VSM" vault create nosuch -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"vsm vault add nosuch"* ]]
}

# bats test_tags=vsm:stamp
@test "stamp: one vault, or --all; a missing one is refused" {
  backend_vault ACC1ROTEOH rj-dev ""
  backend_vault ACC1ROTEOH rj-ops "old"
  vsm_file vaults.yml <<'EOF'
- name: rj-dev
  account: roteoh
  kind: user
  purpose: dev
- name: rj-ops
  account: roteoh
  kind: user
  purpose: ops
- name: rj-gone
  account: roteoh
  kind: user
  purpose: ops
EOF
  run "$VSM" stamp rj-gone -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"vsm vault create rj-gone"* ]]
  run "$VSM" stamp rj-dev -y
  [ "$status" -eq 0 ]
  [ "$(backend_desc ACC1ROTEOH rj-dev)" = "anfs: user, dev" ]
  [ "$(backend_desc ACC1ROTEOH rj-ops)" = old ]
  run "$VSM" stamp --all -n
  [[ "$output" == *"STAMP   vault rj-ops (roteoh): 'anfs: user, ops'"* ]]
  [ "$(backend_desc ACC1ROTEOH rj-ops)" = old ]
  run "$VSM" stamp --all -y
  [ "$(backend_desc ACC1ROTEOH rj-ops)" = "anfs: user, ops" ]
  run "$VSM" stamp --all -y
  [[ "$output" == *"Every vault is stamped."* ]]
  run "$VSM" stamp rj-dev
  [[ "$output" == *"stamped already"* ]]
}
