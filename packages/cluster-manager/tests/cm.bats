#!/usr/bin/env bats
# cm — offline: a temp HOME, sites in a temp CM_SITES_DIR, keys made with the real ssh-keygen,
# agents in the test's own runtime dir, layers as stand-ins.
#
#   bats packages/cluster-manager/tests </dev/null

bats_require_minimum_version 1.5.0
unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

setup() {
  CM="$BATS_TEST_DIRNAME/../home/.local/bin/cm"
  CM_LIB="$BATS_TEST_DIRNAME/../home/.local/lib/cm"
  local lib="${ANFS_TEST_LIB:-$HOME/.local/lib/anfs}"
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" && -f "$lib/cli.sh" ]] || skip "anfs's libraries are not installed at $lib"
  mkdir -p "$BATS_TEST_TMPDIR/home/.local/lib"
  ln -s "$(cd "$lib" && pwd -P)" "$BATS_TEST_TMPDIR/home/.local/lib/anfs"
  HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset CM_SITE CM_SITES_DIR CM_SSH_PRIVATE_KEY CM_AGENT_LIFETIME CM_LIB_DIR ANFS_DEBUG ANFS_JSON
  unset CM_CONFIG_HOME CM_DATA_HOME CM_STATE_HOME CM_CACHE_HOME
  export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  export ANFS_LOG=off ANFS_TABLE=tsv
  # the sites' agents: the test's own runtime dir, never the operator's
  export CM_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"
  mkdir -p "$BATS_TEST_TMPDIR/stubs"
  export PATH="$BATS_TEST_TMPDIR/stubs:$PATH"
  SITES="$HOME/sites"
  mkdir -p "$SITES"
  export CM_SITES_DIR="$SITES"
  cd "$HOME"
}

# The agents a test started are stopped
teardown() {
  local f
  for f in "$CM_RUNTIME_DIR"/*/agent.pid; do
    [[ -f "$f" ]] && kill "$(cat "$f")" 2>/dev/null || true
  done
}

# A site: <name> [display name] [lan]
site() {
  local d="$SITES/$1"
  mkdir -p "$d/inventory/group_vars"
  printf 'name: "%s"\nchm: ">=0.2"\n' "${2:-Site $1}" > "$d/cm.yml"
  printf 'all:\n  hosts:\n    bp1: {mac_address: "88:A2:9E:A1:59:2A", target_ip: 10.9.1.11, role: backplane, os: raspios}\n' > "$d/inventory/hosts.yml"
  printf 'lan_cidr: %s\nsite_index: %s\nsite_domain: %s.rws.internal\n' "${3:-10.9.1.0/24}" "${4:-0}" "$1" > "$d/inventory/group_vars/all.yml"
}

# A site with its key made
keyed_site() {
  site "$@"
  run "$CM" site key --generate "$1"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

# The library, sourced into a bash of its own after anfs's, running <script>
lib() {
  run bash -c 'set -euo pipefail
    source "$HOME/.local/lib/anfs/bash.sh"; source "$HOME/.local/lib/anfs/paths.sh"
    source "$ANFS_LIB_DIR/log.sh"; source "$ANFS_LIB_DIR/cli.sh"; source "$ANFS_LIB_DIR/table.sh"
    CLI_TOOL=xm
    CM_LIB_DIR="'"$CM_LIB"'"
    source "$CM_LIB_DIR/sh/cm.sh"
    '"$1"
}

# A stand-in layer: ~/.local/lib/cm.d/<package>/layer and its tool on PATH, printing <json>
# (the site it was asked for in place of @SITE@); exit <rc>
layer() {
  local pkg="$1" tool="$2" order="$3" title="$4" json="$5" rc="${6:-0}"
  mkdir -p "$HOME/.local/lib/cm.d/$pkg"
  printf '# %s registers with cm\nCM_LAYER_TOOL=%s\nCM_LAYER_ORDER=%s\nCM_LAYER_TITLE="%s"\n' "$tool" "$tool" "$order" "$title" \
    > "$HOME/.local/lib/cm.d/$pkg/layer"
  cat > "$BATS_TEST_TMPDIR/stubs/$tool" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$*" > "\$HOME/$tool-args"
[[ "\$1" == status && " \$* " == *" --json "* ]] || exit 64
site=""; while [[ \$# -gt 0 ]]; do [[ "\$1" != --site ]] || site="\$2"; shift; done
(( $rc == 0 )) || { echo "$tool: something broke" >&2; exit $rc; }
json='$json'
printf '%s\n' "\${json//@SITE@/\$site}"
SH
  chmod +x "$BATS_TEST_TMPDIR/stubs/$tool"
}

@test "help lists the commands; an unknown one is a usage error; --version is the package's" {
  run "$CM" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"status "* && "$output" == *"site <list|show|key|agent|new>"* && "$output" == *"CM_SITES_DIR"* ]]
  [[ "$output" == *"config"* ]]
  run "$CM" bogus
  [ "$status" -eq 64 ]
  run "$CM" --version
  [ "$status" -eq 0 ]
  [[ "$output" == "cm $(sed -n 's/^version: *//p' "$BATS_TEST_DIRNAME/../package.yml")" ]]
}

