#!/usr/bin/env bats
# csm — offline: a temp HOME, a site in a temp CM_SITES_DIR, the cm library from the checkout
# beside this package, tofu and chm stand-ins that log what they are asked, the site's agent in the
# test's own CM_RUNTIME_DIR. The modules' own tests are tofu test (lib/csm/tofu/services/*/tests).
#
#   bats packages/cluster-service-manager/tests </dev/null

unset ANFS_WORK ANFS_WORK_SAID

setup() {
  CSM="$BATS_TEST_DIRNAME/../home/.local/bin/csm"
  local lib="${ANFS_TEST_LIB:-$HOME/.local/lib/anfs}"
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" && -f "$lib/cli.sh" ]] || skip "anfs's libraries are not installed at $lib"
  mkdir -p "$BATS_TEST_TMPDIR/home/.local/lib"
  ln -s "$(cd "$lib" && pwd -P)" "$BATS_TEST_TMPDIR/home/.local/lib/anfs"
  HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset CM_SITE CM_SITES_DIR CM_SSH_PRIVATE_KEY CM_AGENT_LIFETIME CSM_PROXMOX_API_TOKEN ANFS_DEBUG ANFS_JSON
  unset CSM_CONFIG_HOME CSM_DATA_HOME CSM_STATE_HOME CSM_CACHE_HOME CM_CONFIG_HOME CM_DATA_HOME CM_STATE_HOME CM_CACHE_HOME
  unset CSM_TOFU_VERSION CSM_PROXMOX_PROVIDER SSH_AUTH_SOCK
  # the cm library: the checkout's, beside this package
  export CM_LIB_DIR="$(cd "$BATS_TEST_DIRNAME/../../cluster-manager/home/.local/lib/cm" && pwd -P)"
  export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  export ANFS_LOG=off ANFS_TABLE=tsv CSM_WAIT=0
  export CM_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"
  STUBS="$BATS_TEST_TMPDIR/stubs"
  mkdir -p "$STUBS"
  # tofu: logs its arguments; STUB_TOFU_FAIL fails a verb; output -json gives a router (its run
  # directory ends /router) its pair's addresses and lan_hosts, any other service an object
  # without lan_hosts (telemetry's)
  cat > "$STUBS/tofu" <<'SH'
#!/usr/bin/env bash
args=("$@"); wd=""; [[ "${args[0]}" == -chdir=* ]] && { wd="${args[0]#-chdir=}"; args=("${args[@]:1}"); }
echo "${args[*]}" >> "$STUB_LOG"
[[ "${args[0]}" != "${STUB_TOFU_FAIL:-none}" ]] || { echo "Error: stand-in failure" >&2; exit 1; }
if [[ "${args[0]}" == output ]]; then
  if [[ "$wd" == */router ]]; then
    echo '{"members":{"vyos1":{"address":"127.0.0.1","vm_id":1041},"vyos2":{"address":"127.0.0.1","vm_id":1042}},"lan_hosts":{"vyos1":{"address":"172.31.1.41","mac":"02:AA:BB:CC:DD:01"},"vyos2":{"address":"172.31.1.42","mac":"02:AA:BB:CC:DD:02"}}}'
  else
    echo '{"otlp_http":"http://172.31.1.11:4318"}'
  fi
fi
exit 0
SH
  printf '#!/usr/bin/env bash\necho "chm $*" >> "$STUB_LOG"\nexit "${STUB_CHM_RC:-0}"\n' > "$STUBS/chm"
  chmod +x "$STUBS/tofu" "$STUBS/chm"
  export PATH="$STUBS:$PATH" CSM_TOFU=tofu STUB_LOG="$BATS_TEST_TMPDIR/calls.log"
  : > "$STUB_LOG"
  SITES="$HOME/sites"
  export CM_SITES_DIR="$SITES"
  site sg
  cd "$HOME"
}

