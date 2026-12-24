#!/usr/bin/env bats
# opm, against a stubbed `op`. No network, no 1Password account.
# Run: bats packages/1password/tests/opm.bats

# not <command> [args...]: succeeds when the command fails. A bare `! command` fails a test only as
# its last line (bash's errexit ignores a negated command); a call to not fails it anywhere.
not() { ! "$@"; }

unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

setup() {
  PROV="$BATS_TEST_DIRNAME/../home/.local/bin/opm"
  # anfs's libraries: ANFS_TEST_LIB's (stack's convention: a core checkout's distro/lib/anfs), else the
  # installed ones, linked into a temp HOME
  local lib="${ANFS_TEST_LIB:-${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}}"
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" ]] || skip "anfs's libraries are not installed at $lib"
  mkdir -p "$BATS_TEST_TMPDIR/home/.local/lib"
  ln -s "$(cd "$lib" && pwd -P)" "$BATS_TEST_TMPDIR/home/.local/lib/anfs"
  export ANFS_LIB="$(cd -P "$BATS_TEST_TMPDIR/home/.local/lib/anfs" && pwd)"
  export HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset OPM_CONFIG_HOME OPM_DATA_HOME OPM_STATE_HOME OPM_CACHE_HOME OPM_TAG
  STUB="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$STUB"
  export OPLOG="$BATS_TEST_TMPDIR"
  : > "$OPLOG/argv.log"
  : > "$OPLOG/stdin.log"
  export OPM_SA_CREDENTIALS_VAULT=Private
  export OPM_SHARED_VAULT=shared
  export ANFS_LOG=off   # no log file from tests (lib/anfs/log.sh)
  # EXISTING lists what the fake account already has, so idempotence is testable.
  : > "$OPLOG/existing"
  cat > "$STUB/op" <<'EOF'
#!/usr/bin/env bash
echo "op $*" >> "$OPLOG/argv.log"
has() { grep -qx "$1" "$OPLOG/existing" 2>/dev/null; }
case "$1 $2" in
  "vault get")   has "vault:$3" ;;
  "item get")    has "item:$3" ;;
  "user list")   if has "sa:$(cat "$OPLOG/saname" 2>/dev/null)"; then
                   printf '[{"name":"%s"}]' "$(cat "$OPLOG/saname")"
                 else printf '[{"name":"unrelated-sa"}]'; fi ;;
  "vault create") echo '{"id":"v1"}' ;;
  "service-account create") echo '{"id":"s1","token":"ops_SECRET_TOKEN"}' ;;
  "item create") cat >> "$OPLOG/stdin.log"; echo '{"id":"i1"}' ;;
  "item delete") ;;
  "vault delete") ;;
  "user delete") ;;
esac
EOF
  chmod +x "$STUB/op"
  # vsm: `account ls --json` from $OPLOG/vsm-accounts (none: no account); never the real one
  cat > "$STUB/vsm" <<'EOF'
#!/usr/bin/env bash
[[ "$*" == "account ls --json" ]] || exit 64
cat "$OPLOG/vsm-accounts" 2>/dev/null || echo '[]'
EOF
  chmod +x "$STUB/vsm"
  PATH="$STUB:$PATH"
  export PATH
}

@test "strict mode names what is missing and points at the wizard" {
  run "$PROV" create
  [ "$status" -eq 64 ]
  [[ "$output" == *"missing <name>"* ]]
  [[ "$output" == *"--wizard"* ]]
}

@test "--dry-run shows the plan and changes nothing" {
  run "$PROV" create lgat --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"CREATE vault           lgat"* ]]
  [[ "$output" == *"CREATE service account lgat-sa"* ]]
  not grep -qE 'vault create|service-account create|item create' "$OPLOG/argv.log"
}

@test "refuses to act unattended without --yes" {
  run "$PROV" create lgat
  [ "$status" -ne 0 ]
  [[ "$output" == *"--yes"* ]]
  not grep -q 'vault create' "$OPLOG/argv.log"
}