@test "every summary is a line that stands alone, the details after a blank line (core's rule)" {
  local name summary first bad=""
  while IFS=$'\t' read -r -d '' name summary; do
    first="${summary%%$'\n'*}"
    (( ${#first} < 72 )) || bad+="$name: ${#first} characters"$'\n'
    [[ "$summary" != *$'\n'* || "${summary#*$'\n'}" == $'\n'* ]] || bad+="$name: no blank line"$'\n'
  done < <("$CM" __summaries)
  [ -z "$bad" ] || { printf '%s' "$bad"; false; }
}

@test "completion: the commands and the site group's" {
  run "$CM" __complete ""
  [[ "$output" == *status* && "$output" == *site* && "$output" == *config* ]]
  run "$CM" __complete site ""
  [[ "$output" == *new* && "$output" == *key* && "$output" == *agent* && "$output" == *show* ]]
}

@test "site ls: each site with its status, name and LAN; the default one marked in --json" {
  site sg "RJ - SG" 172.31.1.0/24
  site roc "RJ - US - ROC" 172.31.9.0/24
  rm "$SITES/roc/inventory/hosts.yml"
  run "$CM" site ls
  [ "$status" -eq 0 ]
  [[ "$output" == *$'roc\tno inventory\tRJ - US - ROC\t172.31.9.0/24'* ]]
  [[ "$output" == *$'sg\tok\tRJ - SG\t172.31.1.0/24'* ]]
  cd "$SITES/sg/inventory"
  run env -u ANFS_TABLE "$CM" site ls --json
  [ "$(echo "$output" | yq -p json '.[] | select(.site == "sg") | .current')" = true ]
  [ "$(echo "$output" | yq -p json '.[] | select(.site == "roc") | .current')" = false ]
  unset CM_SITES_DIR
  cd "$HOME"
  run "$CM" site ls
  [[ "$output" == *"CM_SITES_DIR is not set"* ]]
}

@test "the site: the argument, else --site, else CM_SITE, else the directory it is run in, else the only one" {
  site sg
  run "$CM" site show --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .site)" = sg ]          # the only one
  site roc
  run "$CM" site show
  [ "$status" -eq 2 ]                                        # several, none chosen
  [[ "$output" == *"several sites (roc, sg)"* ]]
  run "$CM" site show roc --json
  [ "$(echo "$output" | yq -p json .site)" = roc ]         # the argument
  run "$CM" status --site roc --json
  [ "$(echo "$output" | yq -p json .site)" = roc ]         # --site
  CM_SITE=sg run "$CM" site show --json
  [ "$(echo "$output" | yq -p json .site)" = sg ]          # CM_SITE
  cd "$SITES/roc/inventory/group_vars"
  run "$CM" site show --json
  [ "$(echo "$output" | yq -p json .site)" = roc ]         # the directory
  CM_SITE=sg run "$CM" site show --json
  [ "$(echo "$output" | yq -p json .site)" = sg ]          # CM_SITE before the directory
  run "$CM" site show sg --json
  [ "$(echo "$output" | yq -p json .site)" = sg ]          # the argument before the directory
  CM_SITE=roc run "$CM" status --site sg --json
  [ "$(echo "$output" | yq -p json .site)" = sg ]          # --site before CM_SITE
  run "$CM" site show nope
  [ "$status" -eq 1 ]
  run "$CM" site show NOPE
  [ "$status" -eq 64 ]
}

@test "CM_SITE from cm.local.env; no CM_SITES_DIR: the site is still found from the directory" {
  site sg
  site roc
  mkdir -p "$XDG_CONFIG_HOME/cm"
  echo "CM_SITE=roc" > "$XDG_CONFIG_HOME/cm/cm.local.env"
  run "$CM" site show --json
  [ "$(echo "$output" | yq -p json .site)" = roc ]
  rm "$XDG_CONFIG_HOME/cm/cm.local.env"
  unset CM_SITES_DIR
  cd "$SITES/sg"
  run "$CM" site show --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .site)" = sg ]
  cd "$HOME"
  run "$CM" site show
  [ "$status" -eq 1 ]
  [[ "$output" == *"CM_SITES_DIR is not set"* ]]
}

@test "site show: its files, state, discovery, key and agent" {
  site sg "RJ - SG"
  run "$CM" site show
  [ "$status" -eq 0 ]
  [[ "$output" == *"sg (RJ - SG)"* && "$output" == *"(1 hosts)"* && "$output" == *"none yet (chm device discover)"* ]]
  [[ "$output" == *"Services:   ~/sites/sg/services.yml (none yet)"* ]]
  [[ "$output" == *"State:      ~/.local/state/cm/sg"* && "$output" == *"Data:       ~/.local/share/cm/sg"* ]]
  [[ "$output" == *"Agent:      not running"* ]]
  mkdir -p "$XDG_STATE_HOME/cm/sg"
  echo "all: {}" > "$XDG_STATE_HOME/cm/sg/discovered.yml"
  printf 'services:\n  router: {kind: vyos}\n' > "$SITES/sg/services.yml"
  run "$CM" site show --json
  [ "$(echo "$output" | yq -p json .services)" = 1 ]
  [ "$(echo "$output" | yq -p json .discovered_age)" = "0 min" ]
  [ "$(echo "$output" | yq -p json .key_source)" = none ]
}

@test "site key: none; --generate -n makes nothing; --generate makes the file and authorizes it; never twice" {
  site sg
  run "$CM" site key
  [ "$status" -eq 1 ]
  [[ "$output" == *"none: cm site key --generate makes ~/.local/share/cm/sg/ssh/id_ed25519"* ]]
  run "$CM" site key --generate -n
  [ "$status" -eq 0 ]
  [ ! -e "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519" ]
  [ ! -e "$SITES/sg/ssh/authorized_keys" ]
  run "$CM" site key --generate
  [ "$status" -eq 0 ]
  [ -f "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519" ]
  [ "$(stat -c %a "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519")" = 600 ]
  [ "$(stat -c %a "$XDG_DATA_HOME/cm/sg/ssh")" = 700 ]
  grep -q "cm@sg" "$SITES/sg/ssh/authorized_keys"
  [[ "$output" == *"in the site's ssh/authorized_keys (1 keys)"* ]]
  run "$CM" site key --generate
  [ "$status" -eq 0 ]
  [ "$(grep -c . "$SITES/sg/ssh/authorized_keys")" -eq 1 ]
}

@test "site key: a key the site does not allow is refused, so the tools cannot lock themselves out" {
  site sg
  mkdir -p "$SITES/sg/ssh" "$XDG_DATA_HOME/cm/sg/ssh"
  ssh-keygen -q -t ed25519 -N "" -C other -f "$HOME/other"
  cat "$HOME/other.pub" > "$SITES/sg/ssh/authorized_keys"
  ssh-keygen -q -t ed25519 -N "" -C mine -f "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519"
  run "$CM" site key
  [ "$status" -eq 1 ]
  [[ "$output" == *"NOT in the site's ssh/authorized_keys"* ]]
  { echo "# operators"; echo "from=\"10.0.0.0/8\" $(cat "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519.pub")"; } >> "$SITES/sg/ssh/authorized_keys"
  run "$CM" site key --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .authorized)" = true ]
  [ "$(echo "$output" | yq -p json .keys)" = 2 ]
}