teardown() {
  [[ -z "${AGENT_PID:-}" ]] || kill "$AGENT_PID" 2>/dev/null || true
}

STATE_SG() { printf '%s\n' "$HOME/.local/state/cm/sg"; }

# A site with SG's plan: <name>
site() {
  local d="$SITES/$1"
  mkdir -p "$d/inventory/group_vars" "$d/ssh"
  printf 'name: "Site %s"\n' "$1" > "$d/cm.yml"
  printf 'all:\n  hosts:\n    bp1: {mac_address: "88:A2:9E:A1:59:2A", target_ip: 172.31.1.11, role: backplane, os: raspios}\n' > "$d/inventory/hosts.yml"
  cat > "$d/inventory/group_vars/all.yml" <<YML
site_domain: $1.rws.internal
automation_user: ansible
lan_cidr: 172.31.1.0/24
lan_gateway: 172.31.1.1
lan_dns: [172.31.1.1]
ip_blocks: {routing: [40, 49], node: [100, 119], exposed: [150, 199]}
tenant_supernet: 10.0.0.0/16
YML
  echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXAMPLE site" > "$d/ssh/authorized_keys"
  cat > "$d/services.yml" <<'YML'
# the site's services
services:
  router:
    kind: vyos
    image: {file_id: "local:import/v.qcow2"}
    members:
      vyos2: {node: node2}
      vyos1: {node: node1}
  telemetry:
    kind: telemetry
    receiver: bp1
YML
}

# The site's agent, with a key in it, where the cm library looks (csm only checks it is loaded)
agent() {
  mkdir -p "$CM_RUNTIME_DIR/sg"
  eval "$(ssh-agent -a "$CM_RUNTIME_DIR/sg/agent.sock")" >/dev/null
  AGENT_PID="$SSH_AGENT_PID"
  ssh-keygen -q -t ed25519 -N "" -f "$BATS_TEST_TMPDIR/k"
  SSH_AUTH_SOCK="$CM_RUNTIME_DIR/sg/agent.sock" ssh-add -q "$BATS_TEST_TMPDIR/k"
}

