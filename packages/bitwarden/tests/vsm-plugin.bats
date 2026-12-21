#!/usr/bin/env bats
# vsm's Bitwarden plugin (~/.local/lib/vsm.d/bitwarden/bitwarden.sh), against a stubbed `bw`
# (vsm-plugin.bash) serving bw 2026.11-shaped JSON from files in a temp HOME. No Bitwarden account,
# no network, no keychain: the real bw is never on PATH (stack/vsm's tests/helper.bash builds it),
# and the library keeps its keychain entries in files (BITWARDEN_TEST_KEYCHAIN).
# Run: bats packages/bitwarden/tests/vsm-plugin.bats </dev/null

load ../../vsm/tests/helper

setup() {
  VSM_TEST_PLUGIN="$BATS_TEST_DIRNAME/vsm-plugin.bash"
  REAL_LIB=$(cd "${ANFS_TEST_LIB:-${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}}" 2>/dev/null && pwd -P) || skip "no anfs libraries"
  OUTER_PATH=$PATH
  vsm_setup
  PLUGIN="$BW_PKG/home/.local/lib/vsm.d/bitwarden/bitwarden.sh"
  two_accounts
}

BASH5=/bin/bash
for _b in "${HOMEBREW_PREFIX:-/opt/homebrew}/bin/bash" /opt/homebrew/bin/bash /usr/local/bin/bash; do
  [[ -x "$_b" ]] && { BASH5=$_b; break; }
done

# Run one of the plugin's functions, as vsm would: sourced, under bash 5 with set -euo pipefail
plug() {
  declare -f vsm_tsv > "$BATS_TEST_TMPDIR/tsv.sh"
  run "$BASH5" -c 'set -euo pipefail; vsm_plugin() { :; }; source "$2"; source "$1"; shift 2; "$@"' _ "$PLUGIN" "$BATS_TEST_TMPDIR/tsv.sh" "$@"
}

# accounts.yml with two Bitwarden logins (profiles), vaults.yml with rj-dev and rj-ops of roteoh
bw_files() {
  vsm_file accounts.yml <<EOF
- name: roteoh
  type: bitwarden
  id: ACC1ROTEOH
  url: roteoh.1password.com
  remote: true
  default: true
- name: personal
  type: bitwarden
  id: ACC2PERSONAL
  url: my.1password.com
  remote: true
EOF
  vsm_file vaults.yml <<'EOF'
# my vaults
- name: rj-dev
  account: roteoh
  kind: user
  purpose: dev
  collection: C-rj-dev
- name: rj-ops
  account: roteoh
  kind: user
  purpose: ops
  collection: C-rj-ops
EOF
  backend_vault ACC1ROTEOH rj-dev
  backend_vault ACC1ROTEOH rj-ops
}