@test "site key: CM_SSH_PRIVATE_KEY wins over the file, and never reaches the output" {
  site sg
  mkdir -p "$SITES/sg/ssh"
  ssh-keygen -q -t ed25519 -N "" -C env -f "$HOME/envkey"
  cat "$HOME/envkey.pub" > "$SITES/sg/ssh/authorized_keys"
  CM_SSH_PRIVATE_KEY="$(cat "$HOME/envkey")" run "$CM" site key --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .source)" = env ]
  [[ "$output" != *"PRIVATE KEY"* ]]
  CM_SSH_PRIVATE_KEY="not a key" run "$CM" site key
  [ "$status" -eq 1 ]
  [[ "$output" == *"CM_SSH_PRIVATE_KEY is not a private key"* ]]
}

@test "site new: the whole site from the skeleton and the options; refused when it exists; -n makes nothing" {
  site sg "RJ - SG" 172.31.1.0/24
  run "$CM" site new roc -n --lan 172.31.9.0/24 --gateway 172.31.9.1
  [ "$status" -eq 0 ]
  [[ "$output" == *"index    1"* && "$output" == *"domain   roc.rws.internal"* && "$output" == *"pool     172.31.9.200-172.31.9.254"* ]]
  [ ! -e "$SITES/roc" ]
  run "$CM" site new roc --name "RJ - US - ROC" --lan 172.31.9.0/24 --gateway 172.31.9.1 --storage 172.31.10.0/24
  [ "$status" -eq 0 ]
  gv="$SITES/roc/inventory/group_vars/all.yml"
  [ "$(yq .tenant_supernet "$gv")" = 10.1.0.0/16 ]
  [ "$(yq .storage_cidr "$gv")" = 172.31.10.0/24 ]
  [ "$(yq .lan_dns[0] "$gv")" = 172.31.9.1 ]
  [ "$(yq .ip_blocks.node[0] "$gv")" = 100 ]
  [ "$(yq '.ansible_user' "$gv")" = '{{ automation_user }}' ]
  [ "$(yq .name "$SITES/roc/cm.yml")" = "RJ - US - ROC" ]
  [ "$(yq .cm "$SITES/roc/cm.yml")" = ">=$(sed -n 's/^version: *//p' "$BATS_TEST_DIRNAME/../package.yml")" ]
  [ "$(yq '.chm | type' "$SITES/roc/cm.yml")" = '!!str' ]
  [ "$(yq .discover.max_age_minutes "$SITES/roc/cm.yml")" = 10 ]
  [ ! -e "$SITES/roc/cim.yml" ]
  [ "$(yq '.services' "$SITES/roc/services.yml")" = "{}" ]
  grep -q 'csm service kinds' "$SITES/roc/services.yml"
  [ -f "$SITES/roc/ssh/authorized_keys" ]
  [ "$(yq '.all.hosts' "$SITES/roc/inventory/hosts.yml")" = "{}" ]
  [ "$(yq .plugin "$SITES/roc/inventory/zz-groups.yml")" = ansible.builtin.constructed ]
  [ -f "$SITES/roc/inventory/group_vars/truenas.yml" ]
  ! grep -rqw cim "$SITES/roc"
  run "$CM" site ls
  [[ "$output" == *$'roc\tok\tRJ - US - ROC\t172.31.9.0/24'* ]]
  run "$CM" site new roc --lan 172.31.9.0/24 --gateway 172.31.9.1
  [ "$status" -eq 73 ]
  # a new site's key: none authorized yet, then made
  run "$CM" site key --generate roc
  [ "$status" -eq 0 ]
  [ "$(grep -cv '^#' "$SITES/roc/ssh/authorized_keys")" -eq 1 ]
}