@test "the service account is granted its own vault and the shared vault" {
  run "$PROV" create lgat --yes
  [ "$status" -eq 0 ]
  grep -qx 'op service-account create lgat-sa --vault lgat:read_items --vault shared:read_items --format json' "$OPLOG/argv.log"
}

@test "--shared overrides OPM_SHARED_VAULT" {
  run "$PROV" create lgat --shared ops --yes
  grep -q -- '--vault ops:read_items' "$OPLOG/argv.log"
}

@test "the token is never in argv and always on stdin" {
  run "$PROV" create lgat --yes
  [ "$status" -eq 0 ]
  not grep -q 'ops_SECRET_TOKEN' "$OPLOG/argv.log"
  grep -q 'ops_SECRET_TOKEN' "$OPLOG/stdin.log"
  grep -q '"category": "API_CREDENTIAL"' "$OPLOG/stdin.log"
  grep -q '"id": "credential"' "$OPLOG/stdin.log"
}

@test "op is always invoked with any forwarded service account token unset" {
  # Inside a provisioned directory OP_SERVICE_ACCOUNT_TOKEN is resolvable; a
  # read-only single-vault SA cannot create anything, so provisioning must
  # authenticate as the human.
  cat > "$STUB/op" <<'EOF'
#!/usr/bin/env bash
echo "TOKEN=${OP_SERVICE_ACCOUNT_TOKEN-unset}" >> "$OPLOG/argv.log"
case "$1 $2" in
  "user list") printf '[]' ;;
  "service-account create") echo '{"token":"t"}' ;;
  *) echo '{}' ;;
esac
EOF
  chmod +x "$STUB/op"
  OP_SERVICE_ACCOUNT_TOKEN=ops_FORWARDED run "$PROV" create lgat --yes
  grep -q 'TOKEN=unset' "$OPLOG/argv.log"
  not grep -q 'ops_FORWARDED' "$OPLOG/argv.log"
}

@test "create is idempotent: nothing already present is recreated" {
  printf 'vault:lgat\nvault:shared\nitem:lgat-sa-token\n' > "$OPLOG/existing"
  echo 'lgat-sa' > "$OPLOG/saname"
  printf 'sa:lgat-sa\n' >> "$OPLOG/existing"
  run "$PROV" create lgat --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Nothing to do."* ]]
  not grep -qE 'vault create|service-account create' "$OPLOG/argv.log"
}

@test "a service account response with no token is fatal and creates no item" {
  cat > "$STUB/op" <<'EOF'
#!/usr/bin/env bash
echo "op $*" >> "$OPLOG/argv.log"
case "$1 $2" in
  "user list") printf '[]' ;;
  "service-account create") echo '{"id":"s1"}' ;;   # no token field
  *) echo '{}' ;;
esac
EOF
  chmod +x "$STUB/op"
  run "$PROV" create lgat --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"no token"* ]]
  not grep -q 'item create' "$OPLOG/argv.log"
}

@test "rotate stores the replacement token before revoking the old account" {
  echo 'lgat-sa' > "$OPLOG/saname"
  printf 'sa:lgat-sa\n' > "$OPLOG/existing"
  run "$PROV" rotate lgat --yes
  [ "$status" -eq 0 ]
  local create_line revoke_line
  create_line=$(grep -n 'item create' "$OPLOG/argv.log" | head -1 | cut -d: -f1)
  revoke_line=$(grep -n 'user delete' "$OPLOG/argv.log" | head -1 | cut -d: -f1)
  [ -n "$create_line" ]
  [ -n "$revoke_line" ]
  [ "$create_line" -lt "$revoke_line" ]
}

@test "rotate refuses when there is no account to rotate" {
  run "$PROV" rotate lgat --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"no service account"* ]]
}