@test "help lists the commands; every summary is a line under 72 characters" {
  run "$CSM" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"service <kinds|list|show|plan|apply|destroy>"* && "$output" == *"CM_SITES_DIR"* ]]
  local name summary first bad=""
  while IFS=$'\t' read -r -d '' name summary; do
    first="${summary%%$'\n'*}"
    (( ${#first} < 72 )) || bad+="$name: ${#first}"$'\n'
  done < <("$CSM" __summaries)
  [ -z "$bad" ] || { printf '%s' "$bad"; false; }
}

@test "service kinds: the modules csm ships, each with its summary" {
  run "$CSM" service kinds
  [ "$status" -eq 0 ]
  [[ "$output" == *$'telemetry\tProxmox'* && "$output" == *$'vyos\tthe site'* ]]
}

@test "service ls: defined until applied; an entry naming no known kind is invalid" {
  yq -i '.services.bad = {"kind": "nope"}' "$SITES/sg/services.yml"
  run "$CSM" service ls
  [ "$status" -eq 0 ]
  [[ "$output" == *$'router\tdefined\tapply\tvyos'* ]]
  [[ "$output" == *$'telemetry\tdefined\tapply\ttelemetry'* ]]
  [[ "$output" == *$'bad\tinvalid\tfix\tnope'* ]]
}

@test "the run directory: the root module, the site's facts, the definition, a local state" {
  run "$CSM" service show router
  [ "$status" -eq 0 ]
  local wd="$HOME/.local/state/cm/sg/csm/router"
  grep -q 'backend "local" {}' "$wd/main.tf"
  grep -q 'source  = "../../../../../../.local/lib/csm/tofu/services/vyos"\|source  = ".*/lib/csm/tofu/services/vyos"' "$wd/main.tf"
  grep -q "path = \"$wd/terraform.tfstate\"" "$wd/backend.hcl"
  [ "$(yq -r '.site.hosts.bp1' "$wd/site.auto.tfvars.json")" = 172.31.1.11 ]
  [ "$(yq -r '.site.authorized_keys[0]' "$wd/site.auto.tfvars.json")" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXAMPLE site" ]
  [ "$(yq -r '.service.name' "$wd/service.auto.tfvars.json")" = router ]
  [ "$(yq -r '.proxmox.ssh_user' "$wd/proxmox.auto.tfvars.json")" = ansible ]
}

@test "a backend from cm.yml: s3 gets a key per service, placeholders filled in" {
  printf 'name: sg\ntofu:\n  backend:\n    type: s3\n    config: {bucket: "cm-{site}", region: us-east-1}\n' > "$SITES/sg/cm.yml"
  run "$CSM" service show telemetry
  [ "$status" -eq 0 ]
  local b="$HOME/.local/state/cm/sg/csm/telemetry/backend.hcl"
  grep -q 'key = "cm/sg/csm/telemetry.tfstate"' "$b"
  grep -q 'bucket = "cm-sg"' "$b"
  grep -q 'backend "s3" {}' "$HOME/.local/state/cm/sg/csm/telemetry/main.tf"
}

@test "plan needs the API token from the environment" {
  run "$CSM" service plan telemetry
  [ "$status" -eq 69 ]
  [[ "$output" == *"CSM_PROXMOX_API_TOKEN is not set"* ]]
  CSM_PROXMOX_API_TOKEN='csm@pve!t=x' run "$CSM" service plan telemetry
  [ "$status" -eq 0 ]
  grep -q '^init -input=false -backend-config=backend.hcl' "$STUB_LOG"
  grep -q '^plan -input=false' "$STUB_LOG"
}

@test "apply is refused until chm hands the cluster over" {
  agent
  STUB_CHM_RC=1 CSM_PROXMOX_API_TOKEN='csm@pve!t=x' run "$CSM" service apply telemetry -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"not handed over yet: chm cluster verify --site sg"* ]]
  grep -q '^chm cluster verify --site sg' "$STUB_LOG"
  ! grep -q '^apply' "$STUB_LOG"
}

@test "apply needs the site's key in its agent, through the cm library" {
  CSM_PROXMOX_API_TOKEN='csm@pve!t=x' run "$CSM" service apply telemetry -y
  [ "$status" -eq 69 ]
  [[ "$output" == *"sg's agent is not running: cm site agent"* ]]
  ! grep -q '^apply' "$STUB_LOG"
  # an agent without the key is not enough either
  mkdir -p "$CM_RUNTIME_DIR/sg"
  eval "$(ssh-agent -a "$CM_RUNTIME_DIR/sg/agent.sock")" >/dev/null
  AGENT_PID="$SSH_AGENT_PID"
  CSM_PROXMOX_API_TOKEN='csm@pve!t=x' run "$CSM" service apply telemetry -y
  [ "$status" -eq 69 ]
  [[ "$output" == *"sg's agent has no key"*"cm site agent"* ]]
}

@test "apply: applied; an edited definition is changed; a failed apply is failed" {
  agent
  export CSM_PROXMOX_API_TOKEN='csm@pve!t=x'
  run "$CSM" service apply telemetry -y
  [ "$status" -eq 0 ]
  grep -q '^apply -input=false tfplan' "$STUB_LOG"
  run "$CSM" service ls
  [[ "$output" == *$'telemetry\tapplied\t-'* ]]
  yq -i '.services.telemetry.otlp_http_port = 4319' "$SITES/sg/services.yml"
  run "$CSM" service ls
  [[ "$output" == *$'telemetry\tchanged\tapply'* ]]
  STUB_TOFU_FAIL=apply run "$CSM" service apply telemetry -y
  [ "$status" -ne 0 ]
  run "$CSM" service ls
  [[ "$output" == *$'telemetry\tfailed\tapply'* ]]
}

@test "a pair is applied one member at a time, the backup before the master, then the rest" {
  agent
  CSM_PROXMOX_API_TOKEN='csm@pve!t=x' run "$CSM" service apply router -y
  [ "$status" -eq 0 ]
  run grep "^apply" "$STUB_LOG"
  [ "${lines[0]}" = 'apply -input=false -auto-approve -target=module.service.module.member["vyos2"]' ]
  [ "${lines[1]}" = 'apply -input=false -auto-approve -target=module.service.module.member["vyos1"]' ]
  [ "${lines[2]}" = 'apply -input=false -auto-approve' ]
}

@test "--member applies that member alone; an unknown one is a usage error" {
  agent
  export CSM_PROXMOX_API_TOKEN='csm@pve!t=x'
  run "$CSM" service apply router --member vyos3 -y
  [ "$status" -eq 64 ]
  run "$CSM" service apply router --member vyos2 -y
  [ "$status" -eq 0 ]
  run grep -c '^apply' "$STUB_LOG"
  [ "$output" = 1 ]
  grep -q 'member\["vyos2"\]' "$STUB_LOG"
  # one member is not the service as defined: nothing is recorded
  run "$CSM" service ls
  [[ "$output" == *$'router\tdefined'* ]]
}

@test "apply -n is a plan; nothing is checked that only an apply needs" {
  CSM_PROXMOX_API_TOKEN='csm@pve!t=x' run "$CSM" service apply router -n
  [ "$status" -eq 0 ]
  ! grep -q '^apply\|^chm' "$STUB_LOG"
  grep -q '^plan' "$STUB_LOG"
}

@test "a site is a directory with a cm.yml: cim.yml is not one, CIM_SITES_DIR is not read" {
  mv "$SITES/sg/cm.yml" "$SITES/sg/cim.yml"
  run "$CSM" service ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"no sites in"* ]]
  unset CM_SITES_DIR
  CIM_SITES_DIR="$SITES" run "$CSM" service ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"CM_SITES_DIR is not set"* ]]
}