@test "site new refuses a bad name, a gateway outside the LAN, and no domain to default to" {
  run "$CM" site new Bad --lan 10.0.0.0/24 --gateway 10.0.0.1 --domain x.internal
  [ "$status" -eq 64 ]
  run "$CM" site new lab --lan 10.0.0.0/24 --gateway 10.9.9.1 --domain x.internal
  [ "$status" -eq 64 ]
  [[ "$output" == *"--gateway is needed, an address in 10.0.0.0/24"* ]]
  run "$CM" site new lab --lan 10.0.0.0/24 --gateway 10.0.0.1
  [ "$status" -eq 64 ]
  [[ "$output" == *"--domain is needed"* ]]
  unset CM_SITES_DIR
  run "$CM" site new lab --lan 10.0.0.0/24 --gateway 10.0.0.1 --domain x.internal
  [ "$status" -eq 1 ]
  [[ "$output" == *"CM_SITES_DIR is not set"* ]]
}

@test "site new -i offers each default, and Enter takes it" {
  site sg "RJ - SG" 172.31.1.0/24
  run bash -c "printf '\n\n\n\n\n\n\n\n\n\n' | ANFS_TEST_TERMINAL=1 '$CM' site new lab -i -n --lan 10.7.0.0/24 --gateway 10.7.0.1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"(INDEX) [1]"* && "$output" == *"(DOMAIN) [lab.rws.internal]"* ]]
  [[ "$output" == *"pool     10.7.0.200-10.7.0.254"* ]]
}