@test "remove removes item, account and vault, and leaves the shared vault" {
  echo 'lgat-sa' > "$OPLOG/saname"
  printf 'vault:lgat\nitem:lgat-sa-token\nsa:lgat-sa\n' > "$OPLOG/existing"
  run "$PROV" remove lgat --yes
  [ "$status" -eq 0 ]
  grep -q 'item delete lgat-sa-token' "$OPLOG/argv.log"
  grep -q 'user delete lgat-sa' "$OPLOG/argv.log"
  grep -q 'vault delete lgat' "$OPLOG/argv.log"
  not grep -q 'vault delete shared' "$OPLOG/argv.log"
  [[ "$output" == *"not reversible"* ]]
}

@test "link writes a fnox.toml that names the provider explicitly: opm's own, with vsm's default account" {
  cd "$BATS_TEST_TMPDIR"
  printf '[{"account":"roteoh","id":"ACC1","default":"false"},{"account":"personal","id":"ACC2","default":"true"}]\n' > "$OPLOG/vsm-accounts"
  run "$PROV" link lgat --yes
  [ "$status" -eq 0 ]
  # Every secret names its provider, so it keeps resolving through 1Password
  # if another provider is added to the file. Its name is opm's, never an account's.
  grep -q '^OP_SERVICE_ACCOUNT_TOKEN = { provider = "opm", value = "op://Private/lgat-sa-token/credential", env = false }' fnox.toml
  grep -qx '\[providers.opm\]' fnox.toml
  grep -qx 'account = "ACC2"' fnox.toml
  grep -qx 'vault   = "lgat"' fnox.toml
  grep -qx 'default_provider = "opm"' fnox.toml
  not grep -q 'providers.personal' fnox.toml
}

@test "link: the only account vsm has; with none, no account line and a warning" {
  cd "$BATS_TEST_TMPDIR"
  printf '[{"account":"roteoh","id":"ACC1","default":"false"}]\n' > "$OPLOG/vsm-accounts"
  run "$PROV" link lgat --yes
  grep -qx 'account = "ACC1"' fnox.toml
  rm "$OPLOG/vsm-accounts" fnox.toml
  run "$PROV" link lgat --yes
  [ "$status" -eq 0 ]
  not grep -q '^account' fnox.toml
  [[ "$output" == *"names no account"*"vsm init"* ]]
}

@test "link -n prints the same config" {
  cd "$BATS_TEST_TMPDIR"
  printf '[{"account":"roteoh","id":"ACC1","default":"true"}]\n' > "$OPLOG/vsm-accounts"
  run "$PROV" link lgat --yes -n
  [ "$status" -eq 0 ]
  [ ! -e fnox.toml ]
  [[ "$output" == *'[providers.opm]'*'account = "ACC1"'*'provider = "opm"'* ]]
}

@test "link will not clobber an existing config without --force" {
  cd "$BATS_TEST_TMPDIR"
  echo 'keep me' > fnox.toml
  run "$PROV" link lgat --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"already exists"* ]]
  [ "$(cat fnox.toml)" = "keep me" ]
  run "$PROV" link lgat --yes --force
  [ "$status" -eq 0 ]
  grep -q 'OP_SERVICE_ACCOUNT_TOKEN' fnox.toml
}

@test "status reports each piece" {
  printf 'vault:lgat\n' > "$OPLOG/existing"
  run "$PROV" status lgat
  [ "$status" -eq 0 ]
  [[ "$output" == *"vault lgat"$'\t'"present"$'\t'* ]]
  [[ "$output" == *"item lgat-sa-token"$'\t'"missing"$'\t'* ]]
  run "$PROV" status lgat --json
  [ "$(yq -p json -r '.[0] | [.check, .status] | join(",")' <<< "$output")" = "vault lgat,present" ]
  [ "$(yq -p json -r '.[2].check' <<< "$output")" = "service account lgat-sa" ]
}

