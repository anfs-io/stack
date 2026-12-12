#!/usr/bin/env bats
# vsm init: accounts.yml from the backends, the source's package the first time, fnox's providers.
# Answers "at a terminal" are piped in with ANFS_TEST_TERMINAL=1 (core's convention for -i), and
# -y answers the last confirmation.
# Run: bats packages/vsm/tests </dev/null

load helper

setup() {
  vsm_setup
  two_accounts
}

@test "without a terminal, new accounts need --add (64), naming each one seen" {
  run "$VSM" init
  [ "$status" -eq 64 ]
  [[ "$output" == *"--add"* && "$output" == *"--default"* ]]
  [[ "$output" == *"roteoh  roteoh.1password.com"* ]]
  [[ "$output" == *"?  my.1password.com"* ]]
  [ ! -e "$SRC/packages/vsm" ]
}

@test "the first time: the source's package, both files, the providers; the install suggested" {
  run "$VSM" init -y --add roteoh,personal=ACC2PERSONAL --default roteoh
  [ "$status" -eq 0 ]
  [[ "$output" == *"CREATE  ~/.local/share/anfs/sources/me/packages/vsm/"* ]]
  [[ "$output" == *"ADD     account roteoh: $PT, roteoh.1password.com, remote true (business)"* ]]
  [[ "$output" == *"ADD     account personal: $PT, my.1password.com, remote false (individual)"* ]]
  [[ "$output" == *"Commit it: git -C ~/.local/share/anfs/sources/me add packages/vsm"* ]]
  grep -q '^version: 0.1.0$' "$SRC/packages/vsm/package.yml"
  grep -q '^description: ' "$SRC/packages/vsm/package.yml"
  [ "$(yq -r '.[] | [.name, .type, .id, .url, .remote, (.default // "-")] | join(" ")' "$SRC_FILES/accounts.yml")" = \
    "roteoh $PT ACC1ROTEOH roteoh.1password.com true true
personal $PT ACC2PERSONAL my.1password.com false -" ]
  [ "$(yq -r 'length' "$SRC_FILES/vaults.yml")" = 0 ]
  [ -f "$XDG_STATE_HOME/fnox/imports.d/vsm.toml" ]
  # -y runs the install it would suggest
  grep -qx 'ppm install me/vsm' "$STUBLOG"
  # nothing written to ~/.config: vsm writes the source
  [ ! -e "$XDG_CONFIG_HOME/vsm/accounts.yml" ]
}

@test "without -y the install is suggested, not run; with -n nothing is written" {
  run "$VSM" init -n --add roteoh
  [ "$status" -eq 0 ]
  [[ "$output" == *"ADD     account roteoh"* && "$output" == *"-n: nothing changed"* ]]
  [ ! -e "$SRC/packages/vsm" ]
  [ ! -e "$XDG_STATE_HOME/fnox/imports.d/vsm.toml" ]
  # without a terminal the confirmation needs -y (77)
  run "$VSM" init --add roteoh
  [ "$status" -eq 77 ]
  [ ! -e "$SRC/packages/vsm" ]
}

@test "the answers at a terminal: add each? its short name, then the default" {
  # roteoh: yes, keep the suggestion; my.1password.com: yes, nothing suggested, a bad name, then
  # personal; the default: roteoh
  ANFS_TEST_TERMINAL=1 run "$VSM" init -y <<'EOF'
y

y
Bad Name
personal
roteoh
EOF
  [ "$status" -eq 0 ]
  [[ "$output" == *"lower case letters, digits"* ]]
  [ "$(yq -r '.[] | .name + " " + ((.default // false) | tostring)' "$SRC_FILES/accounts.yml")" = "roteoh true
personal false" ]
  # not printed: ppm install ran (-y)
  grep -qx 'ppm install me/vsm' "$STUBLOG"
}

@test "at a terminal, an account can be left out; the answers end: nothing done" {
  ANFS_TEST_TERMINAL=1 run "$VSM" init -y <<'EOF'
n
y
work
EOF
  [ "$status" -eq 0 ]
  [ "$(yq -r '.[].name' "$SRC_FILES/accounts.yml")" = work ]
  # one account: no default asked for
  [ "$(yq -r '.[0].default // "none"' "$SRC_FILES/accounts.yml")" = none ]
  rm -rf "$SRC/packages/vsm"
  ANFS_TEST_TERMINAL=1 run "$VSM" init -y <<< "y"
  [ "$status" -eq 1 ]
  [[ "$output" == *"nothing done"* ]]
}

@test "run again: the entries are kept, only new accounts are offered" {
  run "$VSM" init -y --add roteoh
  [ "$status" -eq 0 ]
  vsm_link_files
  printf '# a comment of mine\n' >> "$SRC_FILES/accounts.yml"
  # nothing new to say yes to but personal
  ANFS_TEST_TERMINAL=1 run "$VSM" init -y <<'EOF'
y
personal
roteoh
EOF
  [ "$status" -eq 0 ]
  [[ "$output" != *"Add roteoh.1password.com"* ]]
  [ "$(yq -r '.[].name' "$SRC_FILES/accounts.yml" | xargs)" = "roteoh personal" ]
  grep -q '# a comment of mine' "$SRC_FILES/accounts.yml"
  [ "$(yq -r '.[] | select(.default) | .name' "$SRC_FILES/accounts.yml")" = roteoh ]
  # not the first time: no install
  [ "$(grep -c 'ppm install' "$STUBLOG")" = 1 ]
  # and once more: nothing new, nothing asked
  run "$VSM" init
  [ "$status" -eq 0 ]
  [[ "$output" == *"No new accounts."* ]]
  run "$VSM" init -y --add roteoh
  [[ "$output" == *"roteoh is in accounts.yml already"* ]]
}

@test "--add: a name that matches nothing, and my.1password.com without =, are refused" {
  run "$VSM" init -y --add nosuch
  [ "$status" -eq 1 ]
  [[ "$output" == *"no new account named nosuch"* ]]
  run "$VSM" init -y --add my
  [ "$status" -eq 1 ]
  run "$VSM" init -y --add personal=me@personal.example,roteoh
  [ "$status" -eq 64 ]
  [[ "$output" == *"several accounts and no default"* ]]
  run "$VSM" init -y --add personal=me@personal.example,roteoh --default nosuch
  [ "$status" -eq 64 ]
  run "$VSM" init -y --add personal=me@personal.example
  [ "$status" -eq 0 ]
  [ "$(yq -r '.[].id' "$SRC_FILES/accounts.yml")" = ACC2PERSONAL ]
}

@test "the source: the one user source; several need --source or VSM_SOURCE (64, naming them)" {
  printf '[{"source":"me","list":"user"},{"source":"work","list":"user"},{"source":"stack","list":"system"}]\n' > "$ANFS_SRC_JSON"
  run "$VSM" init -y --add roteoh
  [ "$status" -eq 64 ]
  [[ "$output" == *"--source"* && "$output" == *"me work"* ]]
  run "$VSM" init -y --add roteoh --source nosuch
  [ "$status" -eq 1 ]
  [[ "$output" == *"source nosuch is not at"* ]]
  VSM_SOURCE=me run "$VSM" init -y --add roteoh
  [ "$status" -eq 0 ]
  [ -f "$SRC_FILES/accounts.yml" ]
  # once the files are linked, they say where the source is
  vsm_link_files
  run "$VSM" init -y --source work
  [ "$status" -eq 64 ]
  [[ "$output" == *"your vsm files are in source me"* ]]
  printf '[]\n' > "$ANFS_SRC_JSON"
  run "$VSM" init -y --add personal=ACC2PERSONAL --default roteoh
  [ "$status" -eq 0 ]
  [ "$(yq -r '.[].name' "$SRC_FILES/accounts.yml" | xargs)" = "roteoh personal" ]
}

@test "an account the backend cannot read is not added; a backend that cannot list is warned of" {
  backend_down info
  run "$VSM" init -y --add roteoh
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not read the account; not added"* ]]
  [ ! -e "$SRC_FILES/accounts.yml" ]
  rm "$VSM_TEST_BACKEND/down-info"
  backend_down accounts
  run "$VSM" init
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not list its accounts"* ]]
}