@test "site agent: loads the site key for its lifetime, says how long is left, --stop takes it out" {
  keyed_site sg
  run "$CM" site agent --status
  [ "$status" -eq 1 ]
  [[ "$output" == *"not running"* ]]
  CM_AGENT_LIFETIME=2h run "$CM" site agent
  [ "$status" -eq 0 ]
  [[ "$output" == *"the site key loaded, 1h 59m left"* || "$output" == *"the site key loaded, 2h 00m left"* ]]
  sock="$CM_RUNTIME_DIR/sg/agent.sock"
  [ -S "$sock" ]
  [ "$(SSH_AUTH_SOCK="$sock" ssh-add -l | grep -c .)" -eq 1 ]
  [ "$(stat -c %a "$XDG_STATE_HOME/cm/sg/ssh")" = 700 ]
  [ "$(stat -c %a "$CM_RUNTIME_DIR/sg")" = 700 ]
  grep -q " cm@sg$" "$XDG_STATE_HOME/cm/sg/ssh/site.pub"
  run "$CM" site agent --status --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .agent)" = running ]
  run "$CM" site agent
  [ "$(SSH_AUTH_SOCK="$sock" ssh-add -l | grep -c .)" -eq 1 ]   # loaded once
  run "$CM" site agent --stop
  [ "$status" -eq 0 ]
  [ ! -e "$sock" ]
  run "$CM" site agent --status
  [ "$status" -eq 1 ]
}

@test "site agent: another key in it is replaced by the site's; no key is 69; the live runtime dir is refused" {
  site sg
  run "$CM" site agent
  [ "$status" -eq 69 ]
  [[ "$output" == *"sg has no key: cm site key --generate makes one"* ]]
  run "$CM" site key --generate sg
  run "$CM" site agent
  sock="$CM_RUNTIME_DIR/sg/agent.sock"
  ssh-keygen -q -t ed25519 -N "" -f "$HOME/stray"
  SSH_AUTH_SOCK="$sock" ssh-add -D >/dev/null 2>&1
  SSH_AUTH_SOCK="$sock" ssh-add -q "$HOME/stray"
  run "$CM" site agent
  [ "$(SSH_AUTH_SOCK="$sock" ssh-add -l | grep -c .)" -eq 1 ]
  SSH_AUTH_SOCK="$sock" ssh-add -l | grep -q "$(ssh-keygen -lf "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519.pub" | awk '{ print $2 }')"
  CM_RUNTIME_DIR="/tmp/cm-$(id -u)" run "$CM" site agent
  [ "$status" -eq 1 ]
  [[ "$output" == *"refusing /tmp/cm-$(id -u) under a test"* ]]
  [ -n "${XDG_RUNTIME_DIR:-}" ] || return 0
  CM_RUNTIME_DIR="$XDG_RUNTIME_DIR/cm" run "$CM" site agent --status
  [ "$status" -eq 1 ]
  [[ "$output" == *"refusing"* ]]
}