@test "services.yml: its entries, in the file's order; none, or no file, is no services" {
  ANFS_TABLE=json run "$CSM" service ls --json
  [ "$status" -eq 0 ]
  [ "$(yq -p=json -r '[.[].service] | join(" ")' <<< "$output")" = "router telemetry" ]
  [ "$(yq -p=json -r '.[0].next_command' <<< "$output")" = "csm service apply router --site sg" ]
  printf 'services: {}\n' > "$SITES/sg/services.yml"
  run "$CSM" service ls
  [ "$status" -eq 0 ]
  [[ "$output" == *"sg has no services"* ]]
  rm "$SITES/sg/services.yml"
  run "$CSM" service ls
  [ "$status" -eq 0 ]
  [[ "$output" == *"sg has no services"* ]]
  run "$CSM" service show router
  [ "$status" -eq 1 ]
  [[ "$output" == *"sg has no service router"* ]]
}

@test "an invalid entry: no kind, not a map, a bad name; a services.yml that does not read" {
  yq -i '.services.nokind = {"receiver": "bp1"} | .services.scalar = "vyos" | .services.Bad = {"kind": "vyos"}' "$SITES/sg/services.yml"
  run "$CSM" service ls
  [ "$status" -eq 0 ]
  [[ "$output" == *$'nokind\tinvalid\tfix\t-'* ]]
  [[ "$output" == *$'scalar\tinvalid\tfix'* ]]
  [[ "$output" == *$'Bad\tinvalid\tfix'* ]]
  [[ "$output" == *$'router\tdefined\tapply'* ]]
  run "$CSM" service show nokind
  [ "$status" -eq 0 ]
  [[ "$output" == *"services.yml: nokind names no kind"* ]]
  CSM_PROXMOX_API_TOKEN='csm@pve!t=x' run "$CSM" service plan scalar
  [ "$status" -eq 1 ]
  [[ "$output" == *"scalar is not a map"* ]]
  ! grep -q '^plan' "$STUB_LOG"
  printf 'services:\n  router: {kind: vyos\n' > "$SITES/sg/services.yml"
  run "$CSM" service ls
  [ "$status" -eq 1 ]
  [[ "$output" == *"services.yml does not read as YAML"* ]]
}

