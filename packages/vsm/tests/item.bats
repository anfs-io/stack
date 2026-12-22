#!/usr/bin/env bats
# vsm item ls|add|mv against the plugin under test: the items of the declared vaults beside the
# fnox references to them, read from the person's fnox files (links into a source, as ppm makes
# them), never resolved. A value is never in an argument, the output or the plugin's argv.
# Run: bats packages/vsm/tests </dev/null

load helper

setup() {
  vsm_setup
  two_accounts
  std_accounts
  backend_vault ACC1ROTEOH rj-dev "anfs: user, dev"
  backend_vault ACC1ROTEOH rj-ops "anfs: user, ops"
  backend_vault ACC1ROTEOH old ""
  vsm_file vaults.yml <<'EOF'
# my vaults
- name: rj-dev
  account: roteoh
  kind: user
  purpose: dev
- name: rj-ops
  account: roteoh
  kind: user
  purpose: ops
EOF
  backend_item ACC1ROTEOH rj-dev ID-ANT Anthropic "$TEST_FIELD" sk-ant-SECRET1 username ""
  backend_item ACC1ROTEOH rj-dev ID-NV NVIDIA "$TEST_FIELD" nv-SECRET2
  backend_item ACC1ROTEOH rj-dev ID-GH github token ghp-SECRET3 "valid from" "2026-01-01"
  providers_current
}

# A fnox file of a package in source <dir> (stdin), linked into ~/.config/fnox as ppm would
# Usage: fnox_file <source dir> <package> <file>
fnox_file() {
  local f="$1/packages/$2/home/.config/fnox/$3"
  mkdir -p "${f%/*}" "$XDG_CONFIG_HOME/fnox"
  cat > "$f"
  ln -sf "$f" "$XDG_CONFIG_HOME/fnox/$3"
}

# The person's values: pi and nvim use Anthropic (one by title, one by id), one names a missing
# item, one is plain (its value must never show)
person_files() {
  fnox_file "$SRC" pi pi.toml <<EOF
# pi's keys
[secrets]
ANTHROPIC_API_KEY = { provider = "$(test_prov roteoh rj-dev)", value = "$(test_ref rj-dev Anthropic)", env = "exec" }
NVIDIA_API_KEY = { provider = "$(test_prov roteoh rj-dev)", value = "$(test_ref rj-dev NVIDIA)", env = "exec" }
GONE_KEY = { provider = "$(test_prov roteoh rj-dev)", value = "$(test_ref rj-dev Gone)", env = "exec" }
PLAIN = { provider = "plain", value = "plain-SECRET4" }
EOF
  fnox_file "$SRC" nvim nvim.toml <<EOF
[secrets]
AVANTE_ANTHROPIC_API_KEY = { provider = "$(test_prov roteoh rj-dev)", value = "$(test_ref rj-dev ID-ANT)", env = "exec" }
EOF
}

no_secret_in() {
  local s
  for s in SECRET1 SECRET2 SECRET3 SECRET4 SECRET9; do
    [[ "$1" != *"$s"* ]] || { echo "a value ($s) in: $1"; return 1; }
  done
}

# --- ls -------------------------------------------------------------------------------------------