@test "status, no layer installed: the key, the agent, the site's own steps, and says so" {
  site sg "RJ - SG"
  run "$CM" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"site sg (RJ - SG)"* && "$output" == *"key    none"* && "$output" == *"agent  not running"* ]]
  [[ "$output" == *"no layers installed"* ]]
  [[ "$output" == *"next: cm site key --generate"* ]]
  run "$CM" site key --generate
  run "$CM" status
  [[ "$output" == *"next: cm site agent"* ]]
  run "$CM" site agent
  run "$CM" status --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .agent)" = running ]
  [ "$(echo "$output" | yq -p json '.layers | length')" = 0 ]
  [[ "$(echo "$output" | yq -p json .next)" == "nothing here: no layer is installed"* ]]
  [ "$(echo "$output" | yq -p json .next_command)" = "" ]
}

@test "status with layers: each one's status --json, in order, and the one next thing across them" {
  keyed_site sg
  run "$CM" site agent
  layer cluster-service-manager ym 20 services '{"tool":"ym","title":"services","site":"@SITE@","summary":"1 planned","counts":{"planned":1},"next":"ym service apply router","next_command":"ym service apply router"}'
  layer cluster-host-manager xm 10 hosts '{"tool":"xm","title":"hosts","site":"@SITE@","counts":{"online":2,"changed":1},"next":"xm host update t1 (its entry changed)","next_command":"xm host update t1"}'
  run "$CM" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"hosts     xm   2 online · 1 changed"* ]]           # no summary: made from the counts
  [[ "$output" == *"next: xm host update t1 (its entry changed)"* ]]
  [[ "$output" == *"services  ym   1 planned"* ]]
  [[ "$output" == *$'\nnext: xm host update t1 (its entry changed)'* ]]   # the lowest order's
  [[ "$output" != *"no layers installed"* ]]
  [ "$(cat "$HOME/xm-args")" = "status --json --site sg" ]
  run "$CM" status --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json '.layers[0].tool')" = xm ]
  [ "$(echo "$output" | yq -p json '.layers[0].counts.online')" = 2 ]
  [ "$(echo "$output" | yq -p json '.layers[1].tool')" = ym ]
  [ "$(echo "$output" | yq -p json '.layers[1].status')" = ok ]
  [ "$(echo "$output" | yq -p json .next_command)" = "xm host update t1" ]
  # the first layer has nothing to do: the next one's next
  layer cluster-host-manager xm 10 hosts '{"tool":"xm","counts":{"online":3},"next":"","next_command":""}'
  run "$CM" status --json
  [ "$(echo "$output" | yq -p json .next_command)" = "ym service apply router" ]
  # the site's own steps come first
  run "$CM" site agent --stop
  run "$CM" status --json
  [ "$(echo "$output" | yq -p json .next_command)" = "cm site agent" ]
}

@test "status: a layer that fails, or is not on PATH, is shown so; the others still are" {
  keyed_site sg
  run "$CM" site agent
  layer cluster-host-manager xm 10 hosts '{}' 1
  layer cluster-service-manager ym 20 services '{"counts":{"planned":1},"next":"ym service apply router","next_command":"ym service apply router"}'
  mkdir -p "$HOME/.local/lib/cm.d/cluster-tenant-manager"
  printf 'CM_LAYER_TOOL=zm\nCM_LAYER_ORDER=30\nCM_LAYER_TITLE=tenants\n' > "$HOME/.local/lib/cm.d/cluster-tenant-manager/layer"
  mkdir -p "$HOME/.local/lib/cm.d/broken"
  printf 'CM_LAYER_TOOL=bad\nCM_LAYER_ORDER=soon\n' > "$HOME/.local/lib/cm.d/broken/layer"
  run "$CM" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"hosts     xm   failed: xm: something broke"* ]]
  [[ "$output" == *"tenants   zm   missing: zm is registered"* ]]
  [[ "$output" == *"broken/layer: CM_LAYER_TOOL and a numeric CM_LAYER_ORDER are needed"* ]]
  [[ "$output" == *$'\nnext: ym service apply router'* ]]
  run --separate-stderr "$CM" status --json
  [ "$(echo "$output" | yq -p json '.layers | length')" = 3 ]
  [ "$(echo "$output" | yq -p json '.layers[2].status')" = missing ]
}