@test "service show names services.yml and the entry" {
  run "$CSM" service show telemetry
  [ "$status" -eq 0 ]
  [[ "$output" == *"definition  ~/sites/sg/services.yml (services.telemetry)"* ]]
  run "$CSM" service show telemetry --json
  [ "$(yq -p=json -r .entry <<< "$output")" = services.telemetry ]
  [ "$(yq -p=json -r .definition <<< "$output")" = "$SITES/sg/services.yml" ]
  grep -q "Its entry: services.telemetry in" "$(STATE_SG)/csm/telemetry/main.tf"
}

@test "each entry is fingerprinted on its own: editing one changes only it" {
  agent
  export CSM_PROXMOX_API_TOKEN='csm@pve!t=x'
  run "$CSM" service apply telemetry -y
  [ "$status" -eq 0 ]
  run "$CSM" service apply router -y
  [ "$status" -eq 0 ]
  run "$CSM" service ls
  [[ "$output" == *$'router\tapplied\t-'* && "$output" == *$'telemetry\tapplied\t-'* ]]
  # a comment, the order of the entries, another entry: none of them is telemetry's
  yq -i '.services.router.syslog = ["bp1"] | .services = (.services | to_entries | reverse | from_entries)' "$SITES/sg/services.yml"
  echo '# a comment' >> "$SITES/sg/services.yml"
  run "$CSM" service ls
  [[ "$output" == *$'router\tchanged\tapply'* ]]
  [[ "$output" == *$'telemetry\tapplied\t-'* ]]
  # the site's facts are every service's
  echo 'lan_mtu: 9000' >> "$SITES/sg/inventory/group_vars/all.yml"
  run "$CSM" service ls
  [[ "$output" == *$'telemetry\tchanged\tapply'* ]]
}

@test "status --json: the layer's status for cm status, whatever the state" {
  run "$CSM" status --json --site sg </dev/null
  [ "$status" -eq 0 ]
  [ "$(yq -p=json -r '[.tool, .title, .site, .summary] | join("|")' <<< "$output")" = "csm|services|sg|2 defined" ]
  [ "$(yq -p=json -r '.counts.defined' <<< "$output")" = 2 ]
  [ "$(yq -p=json -r '.next_command' <<< "$output")" = "csm service apply router --site sg" ]
  [[ "$(yq -p=json -r '.next' <<< "$output")" == "csm service apply router --site sg (router: never applied)" ]]
  agent
  CSM_PROXMOX_API_TOKEN='csm@pve!t=x' run "$CSM" service apply router -y
  run "$CSM" status --json
  [ "$status" -eq 0 ]
  [ "$(yq -p=json -r '.summary' <<< "$output")" = "1 applied · 1 defined" ]
  [ "$(yq -p=json -o=json -I=0 '.counts' <<< "$output")" = '{"applied":1,"defined":1}' ]
  [ "$(yq -p=json -r '.next_command' <<< "$output")" = "csm service apply telemetry --site sg" ]
  CSM_PROXMOX_API_TOKEN='csm@pve!t=x' run "$CSM" service apply telemetry -y
  run "$CSM" status --json
  [ "$(yq -p=json -r '[.summary, .next, .next_command] | join("|")' <<< "$output")" = "2 applied||" ]
  # the text form
  run "$CSM" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"services  2 applied"* && "$output" == *"next      -"* ]]
  # an invalid entry is what is next when it comes first; a services.yml that does not read is
  # still a status
  yq -i '.services = ({"bad": {"kind": "nope"}} + .services)' "$SITES/sg/services.yml"
  run "$CSM" status --json
  [ "$status" -eq 0 ]
  [ "$(yq -p=json -r '.summary' <<< "$output")" = "2 applied · 1 invalid" ]
  [[ "$(yq -p=json -r '.next' <<< "$output")" == "fix bad in ~/sites/sg/services.yml: bad's kind nope is not one csm makes"* ]]
  [ "$(yq -p=json -r '.next_command' <<< "$output")" = "" ]
  printf 'services: [\n' > "$SITES/sg/services.yml"
  run "$CSM" status --json
  [ "$status" -eq 0 ]
  [ "$(yq -p=json -r '.summary' <<< "$output")" = "services.yml does not read" ]
  rm "$SITES/sg/services.yml"
  run "$CSM" status --json
  [ "$status" -eq 0 ]
  [ "$(yq -p=json -r '[.summary, .next] | join("|")' <<< "$output")" = "no services|" ]
}