@test "destroy revokes a rotated account, whose name is not literally <name>-sa" {
  # rotate() cannot reuse the old name while it exists, so it creates
  # <name>-sa-<timestamp>. Anything that looks an account up has to match that,
  # or destroy leaves a live credential behind.
  cat > "$STUB/op" <<'EOF'
#!/usr/bin/env bash
echo "op $*" >> "$OPLOG/argv.log"
case "$1 $2" in
  "user list") printf '[{"name":"lgat-sa-20260922120000"},{"name":"lgat-sandbox-sa"},{"name":"unrelated"}]' ;;
  "vault get") exit 0 ;;
  "item get")  exit 0 ;;
  *) ;;
esac
EOF
  chmod +x "$STUB/op"
  run "$PROV" destroy lgat --yes
  [ "$status" -eq 0 ]
  grep -q 'user delete lgat-sa-20260922120000' "$OPLOG/argv.log"
  # scope "lgat" must not sweep up the separate "lgat-sandbox" scope
  not grep -q 'user delete lgat-sandbox-sa' "$OPLOG/argv.log"
}

@test "status shows a rotated account under its real name" {
  cat > "$STUB/op" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "user list") printf '[{"name":"lgat-sa-20260922120000"}]' ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$STUB/op"
  run "$PROV" status lgat
  [[ "$output" == *"lgat-sa-20260922120000"* ]]
}

@test "the token item is tagged and records the scope's metadata" {
  # Vaults and service accounts cannot be tagged, so the token item is the only
  # thing `list` can query. It has to carry the tag and the scope details.
  run "$PROV" create lgat --yes
  [ "$status" -eq 0 ]
  grep -q '"op-provision"' "$OPLOG/stdin.log"
  grep -q '"lgat"' "$OPLOG/stdin.log"
  grep -q '"shared vault"' "$OPLOG/stdin.log"
  grep -q '"service account"' "$OPLOG/stdin.log"
  # metadata is not secret, but the credential still must not be in argv
  not grep -q 'ops_SECRET_TOKEN' "$OPLOG/argv.log"
}

@test "created vaults are stamped with a description, since they cannot be tagged" {
  run "$PROV" create lgat --yes
  grep -q 'vault create lgat --description op-provision: scope lgat' "$OPLOG/argv.log"
}

@test "list queries by tag and needs only two calls whatever the scope count" {
  cat > "$STUB/op" <<'EOF'
#!/usr/bin/env bash
echo "op $*" >> "$OPLOG/argv.log"
case "$1 $2" in
  "item list") printf '[{"id":"a"},{"id":"b"},{"id":"c"}]' ;;
  "item get")  cat >/dev/null
               printf '[{"id":"a","title":"lgat-sa-token","vault":{"name":"Private"},"fields":[{"id":"scope","value":"lgat"},{"id":"service_account","value":"lgat-sa"}]}]' ;;
esac
EOF
  chmod +x "$STUB/op"
  run "$PROV" list
  [ "$status" -eq 0 ]
  grep -q -- '--tags op-provision' "$OPLOG/argv.log"
  [[ "$output" == *"lgat"* ]]
  [[ "$output" == *"lgat-sa"* ]]
  [ "$(grep -c 'item list\|item get' "$OPLOG/argv.log")" -eq 2 ]
  run "$PROV" list --json
  [ "$output" = '[{"scope":"lgat","shared":null,"service_account":"lgat-sa","token_item":"lgat-sa-token","token_vault":"Private","provisioned":null}]' ]
  # the list flags: a pattern over SCOPE, a filter, --columns
  run "$PROV" list 'lg*' --columns=scope,token_vault
  [ "$output" = "lgat"$'\t'"Private" ]
  run "$PROV" list --token_vault=nope
  [ "$status" -eq 0 ]
  [[ "$output" != *lgat* ]]
}

@test "an option the command does not take is a usage error" {
  run "$PROV" list --force
  [ "$status" -eq 64 ]
  [[ "$output" == *"usage: opm list"* ]]
  run "$PROV" frobnicate
  [ "$status" -eq 64 ]
}

@test "list says something useful when nothing is provisioned" {
  cat > "$STUB/op" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in "item list") printf '[]' ;; esac