@test "the library: sourcing it defines functions only, every name of the contract, and no command" {
  lib 'declare -F | awk "{ print \$3 }"'
  [ "$status" -eq 0 ]
  local f missing=""
  for f in cm_paths cm_site cm_site_dirs cm_site_default cm_tool_state cm_tool_data cm_yq cm_require_yq cm_conf \
      cm_key_resolve cm_key_file cm_key_generate cm_key_summary \
      cm_agent_paths cm_agent_state cm_agent_ensure cm_agent_require cm_agent_stop cm_agent_summary cm_agent_left \
      cm_hosts_publish cm_hosts_published cm_layers cm_age; do
    grep -qx "$f" <<< "$output" || missing+=" $f"
  done
  [ -z "$missing" ] || { echo "missing:$missing"; false; }
  ! grep -q '^cmd_' <<< "$output"
  ! grep -q '^complete_' <<< "$output"
  # nothing printed, nothing made, no command declared
  lib 'echo "commands: ${#CLI_NAMES[@]}"'
  [ "$output" = "commands: 0" ]
  [ ! -e "$XDG_STATE_HOME/cm" ]
}

@test "the library: cm_site's variables, cm_tool_state made, cm_tool_data, cm_conf; several is 2" {
  site sg "RJ - SG"
  lib 'cm_site sg; printf "%s\n" "$SITE_NAME" "$SITE_DIR" "$SITE_CONF" "$SITE_INV" "$SITE_SERVICES" "$SITE_STATE" "$SITE_DATA" "$SITE_DISCOVERED"
       cm_tool_state chm; cm_tool_data chm; cm_conf .name; echo "$CM_RUNTIME"'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = sg ]
  [ "${lines[1]}" = "$SITES/sg" ]
  [ "${lines[2]}" = "$SITES/sg/cm.yml" ]
  [ "${lines[3]}" = "$SITES/sg/inventory" ]
  [ "${lines[4]}" = "$SITES/sg/services.yml" ]
  [ "${lines[5]}" = "$XDG_STATE_HOME/cm/sg" ]
  [ "${lines[6]}" = "$XDG_DATA_HOME/cm/sg" ]
  [ "${lines[7]}" = "$XDG_STATE_HOME/cm/sg/discovered.yml" ]
  [ "${lines[8]}" = "$XDG_STATE_HOME/cm/sg/chm" ]
  [ "${lines[9]}" = "$XDG_DATA_HOME/cm/chm" ]
  [ "${lines[10]}" = "RJ - SG" ]
  [ "${lines[11]}" = "$CM_RUNTIME_DIR" ]
  [ -d "$XDG_STATE_HOME/cm/sg/chm" ]
  site roc
  lib 'cm_site'
  [ "$status" -eq 2 ]
  [[ "$output" == *"run xm inside a site's directory"* ]]
  # cm's settings reach a tool that sources the library: from cm.local.env
  mkdir -p "$XDG_CONFIG_HOME/cm"
  printf 'CM_SITE=roc\nCM_AGENT_LIFETIME=30m\n' > "$XDG_CONFIG_HOME/cm/cm.local.env"
  lib 'cm_site; echo "$SITE_NAME $CM_AGENT_LIFETIME"'
  [ "$output" = "roc 30m" ]
}

@test "the library: cm_agent_require is 69 until the agent has the key, saying cm site agent" {
  keyed_site sg
  lib 'cm_site sg; cm_agent_require'
  [ "$status" -eq 69 ]
  [[ "$output" == *"cm site agent"* ]]
  run "$CM" site agent
  lib 'cm_site sg; cm_agent_require; echo "$SSH_AUTH_SOCK"; ssh-add -l | grep -c .'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$CM_RUNTIME_DIR/sg/agent.sock" ]
  [ "${lines[1]}" = 1 ]
}

