#!/usr/bin/env bats
# csm — offline: a temp HOME, a site in a temp CM_SITES_DIR, tofu and cim stand-ins that log what
# they are asked. The modules' own tests are tofu test (lib/csm/tofu/services/*/tests).
#
#   bats packages/csm/tests </dev/null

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
  unset CM_SITE CM_SITES_DIR CIM_SITE CIM_SITES_DIR CSM_PROXMOX_API_TOKEN ANFS_DEBUG ANFS_JSON
  unset CSM_CONFIG_HOME CSM_DATA_HOME CSM_STATE_HOME CSM_CACHE_HOME
  export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  export ANFS_LOG=off ANFS_TABLE=tsv CSM_WAIT=0
  export CM_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"
  STUBS="$BATS_TEST_TMPDIR/stubs"
  mkdir -p "$STUBS"
  # tofu: logs its arguments; output -json gives a pair's addresses; STUB_TOFU_FAIL fails a verb
  cat > "$STUBS/tofu" <<'SH'
#!/usr/bin/env bash
args=("$@"); [[ "${args[0]}" == -chdir=* ]] && args=("${args[@]:1}")
echo "${args[*]}" >> "$STUB_LOG"
[[ "${args[0]}" != "${STUB_TOFU_FAIL:-none}" ]] || { echo "Error: stand-in failure" >&2; exit 1; }
[[ "${args[0]}" != output ]] || echo '{"members":{"vyos1":{"address":"127.0.0.1","vm_id":1041},"vyos2":{"address":"127.0.0.1","vm_id":1042}}}'
exit 0
SH
  printf '#!/usr/bin/env bash\necho "cim $*" >> "$STUB_LOG"\nexit "${STUB_CIM_RC:-0}"\n' > "$STUBS/cim"
  chmod +x "$STUBS/tofu" "$STUBS/cim"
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

# A site with SG's plan: <name>
site() {
  local d="$SITES/$1"
  mkdir -p "$d/inventory/group_vars" "$d/services" "$d/ssh"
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
  printf 'kind: telemetry\nreceiver: bp1\n' > "$d/services/telemetry.yml"
  printf 'kind: vyos\nimage: {file_id: "local:import/v.qcow2"}\nmembers:\n  vyos2: {node: node2}\n  vyos1: {node: node1}\n' > "$d/services/router.yml"
}

# The site's agent, with a key in it (csm only checks it is loaded)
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

@test "service ls: defined until applied; a file naming no known kind is invalid" {
  printf 'kind: nope\n' > "$SITES/sg/services/bad.yml"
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

@test "apply is refused until cim hands the cluster over" {
  agent
  STUB_CIM_RC=1 CSM_PROXMOX_API_TOKEN='csm@pve!t=x' run "$CSM" service apply telemetry -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"not handed over yet: cim cluster verify --site sg"* ]]
  ! grep -q '^apply' "$STUB_LOG"
}

@test "apply needs the site's key in its agent" {
  CSM_PROXMOX_API_TOKEN='csm@pve!t=x' run "$CSM" service apply telemetry -y
  [ "$status" -eq 69 ]
  [[ "$output" == *"cim site agent --site sg"* ]]
}

@test "apply: applied; an edited definition is changed; a failed apply is failed" {
  agent
  export CSM_PROXMOX_API_TOKEN='csm@pve!t=x'
  run "$CSM" service apply telemetry -y
  [ "$status" -eq 0 ]
  grep -q '^apply -input=false tfplan' "$STUB_LOG"
  run "$CSM" service ls
  [[ "$output" == *$'telemetry\tapplied\t-'* ]]
  echo 'otlp_http_port: 4319' >> "$SITES/sg/services/telemetry.yml"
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
  ! grep -q '^apply\|^cim' "$STUB_LOG"
  grep -q '^plan' "$STUB_LOG"
}

@test "a cim.yml site still works until the rename, through CIM_SITES_DIR" {
  mv "$SITES/sg/cm.yml" "$SITES/sg/cim.yml"
  unset CM_SITES_DIR
  CIM_SITES_DIR="$SITES" run "$CSM" service ls
  [ "$status" -eq 0 ]
  [[ "$output" == *router* ]]
}
