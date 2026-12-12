#!/usr/bin/env bats
# vsm status: each check's ok, warn and fail, and the exit code.
# Run: bats packages/vsm/tests </dev/null

load helper

setup() {
  vsm_setup
  two_accounts
  std_accounts
  backend_vault ACC1ROTEOH Private "" private
  backend_vault ACC1ROTEOH rj-dev "anfs: user, dev"
  vsm_file vaults.yml <<'EOF'
- name: rj-dev
  account: roteoh
  kind: user
  purpose: dev
EOF
  # the providers as init writes them, and everything committed
  run "$VSM" init
  src_commit
}

@test "all well: every row ok, exit 0" {
  run "$VSM" status
  [ "$status" -eq 0 ]
  [ "$output" = "account roteoh	ok	signed in (roteoh.1password.com)
account personal	ok	signed in (my.1password.com)
vault rj-dev	ok	in roteoh
providers	ok	~/.local/state/fnox/imports.d/vsm.toml
private vault	ok	no secret in ~/.config/fnox/*.toml is in a private vault
uncommitted	ok	me: packages/vsm and packages/fnox committed" ]
}

@test "a working secret in a private vault fails, naming the file, the secret and the vault" {
  mkdir -p "$XDG_CONFIG_HOME/fnox"
  cat > "$XDG_CONFIG_HOME/fnox/nvim.toml" <<EOF
[providers.onepass]
type = "1password"

[secrets]
AVANTE_ANTHROPIC_API_KEY = { provider = "onepass", value = "$(test_ref Private avante)", env = "exec" }
GOOD = { provider = "roteoh", value = "$(test_ref rj-dev good)", env = "exec" }
PLAIN = { value = "not a reference" }
EOF
  run "$VSM" status
  [ "$status" -eq 1 ]
  [ "$(field 'private vault' 2)" = fail ]
  [ "$(field 'private vault' 3)" = "nvim.toml: AVANTE_ANTHROPIC_API_KEY is in Private (move it to your dev or ops vault)" ]
  [ "$(grep -c '^private vault' <<< "$output")" = 1 ]
}

@test "the providers file: missing or stale fails; init writes it again" {
  rm "$XDG_STATE_HOME/fnox/imports.d/vsm.toml"
  run "$VSM" status
  [ "$status" -eq 1 ]
  [[ "$(field providers 3)" == *"missing: vsm init writes it"* ]]
  run "$VSM" init
  echo "# mine" >> "$XDG_STATE_HOME/fnox/imports.d/vsm.toml"
  run "$VSM" status
  [ "$(field providers 2)" = fail ]
  [[ "$(field providers 3)" == *"not what accounts.yml gives"* ]]
  run "$VSM" init
  run "$VSM" status
  [ "$status" -eq 0 ]
}

@test "accounts not signed in, a vault missing, unstamped or of an unknown account" {
  sed -i.bak '/ACC2PERSONAL/d' "$VSM_TEST_BACKEND/accounts.tsv"
  cat >> "$SRC_FILES/vaults.yml" <<'EOF'
- name: rj-ops
  account: roteoh
  kind: user
  purpose: ops
- name: other
  account: nosuch
  kind: user
  purpose: ops
EOF
  run "$VSM" status
  [ "$status" -eq 1 ]
  [ "$(field 'account personal' 2)" = fail ]
  [[ "$(field 'account personal' 3)" == "not signed in"* ]]
  [ "$(field 'vault rj-ops' 2)" = fail ]
  [[ "$(field 'vault rj-ops' 3)" == *"vsm vault create rj-ops"* ]]
  [ "$(field 'vault other' 2)" = fail ]
  [[ "$(field 'vault other' 3)" == *"account nosuch is not in accounts.yml"* ]]
  # unstamped is a warning only
  sed -i.bak '/rj-ops\|other\|nosuch/d' "$SRC_FILES/vaults.yml"
  yq -i 'del(.[] | select(.name == "rj-ops" or .name == "other"))' "$SRC_FILES/vaults.yml"
  printf 'ACC2PERSONAL\tmy.1password.com\tme@personal.example\tindividual\n' >> "$VSM_TEST_BACKEND/accounts.tsv"
  : > "$VSM_TEST_BACKEND/vaults/ACC1ROTEOH.tsv"
  backend_vault ACC1ROTEOH rj-dev "by hand"
  run "$VSM" status
  [ "$(field 'vault rj-dev' 2)" = warn ]
  [[ "$(field 'vault rj-dev' 3)" == *"vsm stamp rj-dev"* ]]
}

@test "declarations not committed are a warning naming the files" {
  run "$VSM" vault add rj-ops --purpose ops -y
  run "$VSM" status
  [ "$status" -eq 0 ]
  [ "$(field uncommitted 2)" = warn ]
  [[ "$(field uncommitted 3)" == *"packages/vsm/home/.config/vsm/vaults.yml"* ]]
  mkdir -p "$SRC/packages/fnox"
  echo x > "$SRC/packages/fnox/new.toml"
  run "$VSM" status
  [[ "$(field uncommitted 3)" == *"packages/fnox/"* ]]
}