@test "the layer registers with cm: csm, order 20, services" {
  local f="$BATS_TEST_DIRNAME/../home/.local/lib/cm.d/cluster-service-manager/layer"
  grep -qx 'CM_LAYER_TOOL=csm' "$f"
  grep -qx 'CM_LAYER_ORDER=20' "$f"
  grep -qx 'CM_LAYER_TITLE=services' "$f"
}

@test "an apply publishes the hosts its kind puts on the LAN; a destroy takes them out" {
  agent
  export CSM_PROXMOX_API_TOKEN='csm@pve!t=x'
  local pub="$(STATE_SG)/hosts.d/csm.yml"
  run "$CSM" service apply telemetry -y
  [ "$status" -eq 0 ]
  # telemetry has none: published, empty
  [ "$(yq -o=json -I=0 '.hosts' "$pub")" = '{}' ]
  run "$CSM" service apply router -y
  [ "$status" -eq 0 ]
  [ "$(yq -r '.hosts.vyos1.address' "$pub")" = 172.31.1.41 ]
  [ "$(yq -r '.hosts.vyos2.mac' "$pub")" = 02:AA:BB:CC:DD:02 ]
  [ "$(yq -r '.hosts | keys | join(" ")' "$pub")" = "vyos1 vyos2" ]
  # what chm's discovery reads, through the library
  run bash -c 'source "$HOME/.local/lib/anfs/bash.sh"; source "$HOME/.local/lib/anfs/paths.sh"
    source "$ANFS_LIB_DIR/log.sh"; source "$ANFS_LIB_DIR/cli.sh"; source "$ANFS_LIB_DIR/table.sh"
    source "$CM_LIB_DIR/sh/cm.sh"; cm_site sg; cm_hosts_published'
  [ "$status" -eq 0 ]
  [[ "$output" == *"vyos1 172.31.1.41 02:AA:BB:CC:DD:01 csm"* ]]
  # a destroy (confirmed by typing its name, on a terminal)
  command -v script >/dev/null || skip "no script(1) for a terminal"
  run script -qec "'$CSM' service destroy router" /dev/null <<< "router"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q '^apply -input=false tfplan' "$STUB_LOG"
  [ "$(yq -o=json -I=0 '.hosts' "$pub")" = '{}' ]
  [ ! -f "$(STATE_SG)/csm/router/lan_hosts.yml" ]
  run "$CSM" service ls
  [[ "$output" == *$'router\tdefined\tapply'* ]]
}

@test "destroy without a terminal is refused, and the published hosts stay" {
  agent
  export CSM_PROXMOX_API_TOKEN='csm@pve!t=x'
  run "$CSM" service apply router -y
  [ "$status" -eq 0 ]
  run "$CSM" service destroy router </dev/null
  [ "$status" -eq 77 ]
  [ "$(yq -r '.hosts | keys | join(" ")' "$(STATE_SG)/hosts.d/csm.yml")" = "vyos1 vyos2" ]
}
