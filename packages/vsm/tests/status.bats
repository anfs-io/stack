#!/usr/bin/env bats
# vsm status (the accounts and vaults now) and the validate group's (validate secret: what is
# written; validate installed: fnox's providers, the private vaults): each row's ok, warn and fail,
# and the exit code.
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
  P="~/.local/state/fnox/imports.d/vsm.toml"
}

@test "all well: every row ok, exit 0; status is the accounts and vaults only" {
  run "$VSM" status
  [ "$status" -eq 0 ]
  [ "$output" = "account roteoh	ok	signed in (roteoh.1password.com)
account personal	ok	signed in (my.1password.com)
vault rj-dev	ok	in roteoh" ]
  run "$VSM" validate
  [ "$status" -eq 0 ]
  [ "$output" = "me/anfs	committed	ok	packages/vsm and packages/fnox committed" ]
  run "$VSM" validate installed
  [ "$status" -eq 0 ]
  [ "$output" = "$P	providers	ok	fnox's providers: what accounts.yml and the cache settings give
~/.config/fnox/*.toml	vault.private	ok	no secret in a private vault" ]
  # the old rows are gone from status, and its --dir
  run "$VSM" status --dir .
  [ "$status" -eq 64 ]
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
  run "$VSM" validate installed
  [ "$status" -eq 1 ]
  [ "$(vfield AVANTE_ANTHROPIC_API_KEY vault.private 3)" = fail ]
  [ "$(vfield AVANTE_ANTHROPIC_API_KEY vault.private 4)" = "nvim.toml: in Private (move it to your dev or ops vault)" ]
  [ "$(grep -c $'\tvault.private\t' <<< "$output")" = 1 ]
  # one secret by name: its rows only
  run "$VSM" validate installed GOOD
  [ "$status" -eq 0 ]
  [ "$output" = $'~/.config/fnox/*.toml\tvault.private\tok\tno secret in a private vault' ]
  run "$VSM" validate installed NOSUCH
  [ "$status" -eq 1 ]
  [ "$(vfield NOSUCH secret 3)" = fail ]
}

@test "the providers file: validate says missing or stale and writes nothing; status writes it again and says so" {
  local f="$XDG_STATE_HOME/fnox/imports.d/vsm.toml" want
  want=$(cat "$f")
  rm "$f"
  run env -u ANFS_TABLE "$VSM" validate installed --json
  [ "$status" -eq 1 ]
  [ "$(yq -p json -r '.[] | select(.rule == "providers") | .status + " " + .detail + " " + .fix' <<< "$output")" = "fail fnox's providers are missing vsm init" ]
  [ ! -e "$f" ]
  run "$VSM" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"Wrote ~/.local/state/fnox/imports.d/vsm.toml: fnox's providers were missing"* ]]
  [ "$(cat "$f")" = "$want" ]
  echo "# mine" >> "$f"
  run "$VSM" validate installed
  [ "$status" -eq 1 ]
  [[ "$(vfield "$P" providers 4)" == *"stale, not what accounts.yml and VSM_CACHE_TTL"* ]]
  [ "$(tail -1 "$f")" = "# mine" ]
  run "$VSM" status
  [[ "$output" == *"fnox's providers were stale"* ]]
  [ "$(cat "$f")" = "$want" ]
  run "$VSM" validate installed
  [ "$(vfield "$P" providers 3)" = ok ]
  # one that cannot be written again (a type with no plugin here) stays stale, and fails
  printf -- '- name: bw\n  type: keepass\n  id: B1\n' >> "$SRC_FILES/accounts.yml"
  run "$VSM" status
  [ "$status" -eq 1 ]
  run "$VSM" validate installed
  [ "$status" -eq 1 ]
  [ "$(vfield "$P" providers 3)" = fail ]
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

@test "declarations not committed are a warning naming the files (--strict: exit 1)" {
  run "$VSM" vault add rj-ops --purpose ops -y
  run "$VSM" validate
  [ "$status" -eq 0 ]
  [ "$(vfield me/anfs committed 3)" = warn ]
  [[ "$(vfield me/anfs committed 4)" == *"packages/vsm/home/.config/vsm/vaults.yml"* ]]
  run "$VSM" validate --strict
  [ "$status" -eq 1 ]
  mkdir -p "$SRC/packages/fnox"
  echo x > "$SRC/packages/fnox/new.toml"
  run "$VSM" validate secret
  [[ "$(vfield me/anfs committed 4)" == *"packages/fnox/"* ]]
}

# bats test_tags=vsm:ref-undeclared
@test "references: a secret in a vault vaults.yml does not declare is a warning naming file, name and vault" {
  backend_vault ACC1ROTEOH rjayroach "" ""
  mkdir -p "$XDG_CONFIG_HOME/fnox"
  cat > "$XDG_CONFIG_HOME/fnox/git.toml" <<EOF
[secrets]
GH_TOKEN = { provider = "$(test_prov roteoh rjayroach)", value = "$(test_ref rjayroach github token)", env = "exec" }
GOOD = { provider = "$(test_prov roteoh rj-dev)", value = "$(test_ref rj-dev good)", env = "exec" }
PLAIN = { provider = "plain", value = "plain-SECRET" }
EOF
  run "$VSM" validate secret -a
  [ "$status" -eq 0 ]
  [ "$(vfield GH_TOKEN vault.declared 3)" = warn ]
  [ "$(vfield GH_TOKEN vault.declared 4)" = "git.toml: in vault rjayroach, which vaults.yml does not declare" ]
  [ "$(vfield GOOD vault.declared 3)" = ok ]
  [ "$(grep -c $'\tvault.declared\twarn\t' <<< "$output")" = 1 ]
  [[ "$output" != *plain-SECRET* ]]
  # static: no backend is asked (no account signed in changes nothing here)
  : > "$VSM_TEST_BACKEND/accounts.tsv"
  run "$VSM" validate secret GH_TOKEN
  [ "$(vfield GH_TOKEN vault.declared 3)" = warn ]
  [[ "$output" != *committed* ]]
  # declared, it is clean
  rm "$XDG_CONFIG_HOME/fnox/git.toml"
  run "$VSM" validate --strict
  [ "$status" -eq 0 ]
}

# bats test_tags=vsm:ref-undeclared
@test "validate DIR: the project's fnox.toml is read too (the real fnox); default: the person's files only" {
  fnox_on_path
  mkdir -p "$HOME/proj/sub"
  cat > "$HOME/proj/fnox.toml" <<EOF
[secrets]
PROJ = { provider = "$(test_prov roteoh elsewhere)", value = "$(test_ref elsewhere item)" }
LEAK = { provider = "$(test_prov roteoh Private)", value = "$(test_ref Private item)" }
EOF
  cd "$HOME/proj/sub"
  run "$VSM" validate
  [ "$status" -eq 0 ]
  [[ "$output" != *PROJ* ]]
  run "$VSM" validate secret .
  [ "$status" -eq 0 ]
  [ "$(vfield PROJ vault.declared 4)" = "~/proj/fnox.toml: in vault elsewhere, which vaults.yml does not declare" ]
  run "$VSM" validate installed .
  [ "$status" -eq 1 ]
  [ "$(vfield LEAK vault.private 4)" = "~/proj/fnox.toml: in Private (move it to your dev or ops vault)" ]
}