@test "published hosts: cm_hosts_publish installs a tool's file; cm_hosts_published lists every tool's" {
  site sg
  printf 'hosts:\n  vyos1: {address: 172.31.1.41, mac: "BC:24:11:00:00:41"}\n  dns1: {address: 172.31.1.42}\n' > "$HOME/csm-hosts.yml"
  printf 'hosts:\n  t1: {address: 10.0.0.5, mac: "BC:24:11:00:00:05"}\n' > "$HOME/ctm-hosts.yml"
  lib 'cm_site sg; cm_hosts_publish csm "$HOME/csm-hosts.yml"; cm_hosts_publish ctm "$HOME/ctm-hosts.yml"; cm_hosts_published'
  [ "$status" -eq 0 ]
  [ -f "$XDG_STATE_HOME/cm/sg/hosts.d/csm.yml" ]
  [ "${lines[0]}" = "vyos1 172.31.1.41 BC:24:11:00:00:41 csm" ]
  [ "${lines[1]}" = "dns1 172.31.1.42 - csm" ]
  [ "${lines[2]}" = "t1 10.0.0.5 BC:24:11:00:00:05 ctm" ]
  # published again: replaced, not added to
  printf 'hosts: {}\n' > "$HOME/csm-hosts.yml"
  lib 'cm_site sg; cm_hosts_publish csm "$HOME/csm-hosts.yml"; cm_hosts_published'
  [ "$output" = "t1 10.0.0.5 BC:24:11:00:00:05 ctm" ]
  # not a hosts file: refused, the published one kept
  printf 'vms: []\n' > "$HOME/bad.yml"
  lib 'cm_site sg; cm_hosts_publish ctm "$HOME/bad.yml"'
  [ "$status" -eq 1 ]
  [[ "$output" == *"is not a hosts file"* ]]
  grep -q t1 "$XDG_STATE_HOME/cm/sg/hosts.d/ctm.yml"
  lib 'cm_site sg; cm_hosts_publish "Bad Tool" "$HOME/ctm-hosts.yml"'
  [ "$status" -eq 1 ]
  # cm status counts them
  run "$CM" status
  [[ "$output" == *"hosts the tools published: 1"* ]]
}

@test "cm_layers: order tool title, by order" {
  layer b ym 20 "the services" '{}'
  layer a xm 10 hosts '{}'
  lib 'cm_layers'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "10 xm hosts" ]
  [ "${lines[1]}" = "20 ym the services" ]
}

@test "config: the settings, from cm.env (core's lib/anfs/config.sh)" {
  [[ -f "$HOME/.local/lib/anfs/config.sh" ]] || skip "core has no config.sh"
  mkdir -p "$XDG_CONFIG_HOME/cm"
  cp "$BATS_TEST_DIRNAME/../home/.config/cm/cm.env" "$XDG_CONFIG_HOME/cm/cm.env"
  run "$CM" config set CM_SITE=sg
  [ "$status" -eq 0 ]
  run "$CM" config get CM_SITE
  [ "$output" = sg ]
  run "$CM" config list
  [[ "$output" == *CM_AGENT_LIFETIME* && "$output" == *CM_SITES_DIR* ]]
  ! grep -q '^#\?CM_SSH_PRIVATE_KEY=' "$XDG_CONFIG_HOME/cm/cm.env"     # the secret is named, never a setting
  grep -q 'CM_SSH_PRIVATE_KEY' "$XDG_CONFIG_HOME/cm/cm.env"
}

@test "package.yml is valid YAML that ppm can read: a description under 80, links, depends" {
  pkg="$BATS_TEST_DIRNAME/../package.yml"
  yq -e '.version and .description and .author' "$pkg" >/dev/null
  (( $(yq .description "$pkg" | wc -c) <= 80 ))
  [ "$(yq '.links[0]' "$pkg")" = ".local/lib/cm/" ]
  [ "$(yq '.depends[0]' "$pkg")" = ssh ]
  grep -qx 'Include ~/.local/state/cm/\*/ssh/config' "$BATS_TEST_DIRNAME/../home/.ssh/config.d/05-cm.conf"
  grep -qx 'zcomp cm' "$BATS_TEST_DIRNAME/../home/.config/zsh/cm.zsh"
}
