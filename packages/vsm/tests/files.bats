#!/usr/bin/env bats
# accounts.yml and vaults.yml: every key checked on read, each error naming the file and the line;
# vsm writes only through the links into a source.
# Run: bats packages/vsm/tests </dev/null

load helper

setup() {
  vsm_setup
  two_accounts
}

A="~/.config/vsm/accounts.yml"
V="~/.config/vsm/vaults.yml"

@test "no files: empty lists, and status and validate say to run init" {
  run "$VSM" account ls
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run "$VSM" vault ls
  [ "$status" -eq 0 ]
  run "$VSM" status
  [ "$(field accounts 2)" = warn ]
  run env -u ANFS_TABLE "$VSM" validate --json
  [ "$(yq -p json -r '.[] | select(.rule == "committed") | .status + " " + .fix' <<< "$output")" = "warn vsm init" ]
}

@test "accounts.yml: an unknown key, a missing type, a missing id, each with its line" {
  vsm_file accounts.yml <<EOF
# a header comment

- name: roteoh
  type: $PT
  id: ACC1ROTEOH
  colour: blue
- name: personal
  id: ACC2PERSONAL
- name: third
  type: $PT
EOF
  run "$VSM" account ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"$A:6: unknown key 'colour' (an account has: name type id url remote default cache_ttl max_cache_ttl)"* ]]
  [[ "$output" == *"$A:7: account personal needs a type"* ]]
  [[ "$output" == *"$A:9: account third needs an id"* ]]
}

@test "accounts.yml: a bad or duplicate name, two defaults, a remote that is not a boolean" {
  vsm_file accounts.yml <<EOF
- name: Roteoh
  type: $PT
  id: A
- name: x
  type: $PT
  id: B
  default: true
- name: x
  type: $PT
  id: C
  default: true
  remote: yes please
EOF
  run "$VSM" account ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"$A:1: name 'Roteoh': lower case letters"* ]]
  [[ "$output" == *"$A:8: name 'x' is also the account at line 4"* ]]
  [[ "$output" == *"only one account is the default (default: true on x x)"* ]]
  [[ "$output" == *"$A:12: remote is true or false"* ]]
}

@test "a file that is not YAML, or not a list, is refused" {
  vsm_file accounts.yml <<'EOF'
name: [oops
EOF
  run "$VSM" account ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"$A: not YAML"* ]]
  vsm_file accounts.yml <<'EOF'
name: roteoh
EOF
  run "$VSM" account ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"$A:1: unknown key 'name' (accounts.yml has: accounts, ignore)"* ]]
  vsm_file accounts.yml <<'EOF'
accounts: roteoh
EOF
  run "$VSM" account ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"$A:1: accounts: not a list of entries"* ]]
  vsm_file accounts.yml <<'EOF'
"just a string"
EOF
  run "$VSM" account ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"$A:1: not a list of accounts"* ]]
  vsm_file accounts.yml <<'EOF'
- roteoh
EOF
  run "$VSM" account ls
  [[ "$output" == *"$A:1: an account is a map of keys"* ]]
}

@test "vaults.yml: an unknown key, a bad kind and purpose, a missing name, a duplicate" {
  std_accounts
  vsm_file vaults.yml <<'EOF'
- name: rj-dev
  account: roteoh
  kind: user
  purpose: dev
  colour: red
- name: rj-ops
  kind: team
  purpose: prod
- kind: user
  purpose: ops
- name: rj-dev
  account: roteoh
  kind: user
  purpose: ops
EOF
  run "$VSM" vault ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"$V:5: unknown key 'colour' (a vault has: name account kind purpose"* ]]
  [[ "$output" == *"$V:7: kind 'team': one of user space"* ]]
  [[ "$output" == *"$V:8: purpose 'prod': one of dev ops"* ]]
  [[ "$output" == *"$V:9: a vault needs a name"* ]]
  [[ "$output" == *"$V:11: vault rj-dev of the same account is also at line 1"* ]]
}

@test "vaults.yml: an unknown account is said with its line, and the vault's status is unknown account" {
  std_accounts
  vsm_file vaults.yml <<'EOF'
- name: rj-dev
  account: nosuch
  kind: user
  purpose: dev
EOF
  run "$VSM" vault ls
  [ "$status" -eq 0 ]
  [[ "$output" == *"$V:1: vault rj-dev names account nosuch, which accounts.yml does not have"* ]]
  [ "$(field rj-dev 2)" = "unknown account" ]
  [ "$(field rj-dev 3)" = nosuch ]
}

@test "a vault with no account: the only account's, else the default's, else unknown account" {
  backend_vault ACC1ROTEOH rj-dev "anfs: user, dev"
  vsm_file accounts.yml <<EOF
- name: roteoh
  type: $PT
  id: ACC1ROTEOH
  remote: true
EOF
  vsm_file vaults.yml <<'EOF'
- name: rj-dev
  kind: user
  purpose: dev
EOF
  run "$VSM" vault ls
  [ "$(field rj-dev 2)" = ok ]
  [ "$(field rj-dev 3)" = roteoh ]
  cat >> "$SRC_FILES/accounts.yml" <<EOF
- name: personal
  type: $PT
  id: ACC2PERSONAL
EOF
  run "$VSM" vault ls
  [ "$(field rj-dev 2)" = "unknown account" ]
  yq -i '.[0].default = true' "$SRC_FILES/accounts.yml"
  run "$VSM" vault ls
  [ "$(field rj-dev 2)" = ok ]
}

@test "vsm writes only into a source: a file in ~/.config/vsm that is not a link is refused" {
  std_accounts
  rm "$XDG_CONFIG_HOME/vsm/accounts.yml"
  cp "$SRC_FILES/accounts.yml" "$XDG_CONFIG_HOME/vsm/accounts.yml"
  rm "$XDG_CONFIG_HOME/vsm/vaults.yml"
  run "$VSM" vault add rj-dev --purpose dev -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"$A is not a link into a source"* ]]
  run "$VSM" init -y
  [ "$status" -eq 1 ]
  # a link elsewhere is refused too
  rm "$XDG_CONFIG_HOME/vsm/accounts.yml"
  mkdir -p "$HOME/elsewhere"
  cp "$SRC_FILES/accounts.yml" "$HOME/elsewhere/accounts.yml"
  ln -s "$HOME/elsewhere/accounts.yml" "$XDG_CONFIG_HOME/vsm/accounts.yml"
  run "$VSM" vault add rj-dev --purpose dev -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"links to ~/elsewhere/accounts.yml, not into a source's packages/vsm/home/.config/vsm/"* ]]
}
