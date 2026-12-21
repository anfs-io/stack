#!/usr/bin/env bats
# vsm's plugins: found in ~/.local/lib/vsm.d/<package>/*.sh, registered with vsm_plugin, checked.
# Run: bats packages/vsm/tests </dev/null

load helper

setup() { vsm_setup; }

# A plugin package in the temp HOME: plugin <package> <file> <<body
plugin() {
  mkdir -p "$HOME/.local/lib/vsm.d/$1"
  cat > "$HOME/.local/lib/vsm.d/$1/$2"
}

# Every required operation of a type, defined trivially (its function prefix as the argument)
all_ops() {
  local op
  for op in capabilities accounts account_info vault_list vault_create private_vaults ref_vault ref_parse ref item_list item_create provider; do
    printf '%s%s() { return 0; }\n' "$1" "$op"
  done
}

@test "the plugin under test is found and registered: its accounts are seen" {
  two_accounts
  std_accounts
  run "$VSM" account ls
  [ "$status" -eq 0 ]
  [ "$(field roteoh 2)" = "signed in" ]
  [ "$(field roteoh 3)" = "$PT" ]
}

@test "a type registered twice is an error naming both files" {
  std_accounts
  { echo "vsm_plugin $PT"; all_ops "vsm_${PT//[^a-z0-9]/_}_"; } | plugin zz-dup dup.sh
  run "$VSM" account ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"~/.local/lib/vsm.d/zz-dup/dup.sh: type $PT is already registered by ~/.local/lib/vsm.d/"* ]]
}

@test "a missing required function is an error naming the file and the function" {
  { echo 'vsm_plugin half'; echo 'vsm_half_capabilities() { :; }'; echo 'vsm_half_accounts() { :; }'; } | plugin half half.sh
  run "$VSM" status
  [ "$status" -eq 1 ]
  [[ "$output" == *"~/.local/lib/vsm.d/half/half.sh: type half does not define vsm_half_account_info"* ]]
  [[ "$output" == *"does not define vsm_half_provider"* ]]
  [[ "$output" == *"nothing done"* ]]
}

@test "a type's functions: every character not a letter or digit becomes _" {
  { echo 'vsm_plugin my-type.x'; all_ops vsm_my_type_x_; } | plugin mt mt.sh
  run "$VSM" account ls
  [ "$status" -eq 0 ]
  # two types that map to the same functions are refused
  { echo 'vsm_plugin my_type-x'; all_ops vsm_my_type_x_; } | plugin mu mu.sh
  run "$VSM" account ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"type my_type-x has the functions of type my-type.x"* ]]
  # and a type that is not a name
  echo 'vsm_plugin "Bad Type"' | plugin zz zz.sh
  run "$VSM" account ls
  [[ "$output" == *"'Bad Type' is not a plugin type"* ]]
}

@test "vault_stamp is required only of a type that says it can stamp" {
  { echo 'vsm_plugin nostamp'; all_ops vsm_nostamp_; echo 'vsm_nostamp_capabilities() { echo vault_stamp; }'; } | plugin ns ns.sh
  run "$VSM" account ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"type nostamp says vault_stamp and does not define vsm_nostamp_vault_stamp"* ]]
}

@test "a type without the vault_stamp capability: its vaults are ok without a stamp, and stamp says so" {
  {
    echo 'vsm_plugin plain'
    all_ops vsm_plain_
    echo 'vsm_plain_accounts() { printf "P1\tplain.example\t\tfalse\n"; }'
    echo 'vsm_plain_vault_list() { printf "box\tno stamp here\n"; }'
  } | plugin plain plain.sh
  vsm_file accounts.yml <<'EOF'
- name: kp
  type: plain
  id: P1
  remote: true
EOF
  vsm_file vaults.yml <<'EOF'
- name: box
  kind: user
  purpose: dev
EOF
  run "$VSM" vault ls
  [ "$status" -eq 0 ]
  [ "$(field box 2)" = ok ]
  run "$VSM" stamp box
  [ "$status" -eq 0 ]
  [[ "$output" == *"type plain has no stamp"* ]]
}

@test "an account whose type no plugin ships: no plugin, and its vaults too" {
  vsm_file accounts.yml <<'EOF'
- name: bw
  type: keepass
  id: B1
  remote: true
EOF
  vsm_file vaults.yml <<'EOF'
- name: coll
  account: bw
  kind: user
  purpose: ops
EOF
  run "$VSM" account ls
  [ "$(field bw 2)" = "no plugin" ]
  run "$VSM" vault ls
  [ "$(field coll 2)" = "no plugin" ]
  run "$VSM" vault create coll -y
  [ "$status" -eq 69 ]
}

@test "no plugin names the package to install when a source ships one for the type (anfs-1whd)" {
  vsm_file accounts.yml <<'EOF'
- name: bw
  type: keepass
  id: B1
  remote: true
EOF
  vsm_file vaults.yml <<'EOF'
- name: coll
  account: bw
  kind: user
  purpose: ops
EOF
  run "$VSM" vault create coll -y
  [ "$status" -eq 69 ]
  [[ "$output" == *"no plugin for type keepass (its backend's package ships one)"* ]]
  export STUB_PPM_BACKEND_PKG=stack/keepass
  run "$VSM" vault create coll -y
  [ "$status" -eq 69 ]
  [[ "$output" == *"no plugin for type keepass: ppm install stack/keepass"* ]]
  grep -q 'ppm list --all --meta vsm.backend --value=keepass' "$STUBLOG"
}

@test "item_move is required only of a type that says it; without it, item mv says so and stops (69)" {
  { echo 'vsm_plugin nomove'; all_ops vsm_nomove_; echo 'vsm_nomove_capabilities() { echo item_move; }'; } | plugin nm nm.sh
  run "$VSM" account ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"type nomove says item_move and does not define vsm_nomove_item_move"* ]]
  rm -r "$HOME/.local/lib/vsm.d/nm"
  {
    echo 'vsm_plugin plain'
    all_ops vsm_plain_
    echo 'vsm_plain_vault_list() { printf "a\t\nb\t\n"; }'
    echo 'vsm_plain_item_list() { printf "[{\"id\":\"I1\",\"title\":\"x\",\"fields\":[]}]\n"; }'
  } | plugin plain plain.sh
  vsm_file accounts.yml <<'EOF'
- name: kp
  type: plain
  id: P1
  remote: true
EOF
  vsm_file vaults.yml <<'EOF'
- name: a
  kind: user
  purpose: dev
- name: b
  kind: user
  purpose: dev
EOF
  run "$VSM" item mv x --to b -y
  [ "$status" -eq 69 ]
  [[ "$output" == *"type plain cannot move items"* ]]
}

@test "a plugin's item list that is not a JSON array of items is said, and the vault skipped" {
  {
    echo 'vsm_plugin plain'
    all_ops vsm_plain_
    echo 'vsm_plain_vault_list() { printf "a\t\n"; }'
    echo 'vsm_plain_item_list() { echo "not json {"; }'
  } | plugin plain plain.sh
  vsm_file accounts.yml <<'EOF'
- name: kp
  type: plain
  id: P1
EOF
  vsm_file vaults.yml <<'EOF'
- name: a
  kind: user
  purpose: dev
EOF
  run "$VSM" item ls
  [ "$status" -eq 0 ]
  [[ "$output" == *"vault a: the plain plugin's item list is not a JSON array of items"* ]]
}