@test "item ls: each item, its fields' names and who uses it; ok, unused, missing" {
  person_files
  run "$VSM" item ls
  [ "$status" -eq 0 ]
  [ "$output" = "Anthropic	ok	rj-dev	roteoh	$TEST_FIELD	2026-12-01T10:00:00Z	nvim.toml:AVANTE_ANTHROPIC_API_KEY pi.toml:ANTHROPIC_API_KEY
NVIDIA	ok	rj-dev	roteoh	$TEST_FIELD	2026-12-01T10:00:00Z	pi.toml:NVIDIA_API_KEY
github	unused	rj-dev	roteoh	token valid_from	2026-12-01T10:00:00Z	-
Gone	missing	rj-dev	roteoh	-	-	pi.toml:GONE_KEY" ]
  no_secret_in "$output"
  no_secret_in "$(plugin_argv)"
}

@test "item ls --json: the keys, fields and used_by as arrays; no value" {
  person_files
  run env -u ANFS_TABLE "$VSM" item ls --json
  [ "$status" -eq 0 ]
  no_secret_in "$output"
  [ "$(yq -p json -r '.[0] | keys | join(",")' <<< "$output")" = "item,status,vault,account,fields,updated,used_by,id,category" ]
  [ "$(yq -p json -o json -I0 '.[0].used_by' <<< "$output")" = '["nvim.toml:AVANTE_ANTHROPIC_API_KEY","pi.toml:ANTHROPIC_API_KEY"]' ]
  [ "$(yq -p json -o json -I0 '.[2].fields' <<< "$output")" = '["token","valid_from"]' ]
  [ "$(yq -p json -r '.[0].id + " " + .[0].category' <<< "$output")" = "ID-ANT $TEST_CATEGORY" ]
  [ "$(yq -p json -o json -I0 '.[3] | [.status, .fields, .id]' <<< "$output")" = '["missing",[],null]' ]
}

@test "item ls VAULT: that vault only; an undeclared one is 1; a missing vault is said and skipped" {
  backend_item ACC1ROTEOH rj-ops ID-OPS deploy "$TEST_FIELD" x-SECRET9
  run "$VSM" item ls rj-ops
  [ "$status" -eq 0 ]
  [ "$output" = "deploy	unused	rj-ops	roteoh	$TEST_FIELD	2026-12-01T10:00:00Z	-" ]
  run "$VSM" item ls old
  [ "$status" -eq 1 ]
  [[ "$output" == *"vault old is not in vaults.yml"* ]]
  cat >> "$SRC_FILES/vaults.yml" <<'EOF'
- name: rj-new
  account: roteoh
  kind: user
  purpose: dev
EOF
  run "$VSM" item ls
  [ "$status" -eq 0 ]
  [[ "$output" == *"vault rj-new: missing"* ]]
  [ "$(grep -c '	rj-ops	' <<< "$output")" = 1 ]
  # the standard filters
  run "$VSM" item ls --status=unused
  [ "$(grep -v "^vsm:" <<< "$output" | cut -f1 | xargs)" = "Anthropic NVIDIA github deploy" ]
}

# bats test_tags=vsm:ref-by-any-provider
@test "item ls: a reference through a provider vsm did not generate (a project's own) counts for every account of the type" {
  mkdir -p "$XDG_CONFIG_HOME/fnox"
  cat > "$XDG_CONFIG_HOME/fnox/git.toml" <<EOF
[secrets]
GH_TOKEN = { provider = "scope", value = "$(test_ref rj-dev github token)", env = "exec" }
[profiles.work.secrets]
GH_TOKEN = { provider = "$(test_prov roteoh rj-dev)", value = "$(test_ref rj-dev github token)" }
EOF
  run "$VSM" item ls rj-dev
  [ "$(field github 2)" = ok ]
  [ "$(field github 7)" = "git.toml:GH_TOKEN git.toml:profiles.work.GH_TOKEN" ]
}

@test "item ls --dir: a project's fnox.toml, with the real fnox" {
  fnox_on_path
  person_files
  mkdir -p "$HOME/proj/sub"
  cat > "$HOME/proj/fnox.toml" <<EOF
[secrets]
PROJ_KEY = { provider = "$(test_prov roteoh rj-dev)", value = "$(test_ref rj-dev github token)" }
EOF
  run "$VSM" item ls rj-dev --dir "$HOME/proj/sub"
  [ "$status" -eq 0 ]
  [ "$(field github 2)" = ok ]
  [ "$(field github 7)" = "~/proj/fnox.toml:PROJ_KEY" ]
  # without --dir, and run from the project: the person's files only
  cd "$HOME/proj/sub"
  run "$VSM" item ls rj-dev
  [ "$(field github 2)" = unused ]
  # a directory with no project config: nothing added, no warning
  run "$VSM" item ls rj-dev --dir "$HOME"
  [ "$status" -eq 0 ]
  [[ "$output" != *"fnox could not"* ]]
}

@test "item ls --dir: fnox missing is 69; not a directory is 64" {
  run "$VSM" item ls --dir "$HOME"
  [ "$status" -eq 69 ]
  [[ "$output" == *"fnox is not on PATH"* ]]
  run "$VSM" item ls --dir "$HOME/nosuch"
  [ "$status" -eq 64 ]
}

# --- add ------------------------------------------------------------------------------------------

@test "item add: the value from stdin, never in argv or the output; the reference printed" {
  run bash -c 'printf "%s\n" "new-SECRET9" | "$1" item add OpenAI --vault rj-dev -y' _ "$VSM"
  [ "$status" -eq 0 ]
  [[ "$output" == *"CREATE  item OpenAI in vault rj-dev (roteoh, $PT): $(test_ref rj-dev OpenAI)"* ]]
  [[ "$output" == *"Its reference: $(test_ref rj-dev OpenAI)"* ]]
  [[ "$output" == *"provider = \"$(test_prov roteoh rj-dev)\", value = \"$(test_ref rj-dev OpenAI)\", env = \"exec\""* ]]
  [[ "$output" == *"vsm secret add <NAME> --item OpenAI --vault rj-dev writes it"* ]]
  no_secret_in "$output"
  no_secret_in "$(plugin_argv)"
  # it reached the backend, the final newline dropped
  [ "$(backend_value ACC1ROTEOH rj-dev OpenAI)" = new-SECRET9 ]
  run "$VSM" item ls rj-dev
  [ "$(field OpenAI 2)" = unused ]
  [ "$(field OpenAI 5)" = "$TEST_FIELD" ]
}

@test "item add --field: the value in that field, and the reference names it" {
  run bash -c 'printf "%s" "tok-SECRET9" | "$1" item add gh2 --vault rj-dev --field token -y' _ "$VSM"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Its reference: $(test_ref rj-dev gh2 token)"* ]]
  [ "$(backend_value ACC1ROTEOH rj-dev gh2 token)" = tok-SECRET9 ]
}

@test "item add: refused without --vault, for an undeclared vault, a title there already, a / in it, no value" {
  run bash -c 'printf x-SECRET9 | "$1" item add OpenAI -y' _ "$VSM"
  [ "$status" -eq 64 ]
  run bash -c 'printf x-SECRET9 | "$1" item add OpenAI --vault old -y' _ "$VSM"
  [ "$status" -eq 1 ]
  [[ "$output" == *"vault old is not in vaults.yml"* ]]
  run bash -c 'printf x-SECRET9 | "$1" item add Anthropic --vault rj-dev -y' _ "$VSM"
  [ "$status" -eq 73 ]
  [[ "$output" == *"has an item titled Anthropic already"* ]]
  run bash -c 'printf x-SECRET9 | "$1" item add a/b --vault rj-dev -y' _ "$VSM"
  [ "$status" -eq 64 ]
  run bash -c 'printf "" | "$1" item add Empty --vault rj-dev -y' _ "$VSM"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no value given; nothing done"* ]]
  not backend_value ACC1ROTEOH rj-dev Empty
  no_secret_in "$(plugin_argv)"
}

@test "item add: -n changes nothing and reads no value; without a terminal it needs -y (77)" {
  run bash -c 'printf x-SECRET9 | "$1" item add OpenAI --vault rj-dev -n' _ "$VSM"
  [ "$status" -eq 0 ]
  [[ "$output" == *"-n: nothing changed"* ]]
  not backend_value ACC1ROTEOH rj-dev OpenAI
  run bash -c 'printf x-SECRET9 | "$1" item add OpenAI --vault rj-dev' _ "$VSM"
  [ "$status" -eq 77 ]
  not backend_value ACC1ROTEOH rj-dev OpenAI
}

@test "item add at a terminal: asked twice, hidden; two that differ: nothing done" {
  ANFS_TEST_TERMINAL=1 run "$VSM" item add OpenAI --vault rj-dev -y <<'EOF'
t-SECRET9
t-SECRET9
EOF
  [ "$status" -eq 0 ]
  [[ "$output" == *"Value for OpenAI (hidden):"* && "$output" == *"Again:"* ]]
  no_secret_in "$output"
  [ "$(backend_value ACC1ROTEOH rj-dev OpenAI)" = t-SECRET9 ]
  ANFS_TEST_TERMINAL=1 run "$VSM" item add Other --vault rj-dev -y <<'EOF'
a-SECRET9
b-SECRET9
EOF
  [ "$status" -eq 1 ]
  [[ "$output" == *"the two differ; nothing done"* ]]
  not backend_value ACC1ROTEOH rj-dev Other
}

@test "item add --trace: the value is not traced" {
  run bash -c 'printf "%s" "tr-SECRET9" | "$1" --trace item add Traced --vault rj-dev -y' _ "$VSM"
  [ "$status" -eq 0 ]
  [[ "$output" == *"+ "* ]]
  no_secret_in "$output"
  [ "$(backend_value ACC1ROTEOH rj-dev Traced)" = tr-SECRET9 ]
}

# --- mv -------------------------------------------------------------------------------------------

@test "item mv: the plan, the move, the source's references rewritten (layout kept), by hand outside" {
  person_files
  # another source's file, and a project's: vsm writes neither
  fnox_file "$XDG_DATA_HOME/anfs/sources/anfs/extensions" opencode opencode.toml <<EOF
[secrets]
ANTHROPIC_API_KEY = { provider = "$(test_prov roteoh rj-dev)", value = "$(test_ref rj-dev Anthropic)", env = "exec" }
EOF
  src_commit
  run "$VSM" item mv Anthropic --to rj-ops -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"MOVE    item Anthropic (ID-ANT): rj-dev -> rj-ops (roteoh, $PT)"* ]]
  [[ "$output" == *"REWRITE pi.toml: ANTHROPIC_API_KEY  $(test_change rj-dev rj-ops Anthropic)"* ]]
  [[ "$output" == *"REWRITE nvim.toml: AVANTE_ANTHROPIC_API_KEY  $(test_change rj-dev rj-ops ID-ANT '' '<new id>')"* ]]
  [[ "$output" == *"BY HAND opencode.toml: ANTHROPIC_API_KEY  $(test_change rj-dev rj-ops Anthropic)"* ]]
  [[ "$output" == *"-n: nothing changed"* ]]
  [ "$(backend_items ACC1ROTEOH rj-dev | head -1)" = "ID-ANT Anthropic" ]

  run "$VSM" item mv Anthropic --to rj-ops -y
  [ "$status" -eq 0 ]
  local newid
  newid=$(backend_items ACC1ROTEOH rj-ops | awk '$2 == "Anthropic" { print $1 }')
  [ -n "$newid" ]
  ! $TEST_MOVE_NEW_ID || [ "$newid" != ID-ANT ]
  not grep -q Anthropic <(backend_items ACC1ROTEOH rj-dev)
  # the value moved with it
  [ "$(backend_value ACC1ROTEOH rj-ops Anthropic)" = sk-ant-SECRET1 ]
  no_secret_in "$output"
  no_secret_in "$(plugin_argv)"
  # by title, and by id (the new one); everything else as it was
  [ "$(cat "$SRC/packages/pi/home/.config/fnox/pi.toml")" = "# pi's keys
[secrets]
ANTHROPIC_API_KEY = { provider = \"$(test_prov roteoh rj-ops)\", value = \"$(test_ref rj-ops Anthropic)\", env = \"exec\" }
NVIDIA_API_KEY = { provider = \"$(test_prov roteoh rj-dev)\", value = \"$(test_ref rj-dev NVIDIA)\", env = \"exec\" }
GONE_KEY = { provider = \"$(test_prov roteoh rj-dev)\", value = \"$(test_ref rj-dev Gone)\", env = \"exec\" }
PLAIN = { provider = \"plain\", value = \"plain-SECRET4\" }" ]
  grep -qF "value = \"$(test_ref rj-ops "$newid")\"" "$SRC/packages/nvim/home/.config/fnox/nvim.toml"
  # still links: the source's file was written, not ~/.config's link replaced
  [ -L "$XDG_CONFIG_HOME/fnox/pi.toml" ]
  [[ "$output" == *"Rewrote ~/.local/share/anfs/sources/me/anfs/packages/pi/home/.config/fnox/pi.toml"* ]]
  [[ "$output" == *"Commit it: git -C ~/.local/share/anfs/sources/me/anfs add packages/nvim/home/.config/fnox/nvim.toml packages/pi/home/.config/fnox/pi.toml"* ]]
  [[ "$output" == *"rewrite by hand: opencode.toml: ANTHROPIC_API_KEY  $(test_change rj-dev rj-ops Anthropic)"* ]]
  [[ "$output" == *"fnox daemon clear"* ]]
  grep -qF "$(test_ref rj-dev Anthropic)" "$XDG_DATA_HOME/anfs/sources/anfs/extensions/packages/opencode/home/.config/fnox/opencode.toml"
  # and now ls agrees
  run "$VSM" item ls
  [ "$(grep $'^Anthropic\tok\trj-ops' <<< "$output" | cut -f7)" = "nvim.toml:AVANTE_ANTHROPIC_API_KEY pi.toml:ANTHROPIC_API_KEY" ]
  # opencode's, not rewritten yet, names an item rj-dev no longer has
  [ "$(grep $'^Anthropic\tmissing\trj-dev' <<< "$output" | cut -f7)" = "opencode.toml:ANTHROPIC_API_KEY" ]
}

@test "item mv --dir: a project's reference is listed to rewrite by hand" {
  fnox_on_path
  mkdir -p "$HOME/proj"
  cat > "$HOME/proj/fnox.toml" <<EOF
[secrets]
PROJ_KEY = { provider = "$(test_prov roteoh rj-dev)", value = "$(test_ref rj-dev github token)" }
EOF
  run "$VSM" item mv github --to rj-ops --dir "$HOME/proj" -y
  [ "$status" -eq 0 ]
  [[ "$output" == *"BY HAND ~/proj/fnox.toml: PROJ_KEY  $(test_change rj-dev rj-ops github token)"* ]]
  grep -qF "$(test_ref rj-dev github token)" "$HOME/proj/fnox.toml"
}

@test "item mv: by id; nothing refers to it; the title in two vaults needs --from (2)" {
  backend_item ACC1ROTEOH rj-ops ID-NV2 NVIDIA "$TEST_FIELD" other-SECRET9
  run "$VSM" item mv ID-GH --to rj-ops -y
  [ "$status" -eq 0 ]
  [[ "$output" == *"(no fnox secret refers to it)"* ]]
  [[ "$output" != *"fnox daemon clear"* ]]
  backend_items ACC1ROTEOH rj-ops | grep -q ' github$'
  # to a vault vaults.yml does not declare: 1
  run "$VSM" item mv NVIDIA --to old -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"vault old is not in vaults.yml"* ]]
  cat >> "$SRC_FILES/vaults.yml" <<'EOF'
- name: old
  account: roteoh
  kind: user
  purpose: dev
EOF
  # NVIDIA is in rj-dev and rj-ops: which, --from says
  run "$VSM" item mv NVIDIA --to old -y
  [ "$status" -eq 2 ]
  [[ "$output" == *"item NVIDIA is in more than one vault: rj-dev (ID-NV), rj-ops (ID-NV2); pass --from"* ]]
  run "$VSM" item mv NVIDIA --to old --from rj-ops -y
  [ "$status" -eq 0 ]
  backend_items ACC1ROTEOH old | grep -q ' NVIDIA$'
  backend_items ACC1ROTEOH rj-dev | grep -q '^ID-NV NVIDIA$'
}

@test "item mv: refused when it is there already, the target has the title, it is nowhere, or no --to" {
  backend_item ACC1ROTEOH rj-ops ID-GH2 github token x-SECRET9
  run "$VSM" item mv NVIDIA --to rj-dev -y
  [ "$status" -eq 73 ]
  [[ "$output" == *"item NVIDIA is in vault rj-dev already"* ]]
  run "$VSM" item mv github --to rj-ops --from rj-dev -y
  [ "$status" -eq 73 ]
  [[ "$output" == *"vault rj-ops has an item titled github already"* ]]
  run "$VSM" item mv nosuch --to rj-ops -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"no item nosuch in a declared vault of roteoh"* ]]
  run "$VSM" item mv github -y
  [ "$status" -eq 64 ]
  run "$VSM" item mv github --to rj-dev --from rj-dev -y
  [ "$status" -eq 64 ]
  # without a terminal the move needs -y (77)
  run "$VSM" item mv NVIDIA --to rj-ops
  [ "$status" -eq 77 ]
  backend_items ACC1ROTEOH rj-dev | grep -q '^ID-NV NVIDIA$'
}