EOF
  chmod +x "$STUB/op"
  run "$PROV" list
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing tagged"* ]]
  [[ "$output" == *"create"* ]]
}

@test "list tolerates an item with no metadata fields" {
  # e.g. a token item created by hand before this convention existed
  cat > "$STUB/op" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "item list") printf '[{"id":"z"}]' ;;
  "item get")  cat >/dev/null
               printf '[{"id":"z","title":"legacy-sa-token","vault":{"name":"Private"},"fields":[{"id":"credential","value":"x"}]}]' ;;
esac
EOF
  chmod +x "$STUB/op"
  run "$PROV" list
  [ "$status" -eq 0 ]
  [[ "$output" == *"legacy"* ]]     # scope recovered from the title
}

@test "OPM_TAG overrides the marker tag" {
  OPM_TAG=mytag run "$PROV" create lgat --yes
  grep -q '"mytag"' "$OPLOG/stdin.log"
}

# --- settings (~/.config/opm/opm.env, opm.local.env) -------------------------

@test "opm.local.env sets the defaults; the environment wins; the old OP_* names are not read" {
  unset OPM_SHARED_VAULT OPM_SA_CREDENTIALS_VAULT
  mkdir -p "$XDG_CONFIG_HOME/opm"
  printf 'OPM_SHARED_VAULT=common\nOPM_SA_CREDENTIALS_VAULT=Tokens\n' > "$XDG_CONFIG_HOME/opm/opm.local.env"
  run "$PROV" create lgat --yes
  [ "$status" -eq 0 ]
  grep -q -- '--vault common:read_items' "$OPLOG/argv.log"
  grep -q -- 'item create .*--vault Tokens' "$OPLOG/argv.log"
  : > "$OPLOG/argv.log"
  OPM_SHARED_VAULT=fromenv run "$PROV" create lgat --yes
  grep -q -- '--vault fromenv:read_items' "$OPLOG/argv.log"
  : > "$OPLOG/argv.log"
  rm "$XDG_CONFIG_HOME/opm/opm.local.env"
  OP_SHARED_VAULT=old OP_SA_CREDENTIALS_VAULT=old run "$PROV" create lgat --yes
  grep -q -- '--vault shared:read_items' "$OPLOG/argv.log"
  not grep -q 'old' "$OPLOG/argv.log"
}

@test "OPM_TAG from opm.local.env names the tag; OP_PROVISION_TAG and OPM_PROVISION_TAG are not read" {
  mkdir -p "$XDG_CONFIG_HOME/opm"
  printf 'OPM_TAG=fromfile\n' > "$XDG_CONFIG_HOME/opm/opm.local.env"
  run "$PROV" create lgat --yes
  grep -q '"fromfile"' "$OPLOG/stdin.log"
  : > "$OPLOG/stdin.log"
  rm "$XDG_CONFIG_HOME/opm/opm.local.env"
  OP_PROVISION_TAG=old OPM_PROVISION_TAG=old run "$PROV" create lgat --yes
  not grep -q 'old' "$OPLOG/stdin.log"
  grep -q 'op-provision' "$OPLOG/stdin.log"
}

@test "opm config: list, set and get on a temp home (core's lib/anfs/config.sh)" {
  [[ -f "$HOME/.local/lib/anfs/config.sh" ]] || skip "this core's lib/anfs has no config.sh"
  mkdir -p "$XDG_CONFIG_HOME/opm"
  cp "$BATS_TEST_DIRNAME/../home/.config/opm/opm.env" "$XDG_CONFIG_HOME/opm/"
  run "$PROV" config list
  [ "$status" -eq 0 ]
  [[ "$output" == *"OPM_TAG"$'\t'"op-provision"$'\t'"default"* ]]
  run "$PROV" config set OPM_TAG=x-tag
  [ "$status" -eq 0 ]
  grep -qx "OPM_TAG=x-tag" "$XDG_CONFIG_HOME/opm/opm.local.env"
  run "$PROV" config show OPM_TAG
  [ "$output" = "x-tag" ]
}