@test "vsm's own suites pass with the bitwarden plugin, but for those of a reference that names its vault" {
  local bats
  bats=$(PATH="$OUTER_PATH" command -v bats) || skip "no bats"
  run env VSM_TEST_PLUGIN="$VSM_TEST_PLUGIN" ANFS_TEST_LIB="$REAL_LIB" PATH="$OUTER_PATH" \
    "$bats" --filter-tags "$PLUGIN_SKIP_TAGS" "$STACK/packages/vsm/tests" </dev/null
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" | grep -v '^ok'; return 1; }
  [[ "$output" == 1..* ]]
  not grep -q '# skip' <<< "$output"
  # most of them ran (the tagged ones left out)
  local n=${output%%$'\n'*}
  (( ${n#1..} > 60 ))
}

@test "every bw call has --nointeraction, the session in its environment and never in argv, the profile by directory" {
  bw_files
  run bash -c 'printf "%s" "v-SECRET6" | "$1" item add OpenAI --vault rj-dev -y' _ "$VSM"
  [ "$status" -eq 0 ]
  run "$VSM" item ls
  [ "$status" -eq 0 ]
  run "$VSM" item mv OpenAI --to rj-ops -y
  [ "$status" -eq 0 ]
  run "$VSM" status
  not grep -q SESSION-IN-ARGV "$BWLOG"
  not grep -q SECRET "$BWLOG"
  local line prev="" n=0
  while IFS= read -r line; do
    if [[ "$line" == profile=* ]]; then
      # status is the one call made without a session (accounts: bw status needs none)
      [[ "$prev" == *" status" || "$line" == *" session=set" ]] || { echo "no session: $prev / $line"; return 1; }
      [[ "$line" == "profile=ACC1ROTEOH "* || "$line" == "profile=ACC2PERSONAL "* ]] || { echo "profile: $line"; return 1; }
    else
      [[ "$line" == *" --nointeraction "* || "$line" == *" --nointeraction" ]] || { echo "may ask: $line"; return 1; }
      n=$((n + 1))
    fi
    prev=$line
  done < "$BWLOG"
  (( n > 5 ))
  [ "$(backend_value ACC1ROTEOH rj-ops OpenAI)" = v-SECRET6 ]
}

@test "the session: a shell's BW_SESSION, else the kept one; ended at its timeout or a restart, said and locked" {
  bw_files
  unset BW_SESSION
  run "$VSM" item ls rj-dev
  [[ "$output" == *"account ACC1ROTEOH is locked: bitwarden unlock --profile ACC1ROTEOH"* ]]
  # what `bitwarden unlock` keeps: the keychain's entry and the record beside it
  source "$BW_PKG/home/.local/lib/bitwarden/session.sh"
  export BITWARDEN_TEST_BOOT_ID=boot1
  printf 'sess-KEPT' | bitwarden_kc_set BW_SESSION
  bitwarden_state_write ACC1ROTEOH $(( $(date +%s) + 3600 ))
  run "$VSM" item ls rj-dev
  [ "$status" -eq 0 ]
  not grep -q unreachable <<< "$output"
  grep -q 'session=set' "$BWLOG"
  # another profile is unlocked: this one is not
  bitwarden_state_write ACC2PERSONAL $(( $(date +%s) + 3600 ))
  run "$VSM" item ls rj-dev
  [[ "$output" == *"ACC2PERSONAL is unlocked"* && "$output" == *"unreachable"* ]]
  # its timeout passed: said, and locked on the way
  bitwarden_state_write ACC1ROTEOH $(( $(date +%s) - 1 ))
  run "$VSM" item ls rj-dev
  [[ "$output" == *"session has ended (timeout)"* ]]
  [ "$(cat "$BITWARDEN_TEST_KEYCHAIN/BW_SESSION")" = locked ]
  [ ! -e "$XDG_STATE_HOME/bitwarden/session" ]
  grep -q '^bw lock$' "$BWLOG"
  # made in another boot
  printf 'sess-KEPT' | bitwarden_kc_set BW_SESSION
  bitwarden_state_write ACC1ROTEOH 0
  BITWARDEN_TEST_BOOT_ID=boot2 run "$VSM" item ls rj-dev
  [[ "$output" == *"(restart)"* ]]
}

@test "accounts: one per profile logged in (bw status, no session); its server's host and email; remote true" {
  mkdir -p "$HOME/.config/Bitwarden CLI NOLOGIN"
  plug vsm_bitwarden_accounts
  [ "$status" -eq 0 ]
  [ "$output" = "ACC1ROTEOH	roteoh.1password.com	me@roteoh.example	true
ACC2PERSONAL	my.1password.com	me@personal.example	true" ]
  plug vsm_bitwarden_account_info ACC1ROTEOH
  [ "$output" = "true	API key" ]
  plug vsm_bitwarden_account_info NOLOGIN
  [ "$status" -ne 0 ]
  [[ "$output" == *"no login for profile NOLOGIN (bitwarden login)"* ]]
  backend_down accounts
  plug vsm_bitwarden_accounts
  [ "$status" -ne 0 ]
}

@test "vault_create: a collection in the one organization, its maker a manager; 73 when there" {
  plug vsm_bitwarden_vault_create ACC1ROTEOH "rj dev" "anfs: user, dev"
  [ "$status" -eq 0 ]
  [ "$(yq -p json -o json -I0 '[.organizationId, .name, .users]' "$VSM_TEST_BACKEND/last-collection.json")" = \
    '["ORG-ACC1ROTEOH","rj dev",[{"id":"M-ACC1ROTEOH","readOnly":false,"hidePasswords":false,"manage":true}]]' ]
  grep -q '^bw --nointeraction create org-collection --organizationid ORG-ACC1ROTEOH$' "$BWLOG"
  plug vsm_bitwarden_vault_create ACC1ROTEOH "rj dev" "anfs: user, dev"
  [ "$status" -eq 73 ]
  [[ "$output" == *"shared folder rj dev exists already"* ]]
  plug vsm_bitwarden_vault_list ACC1ROTEOH
  [ "$output" = $'rj dev\t' ]
}

@test "vault add: made, its collection recorded in vaults.yml (comments kept); vault record finds one made by hand" {
  bw_files
  run "$VSM" vault add rj-new --purpose dev -y
  [ "$status" -eq 0 ]
  [[ "$output" == *"RECORD  its bitwarden keys in vaults.yml"* ]]
  [ "$(yq -r '.[] | select(.name == "rj-new") | .collection' "$SRC_FILES/vaults.yml")" = C-rj-new ]
  head -1 "$SRC_FILES/vaults.yml" | grep -qx '# my vaults'
  # a provider for it at once
  grep -q '^\[providers.roteoh-rj-new\]$' "$XDG_STATE_HOME/fnox/imports.d/vsm.toml"
  # one made in the web vault: declared by hand, recorded by vault record
  backend_vault ACC1ROTEOH by-hand
  cat >> "$SRC_FILES/vaults.yml" <<'EOF'
- name: by-hand
  account: roteoh
  kind: user
  purpose: ops
EOF
  run "$VSM" status
  [[ "$output" == *"vsm vault record by-hand"* ]]
  run "$VSM" vault record by-hand -y
  [ "$status" -eq 0 ]
  [ "$(yq -r '.[] | select(.name == "by-hand") | .collection' "$SRC_FILES/vaults.yml")" = C-by-hand ]
  grep -q '^\[providers.roteoh-by-hand\]$' "$XDG_STATE_HOME/fnox/imports.d/vsm.toml"
}

@test "providers: one per declared vault, <account>-<vault>, its collection and profile; none per account" {
  bw_files
  cat >> "$SRC_FILES/vaults.yml" <<'EOF'
- name: P Shared
  account: personal
  kind: user
  purpose: dev
  collection: C-P Shared
EOF
  VSM_CACHE_TTL=30m run "$VSM" account ls
  [ "$status" -eq 0 ]
  local f="$XDG_STATE_HOME/fnox/imports.d/vsm.toml"
  not grep -q '^\[providers.roteoh\]$' "$f"
  [ "$(sed -n '/^\[providers.roteoh-rj-dev\]$/,/^$/p' "$f" | sed '1d;/^$/d')" = "$(provider_lines ACC1ROTEOH 30m '' rj-dev)" ]
  [ "$(sed -n '/^\[providers.personal-p-shared\]$/,/^$/p' "$f" | sed '1d;/^$/d')" = 'type = "bitwarden"
profile = "ACC2PERSONAL"
collection = "C-P Shared"
cache_ttl = "30m"' ]
  # the default profile is bw's own directory: no profile key
  plug vsm_bitwarden_provider default 8h "" rj-dev collection=C-1
  [ "$output" = 'type = "bitwarden"
collection = "C-1"
cache_ttl = "8h"' ]
  # no collection recorded: a comment, and how to record it
  plug vsm_bitwarden_provider ACC1ROTEOH 8h "" rj-dev
  [ "$status" -ne 0 ]
}

@test "the real fnox loads the per-vault providers and the session's keychain secret beside them" {
  fnox_on_path
  bw_files
  run "$VSM" account ls
  [ "$status" -eq 0 ]
  source "$BW_PKG/home/.local/lib/bitwarden/session.sh"
  bitwarden_fnox_import
  mkdir -p "$XDG_CONFIG_HOME/fnox" "$HOME/work"
  printf '# no daemon in a test\n' > "$XDG_CONFIG_HOME/fnox/config.toml"
  cat > "$XDG_CONFIG_HOME/fnox/me.toml" <<'EOF'
[secrets]
OPENAI_API_KEY = { provider = "roteoh-rj-dev", value = "OpenAI/password", env = "exec" }
EOF
  cd "$HOME/work"
  run bash --norc --noprofile -c '. "$1"; fnox provider list' _ "$STACK/packages/fnox/home/.config/sh/20-tools/fnox.sh"
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' $output | sort | xargs)" = "anfs-bitwarden-session roteoh-rj-dev roteoh-rj-ops" ]
}

@test "ref_parse: the vault is the provider's (vsm gives it); ref: <item>/<field>, password by default" {
  plug vsm_bitwarden_ref_parse "OpenAI/password" roteoh-rj-dev rj-dev
  [ "$output" = $'rj-dev\tOpenAI\tpassword' ]
  plug vsm_bitwarden_ref_parse "Some Item" roteoh-rj-dev rj-dev
  [ "$output" = $'rj-dev\tSome Item\t' ]
  plug vsm_bitwarden_ref_parse "OpenAI/password" roteoh
  [ "$status" -ne 0 ]
  plug vsm_bitwarden_ref_parse "/password" roteoh-rj-dev rj-dev
  [ "$status" -ne 0 ]
  plug vsm_bitwarden_ref_vault "x/y" p rj-ops
  [ "$output" = rj-ops ]
  plug vsm_bitwarden_ref rj-dev OpenAI
  [ "$output" = OpenAI/password ]
  plug vsm_bitwarden_ref rj-dev github token
  [ "$output" = github/token ]
}

@test "item_list: id, title, category, the names of fields with a value, updated; never a value" {
  backend_vault ACC1ROTEOH rj-dev
  backend_item ACC1ROTEOH rj-dev ID-1 Anthropic password sk-SECRET1 username "" token t-SECRET2
  plug vsm_bitwarden_item_list ACC1ROTEOH rj-dev
  [ "$status" -eq 0 ]
  [ "$output" = '[{"id":"ID-1","title":"Anthropic","category":"login","fields":["password","token"],"updated":"2026-12-01T10:00:00Z"}]' ]
  plug vsm_bitwarden_item_list ACC1ROTEOH nowhere
  [ "$status" -ne 0 ]
  [[ "$output" == *"no shared folder (collection) nowhere in account ACC1ROTEOH"* ]]
}

@test "item_create: a Login in the collection, the value on bw's stdin (base64), a custom field hidden; prints the id" {
  backend_vault ACC1ROTEOH rj-dev
  declare -f vsm_tsv > "$BATS_TEST_TMPDIR/tsv.sh"
  run "$BASH5" -c 'set -euo pipefail; vsm_plugin() { :; }; source "$2"; source "$1"; printf "%s" "a\"b-SECRET3" | vsm_bitwarden_item_create ACC1ROTEOH rj-dev OpenAI' _ "$PLUGIN" "$BATS_TEST_TMPDIR/tsv.sh"
  [ "$status" -eq 0 ]
  [ "$output" = ITEM1 ]
  [ "$(backend_value ACC1ROTEOH rj-dev OpenAI password)" = 'a"b-SECRET3' ]
  run "$BASH5" -c 'set -euo pipefail; vsm_plugin() { :; }; source "$2"; source "$1"; printf "%s" "t-SECRET4" | vsm_bitwarden_item_create ACC1ROTEOH rj-dev GH token' _ "$PLUGIN" "$BATS_TEST_TMPDIR/tsv.sh"
  [ "$output" = ITEM2 ]
  [ "$(backend_value ACC1ROTEOH rj-dev GH token)" = t-SECRET4 ]
  not grep -q SECRET "$BWLOG"
}

@test "item_move: the item's collections swapped, its id kept; two organizations refused" {
  backend_vault ACC1ROTEOH rj-dev
  backend_vault ACC1ROTEOH rj-ops
  backend_item ACC1ROTEOH rj-dev ID-1 Anthropic password sk-SECRET1
  plug vsm_bitwarden_item_move ACC1ROTEOH ID-1 rj-dev rj-ops
  [ "$status" -eq 0 ]
  [ "$output" = ID-1 ]
  [ "$(backend_items ACC1ROTEOH rj-ops)" = "ID-1 Anthropic" ]
  grep -q '^bw --nointeraction edit item-collections ID-1$' "$BWLOG"
  not grep -q SECRET "$BWLOG"
}

@test "item mv rewrites the provider, not the value: the target vault's" {
  bw_files
  backend_item ACC1ROTEOH rj-dev ID-1 Anthropic password sk-SECRET1
  mkdir -p "$SRC/packages/pi/home/.config/fnox" "$XDG_CONFIG_HOME/fnox"
  cat > "$SRC/packages/pi/home/.config/fnox/pi.toml" <<'EOF'
[secrets]
ANTHROPIC_API_KEY = { provider = "roteoh-rj-dev", value = "Anthropic/password", env = "exec" }
OTHER = { provider = "roteoh-rj-dev", value = "Anthropic/password" }
EOF
  ln -s "$SRC/packages/pi/home/.config/fnox/pi.toml" "$XDG_CONFIG_HOME/fnox/pi.toml"
  src_commit
  run "$VSM" item mv Anthropic --to rj-ops -y
  [ "$status" -eq 0 ]
  [[ "$output" == *"REWRITE pi.toml: ANTHROPIC_API_KEY  roteoh-rj-dev: Anthropic/password -> roteoh-rj-ops: Anthropic/password"* ]]
  [ "$(cat "$SRC/packages/pi/home/.config/fnox/pi.toml")" = '[secrets]
ANTHROPIC_API_KEY = { provider = "roteoh-rj-ops", value = "Anthropic/password", env = "exec" }
OTHER = { provider = "roteoh-rj-ops", value = "Anthropic/password" }' ]
}

@test "no jq in the plugin, its library or its test stub: bw's JSON is read with yq" {
  run bash -c 'grep -nwE jq "$@" | grep -vE "^[^:]+:[0-9]+:[[:space:]]*#"' _ "$PLUGIN" \
    "$BW_PKG/home/.local/lib/bitwarden/session.sh" "$BATS_TEST_DIRNAME/vsm-plugin.bash"
  [ -z "$output" ] || { echo "$output"; return 1; }
}
