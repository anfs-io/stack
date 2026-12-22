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
  vsm_file vaults.yml <<EOF
- name: rj-dev
  account: roteoh
  kind: user
  purpose: dev
$(test_vault_keys ACC1ROTEOH rj-dev)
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
references	ok	every reference in ~/.config/fnox/*.toml is to a declared vault
uncommitted	ok	me/anfs: packages/vsm and packages/fnox committed" ]
}

# bats test_tags=vsm:private-by-kind
@test "a working secret in a private vault fails, naming the file, the secret and the vault" {
  mkdir -p "$XDG_CONFIG_HOME/fnox"
  cat > "$XDG_CONFIG_HOME/fnox/nvim.toml" <<EOF
[secrets]
AVANTE_ANTHROPIC_API_KEY = { provider = "$(test_prov roteoh Private)", value = "$(test_ref Private avante)", env = "exec" }
GOOD = { provider = "$(test_prov roteoh rj-dev)", value = "$(test_ref rj-dev good)", env = "exec" }
PLAIN = { value = "not a reference" }
EOF
  run "$VSM" status
  [ "$status" -eq 1 ]
  [ "$(field 'private vault' 2)" = fail ]
  [ "$(field 'private vault' 3)" = "nvim.toml: AVANTE_ANTHROPIC_API_KEY is in Private (move it to your dev or ops vault)" ]
  [ "$(grep -c '^private vault' <<< "$output")" = 1 ]
}

@test "the providers file: missing or stale, status writes it again and says so; ok after" {
  local f="$XDG_STATE_HOME/fnox/imports.d/vsm.toml" want
  want=$(cat "$f")
  rm "$f"
  run "$VSM" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"Wrote ~/.local/state/fnox/imports.d/vsm.toml: fnox's providers were missing"* ]]
  [ "$(field providers 2)" = ok ]
  [ "$(cat "$f")" = "$want" ]
  echo "# mine" >> "$f"
  run "$VSM" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"fnox's providers were stale"* ]]
  [ "$(cat "$f")" = "$want" ]
  # one that cannot be written again (a type with no plugin here) stays stale, and fails
  printf -- '- name: bw\n  type: keepass\n  id: B1\n' >> "$SRC_FILES/accounts.yml"
  run "$VSM" status
  [ "$status" -eq 1 ]
  [ "$(field providers 2)" = fail ]
  [[ "$(field providers 3)" == *"stale, not what accounts.yml and VSM_CACHE_TTL"* ]]
  [ "$(cat "$f")" = "$want" ]
}

# bats test_tags=vsm:stamp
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

# bats test_tags=vsm:ref-undeclared
@test "references: a secret in a vault vaults.yml does not declare is a warning naming file, name and vault" {
  backend_vault ACC1ROTEOH rjayroach "" ""
  mkdir -p "$XDG_CONFIG_HOME/fnox"
  cat > "$XDG_CONFIG_HOME/fnox/git.toml" <<EOF
[secrets]
GH_TOKEN = { provider = "$(test_prov roteoh rjayroach)", value = "$(test_ref rjayroach github token)", env = "exec" }
GOOD = { provider = "$(test_prov roteoh rj-dev)", value = "$(test_ref rj-dev good)", env = "exec" }
AVANTE = { provider = "scope", value = "$(test_ref Private avante)", env = "exec" }
PLAIN = { provider = "plain", value = "plain-SECRET" }
EOF
  run "$VSM" status
  # the private one fails (and is not a references row too); the undeclared one warns
  [ "$status" -eq 1 ]
  [ "$(field references 2)" = warn ]
  [ "$(field references 3)" = "git.toml: GH_TOKEN is in vault rjayroach, which vaults.yml does not declare" ]
  [ "$(grep -c '^references' <<< "$output")" = 1 ]
  [[ "$output" != *plain-SECRET* ]]
  # declared, it is clean
  rm "$XDG_CONFIG_HOME/fnox/git.toml"
  run "$VSM" status
  [ "$status" -eq 0 ]
  [ "$(field references 2)" = ok ]
}

# bats test_tags=vsm:ref-undeclared
@test "status --dir: the project's fnox.toml is checked too (the real fnox); default: the person's files only" {
  fnox_on_path
  mkdir -p "$HOME/proj/sub"
  cat > "$HOME/proj/fnox.toml" <<EOF
[secrets]
PROJ = { provider = "$(test_prov roteoh elsewhere)", value = "$(test_ref elsewhere item)" }
LEAK = { provider = "$(test_prov roteoh Private)", value = "$(test_ref Private item)" }
EOF
  cd "$HOME/proj/sub"
  run "$VSM" status
  [ "$status" -eq 0 ]
  [ "$(field references 2)" = ok ]
  run "$VSM" status --dir .
  [ "$status" -eq 1 ]
  [ "$(field references 3)" = "~/proj/fnox.toml: PROJ is in vault elsewhere, which vaults.yml does not declare" ]
  [ "$(field 'private vault' 3)" = "~/proj/fnox.toml: LEAK is in Private (move it to your dev or ops vault)" ]
}
