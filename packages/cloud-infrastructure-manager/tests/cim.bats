#!/usr/bin/env bats
# cim — offline: a temp HOME, sites in a temp CIM_SITES_DIR, keys made with the real ssh-keygen,
# the sites' agents in the test's own CIM_RUNTIME_DIR, and stand-ins for what reaches a machine:
# ssh, the Ansible venv's ansible-playbook, OpenTofu (through a mise stand-in), pikvm, sudo. The
# kinds' own tests are tofu test (lib/cim/kinds/*/tests).
#
#   bats packages/cloud-infrastructure-manager/tests </dev/null

bats_require_minimum_version 1.5.0
load helper
unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

setup() {
  CIM="$BATS_TEST_DIRNAME/../home/.local/bin/cim"
  CIM_LIB="$(cd "$BATS_TEST_DIRNAME/../home/.local/lib/cim" && pwd -P)"
  local lib="${ANFS_TEST_LIB:-${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}}"
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" && -f "$lib/cli.sh" ]] || skip "anfs's libraries are not installed at $lib"
  mkdir -p "$BATS_TEST_TMPDIR/home/.local/lib"
  ln -s "$(cd "$lib" && pwd -P)" "$BATS_TEST_TMPDIR/home/.local/lib/anfs"
  export ANFS_LIB="$(cd -P "$BATS_TEST_TMPDIR/home/.local/lib/anfs" && pwd)"
  HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset CIM_SITE CIM_SITES_DIR CIM_SSH_PRIVATE_KEY CIM_AGENT_LIFETIME CIM_PROXMOX_API_TOKEN CIM_PYTHON CIM_UV_VERSION
  unset CIM_CONFIG_HOME CIM_DATA_HOME CIM_STATE_HOME CIM_CACHE_HOME CIM_STATE CIM_LIB_DIR ANFS_DEBUG ANFS_JSON SSH_AUTH_SOCK SSH_AGENT_PID
  export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  export ANFS_LOG=off ANFS_TABLE=tsv CIM_WAIT=0 ANFS_EVENT_LOG=off
  unset ANFS_EVENT_SPOOL ANFS_SPACE ANFS_RECORD_HELD
  # the sites' agents: the test's own runtime dir, never the operator's
  export CIM_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"
  STUBS="$BATS_TEST_TMPDIR/stubs"
  mkdir -p "$STUBS"
  # ssh never leaves the test: a stand-in that logs in to the addresses in STUB_SSH_OK alone
  cat > "$STUBS/ssh" <<'SH'
#!/usr/bin/env bash
for a in "$@"; do
  for ok in ${STUB_SSH_OK:-}; do [[ "$a" != *"@$ok" ]] || exit 0; done
done
echo "ssh: connect: no route to host (test stand-in)" >&2
exit 255
SH
  # mise: `mise x opentofu@<v> -- tofu ...` is the tofu stand-in; anything else runs as itself
  cat > "$STUBS/mise" <<'SH'
#!/usr/bin/env bash
[[ "$1" == x ]] || exit 1
while [[ $# -gt 0 && "$1" != -- ]]; do shift; done
shift
[[ "${1:-}" != tofu ]] || { shift; exec "$STUBS/tofu" "$@"; }
exec "$@"
SH
  # tofu: logs its arguments; STUB_TOFU_FAIL fails a verb; a plan says STUB_PLAN's counts
  # ("<add> <change> <destroy>", default 1 0 0; a destroy plan destroys 2) and saves (-out=FILE)
  # its changes, which show -json FILE gives back: a router's (its run directory ends /router)
  # a VM per member and a shared file, any other entry's one resource; with -target, only those
  # under it, and STUB_TARGET_EXTRA's lines ("<actions> <address>") too (a change the whole plan
  # did not have). output -json gives a router its pair's addresses and lan_hosts, any other
  # entry an object without lan_hosts (telemetry's); STUB_OUTPUT, when set, is every output.
  # A local state (backend.hcl's path) is locked as tofu's local backend locks it: plan and apply
  # take the lock unless -lock=false, making the state's directory, parents too (left there), an
  # empty state when there is none (removed at unlock unless written) and .<state>.lock.info
  # beside it while held; held, it refuses ("Error acquiring the state lock", 1). An apply
  # writes the state.
  cat > "$STUBS/tofu" <<'SH'
#!/usr/bin/env bash
args=("$@"); wd=""; [[ "${args[0]}" == -chdir=* ]] && { wd="${args[0]#-chdir=}"; args=("${args[@]:1}"); }
echo "${args[*]}" >> "$STUB_LOG"
state="" made="" lockinfo=""
[[ ! -f "$wd/backend.hcl" ]] || state="$(sed -n 's/^path = "\(.*\)"$/\1/p' "$wd/backend.hcl")"
if [[ -n "$state" && ( "${args[0]}" == plan || "${args[0]}" == apply ) && " ${args[*]} " != *" -lock=false "* ]]; then
  mkdir -p "${state%/*}"
  [[ -e "$state" ]] || { : > "$state"; made=1; }
  lockinfo="${state%/*}/.${state##*/}.lock.info"
  (set -C; printf '{"Operation":"OperationType%s","Path":"%s"}\n' "${args[0]^}" "$state" > "$lockinfo") 2>/dev/null ||
    { printf 'Error: Error acquiring the state lock\n\nLock Info:\n  %s\n' "$(cat "$lockinfo" 2>/dev/null)" >&2; exit 1; }
  trap 'rm -f "$lockinfo"; [[ -z "$made" || -s "$state" ]] || rm -f "$state"' EXIT
fi
[[ "${args[0]}" != "${STUB_TOFU_FAIL:-none}" ]] || {
  # STUB_TOFU_QUOTE: the failure quotes the token, whole and its secret, as a provider's may
  echo "Error: stand-in failure${STUB_TOFU_QUOTE:+ (token $PROXMOX_VE_API_TOKEN, secret ${PROXMOX_VE_API_TOKEN#*=})}" >&2
  echo "out ${STUB_TOFU_QUOTE:+$PROXMOX_VE_API_TOKEN}"
  exit 1
}
case "${args[0]}" in
  plan)
    if [[ " ${args[*]} " == *" -destroy "* ]]; then echo "Plan: 0 to add, 0 to change, 2 to destroy."
    else read -r a c d <<< "${STUB_PLAN:-1 0 0}"; echo "Plan: $a to add, $c to change, $d to destroy."
    fi
    out="" target=""
    for x in "${args[@]}"; do
      case "$x" in -out=*) out="${x#-out=}" ;; -target=*) target="${x#-target=}" ;; esac
    done
    [[ -n "$out" ]] || exit 0
    if [[ "$wd" == */router ]]; then
      changes=$'create module.entry.module.member["vyos1"].proxmox_virtual_environment_vm.this\ncreate module.entry.module.member["vyos2"].proxmox_virtual_environment_vm.this\ncreate module.entry.proxmox_virtual_environment_file.user_data'
    else
      changes='create module.entry.proxmox_virtual_environment_vm.this'
    fi
    if [[ -n "$target" ]]; then
      changes="$(grep -F "$target" <<< "$changes" || true)"
      [[ -z "${STUB_TARGET_EXTRA:-}" ]] || changes+=$'\n'"$STUB_TARGET_EXTRA"
    fi
    # the rest, once every member is applied: what is in no member
    [[ -z "$target" && -f "$wd/applied" ]] && changes="$(grep -vxF -f "$wd/applied" <<< "$changes" || true)"
    C="$changes" yq -n -o=json -I=0 '{"resource_changes": (strenv(C) | split("\n") | map(select(. != "") | split(" ") | {"address": .[1], "change": {"actions": (.[0] | split(","))}}))}' > "$wd/$out" ;;
  show)
    cat "$wd/${args[-1]}" ;;
  apply)
    # what a saved plan applied, so the rest's plan leaves it out
    f="${args[-1]}"
    [[ "$f" == -* || ! -f "$wd/$f" ]] || yq -p=json -o=yaml -r '.resource_changes[] | (.change.actions | join(",")) + " " + .address' "$wd/$f" >> "$wd/applied"
    [[ -z "$state" ]] || { mkdir -p "${state%/*}"; printf '{"version": 4, "lineage": "stand-in"}\n' > "$state"; } ;;
  output)
    [[ -z "${STUB_OUTPUT:-}" ]] || { echo "$STUB_OUTPUT"; exit 0; }
    if [[ "$wd" == */router ]]; then
      echo '{"members":{"vyos1":{"address":"127.0.0.1","vm_id":1041},"vyos2":{"address":"127.0.0.1","vm_id":1042}},"lan_hosts":{"vyos1":{"address":"172.31.1.41","mac":"02:AA:BB:CC:DD:01"},"vyos2":{"address":"172.31.1.42","mac":"02:AA:BB:CC:DD:02"}}}'
    else
      echo '{"otlp_http":"http://172.31.1.11:4318"}'
    fi ;;
  version) echo "OpenTofu v1.13.9 (stand-in)" ;;
esac
exit 0
SH
  # curl: Proxmox's API as cim's token check reaches it (-K - : its header on stdin, never in an
  # argument): 200 for the token STUB_API_TOKEN (default cim@pve!cim=s3cret), else 401; with
  # STUB_API_DOWN, no answer (000, 7). Each call's arguments are a line in $HOME/curl-run.
  cat > "$STUBS/curl" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$HOME/curl-run"
cfg="$(cat)"
[[ -z "${STUB_API_DOWN:-}" ]] || { printf 000; exit 7; }
if [[ "$cfg" == "header = \"Authorization: PVEAPIToken=${STUB_API_TOKEN:-cim@pve!cim=s3cret}\"" ]]; then printf 200; else printf 401; fi
SH
  chmod +x "$STUBS"/*
  export PATH="$STUBS:$PATH" STUBS STUB_LOG="$BATS_TEST_TMPDIR/calls.log"
  : > "$STUB_LOG"
  SITES="$HOME/sites"
  mkdir -p "$SITES"
  export CIM_SITES_DIR="$SITES"
  cd "$HOME"
}

# The site agents a test started are stopped: every ssh-agent with its socket under the test's
# temp directory (helper.bash), whatever started it
teardown() {
  cim_test_reap_agents "$BATS_TEST_TMPDIR"
  [[ -z "${FAKE_PID:-}" ]] || kill "$FAKE_PID" 2>/dev/null || true
  # a socket's short dir outside the test's own (pcm_telemetry_socket_play)
  [[ -z "${SOCKDIR:-}" || "$SOCKDIR" != /tmp/cim-sock.* ]] || rm -rf "$SOCKDIR"
}

# And whatever a test left outside its own directory (BATS_FILE_TMPDIR), after the guard has said so
teardown_file() {
  cim_test_reap_agents "$BATS_RUN_TMPDIR"
}

STATE_SG() { printf '%s\n' "$XDG_STATE_HOME/cim/sites/sg"; }

# A site: <name> [display name] [lan] [index]
site() {
  local d="$SITES/$1"
  mkdir -p "$d/inventory/group_vars"
  printf 'name: "%s"\ncim: ">=0.3"\n' "${2:-Site $1}" > "$d/site.yml"
  printf 'all:\n  hosts:\n    bp1: {mac_address: "88:A2:9E:A1:59:2A", target_ip: 10.9.1.11, role: backplane, os: raspios}\n' > "$d/inventory/hosts.yml"
  printf 'lan_cidr: %s\nsite_index: %s\nsite_domain: %s.rws.internal\n' "${3:-10.9.1.0/24}" "${4:-0}" "$1" > "$d/inventory/group_vars/all.yml"
}

# A site with its key made
keyed_site() {
  site "$@"
  run "$CIM" site key --generate --site "$1"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

# The library, sourced into a bash of its own after anfs's, running <script>
lib() {
  run bash -c 'set -euo pipefail
    source "$HOME/.local/lib/anfs/bash.sh"; source "$HOME/.local/lib/anfs/paths.sh"
    source "$ANFS_LIB_DIR/log.sh"; source "$ANFS_LIB_DIR/cli.sh"; source "$ANFS_LIB_DIR/table.sh"
    CLI_TOOL=xm
    CIM_LIB_DIR="'"$CIM_LIB"'"
    CIM_VERSION="'"$(sed -n 's/^version: *//p' "$BATS_TEST_DIRNAME/../package.yml")"'"
    source "$CIM_LIB_DIR/sh/cim.sh"
    '"$1"
}

# A site like SG, with hosts declared, an IP plan, and the saved scan of tests/fixtures
sg_site() {
  local d="$SITES/sg"
  mkdir -p "$d/inventory/group_vars"
  printf 'name: "RJ - SG"\ncim: ">=0.3"\n' > "$d/site.yml"
  cat > "$d/inventory/hosts.yml" <<'YAML'
# hand-written: this comment stays
all:
  hosts:
    gw1:
      mac_address: "A8:9C:6C:82:BC:1D"
      target_ip: 172.31.1.1
      role: unmanaged
      os: unmanaged
    node1:                   # off at discovery
      mac_address: ""
      target_ip: 172.31.1.101
      role: node
      os: debian
    node2:
      mac_address: "70:70:FC:05:2D:69"
      target_ip: 172.31.1.102
      role: node
      os: debian
    node3:
      mac_address: "B0:41:6F:12:66:F1"
      target_ip: 172.31.1.103
      role: node
      os: debian
    nas1:
      mac_address: "E8:FF:1E:DF:94:05"
      target_ip: 172.31.1.31
      role: nas
      os: truenas
    kvm1:
      mac_address: "D8:3A:DD:E3:E6:89"
      target_ip: 172.31.1.21
      role: kvm
      os: pikvm
YAML
  cat > "$d/inventory/group_vars/all.yml" <<'YAML'
site_index: 0
site_domain: sg.rws.internal
lan_cidr: 172.31.1.0/24
lan_dhcp_pool: 172.31.1.200-172.31.1.254
storage_cidr: 172.31.2.0/24
ip_blocks:
  backplane: [10, 19]
  kvm: [20, 29]
  nas: [30, 39]
  node: [100, 119]
YAML
}

discover() {
  run "$CIM" device discover --from "$BATS_TEST_DIRNAME/fixtures/nmap-sg.txt" --site sg
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

# A stand-in for cim's venv: ansible-playbook records its arguments, the environment cim gives it
# and the keys in the agent it sees, then exits with $STUB_RC (default 0). The cluster's check run
# leaves (in CIM_FOUND, as the cluster role does) $STUB_OBSERVED as what runs on the members, $STUB_GUESTS as the guests' plan,
# $STUB_TELEMETRY as the telemetry's, $STUB_STORAGE as the local storage's and $STUB_TOKEN as cim's API token's, when they are set; a kind's playbook's check run leaves
# $STUB_PLAY_PLAN as its plan.json.
stub_venv() {
  local bin="$XDG_DATA_HOME/cim/venv/bin"
  mkdir -p "$bin"
  cat > "$bin/ansible-playbook" <<'SH'
#!/usr/bin/env bash
out="$HOME/ansible-run"
{ printf 'ARG %s\n' "$@"
  printf 'ENV ANSIBLE_CONFIG=%s\nENV ANSIBLE_COLLECTIONS_PATH=%s\n' "$ANSIBLE_CONFIG" "$ANSIBLE_COLLECTIONS_PATH"
  printf 'ENV ANSIBLE_PRIVATE_KEY_FILE=%s\nENV ANSIBLE_SSH_COMMON_ARGS=%s\n' "${ANSIBLE_PRIVATE_KEY_FILE:-}" "${ANSIBLE_SSH_COMMON_ARGS:-}"
  printf 'AGENT_PID %s\n' "${SSH_AGENT_PID:-}"
  printf 'ENV PIKVM_SSH_OPTS=%s\n' "${PIKVM_SSH_OPTS:-}"
  printf 'ENV CIM_STATE=%s\n' "${CIM_STATE:-}"
  printf 'ENV CIM_FOUND=%s\n' "${CIM_FOUND:-}"
  ssh-add -l 2>&1 | sed 's/^/KEY /'
} > "$out"
cat "$out" >> "$HOME/ansible-runs"
# the cluster's check run leaves what runs on the members (the cluster role's compare): STUB_OBSERVED
if [ -n "${STUB_OBSERVED:-}" ] && [[ " $* " == *"/cluster.yml "* && " $* " == *" --check "* ]]; then
  mkdir -p "${CIM_FOUND:-$CIM_STATE/cluster}" && cp "$STUB_OBSERVED" "${CIM_FOUND:-$CIM_STATE/cluster}/observed.json"
fi
# and what it found to do for the guests: STUB_GUESTS
if [ -n "${STUB_GUESTS:-}" ] && [[ " $* " == *"/cluster.yml "* && " $* " == *" --check "* ]]; then
  mkdir -p "${CIM_FOUND:-$CIM_STATE/cluster}" && cp "$STUB_GUESTS" "${CIM_FOUND:-$CIM_STATE/cluster}/guests.json"
fi
# and for the site's telemetry (the metric server, the webhook): STUB_TELEMETRY
if [ -n "${STUB_TELEMETRY:-}" ] && [[ " $* " == *"/cluster.yml "* && " $* " == *" --check "* ]]; then
  mkdir -p "${CIM_FOUND:-$CIM_STATE/cluster}" && cp "$STUB_TELEMETRY" "${CIM_FOUND:-$CIM_STATE/cluster}/telemetry.json"
fi
# and for Proxmox's local storage: STUB_STORAGE
if [ -n "${STUB_STORAGE:-}" ] && [[ " $* " == *"/cluster.yml "* && " $* " == *" --check "* ]]; then
  mkdir -p "${CIM_FOUND:-$CIM_STATE/cluster}" && cp "$STUB_STORAGE" "${CIM_FOUND:-$CIM_STATE/cluster}/storage.json"
fi
# and for cim's API token: STUB_TOKEN
if [ -n "${STUB_TOKEN:-}" ] && [[ " $* " == *"/cluster.yml "* && " $* " == *" --check "* ]]; then
  mkdir -p "${CIM_FOUND:-$CIM_STATE/cluster}" && cp "$STUB_TOKEN" "${CIM_FOUND:-$CIM_STATE/cluster}/token.json"
fi
# a kind's playbook: its check run leaves STUB_PLAY_PLAN as plan.json, an apply its outputs.json
if [[ " $* " == *"/kinds/"*"/playbook.yml "* ]]; then
  ed=""; for a in "$@"; do case "$a" in entry_dir=*) ed="${a#entry_dir=}" ;; esac; done
  if [[ " $* " == *" --check "* ]]; then [ -z "${STUB_PLAY_PLAN:-}" ] || cp "$STUB_PLAY_PLAN" "$ed/plan.json"
  elif [[ " $* " != *" cim_verify=true "* ]]; then echo '{"address": "10.40.0.20", "storages": ["nas-backups", "nas-iso"]}' > "$ed/outputs.json"
  fi
fi
# a whole run's output, as Ansible prints it (tests/fixtures/ansible-*.txt)
[ -z "${STUB_OUTPUT:-}" ] || { cat "$STUB_OUTPUT"; exit "${STUB_RC:-0}"; }
echo "PLAY RECAP stub"
exit "${STUB_RC:-0}"
SH
  chmod +x "$bin/ansible-playbook"
}

# The stand-in ansible-playbook's PLAY RECAP: one line per argument
stub_recap() {
  local bin="$XDG_DATA_HOME/cim/venv/bin" line
  sed -i '/^echo "PLAY RECAP stub"$/,/^exit/{/^exit/!d}' "$bin/ansible-playbook"
  { echo 'echo "PLAY RECAP stub"'
    for line in "$@"; do printf 'echo %q\n' "$line"; done
  } > "$BATS_TEST_TMPDIR/recap"
  sed -i "/^exit/e cat $BATS_TEST_TMPDIR/recap" "$bin/ansible-playbook"
}

# Hosts the site has enrolled (what a passing cim device enroll records)
enrolled() {
  local h d="$XDG_STATE_HOME/cim/sites/sg/entries/hosts"
  mkdir -p "$d"
  for h in "$@"; do echo "enrolled 1 test" > "$d/$h.state"; done
}

# An entry's run directory in the state, made as an apply makes it (a read makes none): <layer> <name>
render() {
  lib "cim_site sg; cim_entry_render $1 $2"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

# An entry recorded as applied, from what it is made of now: <layer> <name>
ok_record() {
  lib "cim_site sg
    case $1 in
      hosts) fp=\$(cim_host_fp $2) ;;
      cluster) fp=\$(cim_cluster_fp) ;;
      *) cim_tofu_render $1 $2; fp=\$FP ;;
    esac
    cim_record_apply $1 $2 passed \$fp"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

# The site like SG, discovered, with its key made and allowed
ready_site() {
  sg_site
  discover
  run "$CIM" site key --generate --site sg
  [ "$status" -eq 0 ] || { echo "cim key: $output"; false; }
  stub_venv
}

# SG with its layers declared: a cluster of node2, the router, telemetry; its key made
layered_site() {
  local d="$SITES/sg"
  sg_site
  cat >> "$d/inventory/group_vars/all.yml" <<'YAML'
automation_user: ansible
lan_gateway: 172.31.1.1
lan_dns: [172.31.1.1]
tenant_supernet: 10.0.0.0/16
YAML
  yq -i '.ip_blocks.routing = [40, 49]' "$d/inventory/group_vars/all.yml"
  printf 'name: sg\nmembers: [node2]\nqdevice: bp1\n' > "$d/cluster.yml"
  cat > "$d/network.yml" <<'YML'
# the site's network
router:
  kind: vyos
  image: {file_id: "local:import/v.qcow2"}
  members:
    vyos2: {node: node2}
    vyos1: {node: node1}
YML
  cat > "$d/services.yml" <<'YML'
# the site's services
telemetry:
  kind: telemetry
  receiver: bp1
YML
  run "$CIM" site key --generate --site sg
  [ "$status" -eq 0 ] || { echo "cim key: $output"; false; }
}

# The plan's lines in a command's output (its messages are on the same stream under run): PL
plan_lines() {
  mapfile -t PL < <(grep -E '^[-+~] [a-z]' <<< "$output")
}

# kvm and sudo stand-ins: ssh exits $SSH_RC (0: root takes the site key), pikvm records its args
kvm_stubs() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho "ssh $*" >> "$HOME/ssh-run"\nexit "${SSH_RC:-0}"\n' > "$BATS_TEST_TMPDIR/bin/ssh"
  # like the real one: -H is an option of each command, after it
  printf '#!/bin/sh\n[ "$1" = -H ] && { echo "pikvm: unknown command -H" >&2; exit 64; }\necho "pikvm $*" >> "$HOME/pikvm-run"\n' > "$BATS_TEST_TMPDIR/bin/pikvm"
  printf '#!/bin/sh\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/sudo"
  chmod +x "$BATS_TEST_TMPDIR/bin"/*
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

# --- The command line ------------------------------------------------------------------------

@test "help is in sections: -h short, --help with the details; a group lists its commands" {
  run "$CIM" device -h
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "The devices: the metal, on its way to being hosts" ]]
  [[ "$output" == *"Usage: cim device <COMMAND>"* && "$output" == *"Commands:"* ]]
  [[ "$output" == *"Global flags:"* ]]
  # Commands, then Add in the order they are used (numbered), then Remove
  [[ "$output" == *"Commands:"*"list, ls"*"show"*"Add:"*"1. discover"*"2. define"*"3. prepare"*"A node's OS, unattended"*"4. enroll"*"Installed already:"*"  adopt "*"Remove:"*"  remove "*"Out of hosts.yml"*"Global flags:"* ]]
  [[ "$output" != *"5."* ]]
  [[ "$output" != *"STATUS is named"* && "$output" == *"A command's help: cim device <command> -h"* ]]
  [[ "$output" != *$'\033'* ]]
  run "$CIM" device --help
  [[ "$output" == *"STATUS is named for the command that reached it"* ]]
  run "$CIM" device define -h
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage: cim device define [FLAGS] <DEVICE> [HOST]"* ]]
  [[ "$output" == *"Arguments:"*"<DEVICE>"*"A discovered address or MAC"* ]]
  [[ "$output" == *"Flags:"*"--role <KIND>"* ]]
  [[ "$output" != *"The device is a discovered"* && "$output" != *"Examples:"* ]]
  run "$CIM" help device define
  [[ "$output" == *"The device is a discovered"* ]]
  [[ "$output" == *"Examples:"*"$ cim device define 172.31.1.230 --role node"* ]]
  CLICOLOR_FORCE=1 run "$CIM" device enroll -h
  [[ "$output" == *$'\033[1;33mUsage:'* && "$output" == *$'\033[35m<DEVICE>'* ]]
  # a list: its patterns and the list flags, its keys named; no flag of its own for them
  run "$CIM" device list -h
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage: cim device list [FLAGS] [PATTERN]"* && "$output" != *"List flags:"* ]]
  # the list flags are --help's (-h says where)
  run "$CIM" help device list
  [[ "$output" == *"List flags:"* ]]
  [[ "$output" == *"<key> matches: device, status, next,"* && "$output" == *"target, vendor, entry"* ]]
  [[ "$output" == *"--sort=<KEYS>"* && "$output" == *"--columns=<KEYS>"* ]]
  [[ "$output" != *"--pending"* && "$output" != *"--unknown"* ]]
  [[ "$output" == *"$ cim device list --status=discovered,defined,present,prepared"* ]]
  run "$CIM" host list --help
  [[ "$output" == *"<key> matches: host, status, next, role,"*"os, target, updated, mac, current, storage"* ]]
}

@test "help lists the commands; an unknown one is a usage error; --version is the package's" {
  run "$CIM" help
  [ "$status" -eq 0 ]
  for c in "status " "plan " "apply " "test " "validate " "kinds " "setup " "site " "device " "host " "cluster " "network " \
      "service " "media " config "cim help sites"; do
    [[ "$output" == *"$c"* ]] || { echo "no $c"; false; }
  done
  # the manual is a topic; the settings are cim config ls's
  run "$CIM" help sites
  [[ "$output" == *"CIM_SITES_DIR"* && "$output" == *"cim"$'\n'"config ls"* ]]
  run "$CIM" bogus
  [ "$status" -eq 64 ]
  run "$CIM" --version
  [ "$status" -eq 0 ]
  [[ "$output" == "cim $(sed -n 's/^version: *//p' "$BATS_TEST_DIRNAME/../package.yml")" ]]
}

@test "every summary is a line that stands alone, under 72, the details after a blank line (core's rule)" {
  local name summary first bad=""
  while IFS=$'\t' read -r -d '' name summary; do
    first="${summary%%$'\n'*}"
    (( ${#first} < 72 )) || bad+="$name: ${#first} characters"$'\n'
    [[ "$summary" != *$'\n'* || "${summary#*$'\n'}" == $'\n'* ]] || bad+="$name: no blank line"$'\n'
  done < <("$CIM" __summaries)
  [ -z "$bad" ] || { printf '%s' "$bad"; false; }
}

@test "every new or moved command has an example, and each argument its help; sections in device alone" {
  local c bad=""
  for c in "site new" "site list" "site show" "site use" "site key" "site agent" "device adopt" "host list" "host show" "host log" \
      "host ssh" "host update" "host plan" "host apply" "host test" "cluster show" "cluster plan" "cluster apply" \
      "cluster test" "network list" "network show" "network plan" "network apply" "network test" "network destroy" \
      "service list" "service show" "service plan" "service apply" "service test" "service destroy" plan apply test status; do
    run "$CIM" help $c
    [[ "$output" == *"Examples:"* ]] || bad+="$c: no example"$'\n'
    if [[ "$output" == *"Arguments:"* ]]; then
      ! sed -n '/^Arguments:/,/^$/p' <<< "$output" | grep -qE '^  [<[][A-Z.]+[]>.]*\s*$' || bad+="$c: an argument without help"$'\n'
    fi
  done
  for c in site host cluster network service; do
    run "$CIM" $c -h
    [[ "$output" != *"1. "* && "$output" != *"Add:"* ]] || bad+="$c has sections"$'\n'
  done
  [ -z "$bad" ] || { printf '%s' "$bad"; false; }
}

@test "every list is a declared table (cli_cmd --table); anfs_table with columns only where no list is" {
  local name decl c bad=""
  local -A tables=()
  while IFS=$'\t' read -r -d '' name decl; do tables[$name]="$decl"; done < <("$CIM" __tables)
  # the lists, and the commands whose output is one table
  for c in "site list" "device list" "host list" "network list" "service list" "media list" "config list" kinds setup; do
    [[ -n "${tables[$c]:-}" ]] || bad+="$c declares no --table"$'\n'
  done
  # every command named list is one
  while IFS=$'\t' read -r -d '' name _; do
    [[ "$name" != list && "$name" != *" list" ]] || [[ -n "${tables[$name]:-}" ]] || bad+="$name declares no --table"$'\n'
  done < <("$CIM" __summaries)
  # columns named at the call: status's screen of tables, plan's --json
  while IFS= read -r c; do
    case "$c" in
      */cmd/status.sh:*'"LAYER STATUS SUMMARY NEXT"'*|*/cmd/layered.sh:*'"LAYER ENTRY ACTION WHAT"'*) ;;
      *) bad+="anfs_table with its own columns: $c"$'\n' ;;
    esac
  done < <(grep -rn 'anfs_table "' "$CIM_LIB/sh" "$CIM" | grep -v '^[^:]*:[0-9]*:[[:space:]]*#')
  [ -z "$bad" ] || { printf '%s' "$bad"; false; }
}

@test "the old commands are gone: show, destroy, new, list, key, agent, host upgrade, addresses, verify" {
  ready_site
  enrolled node2
  for c in "show" "show hosts/node2" "destroy network/router" "new roc" "list" "ls" "key" "agent" "host upgrade kvm1" \
      "apply hosts/node2" "plan hosts" "verify cluster" "host apply hosts/node2" "network discover" "ssh node2" "backplane apply" \
      "verify" "host verify" "cluster verify" "network verify" "service verify" "media verify"; do
    run "$CIM" $c
    [ "$status" -eq 64 ] || { echo "cim $c: $status"; false; }
  done
  run "$CIM" host apply node2 -n
  [ "$status" -eq 64 ]
  [ ! -e "$HOME/ansible-run" ]
}

@test "completion: the commands, each group's, the hosts, the entries, the sites, --role and --os" {
  layered_site
  discover
  enrolled node2
  run "$CIM" __complete ""
  for c in status plan apply test validate kinds setup site device host cluster network service media config; do
    [[ "$output" == *"$c"* ]] || { echo "no $c"; false; }
  done
  [[ "$(cut -f1 <<< "$output")" != *show* && "$(cut -f1 <<< "$output")" != *destroy* ]]
  run "$CIM" __complete device ""
  [[ "$output" == *define* && "$output" == *prepare* && "$output" == *adopt* && "$output" == *enroll* && "$output" == *discover* && "$output" == *remove* ]]
  run "$CIM" __complete host ""
  for c in list show log ssh update plan apply test; do [[ "$output" == *"$c"* ]] || { echo "no host $c"; false; }; done
  [[ "$output" != *upgrade* ]]
  run "$CIM" __complete site ""
  for c in new list show use key agent; do [[ "$output" == *"$c"* ]] || { echo "no site $c"; false; }; done
  run "$CIM" __complete host log ""
  [[ "$output" == *node2* && "$output" == *kvm1* ]]
  run "$CIM" __complete host apply ""
  [[ "$output" == *node2* ]]
  run "$CIM" __complete network apply ""
  [ "$output" = router ]
  run "$CIM" __complete service show ""
  [ "$output" = telemetry ]
  run "$CIM" __complete site use ""
  [ "$output" = sg ]
  run "$CIM" __complete device define --role ""
  [[ "$output" == *node* && "$output" == *truenas* && "$output" == *unmanaged* ]]
  run "$CIM" __complete device define --os ""
  [ "$output" = $'debian\nproxmox\nraspios' ]
}

@test "package.yml is valid YAML that ppm can read: a description under 80, one link, its depends, no sshpass" {
  pkg="$BATS_TEST_DIRNAME/../package.yml"
  yq -e '.version and .description and .author' "$pkg" >/dev/null
  (( $(yq .description "$pkg" | wc -c) <= 80 ))
  [ "$(yq -o json -I0 '.links' "$pkg")" = '[".local/lib/cim/"]' ]
  [ "$(yq -o json -I0 '.depends' "$pkg")" = '["network-tools","ssh","ventoy","pikvm"]' ]
  ! grep -q sshpass <(yq '.system, .brew, .depends' "$pkg")
  grep -qx 'Include ~/.local/state/cim/sites/\*/ssh/config' "$BATS_TEST_DIRNAME/../home/.ssh/config.d/05-cim.conf"
  grep -qx 'anfs_complete cim' "$BATS_TEST_DIRNAME/../home/.config/sh/20-tools/cim.sh"
  # one tool: nothing registers in another's directory, no published hosts
  [ ! -e "$BATS_TEST_DIRNAME/../home/.local/lib/cm.d" ] && [ ! -e "$BATS_TEST_DIRNAME/../home/.local/lib/cim.d" ]
}

@test "no cm, chm or csm anywhere: the names, the settings, the functions, the files" {
  local pkg="$BATS_TEST_DIRNAME/.." bad
  bad="$(grep -rnIE '\b(cm|chm|csm)\b|\b(CM|CHM|CSM)_|\b(cm|chm|csm)_[a-z]|cm\.(yml|d|env|sh)|hosts\.d|/cm/' \
    "$pkg/home" "$pkg/package.yml" "$pkg/README.md" | grep -v '/.terraform/' || true)"
  [ -z "$bad" ] || { echo "$bad"; false; }
  [ -z "$(find "$pkg" -name '*cm*' -o -name '*chm*' -o -name '*csm*' | grep -v '/.terraform/' | grep -v cim)" ]
}

# yq 4.48+ warns on every call that reads a file with -p and no -o ("default output is now
# 'auto'"): cim names the output on each (anfs-dre3), as router's verify.sh does
@test "every yq call cim makes with -p names its output (-oy or -o=json): no 'default output is now auto'" {
  local bad
  bad="$(grep -rnE '\byq\b' "$CIM_LIB" "$CIM" \
    | grep -E -- '\byq\b[^|]*(-p[= ]?(json|j|yaml|y|xml|props|csv|tsv|toml)\b|--input-format)' \
    | grep -vE -- '\byq\b[^|]*(-o[= ]?(json|j|yaml|y|xml|props|csv|tsv|toml)\b|--output-format)' || true)"
  [ -z "$bad" ] || { echo "$bad"; false; }
  # with -oy, yq reading a .json file says nothing on stderr
  printf '{"a": 1}\n' > "$BATS_TEST_TMPDIR/x.json"
  [ "$(yq -p=json -oy -r .a "$BATS_TEST_TMPDIR/x.json" 2>"$BATS_TEST_TMPDIR/err")" = 1 ]
  [ ! -s "$BATS_TEST_TMPDIR/err" ] || { cat "$BATS_TEST_TMPDIR/err"; false; }
}

@test "config: the settings, from cim.env (core's lib/anfs/config.sh); the secrets are named, never settings" {
  [[ -f "$HOME/.local/lib/anfs/config.sh" ]] || skip "core has no config.sh"
  mkdir -p "$XDG_CONFIG_HOME/cim"
  cp "$BATS_TEST_DIRNAME/../home/.config/cim/cim.env" "$XDG_CONFIG_HOME/cim/cim.env"
  run "$CIM" config set CIM_SITE=sg
  [ "$status" -eq 0 ]
  run "$CIM" config show CIM_SITE
  [ "$output" = sg ]
  run "$CIM" config set CIM_PYTHON=3.12
  run "$CIM" config show CIM_PYTHON
  [ "$output" = 3.12 ]
  run "$CIM" config list
  for s in CIM_SITES_DIR CIM_SITE CIM_AGENT_LIFETIME CIM_PYTHON CIM_UV_VERSION; do [[ "$output" == *$s* ]]; done
  [ "$(grep -c '^#\?CIM_[A-Z_]*=' "$XDG_CONFIG_HOME/cim/cim.env")" -eq 5 ]
  ! grep -q '^#\?CIM_SSH_PRIVATE_KEY=\|^#\?CIM_PROXMOX_API_TOKEN=' "$XDG_CONFIG_HOME/cim/cim.env"
  grep -q 'CIM_SSH_PRIVATE_KEY' "$XDG_CONFIG_HOME/cim/cim.env"
  grep -q 'CIM_PROXMOX_API_TOKEN' "$XDG_CONFIG_HOME/cim/cim.env"
}

@test "a command is printed as a person would type it: quoted only where it has to be; ~/ for HOME" {
  source "$CIM_LIB/sh/util.sh"
  [ "$(cim_cmdline ansible-playbook -l node2,node3 --check)" = "ansible-playbook -l node2,node3 --check" ]
  [ "$(cim_cmdline echo "a b" "it's")" = "echo 'a b' 'it'\\''s'" ]
  [ "$(cim_cmdline ansible-playbook -i "$HOME/sites/sg/inventory")" = "ansible-playbook -i ~/sites/sg/inventory" ]
  [ "$(cim_cmdline ls "$HOME/a b")" = "ls '$HOME/a b'" ]
  eval "[ $(cim_cmdline "$HOME/x") = $HOME/x ]"
}

# --- Sites -----------------------------------------------------------------------------------

@test "site list: each site with its status, name and LAN; the one cim uses marked CURRENT" {
  site sg "RJ - SG" 172.31.1.0/24
  site roc "RJ - US - ROC" 172.31.9.0/24
  rm "$SITES/roc/inventory/hosts.yml"
  run "$CIM" site list
  [ "$status" -eq 0 ]
  [[ "$output" == *$'roc\tno inventory\t-\tRJ - US - ROC\t172.31.9.0/24'* ]]
  [[ "$output" == *$'sg\tok\t-\tRJ - SG\t172.31.1.0/24'* ]]
  cd "$SITES/sg/inventory"
  run "$CIM" site ls
  [[ "$output" == *$'sg\tok\ttrue\tRJ - SG'* && "$output" == *$'roc\tno inventory\t-'* ]]
  run env -u ANFS_TABLE "$CIM" site list --json
  [ "$(echo "$output" | yq -p json '.[] | select(.site == "sg") | .current')" = true ]
  [ "$(echo "$output" | yq -p json '.[] | select(.site == "roc") | .current')" = null ]
  run "$CIM" site list --current=true
  [ "${#lines[@]}" -eq 1 ] && [[ "${lines[0]}" == sg$'\t'* ]]
  # none set: the default, ~/.config/cim/sites
  unset CIM_SITES_DIR
  cd "$HOME"
  run "$CIM" site list
  [[ "$output" == *"no sites in ~/.config/cim/sites"* ]]
}

@test "the site: --site, else the directory it is run in, else CIM_SITE, else the only one" {
  site sg
  run "$CIM" site show --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .site)" = sg ]          # the only one
  [[ "$(echo "$output" | yq -p json .from)" == "the only site in ~/sites" ]]
  site roc
  run "$CIM" site show
  [ "$status" -eq 2 ]                                        # several, none chosen
  [[ "$output" == *"several sites (roc, sg)"* && "$output" == *"next: cim site use <site>"* && "$output" == *"a site's directory"* ]]
  run "$CIM" site show --site roc --json
  [ "$(echo "$output" | yq -p json .site)" = roc ]         # --site
  run "$CIM" status --site roc --json
  [ "$(echo "$output" | yq -p json .site)" = roc ]
  CIM_SITE=sg run "$CIM" site show --json
  [ "$(echo "$output" | yq -p json .site)" = sg ]          # CIM_SITE
  [ "$(echo "$output" | yq -p json .from)" = "CIM_SITE in the environment" ]
  cd "$SITES/roc/inventory/group_vars"
  run "$CIM" site show --json
  [ "$(echo "$output" | yq -p json .site)" = roc ]         # the directory
  CIM_SITE=sg run "$CIM" site show --json
  [ "$(echo "$output" | yq -p json .site)" = roc ]         # the directory before CIM_SITE
  [[ "$(echo "$output" | yq -p json .from)" == "the directory: ~/sites/roc" ]]
  CIM_SITE=roc run "$CIM" status --site sg --json
  [ "$(echo "$output" | yq -p json .site)" = sg ]          # --site before both
  run "$CIM" site show --site sg --json
  [ "$(echo "$output" | yq -p json .site)" = sg ]          # --site before the directory
  cd "$HOME"
  run "$CIM" site show --site nope
  [ "$status" -eq 1 ]
  [[ "$output" == *"(--site)"$'\n'"next: cim site list"* ]]
  run "$CIM" site show --site NOPE
  [ "$status" -eq 64 ]
  # the toolchain's names are a site's like any other: the sites are a level of their own
  site venv
  run "$CIM" site show --site venv --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .state)" = "$XDG_STATE_HOME/cim/sites/venv" ]
}

@test "site use: CIM_SITE in cim.local.env, as config set writes it; no name: which, and why; the directory still wins" {
  [[ -f "$HOME/.local/lib/anfs/config.sh" ]] || skip "core has no config.sh"
  mkdir -p "$XDG_CONFIG_HOME/cim"
  cp "$BATS_TEST_DIRNAME/../home/.config/cim/cim.env" "$XDG_CONFIG_HOME/cim/cim.env"
  site sg "RJ - SG"
  site roc
  run "$CIM" site use
  [ "$status" -eq 2 ]
  run "$CIM" site use roc
  [ "$status" -eq 0 ]
  [[ "$output" == *"cim uses roc when no site is named (~/.config/cim/cim.local.env: CIM_SITE=roc)"* ]]
  grep -qx 'CIM_SITE=roc' "$XDG_CONFIG_HOME/cim/cim.local.env"
  run "$CIM" config show CIM_SITE
  [ "$output" = roc ]
  run "$CIM" site use
  [ "$status" -eq 0 ]
  [ "$output" = "roc (from CIM_SITE in ~/.config/cim/cim.local.env (cim site use))" ]
  run env -u ANFS_TABLE "$CIM" status --json
  [ "$(echo "$output" | yq -p json .site)" = roc ]
  run "$CIM" site list
  [[ "$output" == *$'roc\tok\ttrue'* && "$output" == *$'sg\tok\t-'* ]]
  # the directory you are in wins over it, and says so when you set it there
  cd "$SITES/sg"
  run "$CIM" site use
  [ "$output" = "sg (from the directory: ~/sites/sg)" ]
  run "$CIM" site use roc
  [ "$status" -eq 0 ]
  [[ "$output" == *"here, the directory wins: ~/sites/sg is sg's"* ]]
  cd "$HOME"
  # the environment wins over the file; --site over both
  CIM_SITE=sg run "$CIM" site use
  [ "$output" = "sg (from CIM_SITE in the environment)" ]
  # an unknown site, a bad name: 64, nothing written
  run "$CIM" site use nope
  [ "$status" -eq 64 ]
  [[ "$output" == *"no site nope in ~/sites; the sites: roc sg"* ]]
  run "$CIM" site use Bad
  [ "$status" -eq 64 ]
  grep -qx 'CIM_SITE=roc' "$XDG_CONFIG_HOME/cim/cim.local.env"
}

@test "the site's line: every list and status name it first, on stderr; never in --json, the rows or completion" {
  layered_site
  discover
  enrolled node2
  for c in "device list" "host list" "network list" "service list" status; do
    run --separate-stderr "$CIM" $c
    [ "$status" -eq 0 ] || { echo "cim $c: $output $stderr"; false; }
    [[ "${stderr_lines[0]}" == "site sg · RJ - SG"* ]] || { echo "cim $c: $stderr"; false; }
    [[ "$output" != *"site sg"* ]] || { echo "cim $c: $output"; false; }
    run --separate-stderr env -u ANFS_TABLE "$CIM" $c --json
    [[ "$stderr" != *"site sg"* ]] || { echo "cim $c --json: $stderr"; false; }
    ANFS_LIST_COMPLETING=1 run --separate-stderr "$CIM" $c
    [[ "$stderr" != *"site sg"* ]] || { echo "cim $c, completing: $stderr"; false; }
  done
  run --separate-stderr "$CIM" status
  [[ "${stderr_lines[0]}" == "site sg · RJ - SG · discovered 0 min ago · key authorized · agent "* ]]
  # a site.yml with no name: the site alone
  printf 'cim: ">=0.3"\n' > "$SITES/sg/site.yml"
  run --separate-stderr "$CIM" device list
  [ "${stderr_lines[0]}" = "site sg" ]
}

@test "CIM_SITE from cim.local.env; no CIM_SITES_DIR: the site is still found from the directory" {
  site sg
  site roc
  mkdir -p "$XDG_CONFIG_HOME/cim"
  echo "CIM_SITE=roc" > "$XDG_CONFIG_HOME/cim/cim.local.env"
  run "$CIM" site show --json
  [ "$(echo "$output" | yq -p json .site)" = roc ]
  rm "$XDG_CONFIG_HOME/cim/cim.local.env"
  unset CIM_SITES_DIR
  cd "$SITES/sg"
  run "$CIM" site show --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .site)" = sg ]
  cd "$HOME"
  run "$CIM" site show
  [ "$status" -eq 1 ]
  [[ "$output" == *"no sites in ~/.config/cim/sites"*"next: cim site new <name>"* ]]
}

@test "a site is a directory with a site.yml: cm.yml is not one, CM_SITES_DIR is not read" {
  site sg
  mkdir -p "$SITES/old/inventory"
  cp "$SITES/sg/inventory/hosts.yml" "$SITES/old/inventory/"
  printf 'name: old\n' > "$SITES/old/cm.yml"
  run "$CIM" status --site old
  [ "$status" -eq 1 ]
  run env -u ANFS_TABLE "$CIM" status --json
  [ "$(echo "$output" | yq -p json .site)" = sg ]
  run "$CIM" device ls --site Bad
  [ "$status" -eq 64 ]
  unset CIM_SITES_DIR
  CM_SITES_DIR="$SITES" run "$CIM" site list
  [[ "$output" == *"no sites in ~/.config/cim/sites"* ]]
}

@test "site show: the site, why it is the one, its files, state, discovery, key and agent" {
  site sg "RJ - SG"
  run "$CIM" site show
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Name: sg" ]
  [[ "$output" == *"Display name: RJ - SG"* && "$output" == *"Hosts declared: 1"* && "$output" == *"Discovery: none yet (cim device discover)"* ]]
  [[ "$output" == *"From: the only site in ~/sites"* ]]
  [[ "$output" == *"Services: ~/sites/sg/services.yml (0 entries)"* && "$output" == *"Cluster: ~/sites/sg/cluster.yml (none yet)"* ]]
  [[ "$output" == *"State: ~/.local/state/cim/sites/sg"* && "$output" == *"Data: ~/.local/share/cim/sites/sg"* ]]
  [[ "$output" == *"Agent: not running"* ]]
  [[ "$output" != *"Outputs:"* ]]                                  # nothing published: no section
  mkdir -p "$XDG_STATE_HOME/cim/sites/sg"
  echo "all: {}" > "$XDG_STATE_HOME/cim/sites/sg/discovered.yml"
  run "$CIM" site show --json
  [ "$(echo "$output" | yq -p json .discovered_age)" = "0 min" ]
  [ "$(echo "$output" | yq -p json .key_source)" = none ]
  [ "$(echo "$output" | yq -p json -o json -I0 .outputs)" = '{"network":null,"services":null}' ]
  # a detail view: site list's keys first, then its own; typed
  [ "$(echo "$output" | yq -p json -o json -I0 '[keys[0], keys[1], keys[2], keys[3], keys[4], keys[5]]')" = '["site","status","current","name","lan","dir"]' ]
  [ "$(echo "$output" | yq -p json '.current | tag')" = '!!bool' ]
  [ "$(echo "$output" | yq -p json '.key_authorized | tag')" = '!!bool' ]
}

@test "site new: the whole site from the skeleton and the options, and its key; refused when it exists; -n makes nothing" {
  site sg "RJ - SG" 172.31.1.0/24
  run "$CIM" site new roc -n --lan 172.31.9.0/24 --gateway 172.31.9.1
  [ "$status" -eq 0 ]
  [[ "$output" == *"index    1"* && "$output" == *"domain   roc.rws.internal"* && "$output" == *"pool     172.31.9.200-172.31.9.254"* ]]
  [ ! -e "$SITES/roc" ]
  [ ! -e "$XDG_DATA_HOME/cim/sites/roc" ]
  run "$CIM" site new roc --name "RJ - US - ROC" --lan 172.31.9.0/24 --gateway 172.31.9.1 --storage 172.31.10.0/24
  [ "$status" -eq 0 ]
  [[ "$output" == *"next: cim site use roc, cim site agent, then the devices: cim device discover"* ]]
  gv="$SITES/roc/inventory/group_vars/all.yml"
  [ "$(yq .tenant_supernet "$gv")" = 10.1.0.0/16 ]
  [ "$(yq .storage_cidr "$gv")" = 172.31.10.0/24 ]
  [ "$(yq .lan_dns[0] "$gv")" = 172.31.9.1 ]
  [ "$(yq .ip_blocks.node[0] "$gv")" = 100 ]
  [ "$(yq '.ansible_user' "$gv")" = '{{ automation_user }}' ]
  [ "$(yq .name "$SITES/roc/site.yml")" = "RJ - US - ROC" ]
  [ "$(yq .cim "$SITES/roc/site.yml")" = ">=$(sed -n 's/^version: *//p' "$BATS_TEST_DIRNAME/../package.yml")" ]
  [ "$(yq .discover.max_age_minutes "$SITES/roc/site.yml")" = 10 ]
  [ "$(yq .tofu.backend "$SITES/roc/site.yml")" = local ]
  # proxmox: is a key, so a yq edit lands in it, not after the file's last comment
  [ "$(yq '.proxmox.endpoint' "$SITES/roc/site.yml")" = "" ]
  yq -i '.proxmox.endpoint = "https://10.0.0.10:8006/"' "$SITES/roc/site.yml"
  [ "$(grep -c '^proxmox:' "$SITES/roc/site.yml")" = 1 ]
  [ "$(tail -1 "$SITES/roc/site.yml" | sed 's/ *#.*//')" = "  insecure: true" ]
  [ ! -e "$SITES/roc/cm.yml" ]
  [ "$(yq '. | length' "$SITES/roc/services.yml")" = 0 ]
  [ "$(yq '. | length' "$SITES/roc/network.yml")" = 0 ]
  grep -q 'cim kinds' "$SITES/roc/services.yml"
  [ "$(yq -o json -I0 '.members' "$SITES/roc/cluster.yml")" = '[]' ]
  [ "$(yq '.all.hosts' "$SITES/roc/inventory/hosts.yml")" = "{}" ]
  [ "$(yq .plugin "$SITES/roc/inventory/zz-groups.yml")" = ansible.builtin.constructed ]
  [ -f "$SITES/roc/inventory/group_vars/truenas.yml" ]
  # its key, made with it and authorized
  [ -f "$XDG_DATA_HOME/cim/sites/roc/ssh/id_ed25519" ]
  [ "$(grep -cv '^#' "$SITES/roc/ssh/authorized_keys")" -eq 1 ]
  grep -q " cim@roc$" "$SITES/roc/ssh/authorized_keys"
  run "$CIM" site key --site roc
  [ "$status" -eq 0 ]
  run "$CIM" site list
  [[ "$output" == *$'roc\tok\t-\tRJ - US - ROC\t172.31.9.0/24'* ]]
  run "$CIM" site new roc --lan 172.31.9.0/24 --gateway 172.31.9.1
  [ "$status" -eq 73 ]
}

@test "site new --ip-blocks: an existing scheme over the defaults, in all.yml; overlaps and the pool refused" {
  run "$CIM" site new lab -n --lan 10.40.0.0/24 --gateway 10.40.0.1 --domain lab.internal --ip-blocks node=10-19,backplane=1-9
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"ip-plan  backplane=1-9,kvm=20-29,nas=30-39,routing=40-49,interconnect=50-59,node=10-19,services=120-149,exposed=150-199"* ]]
  [ ! -e "$SITES/lab" ]
  run "$CIM" site new lab --lan 10.40.0.0/24 --gateway 10.40.0.1 --domain lab.internal --pool '' \
    --ip-blocks 'node=10-19, backplane=1-9, routing=, ceph=60-69'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  gv="$SITES/lab/inventory/group_vars/all.yml"
  [ "$(yq -o json -I0 .ip_blocks.node "$gv")" = '[10,19]' ]
  [ "$(yq -o json -I0 .ip_blocks.backplane "$gv")" = '[1,9]' ]
  [ "$(yq -o json -I0 .ip_blocks.ceph "$gv")" = '[60,69]' ]
  [ "$(yq '.ip_blocks | has("routing")' "$gv")" = false ]
  [ "$(yq '.ip_blocks | keys | .[0]' "$gv")" = backplane ]
  grep -q 'edit them here before devices are defined' "$gv"
  # a node defined in it takes its address from it: pve1 at .11
  printf 'Nmap scan report for 10.40.0.50\nMAC Address: 52:54:00:00:00:11 (QEMU)\nNmap done\n' > "$BATS_TEST_TMPDIR/scan.txt"
  run "$CIM" device discover --site lab --from "$BATS_TEST_TMPDIR/scan.txt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  run "$CIM" device define 10.40.0.50 pve1 --role node --os proxmox -y --site lab
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq .all.hosts.pve1.target_ip "$SITES/lab/inventory/hosts.yml")" = 10.40.0.11 ]
  # refused: an overlap (a default it moved onto), a range out of 1-254, a bad item, the DHCP pool
  run "$CIM" site new lab2 -n --lan 10.40.0.0/24 --gateway 10.40.0.1 --domain x.internal --ip-blocks node=10-19
  [ "$status" -eq 64 ]
  [[ "$output" == *"the IP plan's node block .10-.19 overlaps backplane's .10-.19"* ]]
  run "$CIM" site new lab2 -n --lan 10.40.0.0/24 --gateway 10.40.0.1 --domain x.internal --ip-blocks node=200-300
  [ "$status" -eq 64 ]
  [[ "$output" == *"first and last are 1-254"* ]]
  run "$CIM" site new lab2 -n --lan 10.40.0.0/24 --gateway 10.40.0.1 --domain x.internal --ip-blocks node:10-19
  [ "$status" -eq 64 ]
  [[ "$output" == *"<role>=<first>-<last>"* ]]
  run "$CIM" site new lab2 -n --lan 10.40.0.0/24 --gateway 10.40.0.1 --domain x.internal --ip-blocks exposed=150-210
  [ "$status" -eq 64 ]
  [[ "$output" == *"exposed block .150-.210 is in the DHCP pool 10.40.0.200-10.40.0.254"* ]]
}

@test "site new refuses a bad name, a gateway outside the LAN, and no domain; CIM_SITES_DIR defaults to ~/.config/cim/sites" {
  run "$CIM" site new Bad --lan 10.0.0.0/24 --gateway 10.0.0.1 --domain x.internal
  [ "$status" -eq 64 ]
  [[ "$output" == *"'Bad' is not a site name (lowercase letters, digits and -)"* ]]
  run "$CIM" site new lab --lan 10.0.0.0/24 --gateway 10.9.9.1 --domain x.internal
  [ "$status" -eq 64 ]
  [[ "$output" == *"--gateway is needed, an address in 10.0.0.0/24"* ]]
  run "$CIM" site new lab --lan 10.0.0.0/24 --gateway 10.0.0.1
  [ "$status" -eq 64 ]
  [[ "$output" == *"--domain is needed"* ]]
  # a CIM_SITES_DIR set to what is not there is a mistake; none set, the default is made
  CIM_SITES_DIR="$HOME/nowhere" run "$CIM" site new lab --lan 10.0.0.0/24 --gateway 10.0.0.1 --domain x.internal
  [ "$status" -eq 1 ]
  [[ "$output" == *"CIM_SITES_DIR is ~/nowhere, which is not a directory"* ]]
  [ ! -e "$HOME/nowhere" ]
  unset CIM_SITES_DIR
  run "$CIM" site new lab --lan 10.0.0.0/24 --gateway 10.0.0.1 --domain x.internal
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -f "$XDG_CONFIG_HOME/cim/sites/lab/site.yml" ]
  # the key stays DATA, beside the toolchain
  [ -f "$XDG_DATA_HOME/cim/sites/lab/ssh/id_ed25519" ]
  run "$CIM" site list
  [[ "$output" == lab$'\t'ok* ]]
}

@test "site new -i offers each default, and Enter takes it" {
  site sg "RJ - SG" 172.31.1.0/24
  run bash -c "printf '\n\n\n\n\n\n\n\n\n\n' | ANFS_TEST_TERMINAL=1 '$CIM' site new lab -i -n --lan 10.7.0.0/24 --gateway 10.7.0.1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"(INDEX) [1]"* && "$output" == *"(DOMAIN) [lab.rws.internal]"* ]]
  [[ "$output" == *"pool     10.7.0.200-10.7.0.254"* ]]
}

@test "a new site goes end to end: site new, discover, define, list" {
  run "$CIM" site new lab --lan 172.31.1.0/24 --gateway 172.31.1.1 --domain lab.example.internal
  [ "$status" -eq 0 ]
  run "$CIM" device discover --site lab --from "$BATS_TEST_DIRNAME/fixtures/nmap-sg.txt"
  [ "$status" -eq 0 ]
  run "$CIM" device define 172.31.1.41 --role node --site lab -y
  [ "$status" -eq 0 ]
  run "$CIM" device define 172.31.1.161 --role truenas --site lab -y
  [ "$status" -eq 0 ]
  run "$CIM" device ls --site lab
  [[ "$output" == *$'node1\tpresent\tcim device define node1 -i\tnode\tdebian\t70:70:FC:05:2D:69\t172.31.1.41\t172.31.1.101'* ]]
  [[ "$output" == *$'nas1\tpresent\tcim device enroll nas1\tnas\ttruenas\tE8:FF:1E:DF:94:05\t172.31.1.161\t172.31.1.31'* ]]
  # and the site's hosts: none yet, not a blank row; its ssh config is there
  run --separate-stderr "$CIM" host ls --site lab
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -f "$XDG_STATE_HOME/cim/sites/lab/ssh/config" ]
}

@test "a site cim site new made has what the hosts need: the IP plan, the groups, the automation account" {
  sg_site
  run "$CIM" site new roc --name "RJ - US - ROC" --lan 172.31.9.0/24 --gateway 172.31.9.1 --storage 172.31.10.0/24
  [ "$status" -eq 0 ]
  run "$CIM" status --site roc
  [ "$status" -eq 0 ]
  [[ "$output" == *"site roc · RJ - US - ROC · not discovered yet"* ]]
  run --separate-stderr "$CIM" device ls --site roc
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# --- The key and the agent -------------------------------------------------------------------

@test "key: none; --generate -n makes nothing; --generate makes the file and authorizes it; never twice" {
  site sg
  run "$CIM" site key
  [ "$status" -eq 1 ]
  [[ "$output" == *"none: cim site key --generate makes ~/.local/share/cim/sites/sg/ssh/id_ed25519"* ]]
  run "$CIM" site key --generate -n
  [ "$status" -eq 0 ]
  [ ! -e "$XDG_DATA_HOME/cim/sites/sg/ssh/id_ed25519" ]
  [ ! -e "$SITES/sg/ssh/authorized_keys" ]
  run "$CIM" site key --generate
  [ "$status" -eq 0 ]
  [ -f "$XDG_DATA_HOME/cim/sites/sg/ssh/id_ed25519" ]
  [ "$(stat -c %a "$XDG_DATA_HOME/cim/sites/sg/ssh/id_ed25519")" = 600 ]
  [ "$(stat -c %a "$XDG_DATA_HOME/cim/sites/sg/ssh")" = 700 ]
  grep -q "cim@sg" "$SITES/sg/ssh/authorized_keys"
  [[ "$output" == *"in the site's ssh/authorized_keys (1 keys)"* ]]
  run "$CIM" site key --generate
  [ "$status" -eq 0 ]
  [ "$(grep -c . "$SITES/sg/ssh/authorized_keys")" -eq 1 ]
}

@test "key: a key the site does not allow is refused, so cim cannot lock itself out; status says so" {
  site sg
  mkdir -p "$SITES/sg/ssh" "$XDG_DATA_HOME/cim/sites/sg/ssh"
  ssh-keygen -q -t ed25519 -N "" -C other -f "$HOME/other"
  cat "$HOME/other.pub" > "$SITES/sg/ssh/authorized_keys"
  ssh-keygen -q -t ed25519 -N "" -C mine -f "$XDG_DATA_HOME/cim/sites/sg/ssh/id_ed25519"
  run "$CIM" site key
  [ "$status" -eq 1 ]
  [[ "$output" == *"NOT in the site's ssh/authorized_keys"* ]]
  run env -u ANFS_TABLE "$CIM" status --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .next)" = "cim site key" ]
  [[ "$(echo "$output" | yq -p json .reason)" == "its public half is not in the site's ssh/authorized_keys"* ]]
  # with options before the key on its line, and a comment line, it is found
  { echo "# operators"; echo "from=\"10.0.0.0/8\" $(cat "$XDG_DATA_HOME/cim/sites/sg/ssh/id_ed25519.pub")"; } >> "$SITES/sg/ssh/authorized_keys"
  run "$CIM" site key --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .result.authorized)" = true ]
  [ "$(echo "$output" | yq -p json '.result.keys | tag')" = '!!int' ]
  [ "$(echo "$output" | yq -p json .result.keys)" = 2 ]
  run env -u ANFS_TABLE "$CIM" status --json
  [ "$(echo "$output" | yq -p json .next)" = "cim device discover" ]
}

@test "key: CIM_SSH_PRIVATE_KEY wins over the file, and never reaches the output" {
  site sg
  mkdir -p "$SITES/sg/ssh"
  ssh-keygen -q -t ed25519 -N "" -C env -f "$HOME/envkey"
  cat "$HOME/envkey.pub" > "$SITES/sg/ssh/authorized_keys"
  CIM_SSH_PRIVATE_KEY="$(cat "$HOME/envkey")" run "$CIM" site key --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .result.source)" = env ]
  [[ "$output" != *"PRIVATE KEY"* ]]
  CIM_SSH_PRIVATE_KEY="$(cat "$HOME/envkey")" run "$CIM" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"key authorized"* && "$output" != *"PRIVATE KEY-"* ]]
  CIM_SSH_PRIVATE_KEY="not a key" run "$CIM" site key
  [ "$status" -eq 1 ]
  [[ "$output" == *"CIM_SSH_PRIVATE_KEY is not a private key"* ]]
}

@test "the key is never made as a side effect: only new and key --generate make one; anything else is 77" {
  sg_site
  discover
  stub_venv
  kvm_stubs
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  enrolled node2
  printf 'router: {kind: vyos, image: {file_id: x}, members: {vyos1: {node: node2}}}\n' > "$SITES/sg/network.yml"
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x'
  enrolled kvm1
  for c in "site agent" "host apply node2 -y" "host test node2" "host plan" "device enroll kvm1 -y" "host ssh node2 -- true" \
      "host update kvm1 -y" "media attach node2"; do
    run "$CIM" $c
    [ "$status" -eq 77 ] || { echo "cim $c: $status: $output"; false; }
    [[ "$output" == *"sg has no key: cim site key --generate makes one"* ]] || { echo "cim $c: $output"; false; }
  done
  # the gate first for an entry: the cluster below it is not there
  run "$CIM" network apply router -y
  [ "$status" -eq 75 ]
  # status, show, setup and the lists say there is none, and make none
  for c in status "site show" "setup -n" setup "device ls" "host ls" "site key"; do
    run "$CIM" $c
  done
  [ ! -e "$XDG_DATA_HOME/cim/sites/sg/ssh/id_ed25519" ]
  [ ! -e "$SITES/sg/ssh/authorized_keys" ]
  [ ! -e "$HOME/ansible-run" ]
  run env -u ANFS_TABLE "$CIM" status --json
  [ "$(echo "$output" | yq -p json .next)" = "cim site key --generate" ]
  [ "$(echo "$output" | yq -p json .reason)" = "the site has no key" ]
  # key --generate makes it, and then they run
  run "$CIM" site key --generate
  [ "$status" -eq 0 ]
  STUB_SSH_OK=172.31.1.21 run "$CIM" device enroll kvm1 -y
  [ "$status" -eq 0 ]
}

@test "agent: loads the site key for its lifetime, says how long is left, --stop takes it out" {
  keyed_site sg
  run "$CIM" site agent --status
  [ "$status" -eq 1 ]
  [[ "$output" == *"not running"* ]]
  CIM_AGENT_LIFETIME=2h run "$CIM" site agent
  [ "$status" -eq 0 ]
  [[ "$output" == *"the site key loaded, 1h 59m left"* || "$output" == *"the site key loaded, 2h 00m left"* ]]
  sock="$CIM_RUNTIME_DIR/sites/sg/agent.sock"
  [ -S "$sock" ]
  [ "$(SSH_AUTH_SOCK="$sock" ssh-add -l | grep -c .)" -eq 1 ]
  [ "$(stat -c %a "$XDG_STATE_HOME/cim/sites/sg/ssh")" = 700 ]
  [ "$(stat -c %a "$CIM_RUNTIME_DIR/sites/sg")" = 700 ]
  grep -q " cim@sg$" "$XDG_STATE_HOME/cim/sites/sg/ssh/site.pub"
  run "$CIM" site agent --status --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .result.agent)" = running ]
  [ "$(echo "$output" | yq -p json '.result.left | tag')" = '!!int' ]
  run "$CIM" site agent
  [ "$(SSH_AUTH_SOCK="$sock" ssh-add -l | grep -c .)" -eq 1 ]   # loaded once
  run "$CIM" site agent --stop
  [ "$status" -eq 0 ]
  [ ! -e "$sock" ]
  run "$CIM" site agent --status
  [ "$status" -eq 1 ]
}

@test "agent: another key in it is replaced by the site's; no key is 77; the live runtime dir is refused" {
  site sg
  run "$CIM" site agent
  [ "$status" -eq 77 ]
  [[ "$output" == *"sg has no key: cim site key --generate makes one"* ]]
  run "$CIM" site key --generate
  run "$CIM" site agent
  sock="$CIM_RUNTIME_DIR/sites/sg/agent.sock"
  ssh-keygen -q -t ed25519 -N "" -f "$HOME/stray"
  SSH_AUTH_SOCK="$sock" ssh-add -D >/dev/null 2>&1
  SSH_AUTH_SOCK="$sock" ssh-add -q "$HOME/stray"
  run "$CIM" site agent
  [ "$(SSH_AUTH_SOCK="$sock" ssh-add -l | grep -c .)" -eq 1 ]
  SSH_AUTH_SOCK="$sock" ssh-add -l | grep -q "$(ssh-keygen -lf "$XDG_DATA_HOME/cim/sites/sg/ssh/id_ed25519.pub" | awk '{ print $2 }')"
  CIM_RUNTIME_DIR="/tmp/cim-$(id -u)" run "$CIM" site agent
  [ "$status" -eq 1 ]
  [[ "$output" == *"refusing /tmp/cim-$(id -u) under a test"* ]]
  [ -n "${XDG_RUNTIME_DIR:-}" ] || return 0
  CIM_RUNTIME_DIR="$XDG_RUNTIME_DIR/cim" run "$CIM" site agent --status
  [ "$status" -eq 1 ]
  [[ "$output" == *"refusing"* ]]
}

@test "agent --stop stops the agent serving the socket, with no agent.pid or a wrong one; a stale socket is replaced" {
  keyed_site sg
  run "$CIM" site agent
  [ "$status" -eq 0 ]
  sock="$CIM_RUNTIME_DIR/sites/sg/agent.sock"
  pid="$(cat "$CIM_RUNTIME_DIR/sites/sg/agent.pid")"
  [ "$(cim_test_agent_pids "$BATS_TEST_TMPDIR")" = "$pid" ]
  # agent.pid gone, then naming another process: --stop still finds the agent by its socket, and
  # never kills the pid the file names
  rm "$CIM_RUNTIME_DIR/sites/sg/agent.pid"
  run "$CIM" site agent --stop
  [ "$status" -eq 0 ]
  [ -z "$(cim_test_agent_pids "$BATS_TEST_TMPDIR")" ]
  [ ! -e "$sock" ]
  run "$CIM" site agent
  sleep 300 3>&- & other=$!
  echo "$other" > "$CIM_RUNTIME_DIR/sites/sg/agent.pid"
  run "$CIM" site agent --stop
  [ -z "$(cim_test_agent_pids "$BATS_TEST_TMPDIR")" ]
  kill -0 "$other"
  kill "$other"
  # the socket gone but its agent alive: the next agent replaces it, so one agent per site
  run "$CIM" site agent
  rm "$sock"
  run "$CIM" site agent
  [ "$status" -eq 0 ]
  [ "$(cim_test_agent_pids "$BATS_TEST_TMPDIR" | grep -c .)" -eq 1 ]
  [ "$(cim_test_agent_pids "$BATS_TEST_TMPDIR")" = "$(cat "$CIM_RUNTIME_DIR/sites/sg/agent.pid")" ]
}

@test "the tests' teardown stops a test's agents, and none other: cim's, one by SSH_AGENT_PID, never the person's" {
  keyed_site sg
  run "$CIM" site agent
  # an agent of the test's own, outside its directory (a socket path is capped at 104 bytes on
  # macOS, and OpenSSH 10 puts a plain ssh-agent -s's in ~/.ssh/agent): found by SSH_AGENT_PID
  short="$(mktemp -d /tmp/cim-test.XXXXXX)"
  eval "$(ssh-agent -a "$short/agent.sock" -s)" >/dev/null
  rm -rf "$short"
  own="$SSH_AGENT_PID"
  [ -n "$(cim_test_agent_pids "$BATS_TEST_TMPDIR")" ]
  kill -0 "$own"
  # an agent outside the test's directory (as the person's are) is left alone
  mkdir -p "$BATS_FILE_TMPDIR/elsewhere"
  ssh-agent -a "$BATS_FILE_TMPDIR/elsewhere/agent.sock" -s > "$BATS_FILE_TMPDIR/elsewhere/env"
  outside="$(sed -n 's/^SSH_AGENT_PID=\([0-9]*\);.*/\1/p' "$BATS_FILE_TMPDIR/elsewhere/env")"
  cim_test_reap_agents "$BATS_TEST_TMPDIR"
  [ -z "$(cim_test_agent_pids "$BATS_TEST_TMPDIR")" ]
  run kill -0 "$own"
  [ "$status" -ne 0 ]
  kill -0 "$outside"
  kill "$outside"
}

# --- The library -----------------------------------------------------------------------------

@test "the library: sourcing it defines functions only, the names of the contract, and no command" {
  lib 'declare -F | awk "{ print \$3 }"'
  [ "$status" -eq 0 ]
  local f missing=""
  for f in cim_paths cim_site cim_site_dirs cim_site_default cim_yq cim_require_yq cim_conf \
      cim_key_resolve cim_key_require cim_key_file cim_key_generate cim_key_summary \
      cim_agent_paths cim_agent_state cim_agent_ensure cim_agent_stop cim_agent_pids cim_agent_summary cim_agent_left \
      cim_record_get cim_record_put cim_record_apply cim_record_verify cim_record_stage cim_entry_stage \
      cim_record_update cim_layer_names cim_layer_cmd cim_gate cim_layer_ok cim_layer_entries cim_kinds cim_site_json \
      cim_lan_hosts cim_age cim_site_say cim_log_new cim_host_log_file cim_host_log_event cim_host_logs_split; do
    grep -qx "$f" <<< "$output" || missing+=" $f"
  done
  [ -z "$missing" ] || { echo "missing:$missing"; false; }
  ! grep -q '^cmd_' <<< "$output"
  ! grep -q '^complete_' <<< "$output"
  # nothing printed, nothing made, no command declared
  lib 'echo "commands: ${#CLI_NAMES[@]}"'
  [ "$output" = "commands: 0" ]
  [ ! -e "$XDG_STATE_HOME/cim" ]
}

@test "the library: cim_site's variables, cim_conf, the paths; several sites is 2" {
  site sg "RJ - SG"
  lib 'cim_site sg; printf "%s\n" "$SITE_NAME" "$SITE_DIR" "$SITE_CONF" "$SITE_INV" "$SITE_CLUSTER" "$SITE_NETWORK" "$SITE_SERVICES" \
       "$SITE_STATE" "$SITE_DATA" "$SITE_DISCOVERED" "$SITE_LOGS" "$CIM_VENV" "$CIM_COLLECTIONS" "$CIM_PLUGINS"; cim_conf .name; echo "$CIM_RUNTIME"'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = sg ]
  [ "${lines[1]}" = "$SITES/sg" ]
  [ "${lines[2]}" = "$SITES/sg/site.yml" ]
  [ "${lines[3]}" = "$SITES/sg/inventory" ]
  [ "${lines[4]}" = "$SITES/sg/cluster.yml" ]
  [ "${lines[5]}" = "$SITES/sg/network.yml" ]
  [ "${lines[6]}" = "$SITES/sg/services.yml" ]
  [ "${lines[7]}" = "$XDG_STATE_HOME/cim/sites/sg" ]
  [ "${lines[8]}" = "$XDG_DATA_HOME/cim/sites/sg" ]
  [ "${lines[9]}" = "$XDG_STATE_HOME/cim/sites/sg/discovered.yml" ]
  [ "${lines[10]}" = "$XDG_STATE_HOME/cim/sites/sg/logs" ]
  [ "${lines[11]}" = "$XDG_DATA_HOME/cim/venv" ]
  [ "${lines[12]}" = "$XDG_DATA_HOME/cim/collections" ]
  [ "${lines[13]}" = "$XDG_DATA_HOME/cim/plugins" ]
  [ "${lines[14]}" = "RJ - SG" ]
  [ "${lines[15]}" = "$CIM_RUNTIME_DIR" ]
  site roc
  lib 'cim_site'
  [ "$status" -eq 2 ]
  [[ "$output" == *"xm: several sites (roc, sg)"*"next: cim site use <site>"* ]]
  # cim's settings reach a tool that sources the library: from cim.local.env
  mkdir -p "$XDG_CONFIG_HOME/cim"
  printf 'CIM_SITE=roc\nCIM_AGENT_LIFETIME=30m\n' > "$XDG_CONFIG_HOME/cim/cim.local.env"
  lib 'cim_site; echo "$SITE_NAME $CIM_AGENT_LIFETIME"'
  [ "$output" = "roc 30m" ]
}

@test "the library: cim_key_require is 77 with no key, saying how; cim_agent_ensure loads the key" {
  site sg
  lib 'cim_site sg; cim_key_require'
  [ "$status" -eq 77 ]
  [[ "$output" == *"cim site key --generate"* ]]
  run "$CIM" site key --generate
  lib 'cim_site sg; cim_agent_ensure; echo "$SSH_AUTH_SOCK"; ssh-add -l | grep -c .'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$CIM_RUNTIME_DIR/sites/sg/agent.sock" ]
  [ "${lines[1]}" = 1 ]
}

@test "installed, the library is named by its link (~/.local/lib/cim) in what cim prints" {
  sg_site
  discover
  enrolled node2
  mkdir -p "$HOME/.local/bin"
  ln -s "$CIM_LIB" "$HOME/.local/lib/cim"
  ln -s "$(cd "$(dirname "$CIM")" && pwd -P)/cim" "$HOME/.local/bin/cim"
  run "$HOME/.local/bin/cim" host show node2
  [ "$status" -eq 0 ]
  [[ "$output" == *"ANSIBLE_CONFIG=~/.local/lib/cim/ansible/ansible.cfg"* ]]
}

# --- Devices ---------------------------------------------------------------------------------

@test "device discover --from: the site's discovered.yml in its state directory, known MACs by name" {
  sg_site
  discover
  [[ "$output" == *"reading saved nmap output"* && "$output" == *"Found 5 known and 1 unknown device(s)"* ]]
  f="$XDG_STATE_HOME/cim/sites/sg/discovered.yml"
  [ "$(yq '.all.hosts.node2.ansible_host' "$f")" = 172.31.1.41 ]
  [ "$(yq '.all.children.unknown.hosts.host_172_31_1_47.discovered_mac' "$f")" = "6A:00:11:22:33:44" ]
  [ "$(yq '.all.hosts.nas1.discovered_vendor' "$f")" = "Shenzhen AZW Technology" ]
}

# This machine on SG's LAN, at 172.31.1.5 on br0 (MAC 52:54:00:AA:BB:01), and a live scan's tools:
# sudo records what it runs and runs it; nmap prints the fixture's scan (STUB_NMAP_RC: its exit,
# STUB_NMAP_OUT: what it prints instead)
net_stubs() {
  local b="$BATS_TEST_TMPDIR/netbin"
  mkdir -p "$b"
  cat > "$b/ip" <<'SH'
#!/bin/sh
case "$*" in
  "-4 -o addr show") echo "2: br0    inet 172.31.1.5/24 brd 172.31.1.255 scope global br0\       valid_lft forever" ;;
  "-o link show dev br0") echo "2: br0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT\    link/ether 52:54:00:aa:bb:01 brd ff:ff:ff:ff:ff:ff" ;;
  *) exit 1 ;;
esac
SH
  printf '#!/bin/sh\necho "sudo $*" >> "$HOME/sudo-run"\n[ "$1" = -v ] && exit 0\n[ "$1" = -n ] && exit 0\nexec "$@"\n' > "$b/sudo"
  mkdir -p "$BATS_TEST_TMPDIR/brew/bin"
  printf '#!/bin/sh\nif [ -n "${STUB_NMAP_OUT:-}" ]; then cat "$STUB_NMAP_OUT"; else cat "%s"; fi\nexit "${STUB_NMAP_RC:-0}"\n' \
    "$BATS_TEST_DIRNAME/fixtures/nmap-sg.txt" > "$BATS_TEST_TMPDIR/brew/bin/nmap"
  chmod +x "$b"/* "$BATS_TEST_TMPDIR/brew/bin/nmap"
  export PATH="$b:$PATH:$BATS_TEST_TMPDIR/brew/bin"
}

@test "device discover: nmap under sudo by its full path; this machine added, its MAC its interface's" {
  sg_site
  net_stubs
  run "$CIM" device discover --site sg
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx "sudo $BATS_TEST_TMPDIR/brew/bin/nmap -sn -PR 172.31.1.0/24" "$HOME/sudo-run"
  [[ "$output" == *"\$ sudo $BATS_TEST_TMPDIR/brew/bin/nmap -sn -PR 172.31.1.0/24"* ]]
  f="$XDG_STATE_HOME/cim/sites/sg/discovered.yml"
  [ "$(yq '.all.children.unknown.hosts.host_172_31_1_5.discovered_mac' "$f")" = "52:54:00:AA:BB:01" ]
  [ "$(yq '.all.children.unknown.hosts.host_172_31_1_5.discovered_local' "$f")" = true ]
  [ "$(yq '.all.hosts.node2.discovered_local // "none"' "$f")" = none ]
  # no scan's file left beside it
  [ -z "$(find "$(dirname "$f")" -name 'discovered.yml.*')" ]
}

@test "device discover: a scan that fails leaves discovered.yml as it was" {
  sg_site
  discover
  f="$XDG_STATE_HOME/cim/sites/sg/discovered.yml"
  before="$(cat "$f")"
  net_stubs
  STUB_NMAP_RC=1 run "$CIM" device discover --site sg
  [ "$status" -ne 0 ]
  [[ "$output" == *"the scan failed (nmap exit 1)"*"left as it was"* ]]
  [ "$(cat "$f")" = "$before" ]
  # exit 0 but cut short (no "Nmap done"): the same
  head -n 3 "$BATS_TEST_DIRNAME/fixtures/nmap-sg.txt" > "$BATS_TEST_TMPDIR/short.txt"
  STUB_NMAP_OUT="$BATS_TEST_TMPDIR/short.txt" run "$CIM" device discover --site sg
  [ "$status" -ne 0 ]
  [[ "$output" == *"no 'Nmap done' line"* ]]
  [ "$(cat "$f")" = "$before" ]
  [ -z "$(find "$(dirname "$f")" -name 'discovered.yml.*')" ]
}

@test "device discover --from: this machine's address in saved output gets its MAC; absent, it is not added" {
  sg_site
  net_stubs
  { sed '/^Nmap done/d' "$BATS_TEST_DIRNAME/fixtures/nmap-sg.txt"
    printf 'Nmap scan report for node9 (172.31.1.5)\nHost is up.\nNmap done: 256 IP addresses (8 hosts up) scanned in 2 seconds\n'
  } > "$BATS_TEST_TMPDIR/scan.txt"
  run "$CIM" device discover --site sg --from "$BATS_TEST_TMPDIR/scan.txt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  f="$XDG_STATE_HOME/cim/sites/sg/discovered.yml"
  [ "$(yq '.all.children.unknown.hosts.host_172_31_1_5.discovered_mac' "$f")" = "52:54:00:AA:BB:01" ]
  [ "$(yq '.all.children.unknown.hosts.host_172_31_1_5.discovered_name' "$f")" = node9 ]
  # declared by that MAC, it is known by its name
  yq -i '.all.hosts.bp9 = {"mac_address": "52:54:00:AA:BB:01", "target_ip": "172.31.1.5", "role": "backplane", "os": "debian"}' "$SITES/sg/inventory/hosts.yml"
  run "$CIM" device discover --site sg --from "$BATS_TEST_TMPDIR/scan.txt"
  [ "$status" -eq 0 ]
  [ "$(yq '.all.hosts.bp9.ansible_host' "$f")" = 172.31.1.5 ]
  # saved output without this machine's address: it is what it says, nothing added
  run "$CIM" device discover --site sg --from "$BATS_TEST_DIRNAME/fixtures/nmap-sg.txt"
  [ "$status" -eq 0 ]
  [ "$(yq '.all.hosts.bp9 // "none"' "$f")" = none ]
}

@test "the backplane: this machine, discovered, is offered as one; a Debian one keeps its address; enroll it here" {
  sg_site
  net_stubs
  yq -i 'del(.all.hosts.gw1)' "$SITES/sg/inventory/hosts.yml"
  { sed '/^Nmap done/d' "$BATS_TEST_DIRNAME/fixtures/nmap-sg.txt"
    printf 'Nmap scan report for node9 (172.31.1.5)\nHost is up.\nNmap done: 256 IP addresses (8 hosts up)\n'
  } > "$BATS_TEST_TMPDIR/scan.txt"
  run "$CIM" device discover --site sg --from "$BATS_TEST_TMPDIR/scan.txt"
  [ "$status" -eq 0 ]
  run "$CIM" device ls
  [[ "$output" == *$'172.31.1.5\tdiscovered\tcim device define 172.31.1.5 node9 --role backplane --os debian --target-ip 172.31.1.5\t-\t-\t52:54:00:AA:BB:01'* ]]
  [[ "$output" == *$'172.31.1.1\tdiscovered\tcim device define 172.31.1.1 --role <kind>'* ]]
  run "$CIM" device show 172.31.1.5
  [[ "$output" == *"this machine, the one cim runs on: the site's backplane"* ]]
  # a Debian backplane's target is where it is, whatever its block says
  run "$CIM" device define 172.31.1.5 node9 --role backplane --os debian -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq -o json -I0 '.all.hosts.node9' "$SITES/sg/inventory/hosts.yml")" = '{"mac_address":"52:54:00:AA:BB:01","target_ip":"172.31.1.5","role":"backplane","os":"debian"}' ]
  run "$CIM" device ls
  [[ "$output" == *$'node9\tpresent\tcim device enroll node9\tbackplane\tdebian'* ]]
  # --os: a node's or a backplane's, each its own
  run "$CIM" device define 172.31.1.47 --role backplane --os proxmox -y
  [ "$status" -eq 64 ]
  [[ "$output" == *"--os for a backplane: raspios debian"* ]]
  run "$CIM" __complete device define --role backplane --os ""
  [[ "$output" == *raspios* && "$output" == *debian* && "$output" == *proxmox* ]]
  # enroll: here, with sudo; the address play leaves a Debian host's network as it is
  run "$CIM" site key --generate --site sg
  stub_venv
  kvm_stubs
  stub_recap "node9 : ok=3 changed=0 unreachable=0 failed=0"
  run "$CIM" device enroll node9 -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q 'playbooks/enroll.yml' "$HOME/ansible-run"
  [[ "$output" == *"host node9"*"enrolled"* ]]
  local a="$CIM_LIB/ansible"
  [ "$(yq -o json -I0 '.address_supported_os' "$a/roles/address/defaults/main.yml")" = '["raspios","pikvm","truenas","debian"]' ]
  [ "$(yq '.[0]["ansible.builtin.assert"].that' "$a/roles/address/tasks/debian.yml")" = "address_current == target_ip" ]
  ! grep -q 'nmcli\|hostname:\|ip addr\|interfaces' "$a/roles/address/tasks/debian.yml"
  # host-verify: a backplane with no boot media has none checked
  [ "$(yq '.[] | select(.hosts == "backplane") | .tasks[] | select(.name == "The backplane'"'"'s side") | .when' "$a/playbooks/host-verify.yml")" = "media_isos | default([]) | length > 0" ]
}

@test "device ls: every device, defined or discovered, its STATUS and NEXT; the list flags take some" {
  sg_site
  # before any discovery: what hosts.yml defines
  run --separate-stderr "$CIM" device ls
  [ "$status" -eq 0 ]
  [[ "$output" == *$'kvm1\tdefined\tcim device discover\tkvm\tpikvm'* ]]
  discover
  run --separate-stderr "$CIM" device ls
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == gw1$'\t'present$'\t'-$'\t'unmanaged* ]]
  [[ "$output" == *$'kvm1\tpresent\tcim device enroll kvm1\tkvm\tpikvm\tD8:3A:DD:E3:E6:89\t172.31.1.21\t172.31.1.21'* ]]
  [[ "$output" == *$'nas1\tpresent\tcim device enroll nas1\tnas\ttruenas\tE8:FF:1E:DF:94:05\t172.31.1.161\t172.31.1.31'* ]]
  # a node is filled in first (its install disk); one with no MAC too
  [[ "$output" == *$'node2\tpresent\tcim device define node2 -i\tnode\tdebian\t70:70:FC:05:2D:69\t172.31.1.41\t172.31.1.102'* ]]
  [[ "$output" == *$'node1\tdefined\tcim device define <MAC> node1\tnode\tdebian\t-\t-\t172.31.1.101'* ]]
  [[ "$output" == *$'172.31.1.47\tdiscovered\tcim device define 172.31.1.47 --role <kind>\t-\t-\t6A:00:11:22:33:44\t172.31.1.47'* ]]
  # in a list the cell is the bare command: never the reason
  [[ "$output" != *"("* ]]
  # with its disk, a node away from its target is to be prepared; at its target, prepared: enroll next
  yq -i '.all.hosts.node2.install_disk = "/dev/disk/by-id/x" | .all.hosts.node3.install_disk = "/dev/disk/by-id/y" | .all.hosts.node3.target_ip = "172.31.1.14"' "$SITES/sg/inventory/hosts.yml"
  run --separate-stderr "$CIM" device ls
  [[ "$output" == *$'node2\tpresent\tcim device prepare node2\tnode'* && "$output" == *$'node3\tprepared\tcim device enroll node3\tnode'* ]]
  run env -u ANFS_TABLE "$CIM" device ls --json
  [ "$(echo "$output" | yq -p json '.[] | select(.device == "nas1") | .vendor')" = "Shenzhen AZW Technology" ]
  [ "$(echo "$output" | yq -p json '.[] | select(.device == "node2") | .next')" = "cim device prepare node2" ]
  [ "$(echo "$output" | yq -p json '.[] | select(.device == "gw1") | .next')" = null ]
  [ "$(echo "$output" | yq -p json '[.[] | has("next_command")] | any')" = false ]
  # what nobody declares: discovered
  run --separate-stderr "$CIM" device ls --status=discovered
  [ "${#lines[@]}" -eq 1 ]
  [[ "${lines[0]}" == 172.31.1.47$'\t'discovered* ]]
  enrolled kvm1
  run "$CIM" device ls
  [[ "$output" == *$'kvm1\tenrolled\t-'* ]]
  # what is on its way: all but the enrolled
  run --separate-stderr "$CIM" device ls --status=discovered,defined,present,prepared
  [ "$status" -eq 0 ]
  [[ "$output" != *kvm1* && "$output" == *node2* ]]
  # a pattern over DEVICE, a filter on another column, a sort, the columns
  run --separate-stderr "$CIM" device ls 'node*' --role=node --sort=-target --columns=device,target
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [ "${lines[0]}" = $'node2\t172.31.1.102' ]
  [ "${lines[1]}" = $'node1\t172.31.1.101' ]
  [ "${lines[2]}" = $'node3\t172.31.1.14' ]
  [[ "$output" != *kvm1* && "$output" != *nas1* ]]
  # discover --json is JSON Lines (what it did, then next: the device list), the list is device ls --json
  run --separate-stderr env -u ANFS_TABLE "$CIM" device discover --from "$BATS_TEST_DIRNAME/fixtures/nmap-sg.txt" --site sg --json
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | yq -p json -r 'select(has("info")) | .info' | sed -n 1p)" == "Found 5 known and 1 unknown device(s)"* ]]
  [ "$(echo "$output" | yq -p json -r 'select(has("next")) | .next')" = "cim device list" ]
  run --separate-stderr env -u ANFS_TABLE "$CIM" device ls --site sg --json
  [ "$(echo "$output" | yq -p json '.[] | select(.device == "kvm1") | .status')" = enrolled ]
  # the flags they were are gone
  run "$CIM" device ls --pending
  [ "$status" -eq 64 ]
  run "$CIM" device ls --unknown
  [ "$status" -eq 64 ]
}

@test "device show: a defined device's STATUS and NEXT in full and its definition; a discovered one by address" {
  sg_site
  discover
  run "$CIM" device show node2
  [ "$status" -eq 0 ]
  [[ "$output" == *"Status: present"* && "$output" == *"Next: cim device define node2 -i (its install disk (installed already? its target_ip is where it is, then cim device adopt node2))"* ]]
  [[ "$output" == *'mac_address: "70:70:FC:05:2D:69"'* ]]
  run "$CIM" device show 172.31.1.47
  [ "$status" -eq 0 ]
  [[ "$output" == *"Status: discovered"* && "$output" == *"cim device define 172.31.1.47 --role <kind>"* ]]
  run env -u ANFS_TABLE "$CIM" device show kvm1 --json
  [ "$(echo "$output" | yq -p json .next)" = "cim device enroll kvm1" ]
  enrolled kvm1
  run "$CIM" device show kvm1
  [[ "$output" == *"Next: - (a host now: cim host show kvm1)"* ]]
  run "$CIM" device show nope
  [ "$status" -eq 1 ]
}

@test "device define: a new node gets the kind's next name and its block's address; -n changes nothing" {
  sg_site
  discover
  before="$(cat "$SITES/sg/inventory/hosts.yml")"
  run "$CIM" device define 172.31.1.47 --role node -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"node4:"* && "$output" == *"target_ip: 172.31.1.104"* && "$output" == *"os: debian"* ]]
  [ "$(cat "$SITES/sg/inventory/hosts.yml")" = "$before" ]
  run "$CIM" device define 172.31.1.47 --role node --os proxmox -y
  [ "$status" -eq 0 ]
  h="$SITES/sg/inventory/hosts.yml"
  grep -q '# hand-written: this comment stays' "$h"
  grep -q 'mac_address: "6A:00:11:22:33:44"' "$h"          # quoted: never a base-60 integer
  [ "$(yq '.all.hosts.node4.target_ip' "$h")" = 172.31.1.104 ]
  [ "$(yq '.all.hosts.node4.os' "$h")" = proxmox ]
  # its discovery entry moved to its name: ls shows it at once
  run "$CIM" device ls
  [[ "$output" == *$'node4\tpresent\tcim device define node4 -i\tnode\tproxmox\t6A:00:11:22:33:44\t172.31.1.47\t172.31.1.104'* ]]
  # a line in its log says what was defined
  grep -q '^-- .* · cim device define 172.31.1.47 --role node --os proxmox -y · defined: mac_address 6A:00:11:22:33:44, target_ip 172.31.1.104, role node, os proxmox$' "$(STATE_SG)/logs/hosts/node4.log"
  run --separate-stderr "$CIM" device ls --status=discovered
  [ -z "$output" ]
}

@test "device define refuses: no kind, a bad kind or os, the DHCP pool, another's target, a known device" {
  sg_site
  discover
  run "$CIM" device define 172.31.1.47 -y
  [ "$status" -eq 64 ]
  [[ "$output" == *"--role is needed"* ]]
  run "$CIM" device define 172.31.1.47 --role server -y
  [ "$status" -eq 64 ]
  run "$CIM" device define 172.31.1.47 --role truenas --os debian -y
  [ "$status" -eq 64 ]
  [[ "$output" == *"--os is a node's"* ]]
  run "$CIM" device define 172.31.1.47 --role node --target-ip 172.31.1.210 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"DHCP pool"* ]]
  run "$CIM" device define 172.31.1.47 --role node --target-ip 172.31.1.102 -y
  [ "$status" -eq 73 ]
  [[ "$output" == *"already the target of node2"* ]]
  run "$CIM" device define 172.31.1.41 --role node -y
  [ "$status" -eq 73 ]
  [[ "$output" == *"is node2 already"* ]]
  run "$CIM" device define 172.31.1.99 --role node -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"no discovered device at 172.31.1.99"* ]]
  run "$CIM" device define 172.31.1.47 pve_9 --role node -y
  [ "$status" -eq 64 ]
}

@test "device define <mac> <host>: fills in the MAC of a host declared without one, nothing else" {
  sg_site
  discover
  run "$CIM" device define 70:70:fc:00:00:01 node1 --role node -y
  [ "$status" -eq 64 ]
  run "$CIM" device define 70:70:fc:00:00:01 node1 -y
  [ "$status" -eq 0 ]
  h="$SITES/sg/inventory/hosts.yml"
  grep -q 'mac_address: "70:70:FC:00:00:01"' "$h"
  grep -q 'node1: *# off at discovery' "$h"                 # its comment kept (yq: alignment not)
  run "$CIM" device define 70:70:fc:00:00:02 node1 -y
  [ "$status" -eq 73 ]
}

@test "device define asks first, and without a terminal or -y it needs one" {
  sg_site
  discover
  run "$CIM" device define 172.31.1.47 --role node
  [ "$status" -eq 77 ]
  [ "$(yq '.all.hosts | has("node4")' "$SITES/sg/inventory/hosts.yml")" = false ]
}

@test "device define takes the address from the site's own ip_blocks; a role with no block keeps its address" {
  sg_site
  discover
  # the site's plan, not cim's: nodes moved to .60-.69
  yq -i '.ip_blocks.node = [60, 69]' "$SITES/sg/inventory/group_vars/all.yml"
  run "$CIM" device define 172.31.1.47 --role node -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"target_ip: 172.31.1.64"* ]]
  # unmanaged has no block: the device keeps the address it has
  run "$CIM" device define 172.31.1.47 sw1 --role unmanaged -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"target_ip: 172.31.1.47"* ]]
  [[ "$output" == *"os: unmanaged"* ]]
  # a role whose block was removed: the same, and one that is off needs --target-ip
  yq -i 'del(.ip_blocks.nas)' "$SITES/sg/inventory/group_vars/all.yml"
  run "$CIM" device define 70:70:fc:00:00:07 nas2 --role truenas -n
  [ "$status" -eq 64 ]
  [[ "$output" == *"no block for nas"* ]]
}

@test "device define fills in a declared host: its install disk, only that line, the rest of hosts.yml as written" {
  sg_site
  discover
  # hand formatting: a blank line and an aligned comment
  yq -i '.all.hosts.node3.storage_mac = ""' "$SITES/sg/inventory/hosts.yml"
  sed -i 's/^    node3:$/\n    node3:                  # Maxtang mini PC/; s/^      storage_mac: ""$/      storage_mac: ""                    # USB, later/' "$SITES/sg/inventory/hosts.yml"
  cp "$SITES/sg/inventory/hosts.yml" "$HOME/before.yml"
  run "$CIM" device define node3 --install-disk /dev/disk/by-id/nvme-TEST_SSD_1TB_S123 -y
  [ "$status" -eq 0 ]
  [[ "$output" == *"Fill in node3's definition"* && "$output" == *"install_disk: /dev/disk/by-id/nvme-TEST_SSD_1TB_S123"* ]]
  [ "$(yq '.all.hosts.node3.install_disk' "$SITES/sg/inventory/hosts.yml")" = /dev/disk/by-id/nvme-TEST_SSD_1TB_S123 ]
  # one line added, nothing else touched
  [ "$(diff "$HOME/before.yml" "$SITES/sg/inventory/hosts.yml" | grep -c '^[<>]')" -eq 1 ]
  # a set one is changed on its line, the comment in its column
  run "$CIM" device define node3 --install-disk /dev/disk/by-id/nvme-OTHER -y
  [ "$status" -eq 0 ]
  [ "$(diff "$HOME/before.yml" "$SITES/sg/inventory/hosts.yml" | grep -c '^[<>]')" -eq 1 ]
  # nothing to fill in, a non-node's disk, a /dev/sdX name warned about
  run "$CIM" device define node3 -y
  [ "$status" -eq 64 ]
  [[ "$output" == *"nothing to fill in"* ]]
  run "$CIM" device define nas1 --install-disk /dev/disk/by-id/x -y
  [ "$status" -eq 64 ]
  run "$CIM" device define node3 --install-disk /dev/sda -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"not a /dev/disk/by-id/ name"* ]]
}

@test "device define -i asks for what is not given, the install disk too" {
  sg_site
  discover
  printf '\n\n\n\n/dev/disk/by-id/nvme-ASKED\n\n' > "$HOME/answers"
  ANFS_TEST_TERMINAL=1 run "$CIM" device define node3 -i -n < "$HOME/answers"
  [ "$status" -eq 0 ]
  [[ "$output" == *"install disk"* ]]
  [[ "$output" == *"install_disk: /dev/disk/by-id/nvme-ASKED"* ]]
}

@test "device define of a new device: a block after the last host, in the file's indentation, the rest as written" {
  sg_site
  discover
  printf '\n    # the last host\n' >> "$SITES/sg/inventory/hosts.yml"
  cp "$SITES/sg/inventory/hosts.yml" "$HOME/before.yml"
  run "$CIM" device define 172.31.1.47 --role node --install-disk /dev/disk/by-id/nvme-NEW -y
  [ "$status" -eq 0 ]
  [ "$(yq '.all.hosts.node4.target_ip' "$SITES/sg/inventory/hosts.yml")" = 172.31.1.104 ]
  [ "$(yq '.all.hosts.node4.install_disk' "$SITES/sg/inventory/hosts.yml")" = /dev/disk/by-id/nvme-NEW ]
  [ "$(yq '.all.hosts.node4.mac_address | style' "$SITES/sg/inventory/hosts.yml")" = double ]
  # only added lines
  ! diff "$HOME/before.yml" "$SITES/sg/inventory/hosts.yml" | grep -q '^<'
  grep -q '^    # the last host$' "$SITES/sg/inventory/hosts.yml"
}

@test "device enroll refuses: no venv (69), no key (77), a key the site does not allow, an unknown host, a JetKVM" {
  sg_site
  discover
  run "$CIM" device enroll node2 -y
  [ "$status" -eq 69 ]
  [[ "$output" == *"cim setup"* ]]
  stub_venv
  run "$CIM" device enroll node2 -y
  [ "$status" -eq 77 ]
  [[ "$output" == *"has no key"* ]]
  mkdir -p "$XDG_DATA_HOME/cim/sites/sg/ssh" "$SITES/sg/ssh"
  ssh-keygen -q -t ed25519 -N "" -f "$XDG_DATA_HOME/cim/sites/sg/ssh/id_ed25519"
  echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOtheroperatorkeyonlyxxxxxxxxxxxxxxxxxxxxxx other" > "$SITES/sg/ssh/authorized_keys"
  run "$CIM" device enroll node2 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"lock itself out"* ]]
  [ ! -e "$HOME/ansible-run" ]
  cat "$XDG_DATA_HOME/cim/sites/sg/ssh/id_ed25519.pub" >> "$SITES/sg/ssh/authorized_keys"
  run "$CIM" device enroll node9 -y
  [ "$status" -eq 1 ]
  yq -i '.all.hosts.kvm2 = {"mac_address": "30:52:53:0E:90:B6", "target_ip": "172.31.1.22", "role": "kvm", "os": "jetkvm"}' "$SITES/sg/inventory/hosts.yml"
  run "$CIM" device enroll kvm2 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"kvm2 is a kvm (jetkvm): enroll is for node, pikvm, truenas, backplane hosts only"* ]]
}

@test "device enroll: enroll.yml for the devices, the site's inventory then its discovery; recorded from the recap" {
  ready_site
  export STUB_SSH_OK="172.31.1.21 172.31.1.161"
  stub_recap "kvm1 : ok=3 changed=1 unreachable=0 failed=0" "nas1 : ok=1 changed=0 unreachable=1 failed=0"
  run "$CIM" device enroll kvm1 nas1 -y
  [[ "$output" == *'$ ansible-playbook -i '* && "$output" == *"enroll.yml -l kvm1,nas1"* ]]
  args="$(grep '^ARG ' "$HOME/ansible-run" | cut -c5- | paste -sd' ')"
  [[ "$args" == "-i $SITES/sg/inventory -i $XDG_STATE_HOME/cim/sites/sg/discovered.yml "*"/ansible/playbooks/enroll.yml -l kvm1,nas1" ]]
  grep -q "^ENV ANSIBLE_CONFIG=.*/lib/cim/ansible/ansible.cfg" "$HOME/ansible-run"
  grep -q "^ENV ANSIBLE_COLLECTIONS_PATH=$XDG_DATA_HOME/cim/collections" "$HOME/ansible-run"
  # kvm1 passed: a host; nas1 did not: still a device
  grep -q '^enrolled [0-9]* [0-9a-f]\{16\}$' "$(STATE_SG)/entries/hosts/kvm1.state"
  [ ! -e "$(STATE_SG)/entries/hosts/nas1.state" ]
  run "$CIM" device ls
  [[ "$output" == *$'kvm1\tenrolled\t-'* && "$output" == *$'nas1\tpresent\tcim device enroll nas1'* ]]
}

@test "device enroll asks first; with no terminal and no -y it needs one" {
  ready_site
  STUB_SSH_OK=172.31.1.21 run "$CIM" device enroll kvm1
  [ "$status" -eq 77 ]
  [ ! -e "$HOME/ansible-run" ]
}

@test "device enroll of a PiKVM: the site key tried as root first, only the play when it works" {
  ready_site
  kvm_stubs
  SSH_RC=0 run "$CIM" device enroll kvm1 -y
  [ "$status" -eq 0 ]
  grep -q 'IdentitiesOnly=yes' "$HOME/ssh-run"
  grep -q 'root@172.31.1.21 true' "$HOME/ssh-run"
  [ ! -e "$HOME/pikvm-run" ]
  grep -q 'enroll.yml' "$HOME/ansible-run"
  grep -q '^ARG kvm1$' "$HOME/ansible-run"
}

@test "device enroll of a PiKVM that does not take the key: copy-id needs a terminal" {
  ready_site
  kvm_stubs
  SSH_RC=255 run "$CIM" device enroll kvm1 -y
  [ "$status" -eq 77 ]
  [[ "$output" == *"pikvm copy-id asks for root's password"* ]]
  [ ! -e "$HOME/ansible-run" ]
}

@test "device enroll of a TrueNAS that does not take the key: the web UI's first-contact steps and the site's key, 75" {
  ready_site
  kvm_stubs
  printf 'bootstrap_user: truenas_admin\n' > "$SITES/sg/inventory/group_vars/truenas.yml"
  SSH_RC=255 run "$CIM" device enroll nas1 -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"First contact is by hand, once, in its web UI"* ]]
  [[ "$output" == *"https://172.31.1.161 (log in as truenas_admin)"* ]]
  [[ "$output" == *"Allow all sudo commands with no password"* ]]
  [[ "$output" == *"$(awk '{ print $2 }' "$XDG_DATA_HOME/cim/sites/sg/ssh/id_ed25519.pub")"* ]]
  [[ "$output" == *"Then run cim device enroll nas1 again"* ]]
  grep -q 'truenas_admin@172.31.1.161 true' "$HOME/ssh-run"
  [ ! -e "$HOME/ansible-run" ]
  SSH_RC=0 run "$CIM" device enroll nas1 -y
  [ "$status" -eq 0 ]
  grep -q 'enroll.yml' "$HOME/ansible-run"
}

@test "device enroll never prepares: a node not at its target with the key is cim device prepare's (75); prepared, the play" {
  ready_site
  run "$CIM" device enroll node2 -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"node2 is not prepared yet"*"cim device prepare node2 first"* ]]
  [ ! -e "$HOME/ansible-run" ]
  # prepared: at its target, taking the site key as root; enroll is the play, and records it
  yq -i '.all.hosts.node2.target_ip = "172.31.1.41"' "$SITES/sg/inventory/hosts.yml"
  stub_recap "node2 : ok=4 changed=2 unreachable=0 failed=0"
  STUB_SSH_OK=172.31.1.41 run "$CIM" device enroll node2 -y
  [ "$status" -eq 0 ]
  grep -q 'playbooks/enroll.yml' "$HOME/ansible-run"
  [[ "$output" == *"host node2"*"enrolled"* && "$output" == *"next: cim host apply node2"* ]]
  STUB_SSH_OK=172.31.1.41 run "$CIM" host ls
  [[ "$output" == *$'node2\tenrolled\tcim host apply node2'* ]]
  run "$CIM" device ls
  [[ "$output" == *$'node2\tenrolled\t-'* ]]
  # a host the key no longer reaches at its target: prepare --erase, says enroll
  run "$CIM" device enroll node2 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"cim device prepare node2 --erase"* ]]
}

@test "device adopt: a node installed already, at its target, NEXT adopt with no install disk; refused otherwise" {
  ready_site
  # node2 is at .41; defined at .102 with no install disk: define -i, or adopt once its target is where it is
  run "$CIM" device ls
  [[ "$output" == *$'node2\tpresent\tcim device define node2 -i'* ]]
  run "$CIM" device show node2
  [[ "$output" == *"installed already? its target_ip is where it is, then cim device adopt node2"* ]]
  run "$CIM" device adopt node2 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"node2 is at 172.31.1.41, not its target 172.31.1.102: adopt takes a node as it is"* ]]
  yq -i '.all.hosts.node2.target_ip = "172.31.1.41"' "$SITES/sg/inventory/hosts.yml"
  run "$CIM" device ls
  [[ "$output" == *$'node2\tprepared\tcim device adopt node2'* ]]
  # not a node; not declared; no MAC
  run "$CIM" device adopt kvm1 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"kvm1 is a kvm (pikvm): adopt is for node hosts only"* ]]
  run "$CIM" device adopt node9 -y
  [ "$status" -eq 1 ]
  run "$CIM" device adopt node1 -y
  [[ "$output" == *"node1 has no MAC yet"* ]]
  # the key not on it yet: 75, the steps (by hand, pmm exec) and the site's key; no play
  run "$CIM" device adopt node2 -y
  [ "$status" -eq 75 ]
  pub="$(grep -v '^#' "$SITES/sg/ssh/authorized_keys" | awk '{ print $1 " " $2 }')"
  [[ "$output" == *"node2 does not take the site's key as root yet. cim never uses a password"* ]]
  [[ "$output" == *"echo '$pub cim@sg' >> /root/.ssh/authorized_keys"* ]]
  [[ "$output" == *"/etc/pve/priv/authorized_keys"* ]]
  [[ "$output" == *"pmm exec node2 -- sudo sh -c \"echo '$pub cim@sg' >> /root/.ssh/authorized_keys\""* ]]
  [[ "$output" == *"Then: cim device adopt node2"* ]]
  [ ! -e "$HOME/ansible-run" ]
  # it takes the key: enroll, nothing erased, no install disk asked for; the host's log says adopted
  stub_recap "node2 : ok=4 changed=2 unreachable=0 failed=0"
  STUB_SSH_OK=172.31.1.41 run "$CIM" device adopt node2 -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q 'playbooks/enroll.yml' "$HOME/ansible-run"
  ! grep -q 'playbooks/media.yml' "$HOME/ansible-run"
  [[ "$output" == *"host node2"*"enrolled"* && "$output" == *"next: cim host apply node2"* ]]
  [ "$(yq '.all.hosts.node2.install_disk // "none"' "$SITES/sg/inventory/hosts.yml")" = none ]
  grep -q "adopted: installed already" "$(STATE_SG)/logs/hosts/node2.log"
  # a host already: 73
  STUB_SSH_OK=172.31.1.41 run "$CIM" device adopt node2 -y
  [ "$status" -eq 73 ]
  [[ "$output" == *"node2 is a host already"* ]]
}

@test "device prepare: a node's, its disk first, the erase confirmed by name on a terminal; --erase for one prepared" {
  ready_site
  kvm_stubs
  run "$CIM" device prepare kvm1 -y
  [ "$status" -eq 64 ]
  [[ "$output" == *"prepare is a node's"* ]]
  SSH_RC=255 run "$CIM" device prepare node2 -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"cim device define node2 -i"* ]]
  yq -i '.all.hosts.node2.install_disk = "/dev/disk/by-id/nvme-X"' "$SITES/sg/inventory/hosts.yml"
  # the erase is confirmed by name, -y or not: that needs a terminal
  SSH_RC=255 run "$CIM" device prepare node2 -y
  [ "$status" -eq 77 ]
  [[ "$output" == *"ALL OF /dev/disk/by-id/nvme-X IS ERASED"* ]]
  [ ! -e "$HOME/ansible-run" ]
  # on a terminal, typed: the boot media's preseed, then the steps
  command -v script >/dev/null || skip "no script(1) for a terminal"
  run script -qec "SSH_RC=255 '$CIM' device prepare node2" /dev/null <<< "node2"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q 'playbooks/media.yml' "$HOME/ansible-run"
  [[ "$output" == *"cim media attach node2"* && "$output" == *"cim device enroll node2"* ]]
  rm "$HOME/ansible-run"
  run script -qec "SSH_RC=255 '$CIM' device prepare node2" /dev/null <<< "nope"
  [ "$status" -ne 0 ]
  [ ! -e "$HOME/ansible-run" ]
  # a host already (or one prepared already): only with --erase, which forgets its record
  enrolled node2
  run "$CIM" device prepare node2 -y
  [ "$status" -eq 73 ]
  [[ "$output" == *"--erase prepares it again"* ]]
  run script -qec "SSH_RC=255 '$CIM' device prepare node2 --erase" /dev/null <<< "node2"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ ! -e "$(STATE_SG)/entries/hosts/node2.state" ]
}

@test "device remove: out of hosts.yml, its record and host key; refused while it is in the cluster" {
  ready_site
  enrolled node3
  printf 'name: sg\nmembers: [node2, node3]\n' > "$SITES/sg/cluster.yml"
  run "$CIM" device remove node3 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"node3 is a member of the cluster (cluster.yml)"* ]]
  # out of cluster.yml, but still in the cluster the last apply made
  lib 'cim_site sg; cim_record_apply cluster cluster passed x; cim_record_put cluster cluster members "node2 node3"'
  printf 'name: sg\nmembers: [node2]\n' > "$SITES/sg/cluster.yml"
  run "$CIM" device remove node3 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"cim cluster apply takes it out first"* ]]
  lib 'cim_site sg; cim_record_put cluster cluster members "node2"'
  cp "$SITES/sg/inventory/hosts.yml" "$HOME/before.yml"
  run "$CIM" device remove node3
  [ "$status" -eq 77 ]
  run "$CIM" device remove node3 -y
  [ "$status" -eq 0 ]
  [ "$(yq '.all.hosts | has("node3")' "$SITES/sg/inventory/hosts.yml")" = false ]
  grep -q '# hand-written: this comment stays' "$SITES/sg/inventory/hosts.yml"
  ! diff "$HOME/before.yml" "$SITES/sg/inventory/hosts.yml" | grep -q '^>'
  [ ! -e "$(STATE_SG)/entries/hosts/node3.state" ]
  ! grep -q '^Host node3' "$(STATE_SG)/ssh/config"
  run "$CIM" device remove node3 -y
  [ "$status" -eq 1 ]
}

# A MAC a network entry put on the LAN: its run directory's lan_hosts.yml
put_on_lan() {
  mkdir -p "$(STATE_SG)/tofu/network/router"
  cat > "$(STATE_SG)/tofu/network/router/lan_hosts.yml" <<'YAML'
hosts:
  vyos1:
    address: 172.31.1.41
    mac: "6a:00:11:22:33:44"
YAML
}

@test "a MAC an entry put on the LAN is that entry's: device ls shows it present, its ROLE the entry, NEXT -; never unknown" {
  sg_site
  discover
  put_on_lan
  run "$CIM" device ls
  [ "$status" -eq 0 ]
  [[ "$output" == *$'vyos1\tpresent\t-\tnetwork router\t-\t6A:00:11:22:33:44\t172.31.1.47\t172.31.1.41'* ]]
  [[ "$output" != *$'172.31.1.47\tdiscovered'* ]]
  run --separate-stderr "$CIM" device ls --status=discovered
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run env -u ANFS_TABLE "$CIM" device ls --json
  [ "$(echo "$output" | yq -p json '.[] | select(.device == "vyos1") | .entry')" = "network router" ]
  [ "$(echo "$output" | yq -p json '.[] | select(.device == "node2") | .entry // ""')" = "" ]
  run "$CIM" device show vyos1
  [ "$status" -eq 0 ]
  [[ "$output" == *"Put on the LAN by: network router (cim network show router: not a device for hosts.yml)"* ]]
  # not a device for hosts.yml, and not one on its way
  run "$CIM" device define 172.31.1.47 --role node -y
  [ "$status" -eq 73 ]
  [[ "$output" == *"vyos1, put on the LAN by network router"* ]]
  run env -u ANFS_TABLE "$CIM" status --json
  [ "$(echo "$output" | yq -p json '.layers[0].counts.unknown')" -eq 0 ]
}

@test "the site's ssh config: <host>.<site> and the FQDN, where the discovery saw it, the right user" {
  sg_site
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  discover
  c="$XDG_STATE_HOME/cim/sites/sg/ssh/config"
  [ -f "$c" ]
  grep -q '^Host node2.sg node2.sg.rws.internal$' "$c"
  grep -A2 '^Host node2.sg ' "$c" | grep -q 'HostName 172.31.1.41'      # where it is now
  grep -A2 '^Host node2.sg ' "$c" | grep -q 'User ansible'
  grep -A2 '^Host kvm1.sg ' "$c" | grep -q 'User root'
  grep -A2 '^Host node1.sg ' "$c" | grep -q 'HostName 172.31.1.101'     # not seen: its target
  ! grep -q '^Host gw1' "$c"                                            # unmanaged: no entry
  ! grep -q '^Host node2 ' "$c"                                          # never a bare name
  grep -A5 '^Host \*.sg \*.sg.rws.internal' "$c" | grep -q "IdentityAgent $CIM_RUNTIME_DIR/sites/sg/agent.sock"
  grep -A5 '^Host \*.sg ' "$c" | grep -q 'IdentitiesOnly yes'
  [ "$(stat -c %a "$c")" = 600 ]
  # adding a host puts it in
  run "$CIM" device define 172.31.1.47 --role node -y
  grep -q '^Host node4.sg ' "$c"
  # where 05-cim.conf's include reads it
  inc="$(sed -n 's/^Include //p' "$BATS_TEST_DIRNAME/../home/.ssh/config.d/05-cim.conf")"
  [ "$inc" = "~/.local/state/cim/sites/*/ssh/config" ]
  compgen -G "$HOME/${inc#\~/}" | grep -qx "$c"
  grep -q "Included by ~/.ssh/config.d/05-cim.conf" "$c"
  grep -q "(cim site agent)" "$c"
}

@test "an old discovery is run again first; live, that is sudo nmap, which needs a terminal" {
  ready_site
  touch -d '2 hours ago' "$XDG_STATE_HOME/cim/sites/sg/discovered.yml"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\n[ "$1" = -n ] && exit 1\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/sudo"
  chmod +x "$BATS_TEST_TMPDIR/bin/sudo"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$CIM" device enroll kvm1 -y
  [ "$status" -eq 77 ]
  [[ "$output" == *"discovering again first"* && "$output" == *"nmap under sudo"* ]]
  [ ! -e "$HOME/ansible-run" ]
}

# --- Hosts -----------------------------------------------------------------------------------

@test "host ls: the enrolled alone; enrolled, then ok by an apply, changed, failed, missing; NEXT the command" {
  ready_site
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  h="$SITES/sg/inventory/hosts.yml"
  run --separate-stderr "$CIM" host ls
  [ -z "$output" ]
  enrolled kvm1 node2
  export STUB_SSH_OK="172.31.1.21 172.31.1.41"
  run --separate-stderr "$CIM" host ls
  [ "${#lines[@]}" -eq 2 ]
  [[ "$output" == *$'kvm1\tenrolled\tcim host apply kvm1\tkvm\tpikvm\t172.31.1.21\t-'* ]]
  # a plan records nothing; an apply each host its recap says passed
  stub_recap "kvm1 : ok=3 changed=1 unreachable=0 failed=0" "node2 : ok=2 changed=0 unreachable=0 failed=0"
  run "$CIM" host plan kvm1 node2
  [ "$status" -eq 0 ]
  run "$CIM" host ls
  [[ "$output" == *$'kvm1\tenrolled\tcim host apply kvm1'* ]]
  run "$CIM" host apply kvm1 node2 -y
  [ "$status" -eq 0 ]
  run "$CIM" host ls
  [[ "$output" == *$'kvm1\tok\t-'* ]]
  # applied, but not at its target
  [[ "$output" == *$'node2\tfailed\tcim host apply node2\t'* ]]
  run "$CIM" host show node2
  [[ "$output" == *"Next: cim host apply node2 (it is at 172.31.1.41, not 172.31.1.102)"* ]]
  # a verify that fails makes it failed; one that passes, ok again
  stub_recap "kvm1 : ok=1 changed=0 unreachable=0 failed=1"
  STUB_RC=2 run "$CIM" host test kvm1
  [ "$status" -eq 1 ]
  run "$CIM" host ls
  [[ "$output" == *$'kvm1\tfailed\tcim host apply kvm1'* ]]
  run "$CIM" host show kvm1
  [[ "$output" == *"its last verify failed"* && "$output" == *"cim host log kvm1 --failed"* ]]
  [[ "$output" != *"the log is in"* ]]
  stub_recap "kvm1 : ok=3 changed=0 unreachable=0 failed=0"
  run "$CIM" host test kvm1
  [ "$status" -eq 0 ]
  grep -q 'playbooks/host-verify.yml' "$HOME/ansible-run"
  grep -q '^ARG kvm1$' "$HOME/ansible-run"
  run "$CIM" host ls
  [[ "$output" == *$'kvm1\tok\t-'* ]]
  # its entry edited since: changed, and its NEXT is a plan
  yq -i '.all.hosts.kvm1.atx = true' "$h"
  run "$CIM" host ls
  [[ "$output" == *$'kvm1\tchanged\tcim host plan kvm1'* ]]
  run env -u ANFS_TABLE "$CIM" host show kvm1 --json
  [ "$(echo "$output" | yq -p json .next)" = "cim host plan kvm1" ]
  [ "$(echo "$output" | yq -p json .reason)" = "its entry in hosts.yml changed since" ]
  [ "$(echo "$output" | yq -p json 'has("next_command")')" = false ]
  run env -u ANFS_TABLE "$CIM" host ls --json
  [ "$(echo "$output" | yq -p json '.[] | select(.host == "kvm1") | .next')" = "cim host plan kvm1" ]
  # the site key no longer logs in: failed, enroll
  export STUB_SSH_OK="172.31.1.41"
  run "$CIM" host ls
  [[ "$output" == *$'kvm1\tfailed\tcim device enroll kvm1'* ]]
  # not on the LAN: missing
  yq -i 'del(.all.hosts.kvm1)' "$XDG_STATE_HOME/cim/sites/sg/discovered.yml"
  run "$CIM" host ls
  [[ "$output" == *$'kvm1\tmissing\tcim device discover'* ]]
}

@test "host ls: HOST STATUS NEXT ROLE OS TARGET UPDATED; the MAC, current and storage in --json and --columns" {
  ready_site
  enrolled kvm1 node2
  export STUB_SSH_OK="172.31.1.21 172.31.1.41"
  run --separate-stderr "$CIM" host ls --columns=host,mac
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = $'kvm1\tD8:3A:DD:E3:E6:89' ]
  [ "${lines[1]}" = $'node2\t70:70:FC:05:2D:69' ]
  run --separate-stderr "$CIM" host ls
  # the default columns: no MAC, no current address
  [ "${lines[0]}" = $'kvm1\tenrolled\tcim host apply kvm1\tkvm\tpikvm\t172.31.1.21\t-' ]
  [[ "$output" != *"D8:3A:DD"* ]]
  # still filterable and sortable by them
  run --separate-stderr "$CIM" host ls --mac='70:*'
  [ "${#lines[@]}" -eq 1 ] && [[ "${lines[0]}" == node2$'\t'* ]]
  run --separate-stderr "$CIM" host ls --sort=-mac --columns=host
  [ "${lines[0]}" = kvm1 ]
  run env -u ANFS_TABLE "$CIM" host ls --json
  [ "$(echo "$output" | yq -p json '.[0] | keys | join(" ")')" = "host status next role os target updated mac current storage" ]
  [ "$(echo "$output" | yq -p json '.[1].storage')" = 172.31.2.102 ]
  # headed, on a terminal
  command -v script >/dev/null || skip "no script(1) for a terminal"
  run script -qec "env -u ANFS_TABLE '$CIM' host ls" /dev/null
  [[ "$output" == *"HOST"*"STATUS"*"NEXT"*"ROLE"*"OS"*"TARGET"*"UPDATED"* ]]
  [[ "$output" != *"MAC"* && "$output" != *"CURRENT"* ]]
}

@test "host ls: the probe asks only the hosts a pattern or a filter leaves; completion asks none" {
  ready_site
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  enrolled kvm1 node2
  printf '#!/bin/sh\nfor a in "$@"; do case "$a" in *@*) echo "$a" >> "$HOME/ssh-asked" ;; esac; done\nexit 0\n' > "$STUBS/ssh"
  run "$CIM" host ls
  [ "$(sort "$HOME/ssh-asked" | tr '\n' ' ')" = "ansible@172.31.1.41 root@172.31.1.21 " ]
  rm -f "$HOME/ssh-asked"
  run --separate-stderr "$CIM" host ls 'node*'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ] && [[ "${lines[0]}" == node2$'\t'* ]]
  [ "$(cat "$HOME/ssh-asked")" = "ansible@172.31.1.41" ]
  rm -f "$HOME/ssh-asked"
  run "$CIM" host ls --role=kvm
  [ "$(cat "$HOME/ssh-asked")" = "root@172.31.1.21" ]
  rm -f "$HOME/ssh-asked"
  # a filter on what the probe decides still probes: STATUS is the probe's
  run --separate-stderr "$CIM" host ls --status=enrolled
  [ "${#lines[@]}" -eq 2 ]
  [ "$(grep -c . "$HOME/ssh-asked")" -eq 2 ]
  rm -f "$HOME/ssh-asked"
  # a filter on the MAC (in --json alone) leaves one: one asked
  run --separate-stderr "$CIM" host ls --mac='D8:*'
  [ "${#lines[@]}" -eq 1 ] && [ "$(cat "$HOME/ssh-asked")" = "root@172.31.1.21" ]
  rm -f "$HOME/ssh-asked"
  # nothing left: nothing asked, and no warning of a missing key
  run --separate-stderr "$CIM" host ls --role=nope
  [ "$status" -eq 0 ] && [ -z "$output" ] && [ ! -e "$HOME/ssh-asked" ]
  ANFS_LIST_COMPLETING=1 run "$CIM" host ls
  [ "$status" -eq 0 ] && [ "${#lines[@]}" -eq 2 ] && [ ! -e "$HOME/ssh-asked" ]
}

@test "host ls: a reinstalled host's changed key says so; a device is not a host" {
  ready_site
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  enrolled node2
  printf '#!/bin/sh\necho "WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!" >&2\nexit 255\n' > "$STUBS/ssh"
  run "$CIM" host ls
  [[ "$output" == *$'node2\tfailed\tssh-keygen -f ~/.local/state/cim/sites/sg/ssh/known_hosts -R 172.31.1.41\t'* ]]
  run "$CIM" host show node2
  [[ "$output" == *"Next: ssh-keygen -f"*"-R 172.31.1.41 (its host key changed: reinstalled? then cim device enroll node2)"* ]]
  run "$CIM" host show kvm1
  [ "$status" -eq 1 ]
  [[ "$output" == *"kvm1 is not a host yet: cim device show kvm1"* ]]
  run "$CIM" host apply kvm1 -y
  [ "$status" -eq 64 ]
  [[ "$output" == *"kvm1 is not a host yet (cim device show kvm1"* ]]
}

@test "host show: the definition, where it is, its FQDN, its record and playbook line; an unknown host fails" {
  sg_site
  discover
  enrolled node2
  mkdir -p "$XDG_STATE_HOME/cim/sites/sg"
  run "$CIM" host show node2
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "Name: node2" && "$output" == *"FQDN: node2.sg.rws.internal"* && "$output" == *"Current: 172.31.1.41"* && "$output" == *"-l node2"* ]]
  [[ "$output" == *"Status: enrolled (enrolled; no apply has passed since)"* && "$output" == *"Next: cim host apply node2"* ]]
  [[ "$output" != *"Updated:"* ]]                                   # never updated: left out
  [[ "$output" == *"Record file: ~/.local/state/cim/sites/sg/entries/hosts/node2.state"* && "$output" == *"  - enrolled "*" ago: test"* ]]
  [[ "$output" == *"Log: ~/.local/state/cim/sites/sg/logs/hosts/node2.log (cim host log node2)"* ]]
  [[ "$output" == *"CIM_STATE=~/.local/state/cim/sites/sg ANSIBLE_CONFIG="*"/lib/cim/ansible/ansible.cfg"* ]]
  [[ "$output" == *"ANSIBLE_COLLECTIONS_PATH=~/.local/share/cim/collections ~/.local/share/cim/venv/bin/ansible-playbook"* ]]
  [[ "$output" == *"-i ~/sites/sg/inventory -i ~/.local/state/cim/sites/sg/discovered.yml "*"/playbooks/site.yml -l node2"* ]]
  run env -u ANFS_TABLE "$CIM" host show node2 --json
  [ "$(echo "$output" | yq -p json .storage)" = 172.31.2.102 ]
  [ "$(echo "$output" | yq -p json .host)" = node2 ]
  [ "$(echo "$output" | yq -p json .facts[0].fact)" = enrolled ]
  [ "$(echo "$output" | yq -p json .definition.role)" = node ]             # the entry, as data
  [ "$(echo "$output" | yq -p json -o json -I0 .failed_tasks)" = '[]' ]
  [ "$(echo "$output" | yq -p json 'has("address")')" = false ]
  run "$CIM" host show nope
  [ "$status" -eq 1 ]
}

@test "host ssh <host>: through the site's agent, the site key alone, words after it go on to ssh" {
  ready_site
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "$HOME/ssh-args"\n' > "$BATS_TEST_TMPDIR/bin/ssh"
  chmod +x "$BATS_TEST_TMPDIR/bin/ssh"
  CIM_AGENT_LIFETIME=2h PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$CIM" host ssh node2 -- uptime
  [ "$status" -eq 0 ]
  grep -qx "IdentityAgent=$CIM_RUNTIME_DIR/sites/sg/agent.sock" "$HOME/ssh-args"
  grep -qx 'IdentitiesOnly=yes' "$HOME/ssh-args"
  grep -qx 'BatchMode=yes' "$HOME/ssh-args" && grep -qx 'ConnectTimeout=10' "$HOME/ssh-args"
  grep -qx 'ansible@172.31.1.41' "$HOME/ssh-args"
  [ "$(tail -1 "$HOME/ssh-args")" = uptime ]
  # the agent it started is the site's, for CIM_AGENT_LIFETIME: cim agent sees it and stops it
  run "$CIM" site agent --status
  [ "$status" -eq 0 ]
  [[ "$output" == *"the site key loaded, 1h 59m left"* || "$output" == *"the site key loaded, 2h 00m left"* ]]
  run "$CIM" site agent --stop
  [ ! -e "$CIM_RUNTIME_DIR/sites/sg/agent.sock" ]
  run "$CIM" host ssh gw1
  [ "$status" -eq 1 ]
  [[ "$output" == *"cim does not ssh to it"* ]]
}

# A reboot clears the runtime dir and the agent's socket with it (anfs-nwwkm): ssh to the site's
# hosts then stops at once and says so, never reads site.pub as a key, never waits on a prompt
@test "the site's ssh config without its agent: ssh says cim site agent at once; BatchMode, a timeout, site.pub 0600" {
  ready_site
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  run "$CIM" site agent
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  discover
  c="$XDG_STATE_HOME/cim/sites/sg/ssh/config" pub="$XDG_STATE_HOME/cim/sites/sg/ssh/site.pub"
  # the real ssh, not setup's stand-in: -G connects nowhere, and the run below goes to 127.0.0.1:1
  local ssh="" p
  for p in $(type -aP ssh); do [[ "$p" == "$STUBS"/* ]] || { ssh="$p"; break; }; done
  [[ -n "$ssh" ]] || skip "no ssh but the stand-in"
  grep -A8 '^Host \*.sg ' "$c" | grep -qx '  BatchMode yes'
  grep -A8 '^Host \*.sg ' "$c" | grep -qx '  ConnectTimeout 10'
  [ "$(stat -c %a "$pub")" = 600 ]
  # the agent holds the key: the site's options, no stop
  run "$ssh" -F "$c" -G node2.sg
  [ "$status" -eq 0 ] && [[ "$output" == *"batchmode yes"* && "$output" != *"cim site agent"* ]]
  # gone (cim site agent --stop is a reboot's effect): ssh stops before it connects, and says why
  run "$CIM" site agent --stop
  for h in node2.sg node2.sg.rws.internal; do
    run "$ssh" -F "$c" -G "$h"
    [[ "$output" == *"cim site agent"* ]] || { echo "$h: $output"; false; }
  done
  run "$ssh" -F "$c" -G other.example.com
  [[ "$output" != *"cim site agent"* ]]
  run timeout 10 "$ssh" -F "$c" -o HostName=127.0.0.1 -o Port=1 node2.sg true </dev/null
  [ "$status" -eq 255 ]
  [[ "$output" == *"cim: the agent of site sg holds no key (not running, or its lifetime ran out): cim site agent"* ]]
  [[ "$output" != *"UNPROTECTED"* ]]
  # a site.pub others can read (written before 0.14.6) is made 0600 when the agent starts
  chmod 664 "$pub"
  run "$CIM" site agent
  [ "$status" -eq 0 ] && [ "$(stat -c %a "$pub")" = 600 ]
}

@test "host update: update.yml for the hosts, --reboot passed on; it asks first; PiKVMs only, for now" {
  ready_site
  kvm_stubs
  enrolled kvm1 node2
  run "$CIM" host update kvm1 -y
  [ "$status" -eq 0 ]
  [[ "$output" == *"update.yml -l kvm1 -e update_reboot=false"* ]]
  run "$CIM" host update kvm1 --reboot -y
  [ "$status" -eq 0 ]
  grep -qx 'ARG update_reboot=true' "$HOME/ansible-run"
  rm "$HOME/ansible-run"
  run "$CIM" host update kvm1
  [ "$status" -eq 77 ]
  [ ! -e "$HOME/ansible-run" ]
  run "$CIM" host update node2 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"node2 is a node (debian): update is for pikvm hosts only, for now"* ]]
  [ -e "$CIM_LIB/ansible/playbooks/update.yml" ] && [ -d "$CIM_LIB/ansible/roles/update" ]
  [ ! -e "$CIM_LIB/ansible/playbooks/upgrade.yml" ] && [ ! -e "$CIM_LIB/ansible/roles/upgrade" ]
}

@test "host update: a pass is UPDATED; a failure is the host's STATUS, NEXT host update, until one passes" {
  ready_site
  kvm_stubs
  enrolled kvm1
  ok_record hosts kvm1
  export STUB_SSH_OK=172.31.1.21
  run --separate-stderr "$CIM" host ls
  [[ "${lines[0]}" == $'kvm1\tok\t-\tkvm\tpikvm\t172.31.1.21\t-' ]]
  stub_recap "kvm1 : ok=5 changed=1 unreachable=0 failed=0"
  run "$CIM" host update kvm1 -y
  [ "$status" -eq 0 ]
  grep -q '^updated [0-9]* -$' "$(STATE_SG)/entries/hosts/kvm1.state"
  run --separate-stderr "$CIM" host ls
  [[ "${lines[0]}" =~ ^kvm1$'\t'ok$'\t'-$'\t'kvm$'\t'pikvm$'\t'172.31.1.21$'\t'[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}$ ]]
  [[ "${lines[0]}" == *"$(date '+%F')"* ]]
  run env -u ANFS_TABLE "$CIM" host ls --json
  [[ "$(echo "$output" | yq -p json '.[0].updated')" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]
  # a failed update: failed, and its NEXT is the update again
  stub_recap "kvm1 : ok=2 changed=0 unreachable=0 failed=1"
  STUB_RC=2 run "$CIM" host update kvm1 -y
  [ "$status" -eq 2 ]
  grep -q '^failed [0-9]* update$' "$(STATE_SG)/entries/hosts/kvm1.state"
  run --separate-stderr "$CIM" host ls
  [[ "${lines[0]}" == $'kvm1\tfailed\tcim host update kvm1\t'* ]]
  run "$CIM" host show kvm1
  [[ "$output" == *"Status: failed (its last update failed"* && "$output" == *"Next: cim host update kvm1 (its last update failed"* ]]
  # a failed apply too: apply wins NEXT; a passing update leaves the apply's failure
  lib 'cim_site sg; cim_record_apply hosts kvm1 failed'
  grep -q '^failed [0-9]* apply update$' "$(STATE_SG)/entries/hosts/kvm1.state"
  run --separate-stderr "$CIM" host ls
  [[ "${lines[0]}" == $'kvm1\tfailed\tcim host apply kvm1\t'* ]]
  stub_recap "kvm1 : ok=5 changed=0 unreachable=0 failed=0"
  run "$CIM" host update kvm1 -y
  [ "$status" -eq 0 ]
  grep -q '^failed [0-9]* apply$' "$(STATE_SG)/entries/hosts/kvm1.state"
  ok_record hosts kvm1
  ! grep -q '^failed' "$(STATE_SG)/entries/hosts/kvm1.state"
  run --separate-stderr "$CIM" host ls
  [[ "${lines[0]}" == $'kvm1\tok\t-\t'* ]]
}

@test "enroll starts the host's record afresh: STATUS enrolled, nothing of its past runs; its log keeps them" {
  ready_site
  export STUB_SSH_OK=172.31.1.21
  enrolled kvm1
  lib 'cim_site sg; cim_record_apply hosts kvm1 passed x; cim_record_update kvm1 passed; cim_record_verify hosts kvm1 failed'
  grep -q '^applied' "$(STATE_SG)/entries/hosts/kvm1.state"
  stub_recap "kvm1 : ok=3 changed=1 unreachable=0 failed=0"
  run "$CIM" device enroll kvm1 -y
  [ "$status" -eq 0 ]
  [ "$(cut -d' ' -f1 "$(STATE_SG)/entries/hosts/kvm1.state")" = enrolled ]
  run --separate-stderr "$CIM" host ls
  [[ "${lines[0]}" == $'kvm1\tenrolled\tcim host apply kvm1\tkvm\tpikvm\t172.31.1.21\t-' ]]
  grep -q '^-- .* · cim device enroll kvm1 -y · enrolled: its record starts afresh (a host now)$' "$(STATE_SG)/logs/hosts/kvm1.log"
  # a failed enroll keeps the record as it was
  stub_recap "kvm1 : ok=1 changed=0 unreachable=0 failed=1"
  ok_record hosts kvm1
  STUB_RC=2 run "$CIM" device enroll kvm1 -y
  [ "$status" -eq 2 ]
  grep -q '^applied' "$(STATE_SG)/entries/hosts/kvm1.state"
}

# --- Logs ------------------------------------------------------------------------------------

@test "logs: a run's whole output in logs/runs/; each host's part of it in logs/hosts/<host>.log" {
  ready_site
  enrolled kvm1 node2
  export STUB_SSH_OK="172.31.1.21 172.31.1.41" STUB_OUTPUT="$BATS_TEST_DIRNAME/fixtures/ansible-two-hosts.txt"
  STUB_RC=2 run "$CIM" host apply kvm1 node2 -y
  [ "$status" -eq 2 ]
  run_log="$(ls "$(STATE_SG)"/logs/runs/*-apply-hosts-kvm1-node2.log)"
  grep -q 'TASK \[Ignored failure\]' "$run_log"
  k="$(STATE_SG)/logs/hosts/kvm1.log" n="$(STATE_SG)/logs/hosts/node2.log"
  # a header, the host's tasks and results only, its result line
  head -1 "$k" | grep -q "^== [0-9-]* [0-9:]* · cim host apply kvm1 node2 -y · run ~/.local/state/cim/sites/sg/logs/runs/[0-9-]*-apply-hosts-kvm1-node2.log$"
  [ "$(tail -1 "$k")" = "== failed · ok=4 changed=1 unreachable=0 failed=1 skipped=0 rescued=0 ignored=0" ]
  [ "$(tail -1 "$n")" = "== passed · ok=5 changed=1 unreachable=0 failed=0 skipped=0 rescued=0 ignored=1" ]
  ! grep -q 'node2' <(sed 1d "$k" | grep -v '^included: ')
  ! grep -q '\[kvm1\]' "$n"
  grep -qx 'TASK \[Say something\]' "$k"
  grep -qx '    "msg": "hello kvm1"' "$k"
  ! grep -q 'hello node2' "$k"
  grep -qx 'changed: \[kvm1\] => (item=b)' "$k"
  grep -q '^included: .* for node2, kvm1$' "$k"
  # the failure: Ansible's [ERROR] block, then the whole {...} block, through its brace
  diff <(sed -n '/^TASK \[Assert on kvm1\]/,/^}/p' "$k") - <<'EOF'
TASK [Assert on kvm1]
[ERROR]: Task failed: Action failed: kvm1 is not allowed
Origin: /home/operator/lab/p2.yml:5:7

3   gather_facts: false
4   tasks:
5     - name: Assert on kvm1
        ^ column 7
fatal: [kvm1]: FAILED! => {
    "assertion": "inventory_hostname != 'kvm1'",
    "changed": false,
    "evaluated_to": false,
    "msg": "kvm1 is not allowed"
}
EOF
  # node2's: its ok result in that task, and an ignored failure with its ...ignoring
  grep -qx 'ok: \[node2\] => {' "$n"
  grep -qx '\.\.\.ignoring' "$n"
  ! grep -q '^TASK \[Ignored failure\]' "$k"
  # recorded from the recap: kvm1 failed, node2 applied
  grep -q '^failed [0-9]* apply$' "$(STATE_SG)/entries/hosts/kvm1.state"
  grep -q '^applied' "$(STATE_SG)/entries/hosts/node2.state"
  # a plan's check run is in its own log alone, in cim's cache (a plan changes nothing); recorded nowhere
  STUB_OUTPUT= stub_recap "node2 : ok=2 changed=1 unreachable=0 failed=0"
  STUB_OUTPUT= run "$CIM" host plan node2
  [ "$status" -eq 0 ]
  ! grep -q 'cim host plan' "$n"
  ls "$HOME"/.cache/cim/sites/sg/logs/runs/*-plan-hosts-node2.log >/dev/null
  [ "$(grep -c '^== [0-9]' "$k")" -eq 1 ]
}

@test "host show of a failed host names the failed task and its run; host log --failed and -n" {
  ready_site
  enrolled kvm1 node2
  export STUB_SSH_OK="172.31.1.21 172.31.1.41"
  stub_recap "kvm1 : ok=3 changed=0 unreachable=0 failed=0" "node2 : ok=3 changed=0 unreachable=0 failed=0"
  run "$CIM" host apply kvm1 node2 -y
  [ "$status" -eq 0 ]
  STUB_OUTPUT="$BATS_TEST_DIRNAME/fixtures/ansible-two-hosts.txt" STUB_RC=2 run "$CIM" host apply kvm1 node2 -y
  [ "$status" -eq 2 ]
  run "$CIM" host test kvm1
  run "$CIM" host show kvm1
  [ "$status" -eq 0 ]
  grep -A1 -x 'Failed runs:' <<< "$output" | grep -qx '  - apply'
  grep -A1 -x 'Failed tasks:' <<< "$output" | grep -qxF '  - TASK [Assert on kvm1]'
  grep -qE '^Failed run: ~/.local/state/cim/sites/sg/logs/runs/.*-apply-hosts-kvm1-node2\.log \(cim host log kvm1 --failed\)$' <<< "$output"
  [[ "$output" != *"TASK [Ignored failure]"* ]]
  run env -u ANFS_TABLE "$CIM" host show kvm1 --json
  [ "$(echo "$output" | yq -p json -o json -I0 .failed_tasks)" = '["TASK [Assert on kvm1]"]' ]
  [ "$(echo "$output" | yq -p json -o json -I0 .failed)" = '["apply"]' ]
  # --failed: that run's section alone, whatever came after it
  run "$CIM" host log kvm1 --failed
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "== "*"· cim host apply kvm1 node2 -y · run "* ]]
  [[ "${lines[-1]}" == "== failed · "* ]]
  [ "$(grep -c '^== [0-9]' <<< "$output")" -eq 1 ]
  [[ "$output" == *"kvm1 is not allowed"* ]]
  # -n: the last N runs
  run "$CIM" host log kvm1
  [ "$(grep -c '^== [0-9]' <<< "$output")" -eq 3 ]
  run "$CIM" host log kvm1 -n 1
  [ "$(grep -c '^== [0-9]' <<< "$output")" -eq 1 ]
  [[ "${lines[0]}" == *"· cim host test kvm1 · "* ]]
  run "$CIM" host log kvm1 -n 2
  [ "$(grep -c '^== [0-9]' <<< "$output")" -eq 2 ]
  [[ "${lines[0]}" == *"· cim host apply kvm1 node2 -y · "* ]]
  run "$CIM" host log kvm1 -n 9
  [ "$(grep -c '^== [0-9]' <<< "$output")" -eq 3 ]
  run "$CIM" host log node2 --failed
  [ "$status" -eq 1 ]
  [[ "$output" == *"node2's log has no failed run"* ]]
  run "$CIM" host log kvm1 -n 0
  [ "$status" -eq 64 ]
  run "$CIM" host log kvm1 --failed -f
  [ "$status" -eq 64 ]
}

@test "host log: a device's steps before it is a host, and a removed one's, kept; an unknown name is 64" {
  ready_site
  kvm_stubs
  run "$CIM" host log node3
  [ "$status" -eq 1 ]
  [[ "$output" == *"node3 has no log yet"* ]]
  run "$CIM" device define node3 --install-disk /dev/disk/by-id/nvme-X -y
  [ "$status" -eq 0 ]
  run "$CIM" host log node3
  [ "$status" -eq 0 ]
  [[ "$output" == "-- "*" · cim device define node3 --install-disk /dev/disk/by-id/nvme-X -y · filled in: install_disk /dev/disk/by-id/nvme-X" ]]
  command -v script >/dev/null || skip "no script(1) for a terminal"
  run script -qec "SSH_RC=255 '$CIM' device prepare node3" /dev/null <<< "node3"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q '^-- .* · cim device prepare node3 · prepared: its preseed is on the boot media, for /dev/disk/by-id/nvme-X at 172.31.1.103; the boot steps printed$' "$(STATE_SG)/logs/hosts/node3.log"
  run "$CIM" device remove node3 -y
  [ "$status" -eq 0 ]
  run "$CIM" host log node3
  [ "$status" -eq 0 ]
  [[ "${lines[-1]}" == *"· cim device remove node3 -y · removed: out of hosts.yml, its record and its host key forgotten (this log is kept)" ]]
  run "$CIM" host log nope
  [ "$status" -eq 64 ]
  [[ "$output" == *"sg has no host nope, and no log for one"* ]]
}

# --- Runs ------------------------------------------------------------------------------------

@test "a run uses the site's agent: only the site's key in it, ssh pinned to it, kept for its lifetime" {
  ready_site
  export STUB_SSH_OK=172.31.1.21
  run "$CIM" device enroll kvm1 -y
  [ "$status" -eq 0 ]
  [ "$(grep -c '^KEY ' "$HOME/ansible-run")" -eq 1 ]
  fp="$(ssh-keygen -lf "$XDG_DATA_HOME/cim/sites/sg/ssh/id_ed25519.pub" | awk '{ print $2 }')"
  grep -q "^KEY .*$fp" "$HOME/ansible-run"
  grep -q "^ENV ANSIBLE_SSH_COMMON_ARGS=-o IdentitiesOnly=yes -o UserKnownHostsFile=$XDG_STATE_HOME/cim/sites/sg/ssh/known_hosts -o BatchMode=yes$" "$HOME/ansible-run"
  pub="$(sed -n 's/^ENV ANSIBLE_PRIVATE_KEY_FILE=//p' "$HOME/ansible-run")"
  [ "$(awk '{ print $2 }' "$pub")" = "$(awk '{ print $2 }' "$XDG_DATA_HOME/cim/sites/sg/ssh/id_ed25519.pub")" ]
  ! grep -q 'PRIVATE KEY' "$pub"
  # the site's agent, still there after the run, with the key, its files runtime
  [ -S "$CIM_RUNTIME_DIR/sites/sg/agent.sock" ]
  SSH_AUTH_SOCK="$CIM_RUNTIME_DIR/sites/sg/agent.sock" ssh-add -l | grep -q "$fp"
  [ ! -e "$XDG_STATE_HOME/cim/sites/sg/ssh/agent.sock" ]
  [ "$(stat -c %a "$CIM_RUNTIME_DIR/sites/sg")" = 700 ]
  grep -q "IdentityAgent $CIM_RUNTIME_DIR/sites/sg/agent.sock" "$XDG_STATE_HOME/cim/sites/sg/ssh/config"
  CIM_RUNTIME_DIR="/tmp/cim-$(id -u)" run "$CIM" device enroll kvm1 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"refusing /tmp/cim-$(id -u) under a test"* ]]
}

@test "a run with CIM_SSH_PRIVATE_KEY puts that key in the agent, and the key is in no file cim wrote" {
  sg_site
  discover
  stub_venv
  mkdir -p "$SITES/sg/ssh"
  ssh-keygen -q -t ed25519 -N "" -C env -f "$HOME/envkey"
  cat "$HOME/envkey.pub" > "$SITES/sg/ssh/authorized_keys"
  export CIM_SSH_PRIVATE_KEY="$(cat "$HOME/envkey")"
  rm "$HOME/envkey"
  STUB_SSH_OK=172.31.1.21 run "$CIM" device enroll kvm1 -y
  [ "$status" -eq 0 ]
  grep -q "^KEY .*$(ssh-keygen -lf "$HOME/envkey.pub" | awk '{ print $2 }')" "$HOME/ansible-run"
  ! grep -rq 'PRIVATE KEY' "$XDG_STATE_HOME/cim"
}

@test "a run's agent: another key in it (the site key changed) is replaced by the site's" {
  ready_site
  run "$CIM" site agent
  sock="$CIM_RUNTIME_DIR/sites/sg/agent.sock"
  ssh-keygen -q -t ed25519 -N "" -f "$HOME/stray"
  SSH_AUTH_SOCK="$sock" ssh-add -D >/dev/null 2>&1
  SSH_AUTH_SOCK="$sock" ssh-add -q "$HOME/stray"
  STUB_SSH_OK=172.31.1.21 run "$CIM" device enroll kvm1 -y
  [ "$status" -eq 0 ]
  [ "$(SSH_AUTH_SOCK="$sock" ssh-add -l | grep -c .)" -eq 1 ]
  SSH_AUTH_SOCK="$sock" ssh-add -l | grep -q "$(ssh-keygen -lf "$XDG_DATA_HOME/cim/sites/sg/ssh/id_ed25519.pub" | awk '{ print $2 }')"
}

@test "the run is logged in the site's run logs with its command and exit, and ansible-playbook's status is cim's" {
  ready_site
  enrolled node2
  STUB_RC=2 run "$CIM" host apply node2 -y
  [ "$status" -eq 2 ]
  [ "$(grep '^ARG ' "$HOME/ansible-run" | tail -2 | cut -c5- | paste -sd' ')" = "-l node2" ]
  log="$(ls "$XDG_STATE_HOME"/cim/sites/sg/logs/runs/*-apply-hosts-node2.log)"
  grep -q '^\$ ansible-playbook ' "$log"
  grep -q 'PLAY RECAP stub' "$log"
  grep -q '^# exit 2$' "$log"
}

@test "apply hosts of the backplane: site.yml, here, with sudo, which needs a terminal when it asks; enroll too" {
  ready_site
  yq -i '.all.hosts.bp1 = {"mac_address": "88:A2:9E:A1:59:2A", "target_ip": "172.31.1.11", "role": "backplane", "os": "raspios"}' "$SITES/sg/inventory/hosts.yml"
  enrolled bp1 node2
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\n[ "$1" = -n ] && exit 1\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/sudo"
  chmod +x "$BATS_TEST_TMPDIR/bin/sudo"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$CIM" host apply bp1 -y
  [ "$status" -eq 77 ]
  [[ "$output" == *"needs sudo"* ]]
  # a run without the backplane does not ask
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$CIM" host apply node2 -y
  [ "$status" -eq 0 ]
  ! grep -q -- '--ask-become-pass' "$HOME/ansible-run"
  printf '#!/bin/sh\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/sudo"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$CIM" host plan bp1
  [ "$status" -eq 0 ]
  grep -q 'playbooks/site.yml' "$HOME/ansible-run"
  grep -qx 'ARG --check' "$HOME/ansible-run"
  grep -q '^ARG bp1$' "$HOME/ansible-run"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$CIM" device enroll bp1 -y
  [ "$status" -eq 0 ]
  grep -q 'playbooks/enroll.yml' "$HOME/ansible-run"
  grep -q '^ARG bp1$' "$HOME/ansible-run"
}

@test "apply hosts takes a PiKVM and a TrueNAS in one run; every host declares a role and an os cim knows" {
  ready_site
  kvm_stubs
  enrolled kvm1 nas1 node2
  run "$CIM" host apply kvm1 nas1 -y
  [ "$status" -eq 0 ]
  grep -q 'site.yml' "$HOME/ansible-run"
  grep -q '^ARG kvm1,nas1$' "$HOME/ansible-run"
  rm "$HOME/ansible-run"
  yq -i 'del(.all.hosts.gw1.os)' "$SITES/sg/inventory/hosts.yml"
  run "$CIM" host apply node2 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"gw1 declares no os"* && "$output" == *"role and os unmanaged"* ]]
  [ ! -e "$HOME/ansible-run" ]
  yq -i '.all.hosts.gw1.os = "unmanaged" | .all.hosts.node3.os = "debain"' "$SITES/sg/inventory/hosts.yml"
  run "$CIM" host apply node2 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"node3: os debain is not one cim knows"* ]]
  yq -i '.all.hosts.node3.os = "debian" | .all.hosts.node3.role = "nodes"' "$SITES/sg/inventory/hosts.yml"
  run "$CIM" cluster test
  [ "$status" -eq 1 ]
  [[ "$output" == *"node3: role nodes is not one cim knows"* ]]
}

# --- The boot media --------------------------------------------------------------------------

@test "media apply: media.yml for the site, CIM_STATE its state; it needs a backplane; --boot-config its tag" {
  ready_site
  kvm_stubs
  run "$CIM" media apply -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"defines no backplane"* ]]
  yq -i '.all.hosts.bp1 = {"mac_address": "88:A2:9E:A1:59:2A", "target_ip": "172.31.1.11", "role": "backplane", "os": "raspios"}' "$SITES/sg/inventory/hosts.yml"
  run "$CIM" media apply
  [ "$status" -eq 77 ]
  run "$CIM" media apply -y
  [ "$status" -eq 0 ]
  grep -q 'playbooks/media.yml' "$HOME/ansible-run"
  ! grep -q -- '--check' "$HOME/ansible-run"
  # the stack tools the play runs (pikvm) get the site key only
  grep -q '^ENV PIKVM_SSH_OPTS=-o IdentitiesOnly=yes -o IdentityFile=.*/site.pub' "$HOME/ansible-run"
  # the media role's staging is the site's state, not its repo
  grep -qx "ENV CIM_STATE=$XDG_STATE_HOME/cim/sites/sg" "$HOME/ansible-run"
  ! grep -qx 'ARG --tags' "$HOME/ansible-run"
  run "$CIM" media apply --boot-config -y
  [ "$status" -eq 0 ]
  [ "$(grep '^ARG ' "$HOME/ansible-run" | grep -A1 -x 'ARG --tags' | tail -1)" = "ARG boot-config" ]
}

@test "media test: host-verify.yml for the site, with sudo; it needs a backplane" {
  ready_site
  kvm_stubs
  run "$CIM" media test
  [ "$status" -eq 1 ]
  [[ "$output" == *"defines no backplane"* ]]
  yq -i '.all.hosts.bp1 = {"mac_address": "88:A2:9E:A1:59:2A", "target_ip": "172.31.1.11", "role": "backplane", "os": "raspios"}' "$SITES/sg/inventory/hosts.yml"
  run "$CIM" media test
  [ "$status" -eq 0 ]
  grep -q 'playbooks/host-verify.yml' "$HOME/ansible-run"
  ! grep -q -- '--check' "$HOME/ansible-run"
  # the media's checks alone, not the nodes'
  grep -qx 'ARG --tags' "$HOME/ansible-run" && grep -qx 'ARG media' "$HOME/ansible-run"
}

@test "host-verify.yml: each node runs its declared os; a Proxmox node's services active and its API answering" {
  local p="$CIM_LIB/ansible/playbooks/host-verify.yml"
  [ "$(yq '.[0].hosts' "$p")" = node ]
  [ "$(yq -o json -I0 '.[0].tags' "$p")" = '["node"]' ]
  [ "$(yq -o json -I0 '.[0].vars.node_pve_services' "$p")" = '["pve-cluster","pvedaemon","pveproxy","pvestatd"]' ]
  [ "$(yq '.[0].tasks[] | select(has("ansible.builtin.uri")) | .["ansible.builtin.uri"].url' "$p")" = "https://127.0.0.1:8006/api2/json/version" ]
  [ "$(yq '[.[0].tasks[] | select(.when == "os == '"'"'proxmox'"'"'")] | length' "$p")" -eq 3 ]
  [ "$(yq '[.[] | select(.tags[0] == "media")] | length' "$p")" -eq 2 ]
}

@test "host-verify.yml runs: a node running its declared os passes, another os is said (real Ansible, this machine as the node)" {
  local venv cols ans
  test_venv
  venv="$REPLY" cols="$TEST_COLLECTIONS"
  [[ -x "$venv/bin/ansible-playbook" ]] || skip "no cim venv at $venv (cim setup, or CIM_TEST_VENV)"
  ans="$CIM_LIB/ansible"
  mkdir -p "$HOME/inv"
  cp "$CIM_LIB/skel/site/inventory/zz-groups.yml" "$HOME/inv/"
  os="$(. /etc/os-release && echo "$ID")"
  printf 'all:\n  hosts:\n    node2: {role: node, os: %s, target_ip: 127.0.0.1}\n' "$os" > "$HOME/inv/hosts.yml"
  export ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" PYTHONDONTWRITEBYTECODE=1
  local -a argv=("$venv/bin/ansible-playbook" -i "$HOME/inv" "$ans/playbooks/host-verify.yml" --tags node
    -e ansible_connection=local -e ansible_become=false -e "ansible_python_interpreter=$(command -v python3)")
  run "${argv[@]}"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"node2 runs $os, as declared"* ]]
  # declared proxmox, running Debian: said, and the run fails
  printf 'all:\n  hosts:\n    node2: {role: node, os: proxmox, target_ip: 127.0.0.1}\n' > "$HOME/inv/hosts.yml"
  run "${argv[@]}"
  [ "$status" -ne 0 ]
  [[ "$output" == *"node2 runs $os, and hosts.yml declares proxmox"* ]]
}

@test "media list, add, rm: the site's media list in group_vars/backplane.yml, and whether it is on the image" {
  ready_site
  kvm_stubs
  f="$SITES/sg/inventory/group_vars/backplane.yml"
  printf '# the backplane\nansible_connection: local\n' > "$f"
  run "$CIM" media list
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run "$CIM" media add debian-netinst proxmox-ve
  [ "$status" -eq 0 ]
  [ "$(yq -o json -I0 .media_isos "$f")" = '["debian-netinst","proxmox-ve"]' ]
  grep -q '^# the backplane$' "$f"
  [ "$(yq .ansible_connection "$f")" = local ]
  run "$CIM" media ls
  [[ "$output" == *$'debian-netinst\tnot applied'* ]]
  yq -i '.all.hosts.bp1 = {"mac_address": "88:A2:9E:A1:59:2A", "target_ip": "172.31.1.11", "role": "backplane", "os": "raspios"}' "$SITES/sg/inventory/hosts.yml"
  sleep 1
  run "$CIM" media apply -y
  [ "$status" -eq 0 ]
  run "$CIM" media list
  [[ "$output" == *$'debian-netinst\ton image'* && "$output" == *$'proxmox-ve\ton image'* ]]
  run "$CIM" media rm proxmox-ve
  [ "$status" -eq 0 ]
  [ "$(yq -o json -I0 .media_isos "$f")" = '["debian-netinst"]' ]
  run "$CIM" media rm nope
  [ "$status" -eq 1 ]
  run "$CIM" media add 'bad id'
  [ "$status" -eq 64 ]
}

@test "media attach and detach: the site's PiKVM presents the image, through the site's key" {
  ready_site
  kvm_stubs
  run "$CIM" media attach node2
  [ "$status" -eq 0 ]
  grep -qx 'pikvm msd connect --rw -H root@172.31.1.21' "$HOME/pikvm-run"
  run "$CIM" media detach
  [ "$status" -eq 0 ]
  grep -qx 'pikvm msd disconnect -H root@172.31.1.21' "$HOME/pikvm-run"
  run "$CIM" media attach nope
  [ "$status" -eq 1 ]
}

# --- Addresses, records, the gate ------------------------------------------------------------

@test "names: a noun's entries by name; an unknown one is 64, listing what exists; the whole site takes none" {
  layered_site
  discover
  stub_venv
  enrolled node2
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x'
  run "$CIM" plan network
  [ "$status" -eq 64 ]
  run "$CIM" apply hosts -y
  [ "$status" -eq 64 ]
  run "$CIM" network plan nope
  [ "$status" -eq 64 ]
  [[ "$output" == *"sg has no network nope; its networks: router"* ]]
  run "$CIM" host test node9
  [ "$status" -eq 64 ]
  [[ "$output" == *"sg has no host node9; its hosts: node2"* ]]
  run "$CIM" host apply node2 node9 -y
  [ "$status" -eq 64 ]
  run "$CIM" host plan node3
  [ "$status" -eq 64 ]
  [[ "$output" == *"node3 is not a host yet (cim device show node3"* ]]
  run "$CIM" service apply nope -y
  [ "$status" -eq 64 ]
  [[ "$output" == *"sg has no service nope; its services: telemetry"* ]]
  run "$CIM" service show nope
  [ "$status" -eq 64 ]
  run "$CIM" network destroy nope
  [ "$status" -eq 64 ]
  run "$CIM" cluster apply x -y
  [ "$status" -eq 64 ]
  run "$CIM" network destroy
  [ "$status" -eq 64 ]
  [ ! -e "$HOME/ansible-run" ]
  ! grep -q . "$STUB_LOG"
  # several: each one, given twice is once
  yq -i '.other = {"kind": "telemetry", "receiver": "bp1"}' "$SITES/sg/services.yml"
  run "$CIM" service plan other telemetry other
  [ "$status" -eq 0 ]
  [ "$(grep -c '^plan ' "$STUB_LOG")" -eq 2 ]
  plan_lines
  [[ "${PL[0]}" == "+ service other"* && "${PL[1]}" == "+ service telemetry"* ]]
}

@test "records: each entry's in entries/<layer>/<name>.state; STATUS pending, ok, changed, failed from it" {
  layered_site
  lib 'cim_site sg
    cim_record_stage cluster cluster abc; echo "$STATUS"
    cim_record_apply cluster cluster passed abc; cim_record_stage cluster cluster abc; echo "$STATUS"
    cim_record_stage cluster cluster def; echo "$STATUS"
    cim_record_verify cluster cluster failed; cim_record_stage cluster cluster abc; echo "$STATUS $DETAIL"
    cim_record_verify cluster cluster passed; cim_record_stage cluster cluster abc; echo "$STATUS"
    cim_record_apply cluster cluster failed; cim_record_verify cluster cluster passed; cim_record_stage cluster cluster abc; echo "$STATUS"
    cim_record_apply cluster cluster passed abc; cim_record_stage cluster cluster abc; echo "$STATUS"'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = pending ]                 # a cluster, network or service entry never applied
  [ "${lines[1]}" = ok ]
  [ "${lines[2]}" = changed ]
  [[ "${lines[3]}" == "failed its last verify failed"* ]]
  [ "${lines[4]}" = ok ]                      # a verify that passes clears a failed verify
  [ "${lines[5]}" = failed ]                  # but never a failed apply
  [ "${lines[6]}" = ok ]
  f="$(STATE_SG)/entries/cluster/cluster.state"
  grep -q '^applied [0-9]* abc$' "$f"
  grep -q '^verified [0-9]* -$' "$f"
  ! grep -q '^failed' "$f"
  # a host never applied is enrolled
  lib 'cim_site sg; cim_record_stage hosts kvm1 abc; echo "$STATUS"'
  [ "$output" = enrolled ]
  # a host's record: enrolled, then its apply with its fingerprint (its entry, its groups'
  # group_vars, cim's plays)
  discover
  stub_venv
  enrolled kvm1
  stub_recap "kvm1 : ok=1 changed=0 unreachable=0 failed=0"
  STUB_SSH_OK=172.31.1.21 run "$CIM" host apply kvm1 -y
  [ "$status" -eq 0 ]
  lib 'cim_site sg; cim_host_fp kvm1'
  fp="$output"
  export STUB_SSH_OK=172.31.1.21
  [[ "$fp" =~ ^[0-9a-f]{16}$ ]]
  grep -q "^applied [0-9]* $fp$" "$(STATE_SG)/entries/hosts/kvm1.state"
  grep -q '^enrolled 1 test$' "$(STATE_SG)/entries/hosts/kvm1.state"
  run --separate-stderr "$CIM" host ls
  [[ "${lines[0]}" == $'kvm1\tok\t'* ]]
  # its role's group_vars changed: changed, its NEXT a plan; back as it was, ok again
  cp "$SITES/sg/inventory/group_vars/all.yml" "$HOME/all.yml.was"
  mkdir -p "$SITES/sg/inventory/group_vars/kvm"
  echo 'kvm_extra: 1' > "$SITES/sg/inventory/group_vars/kvm/main.yml"
  run --separate-stderr "$CIM" host ls
  [[ "${lines[0]}" == $'kvm1\tchanged\tcim host plan kvm1\t'* ]]
  rm -r "$SITES/sg/inventory/group_vars/kvm"
  echo 'site_extra: 1' >> "$SITES/sg/inventory/group_vars/all.yml"
  run --separate-stderr "$CIM" host ls
  [[ "${lines[0]}" == $'kvm1\tchanged\t'* ]]
  cp "$HOME/all.yml.was" "$SITES/sg/inventory/group_vars/all.yml"
  # another group's do not count
  echo 'x: 1' > "$SITES/sg/inventory/group_vars/nas.yml"
  run --separate-stderr "$CIM" host ls
  [[ "${lines[0]}" == $'kvm1\tok\t'* ]]
  # another cim version alone: the same (anfs-vuxkp); other plays: changed
  lib 'cim_site sg; CIM_VERSION=0.0.1; cim_host_fp kvm1'
  [ "$output" = "$fp" ]
  lib 'cim_site sg; CIM_PLAYS_FP=other; cim_host_fp kvm1'
  [ "$output" != "$fp" ]
  # changed, and a plan that finds nothing to change on it says so, and records nothing (a plan
  # changes nothing): its apply records it, ok, the gate open
  sed -i "s/^applied \([0-9]*\) .*/applied \1 0000000000000000/" "$(STATE_SG)/entries/hosts/kvm1.state"
  run --separate-stderr "$CIM" host ls
  [[ "${lines[0]}" == $'kvm1\tchanged\t'* ]]
  run "$CIM" host plan kvm1
  [ "$status" -eq 0 ]
  [[ "$output" == *"No changes."* && "$output" == *"host kvm1: its plan found nothing to change"*"cim host apply kvm1 records it"* ]]
  grep -q '^applied [0-9]* 0000000000000000$' "$(STATE_SG)/entries/hosts/kvm1.state"
  run --separate-stderr "$CIM" host ls
  [[ "${lines[0]}" == $'kvm1\tchanged\t'* ]]
  run "$CIM" host apply kvm1 -y
  [ "$status" -eq 0 ]
  grep -q "^applied [0-9]* $fp$" "$(STATE_SG)/entries/hosts/kvm1.state"
  run --separate-stderr "$CIM" host ls
  [[ "${lines[0]}" == $'kvm1\tok\t'* ]]
  # a plan that would change it leaves it changed
  sed -i "s/^applied \([0-9]*\) .*/applied \1 0000000000000000/" "$(STATE_SG)/entries/hosts/kvm1.state"
  stub_recap "kvm1 : ok=1 changed=1 unreachable=0 failed=0"
  run "$CIM" host plan kvm1
  [ "$status" -eq 0 ]
  grep -q '^applied [0-9]* 0000000000000000$' "$(STATE_SG)/entries/hosts/kvm1.state"
}

@test "the gate: a layer is applied only while every entry below is ok by its record; else 75 with them" {
  layered_site
  discover
  stub_venv
  enrolled kvm1 node2
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x' STUB_SSH_OK="172.31.1.21 172.31.1.41"
  # hosts enrolled: the cluster is not applied, and says which and their next
  run "$CIM" cluster apply -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"cluster is not applied: hosts, below it, is not all ok"* ]]
  [[ "$output" == *"host kvm1 enrolled: cim host apply kvm1"* && "$output" == *"host node2 enrolled: cim host apply node2"* ]]
  [ ! -e "$HOME/ansible-run" ]
  ok_record hosts kvm1
  ok_record hosts node2
  # one changed since: still blocked, its next a plan
  yq -i '.all.hosts.kvm1.atx = true' "$SITES/sg/inventory/hosts.yml"
  run "$CIM" cluster apply -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"host kvm1 changed: cim host plan kvm1"* && "$output" != *"host node2"* ]]
  ok_record hosts kvm1
  # no override; the checks are not run by the gate
  run "$CIM" cluster apply -y
  [ "$status" -eq 0 ]
  grep -q 'playbooks/cluster.yml' "$HOME/ansible-run"
  grep -qx "ARG cluster_file=$SITES/sg/cluster.yml" "$HOME/ansible-run"
  ! grep -q 'host-verify' "$HOME/ansible-runs"
  # the network stands on the cluster, the services on the network
  rm -f "$(STATE_SG)/entries/cluster/cluster.state"
  run "$CIM" network apply router -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"cluster pending: cim cluster apply"* ]]
  ! grep -q '^apply' "$STUB_LOG"
  ok_record cluster cluster
  run "$CIM" service apply -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"network router pending: cim network apply router"* ]]
  run "$CIM" service apply telemetry -y
  [ "$status" -eq 75 ]
  ok_record network router
  run "$CIM" service apply -y
  [ "$status" -eq 0 ]
  grep -q '^apply -input=false tfplan' "$STUB_LOG"
}

@test "the gate: an empty layer below blocks; hosts stand on nothing but the devices" {
  layered_site
  discover
  stub_venv
  run "$CIM" cluster apply -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"no hosts yet: enroll the devices first"* ]]
  rm "$SITES/sg/cluster.yml"
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x'
  run "$CIM" network apply -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"cluster: nothing declared"* ]]
  # a noun with nothing declared has nothing to apply
  printf '{}\n' > "$SITES/sg/services.yml"
  run "$CIM" service apply -y
  [ "$status" -eq 0 ]
  [[ "$output" == *"services: nothing declared, nothing to apply"* ]]
}

@test "each noun's plan, apply and test: host, cluster, network, service, each its own layer's" {
  layered_site
  discover
  stub_venv
  enrolled kvm1 node2
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x' STUB_SSH_OK="172.31.1.21 172.31.1.41"
  stub_recap "kvm1 : ok=3 changed=1 unreachable=0 failed=0" "node2 : ok=3 changed=0 unreachable=0 failed=0"
  # host: no name is every host
  run "$CIM" host plan
  [ "$status" -eq 0 ]
  grep -qx 'ARG node2,kvm1' "$HOME/ansible-run" && grep -qx 'ARG --check' "$HOME/ansible-run"
  run "$CIM" host apply node2 -y
  [ "$status" -eq 0 ]
  grep -qx 'ARG node2' "$HOME/ansible-run" && grep -q 'playbooks/site.yml' "$HOME/ansible-run"
  run "$CIM" host apply -y
  grep -qx 'ARG node2,kvm1' "$HOME/ansible-run"
  run "$CIM" host test
  [ "$status" -eq 0 ]
  grep -q 'playbooks/host-verify.yml' "$HOME/ansible-run"
  # a host not ok by its record: the cluster above it is blocked
  enrolled node2
  run "$CIM" cluster apply -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"host node2 enrolled: cim host apply node2"* ]]
  ok_record hosts node2
  run "$CIM" cluster plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"+ cluster"*"the cluster: node2"* ]]
  run "$CIM" cluster apply -y
  [ "$status" -eq 0 ]
  grep -q 'playbooks/cluster.yml' "$HOME/ansible-run"
  token_file
  run "$CIM" cluster test
  [ "$status" -eq 0 ]
  grep -q 'playbooks/verify.yml' "$HOME/ansible-run"
  # network: its plan and apply in the router's run directory; verify answers by the apply
  : > "$STUB_LOG"
  run "$CIM" network plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"+ network router"* ]]
  run "$CIM" network apply router -y
  [ "$status" -eq 0 ]
  [[ "$output" == *"network router  applied"* && "$output" == *"next: cim network show router --json  # what it publishes"* ]]
  run "$CIM" network test
  [ "$status" -eq 0 ]
  # service, on the network
  : > "$STUB_LOG"
  run "$CIM" service plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"+ service telemetry"* ]]
  run "$CIM" service apply -y
  [ "$status" -eq 0 ]
  grep -q '^apply -input=false tfplan' "$STUB_LOG"
  run "$CIM" service test telemetry
  [ "$status" -eq 0 ]
  run --separate-stderr "$CIM" service list
  [[ "$output" == *$'telemetry\tok\t-\ttelemetry\t'* ]]
}

@test "apply: the whole site, every layer in order, stopping at the first blocked or failed" {
  layered_site
  discover
  stub_venv
  enrolled kvm1
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x' STUB_SSH_OK="172.31.1.21"
  stub_recap "kvm1 : ok=3 changed=1 unreachable=0 failed=0"
  # the hosts apply, recorded ok; the cluster's member node2 is no host: the cluster is applied
  # (its play asserts that), then the network
  run "$CIM" apply -y
  grep -q 'playbooks/site.yml' "$HOME/ansible-runs"
  grep -q 'playbooks/cluster.yml' "$HOME/ansible-runs"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^apply' "$STUB_LOG")" -eq 4 ]       # the router's members, the router, telemetry
  # a host's apply failing stops it there
  : > "$STUB_LOG"; rm "$HOME/ansible-runs"
  stub_recap "kvm1 : ok=1 changed=0 unreachable=0 failed=1"
  STUB_RC=2 run "$CIM" apply -y
  [ "$status" -eq 2 ]
  ! grep -q 'cluster.yml' "$HOME/ansible-runs"
  ! grep -q . "$STUB_LOG"
  # and the layer above is blocked by it
  run "$CIM" cluster apply -y
  [ "$status" -eq 75 ]
  # blocked: the hosts apply, and it stops at the cluster, 75, the network untouched
  stub_recap "kvm1 : ok=3 changed=1 unreachable=0 failed=0"
  rm -f "$(STATE_SG)/entries/cluster/cluster.state"
  enrolled node2
  : > "$STUB_LOG"
  run "$CIM" apply -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"cluster is not applied"*"host node2 enrolled: cim host apply node2"* ]]
  ! grep -q '^apply' "$STUB_LOG"
  # verify and plan go over every layer too
  run "$CIM" test
  grep -q 'playbooks/verify.yml' "$HOME/ansible-runs"
  run "$CIM" plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"cluster is blocked: hosts, below it,"* && "$output" == *"network is blocked: cluster, below it,"* ]]
}

# --- Plan and apply --------------------------------------------------------------------------

@test "plan: one line per entry it would touch and the counts; the hosts' marked approximate; nothing changes" {
  layered_site
  discover
  stub_venv
  enrolled kvm1 node2
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x' STUB_SSH_OK="172.31.1.21 172.31.1.41"
  stub_recap "kvm1 : ok=3 changed=2 unreachable=0 failed=0" "node2 : ok=3 changed=0 unreachable=0 failed=0"
  ok_record cluster cluster
  run "$CIM" plan
  [ "$status" -eq 0 ]
  plan_lines
  [[ "${PL[0]}" == "~ host kvm1"*"2 task(s) would change (approximate)" ]]
  [[ "${PL[1]}" == "~ cluster"*"add node2 to the cluster" ]]
  [[ "${PL[2]}" == "+ network router"*"1 to add, 0 to change, 0 to destroy" ]]
  [[ "${PL[3]}" == "+ service telemetry"*"1 to add, 0 to change, 0 to destroy" ]]
  [ "${#PL[@]}" -eq 4 ]
  [[ "$output" == *"Plan: 2 to create, 2 to change, 0 to destroy. (approximate"* ]]
  [[ "$output" != *"host node2"* ]]
  grep -qx 'ARG --check' "$HOME/ansible-run"
  ! grep -q '^apply' "$STUB_LOG"
  [ ! -e "$(STATE_SG)/entries/network" ]
  # the plan is kept in cim's cache, with what it was made from; nothing in the state
  [ -f "$HOME/.cache/cim/sites/sg/tofu/network/router/tfplan" ]
  [ "$(cut -d' ' -f2- "$HOME/.cache/cim/sites/sg/tofu/network/router/tfplan.fp")" = "1 0 0" ]
  # in the state, only what tofu's state lock leaves (plan_tofu_owns): no file
  [ -z "$(find "$(STATE_SG)/tofu" -type f)" ]
  grep -qx 'plan -input=false -out=tfplan' "$STUB_LOG"
  # a plan that takes away is a - line; nothing at all is "No changes."
  STUB_PLAN="0 1 1" run "$CIM" network plan router
  plan_lines
  [[ "${PL[0]}" == "- network router"* ]]
  STUB_PLAN="0 0 0" run "$CIM" service plan
  [[ "$output" == *"No changes."* ]]
  # --json: JSON Lines, an item per entry (create, change, destroy), then the counts
  run --separate-stderr env -u ANFS_TABLE "$CIM" network plan --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json -r 'select(has("item")) | .item')" = "network router" ]
  [ "$(echo "$output" | yq -p json -r 'select(has("item")) | .status')" = create ]
  [ "$(echo "$output" | yq -p json -r 'select(has("summary")) | .counts.create')" = 1 ]
  while IFS= read -r l; do yq -p json -e . <<< "$l" >/dev/null; done <<< "$output"     # each line JSON
  # the cluster's plan: what is above a layer that is not ok says so
  rm "$(STATE_SG)/entries/cluster/cluster.state"
  run "$CIM" cluster plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"+ cluster"*"node2"* && "$output" == *"cluster is blocked"* ]]
}

@test "apply: a fresh plan is applied as it is, unasked; a stale one is made again" {
  layered_site
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x'
  ok_record cluster cluster
  run "$CIM" network plan router
  [ "$status" -eq 0 ]
  : > "$STUB_LOG"
  # no -y, no terminal: the fresh plan has no - line, so it goes; no new plan made
  run "$CIM" network apply router
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"network router: the plan cim network plan router saved"* ]]
  ! grep -q '^plan' "$STUB_LOG"
  # applied where it was made (the cache's run directory), then gone; what it put on the LAN
  # kept in the state's
  [ -f "$HOME/.cache/cim/sites/sg/tofu/network/router/applied" ]
  [ ! -e "$HOME/.cache/cim/sites/sg/tofu/network/router/tfplan" ]
  [ ! -e "$(STATE_SG)/tofu/network/router/tfplan" ]
  [ "$(yq -r '.hosts.vyos1.address' "$(STATE_SG)/tofu/network/router/lan_hosts.yml")" = 172.31.1.41 ]
  # applied, the state moved: the next apply plans again
  : > "$STUB_LOG"
  run "$CIM" network apply router
  [ "$status" -eq 0 ]
  grep -q '^plan -input=false -out=tfplan' "$STUB_LOG"
  # a plan made, then the entry edited: stale, so apply plans again
  run "$CIM" service plan telemetry
  yq -i '.telemetry.otlp_http_port = 4319' "$SITES/sg/services.yml"
  ok_record network router
  : > "$STUB_LOG"
  run "$CIM" service apply telemetry
  [ "$status" -eq 0 ]
  grep -q '^plan -input=false -out=tfplan' "$STUB_LOG"
  grep -q '^apply -input=false tfplan' "$STUB_LOG"
}

@test "apply's confirmation: -y skips it; no terminal goes ahead without a - line, and is 64 with one" {
  layered_site
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x'
  ok_record cluster cluster
  STUB_PLAN="1 0 1" run "$CIM" network apply router </dev/null
  [ "$status" -eq 64 ]
  [[ "$output" == *"takes something away"*"pass -y"* ]]
  ! grep -q '^apply' "$STUB_LOG"
  # a fresh plan with a - line is asked about too
  STUB_PLAN="1 0 1" run "$CIM" network plan router
  STUB_PLAN="1 0 1" run "$CIM" network apply router </dev/null
  [ "$status" -eq 64 ]
  STUB_PLAN="1 0 1" run "$CIM" network apply router -y
  [ "$status" -eq 0 ]
  grep -q '^apply' "$STUB_LOG"
  # on a terminal, it asks; anything but y is nothing done
  command -v script >/dev/null || skip "no script(1) for a terminal"
  ok_record network router
  : > "$STUB_LOG"
  run script -qec "CIM_PROXMOX_API_TOKEN=x '$CIM' service apply telemetry" /dev/null <<< "n"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Apply service telemetry? [y/N]"* ]]
  ! grep -q '^apply' "$STUB_LOG"
  run script -qec "CIM_PROXMOX_API_TOKEN=x '$CIM' service apply telemetry" /dev/null <<< "y"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q '^apply -input=false tfplan' "$STUB_LOG"
}

@test "the cluster: a member taken out of cluster.yml is a - plan line, and apply asks (64 with no terminal)" {
  layered_site
  discover
  stub_venv
  enrolled node2
  ok_record hosts node2
  printf 'name: sg\nmembers: [node2]\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster apply -y
  [ "$status" -eq 0 ]
  grep -q '^members [0-9]* node2$' "$(STATE_SG)/entries/cluster/cluster.state"
  run env -u ANFS_TABLE "$CIM" status --json
  [ "$(echo "$output" | yq -p json '.layers[] | select(.layer == "cluster") | .status')" = ok ]
  printf 'name: sg\nmembers: []\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"- cluster"*"remove node2 from the cluster"* && "$output" == *"1 to destroy"* ]]
  rm "$HOME/ansible-run"
  run "$CIM" cluster apply </dev/null
  [ "$status" -eq 64 ]
  [[ "$output" == *"takes something away"* ]]
  # only the plan's check run (terminal or not: a guest's job can be a - line), nothing applied
  grep -qx 'ARG --check' "$HOME/ansible-run"
  # the cluster's own STATUS: changed
  run "$CIM" cluster show
  [[ "$output" == *"Status: changed"* && "$output" == *"Next: cim cluster plan ("* ]]
}

@test "apply of hosts with no terminal and no -y: a hosts plan has no - line, so it goes ahead" {
  ready_site
  enrolled node2
  run "$CIM" host apply node2 </dev/null
  [ "$status" -eq 0 ]
  grep -q 'playbooks/site.yml' "$HOME/ansible-run"
  ! grep -qx 'ARG --check' "$HOME/ansible-run"
}

# --- Network and services --------------------------------------------------------------------

@test "kinds: the kinds cim ships, each with its variables.tf's description" {
  run "$CIM" kinds
  [ "$status" -eq 0 ]
  [[ "$output" == *$'telemetry\tProxmox'* && "$output" == *$'vyos\tthe site'* ]]
  [[ "$output" == *$'router\tthe site\'s router, Debian 13'* ]]
  [[ "$output" != *modules* ]]
}

# --- The router kind (kinds/router): its run directory, its verify.sh, its telemetry -----------

# SG's router as a router kind: router1 on node2 alone (the lab's shape), or a pair with node1
router_site() {
  layered_site
  yq -i '.router = {"kind": "router", "image": {"path": "~/r.qcow2"}, "members": {"router1": {"node": "node2"}}}' "$SITES/sg/network.yml"
}

# ssh, as a Proxmox node answering qm for its VMs: `sudo -n qm status|agent|guest exec <id>`, and
# ping. Logs each call (STUB_SSH_LOG). STUB_QM_DOWN: VM IDs not running; STUB_AGENT_DOWN: whose
# agent does not answer; STUB_MASTERS: the VM IDs holding the shared address (STUB_GATEWAY);
# STUB_NO_NFT: the VM IDs with the image's ruleset still (no nat table)
stub_qm_ssh() {
  cat > "$STUBS/ssh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "${STUB_SSH_LOG:-/dev/null}"
cmd="${*: -1}"
read -ra w <<< "$cmd"
has() { [[ " $2 " == *" $1 "* ]]; }
case "${w[0]}" in
  ping) exit 0 ;;
  sudo) ;;
  *) exit 127 ;;
esac
id="${w[4]}"
[[ "${w[3]}" != guest ]] || id="${w[5]}"
case "${w[3]}" in
  status) has "$id" "${STUB_QM_DOWN:-}" && echo "status: stopped" || echo "status: running" ;;
  agent) ! has "$id" "${STUB_AGENT_DOWN:-}" ;;
  guest)
    g="${cmd#*-- }" g="${g% }" rc=0 o=""
    case "$g" in
      "cloud-init status") o="status: done" ;;
      "nft list chain inet filter forward") o="table inet filter { chain forward { type filter hook forward priority filter; policy drop; } }" ;;
      "nft list table ip nat") has "$id" "${STUB_NO_NFT:-}" && rc=1 || o="table ip nat {}" ;;
      "sysctl -n net.ipv4.ip_forward") o="1" ;;
      "systemctl is-active keepalived") o="active" ;;
      "ip -4 -o addr show dev lan") o="2: lan inet 10.40.0.$((id - 1000))/24"; has "$id" "${STUB_MASTERS:-}" && o+=$'\n'"2: lan inet ${STUB_GATEWAY}/24" ;;
      *) rc=1 ;;
    esac
    O="$o" RC="$rc" yq -n -o=json -I=0 '{"exitcode": (strenv(RC) | tonumber), "exited": 1, "out-data": strenv(O)}' ;;
  *) exit 1 ;;
esac
SH
  chmod +x "$STUBS/ssh"
  export STUB_SSH_LOG="$BATS_TEST_TMPDIR/ssh.log" STUB_GATEWAY=10.40.0.40
}

# A router's run directory, as verify.sh reads it: <pair: true|false>
router_wd() {
  RWD="$BATS_TEST_TMPDIR/wd"
  mkdir -p "$RWD"
  echo '{"site": {"automation_user": "ansible", "hosts": {"pve1": "10.40.0.11", "pve2": "10.40.0.12"}}}' > "$RWD/site.auto.tfvars.json"
  if [[ "$1" == true ]]; then
    echo '{"gateway": "10.40.0.40", "pair": true, "members": {"router1": {"address": "10.40.0.41", "node": "pve1", "vm_id": 1041}, "router2": {"address": "10.40.0.42", "node": "pve2", "vm_id": 1042}}}' > "$RWD/outputs.json"
  else
    echo '{"gateway": "10.40.0.40", "pair": false, "members": {"router1": {"address": "10.40.0.41", "node": "pve1", "vm_id": 1041}}}' > "$RWD/outputs.json"
  fi
}

@test "router: the run directory carries the site's telemetry and its guests' datastore" {
  router_site
  yq -i '.guest_datastore = "tank-vm"' "$SITES/sg/inventory/group_vars/all.yml"
  render network router
  local wd="$(STATE_SG)/tofu/network/router"
  grep -q 'source = ".*lib/cim/kinds/router"' "$wd/main.tf"
  [ "$(yq -r '.site.datastore' "$wd/site.auto.tfvars.json")" = tank-vm ]
  # what a VM of the network sends to, alone: the receiver's other ports are not the router's
  [ "$(yq -o=json -I0 '.site.telemetry' "$wd/site.auto.tfvars.json")" = '{"address":"bp1","vl_http_port":9428}' ]
  [ "$(yq -r '.entry.image.path' "$wd/entry.auto.tfvars.json")" = "~/r.qcow2" ]
  # none declared: the kind's default; no telemetry: {}
  yq -i 'del(.guest_datastore)' "$SITES/sg/inventory/group_vars/all.yml"
  printf '{}\n' > "$SITES/sg/services.yml"
  render network router
  [ "$(yq -r '.site.datastore' "$wd/site.auto.tfvars.json")" = "" ]
  [ "$(yq -o=json -I0 '.site.telemetry' "$wd/site.auto.tfvars.json")" = '{}' ]
}

@test "router: verify.sh checks a router alone through its node's qm and guest agent" {
  stub_qm_ssh
  router_wd false
  run "$CIM_LIB/kinds/router/verify.sh" "$RWD"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  for l in "ok    router1: VM 1041 running on pve1" "ok    router1: guest agent answers" "ok    router1: cloud-init done" \
      "ok    router1: the ruleset is loaded (forward policy drop)" "ok    router1: the nat table is loaded" \
      "ok    router1: forwarding on" "ok    router1: 10.40.0.41 answers from pve1" "ok    the shared address 10.40.0.40 answers from pve1"; do
    [[ "$output" == *"$l"* ]] || { echo "missing: $l"; echo "$output"; false; }
  done
  [[ "$output" != *keepalived* && "$output" != *VRRP* ]]
  # the node by its address in hosts.yml, as the automation account; inside the VM by qm
  grep -q 'ansible@10.40.0.11 sudo -n qm guest exec 1041 --timeout 30 -- nft list table ip nat' "$STUB_SSH_LOG"
  # the image's ruleset still: failed, said
  STUB_NO_NFT=1041 run "$CIM_LIB/kinds/router/verify.sh" "$RWD"
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL  router1: no nat table (nft list table ip nat)"* ]]
  # no agent: the checks inside it are not run
  STUB_AGENT_DOWN=1041 run "$CIM_LIB/kinds/router/verify.sh" "$RWD"
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL  router1: its guest agent does not answer (qm agent 1041 ping)"* && "$output" != *"cloud-init"* ]]
  # not running
  STUB_QM_DOWN=1041 run "$CIM_LIB/kinds/router/verify.sh" "$RWD"
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL  router1: VM 1041 on pve1 is not running (qm status 1041)"* ]]
  # never applied: no outputs
  rm "$RWD/outputs.json"
  run "$CIM_LIB/kinds/router/verify.sh" "$RWD"
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL  no outputs"* ]]
}

@test "router: verify.sh checks a pair's keepalived and that one member holds the shared address" {
  stub_qm_ssh
  router_wd true
  STUB_MASTERS=1041 run "$CIM_LIB/kinds/router/verify.sh" "$RWD"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"ok    router1: keepalived active"* && "$output" == *"ok    router2: keepalived active"* ]]
  [[ "$output" == *"ok    VRRP: router1 is the master, holding 10.40.0.40"* ]]
  grep -q 'ansible@10.40.0.12 sudo -n qm status 1042' "$STUB_SSH_LOG"
  STUB_MASTERS="1041 1042" run "$CIM_LIB/kinds/router/verify.sh" "$RWD"
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL  VRRP: 10.40.0.40 on router1 router2 at once (split brain"* ]]
  STUB_MASTERS="" run "$CIM_LIB/kinds/router/verify.sh" "$RWD"
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL  VRRP: no member holds 10.40.0.40"* ]]
}

@test "router: cim network test runs the kind's verify.sh with the entry's outputs and the site's agent" {
  router_site
  stub_qm_ssh
  export STUB_OUTPUT='{"gateway": "172.31.1.40", "pair": false, "members": {"router1": {"address": "172.31.1.41", "node": "node2", "vm_id": 1041}}}'
  run "$CIM" network test router
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"ok    router1: VM 1041 running on node2"* && "$output" == *"network router  verified"* ]]
  [ "$(yq -p=json -r '.members.router1.vm_id' "$(STATE_SG)/tofu/network/router/outputs.json")" = 1041 ]
  # node2 by its target_ip, the site's agent and key alone
  grep -q "IdentityAgent=.*/sites/sg/agent.sock .*ansible@$(yq -r '.all.hosts.node2.target_ip' "$SITES/sg/inventory/hosts.yml") sudo -n qm status 1041" "$STUB_SSH_LOG" \
    || { cat "$STUB_SSH_LOG"; false; }
  STUB_QM_DOWN=1041 run "$CIM" network test router
  [ "$status" -ne 0 ]
  [[ "$output" == *"FAIL  router1: VM 1041 on node2 is not running"* && "$output" == *"network router  failed"* ]]
}

@test "router: its members' node_exporter is kept with its lan_hosts and scraped by the site's telemetry" {
  telemetry_site
  lib "cim_site sg; STATE_WD=\$SITE_STATE/tofu/network/router; mkdir -p \$STATE_WD
    cim_lan_hosts_record '{\"lan_hosts\": {\"router1\": {\"address\": \"172.31.1.41\", \"mac\": \"02:AA:BB:CC:DD:01\", \"node_exporter\": 9100}}}'
    STATE_WD=\$SITE_STATE/tofu/network/edge; mkdir -p \$STATE_WD
    cim_lan_hosts_record '{\"lan_hosts\": {\"vyos1\": {\"address\": \"172.31.1.43\", \"mac\": \"02:AA:BB:CC:DD:03\"}}}'
    cim_lan_agents_json"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = '[{"name":"router1","address":"172.31.1.41","port":9100,"entry":"network/router"}]' ]
  [ "$(yq -o=json -I0 '.hosts.vyos1' "$(STATE_SG)/tofu/network/edge/lan_hosts.yml")" = '{"address":"172.31.1.43","mac":"02:AA:BB:CC:DD:03"}' ]
  # discovery still reads both
  lib 'cim_site sg; cim_lan_hosts'
  [[ "$output" == *"router1 172.31.1.41 02:AA:BB:CC:DD:01 network/router"* && "$output" == *"vyos1 172.31.1.43 02:AA:BB:CC:DD:03 network/edge"* ]]
  # the telemetry's playbook gets them in site.json (its scrape.d)
  lib 'cim_site sg; cim_play_render services telemetry; cat "$WD/site.json"'
  [ "$(yq -p=json -o=json -I0 '.lan_agents | map(.address + ":" + (.port | tostring))' <<< "$output")" = '["172.31.1.41:9100"]' ]
  grep -q 'tel.site.lan_agents' "$CIM_LIB/kinds/pcm-telemetry/playbook.yml"
  # an apply that changes them: its Next is the telemetry's apply; one that does not, nothing
  lib "cim_site sg; was=\$(cim_lan_agents_json); STATE_WD=\$SITE_STATE/tofu/network/router
    cim_lan_hosts_record '{\"lan_hosts\": {\"router1\": {\"address\": \"172.31.1.41\", \"node_exporter\": 9100}, \"router2\": {\"address\": \"172.31.1.42\", \"node_exporter\": 9100}}}'
    cim_next_telemetry_scrape \"\$was\"; echo ---; cim_next_telemetry_scrape \"\$(cim_lan_agents_json)\""
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"cim service apply telemetry  # its scrape of the agents on the LAN changed: router1 172.31.1.41:9100, router2 172.31.1.42:9100"*"---" ]]
  grep -q 'cim_next_telemetry_scrape "$agents_was"' "$CIM_LIB/sh/cmd/layered.sh"
}

@test "network list: its entries, pending until applied; an entry naming no known kind is invalid" {
  layered_site
  yq -i '.bad = {"kind": "nope"}' "$SITES/sg/network.yml"
  run "$CIM" network list
  [ "$status" -eq 0 ]
  [[ "$output" == *$'router\tpending\tcim network apply router'* ]]
  [[ "$output" == *$'bad\tinvalid\tcim validate site sg'* ]]
  run "$CIM" service list
  [[ "$output" == *$'telemetry\tpending\tcim service apply telemetry'* ]]
  # ENTRY STATUS NEXT KIND APPLIED; patterns over ENTRY, the list flags
  run --separate-stderr "$CIM" network ls 'r*'
  [ "${#lines[@]}" -eq 1 ]
  [ "${lines[0]}" = $'router\tpending\tcim network apply router\tvyos\t-' ]
  run --separate-stderr "$CIM" network ls --status=invalid --columns=entry,next
  [ "${lines[0]}" = $'bad\tcim validate site sg' ]
  ok_record network router
  run env -u ANFS_TABLE "$CIM" network list --json
  [[ "$(yq -p=json -r '.[] | select(.entry == "router") | .applied' <<< "$output")" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$ ]]
  [ "$(yq -p=json -r '.[] | select(.entry == "router") | .dir' <<< "$output")" = "$(STATE_SG)/tofu/network/router" ]
  [ "$(yq -p=json -r '.[] | select(.entry == "router") | .next' <<< "$output")" = null ]
}

@test "the run directory: the root module, the site's facts, the entry, a local state" {
  layered_site
  render network router
  local wd="$(STATE_SG)/tofu/network/router"
  grep -q 'backend "local" {}' "$wd/main.tf"
  grep -q 'source = ".*lib/cim/kinds/vyos"' "$wd/main.tf"
  grep -q "path = \"$wd/terraform.tfstate\"" "$wd/backend.hcl"
  [ "$(yq -r '.site.hosts.kvm1' "$wd/site.auto.tfvars.json")" = 172.31.1.21 ]
  [ "$(yq -r '.site.authorized_keys[0]' "$wd/site.auto.tfvars.json")" = "$(cat "$SITES/sg/ssh/authorized_keys" | grep -v '^#' | head -1)" ]
  [ "$(yq -r '.entry.name' "$wd/entry.auto.tfvars.json")" = router ]
  [ "$(yq -r '.entry.kind' "$wd/entry.auto.tfvars.json")" = vyos ]
  [ "$(yq -r '.proxmox.ssh_user' "$wd/proxmox.auto.tfvars.json")" = ansible ]
  # each node's address from hosts.yml: the provider's ssh node blocks (a DHCP bridge names none)
  [ "$(yq -r '.proxmox.nodes | length' "$wd/proxmox.auto.tfvars.json")" -gt 0 ]
  grep -q 'dynamic "node"' "$wd/main.tf"
  # site.yml's proxmox: "" is the default (null: tofu's coalesce), insecure until it says false
  [ "$(yq -r '.proxmox.endpoint' "$wd/proxmox.auto.tfvars.json")" = null ]
  [ "$(yq -r '.proxmox.insecure' "$wd/proxmox.auto.tfvars.json")" = true ]
  yq -i '.proxmox.endpoint = "https://10.0.0.10:8006/" | .proxmox.insecure = false' "$SITES/sg/site.yml"
  render network router
  [ "$(yq -r '.proxmox.endpoint' "$wd/proxmox.auto.tfvars.json")" = https://10.0.0.10:8006/ ]
  [ "$(yq -r '.proxmox.insecure' "$wd/proxmox.auto.tfvars.json")" = false ]
  run "$CIM" network show router
  [[ "$output" == *"Definition: ~/sites/sg/network.yml (router)"* ]]
  [[ "$output" == *'PROXMOX_VE_API_TOKEN=${CIM_PROXMOX_API_TOKEN:-$(cat ~/.local/state/cim/sites/sg/secrets/cluster/proxmox-api-token)} mise x opentofu@'*"-chdir=~/.local/state/cim/sites/sg/tofu/network/router plan"* ]]
  run env -u ANFS_TABLE "$CIM" service show telemetry --json
  [ "$(yq -p=json -r .entry <<< "$output")" = telemetry ]
  [ "$(yq -p=json -r .definition <<< "$output")" = "$SITES/sg/services.yml" ]
  [ "$(yq -p=json -r .layer <<< "$output")" = services ]
  render services telemetry
  grep -q "Its entry: telemetry in" "$(STATE_SG)/tofu/services/telemetry/main.tf"
}

@test "a backend from site.yml: s3 gets a key per entry, placeholders filled in" {
  layered_site
  printf 'name: sg\ntofu:\n  backend:\n    type: s3\n    config: {bucket: "cim-{site}-{layer}", region: us-east-1}\n' > "$SITES/sg/site.yml"
  render services telemetry
  local b="$(STATE_SG)/tofu/services/telemetry/backend.hcl"
  grep -q 'key = "cim/sg/services/telemetry.tfstate"' "$b"
  grep -q 'bucket = "cim-sg-services"' "$b"
  grep -q 'backend "s3" {}' "$(STATE_SG)/tofu/services/telemetry/main.tf"
  printf 'name: sg\ntofu: {backend: http}\n' > "$SITES/sg/site.yml"
  render services telemetry
  grep -q 'backend "http" {}' "$(STATE_SG)/tofu/services/telemetry/main.tf"
  printf 'name: sg\ntofu: {backend: ftp}\n' > "$SITES/sg/site.yml"
  run "$CIM" service show telemetry --json
  [ "$status" -eq 1 ]
}

@test "plan needs an API token: the environment's, else cim's own (the cluster layer's), else 69 naming cim cluster apply; a local state is warned about" {
  layered_site
  # tofu's environment, as the stand-in sees it
  sed -i 's|^echo "${args\[\*\]}" >> "$STUB_LOG"$|&\necho "TOKEN ${PROXMOX_VE_API_TOKEN:-}" >> "$STUB_LOG"|' "$STUBS/tofu"
  run "$CIM" service plan telemetry
  [ "$status" -eq 69 ]
  [[ "$output" == *"no API token for the cluster: cim cluster apply makes cim's own (~/.local/state/cim/sites/sg/secrets/cluster/proxmox-api-token), or set CIM_PROXMOX_API_TOKEN"* ]]
  CIM_PROXMOX_API_TOKEN='cim@pve!t=x' run "$CIM" service plan telemetry
  [ "$status" -eq 0 ]
  grep -q '^init -input=false -backend-config=backend.hcl' "$STUB_LOG"
  grep -q '^plan -input=false -out=tfplan' "$STUB_LOG"
  grep -qx 'TOKEN cim@pve!t=x' "$STUB_LOG"
  [[ "$output" == *"the state is local"*"the only record of what exists"* ]]
  # cim's own, from the site's state; the environment's still wins; the secret never printed
  token_file 'cim@pve!cim=0f1e2d'
  : > "$STUB_LOG"
  run "$CIM" service plan telemetry
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'TOKEN cim@pve!cim=0f1e2d' "$STUB_LOG"
  ! grep -q 0f1e2d <<< "$output"
  : > "$STUB_LOG"
  CIM_PROXMOX_API_TOKEN='cim@pve!t=x' run "$CIM" service plan telemetry
  grep -qx 'TOKEN cim@pve!t=x' "$STUB_LOG"
  ! grep -q 'TOKEN cim@pve!cim' "$STUB_LOG"
  # how to run it by hand says where the token is, not what
  run "$CIM" service show telemetry
  [[ "$output" == *'PROXMOX_VE_API_TOKEN=${CIM_PROXMOX_API_TOKEN:-$(cat ~/.local/state/cim/sites/sg/secrets/cluster/proxmox-api-token)} mise x opentofu@'* ]]
  [[ "$output" != *0f1e2d* ]]
}

@test "apply of an entry: ok; an edited entry is changed; a failed apply is failed" {
  layered_site
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x'
  ok_record cluster cluster
  ok_record network router
  run "$CIM" service apply telemetry -y
  [ "$status" -eq 0 ]
  grep -q '^apply -input=false tfplan' "$STUB_LOG"
  run "$CIM" service list
  [[ "$output" == *$'telemetry\tok\t-'* ]]
  yq -i '.telemetry.otlp_http_port = 4319' "$SITES/sg/services.yml"
  run "$CIM" service list
  [[ "$output" == *$'telemetry\tchanged\tcim service plan telemetry'* ]]
  STUB_TOFU_FAIL=apply run "$CIM" service apply telemetry -y
  [ "$status" -ne 0 ]
  run "$CIM" service list
  [[ "$output" == *$'telemetry\tfailed\tcim service apply telemetry'* ]]
}

@test "the API token tofu runs with is masked in its output and the log, whole and its secret alone" {
  layered_site
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=fake-0f1e2d3c-secret'
  ok_record cluster cluster
  ok_record network router
  STUB_TOFU_FAIL=apply STUB_TOFU_QUOTE=1 run "$CIM" service apply telemetry -y
  [ "$status" -ne 0 ]
  [[ "$output" != *fake-0f1e2d3c* ]]
  [[ "$output" == *"token <PROXMOX_VE_API_TOKEN>, secret <PROXMOX_VE_API_SECRET>"* ]]
  ! grep -rq fake-0f1e2d3c "$XDG_STATE_HOME/cim" 2>/dev/null
  grep -rq "token <PROXMOX_VE_API_TOKEN>" "$XDG_STATE_HOME/cim"
}

@test "a pair is applied one member at a time, the backup before the master, then the rest" {
  layered_site
  ok_record cluster cluster
  CIM_PROXMOX_API_TOKEN='cim@pve!t=x' run "$CIM" network apply router -y
  [ "$status" -eq 0 ]
  # each member's own plan, applied as saved (never -auto-approve), the backup first; then the rest
  run grep -E "^(plan|apply)" "$STUB_LOG"
  [ "${lines[0]}" = 'plan -input=false -out=tfplan' ]
  [ "${lines[1]}" = 'plan -input=false -out=tfplan.step -target=module.entry.module.member["vyos2"]' ]
  [ "${lines[2]}" = 'apply -input=false tfplan.step' ]
  [ "${lines[3]}" = 'plan -input=false -out=tfplan.step -target=module.entry.module.member["vyos1"]' ]
  [ "${lines[4]}" = 'apply -input=false tfplan.step' ]
  [ "${lines[5]}" = 'plan -input=false -out=tfplan.step' ]
  [ "${lines[6]}" = 'apply -input=false tfplan.step' ]
  [ "${#lines[@]}" -eq 7 ]
  ! grep -q -- '-auto-approve' "$STUB_LOG"
  [ ! -e "$(STATE_SG)/tofu/network/router/tfplan.step" ]
}

@test "a member's plan holding what the confirmed plan did not: nothing of it applied, the entry failed" {
  layered_site
  ok_record cluster cluster
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x'
  # by the time vyos2 is applied, its plan would destroy something no one confirmed
  STUB_TARGET_EXTRA='delete module.entry.module.member["vyos2"].proxmox_virtual_environment_vm.old' \
    run "$CIM" network apply router -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"the plan of vyos2 holds what the confirmed plan did not, so nothing of it was applied: delete module.entry"*"(cim network plan router shows the plan now)"* ]]
  ! grep -q '^apply' "$STUB_LOG"
  [ ! -e "$(STATE_SG)/tofu/network/router/tfplan" ]
  run "$CIM" network list
  [[ "$output" == *$'router\tfailed\t'* ]]
}

@test "network.yml and services.yml: their entries, in the file's order; none, or no file, is none" {
  layered_site
  yq -i '.zebra = {"kind": "telemetry", "receiver": "bp1"} | .alpha = {"kind": "telemetry", "receiver": "bp1"}' "$SITES/sg/services.yml"
  run env -u ANFS_TABLE "$CIM" service list --json
  [ "$status" -eq 0 ]
  [ "$(yq -p=json -r '[.[].entry] | join(" ")' <<< "$output")" = "telemetry zebra alpha" ]
  [ "$(yq -p=json -r '.[0].next' <<< "$output")" = "cim service apply telemetry" ]
  printf '# none yet\n{}\n' > "$SITES/sg/services.yml"
  run "$CIM" service list
  [ "$status" -eq 0 ]
  [[ "$output" == *"services: nothing declared"* ]]
  rm "$SITES/sg/services.yml"
  run "$CIM" service list
  [ "$status" -eq 0 ]
  [[ "$output" == *"services: nothing declared"* ]]
  run "$CIM" service show telemetry
  [ "$status" -eq 64 ]
}

@test "an invalid entry: no kind, not a map, a bad name; a file that does not read" {
  layered_site
  yq -i '.nokind = {"receiver": "bp1"} | .scalar = "vyos" | .Bad = {"kind": "vyos"}' "$SITES/sg/services.yml"
  run "$CIM" service list
  [ "$status" -eq 0 ]
  [[ "$output" == *$'nokind\tinvalid\tcim validate site sg'* ]]
  [[ "$output" == *$'scalar\tinvalid\tcim validate site sg'* ]]
  [[ "$output" == *$'Bad\tinvalid\tcim validate site sg'* ]]
  [[ "$output" == *$'telemetry\tpending\tcim service apply telemetry'* ]]
  run "$CIM" service show nokind
  [ "$status" -eq 0 ]
  [[ "$output" == *"services.yml: nokind names no kind"* ]]
  CIM_PROXMOX_API_TOKEN='cim@pve!t=x' run "$CIM" service plan scalar
  [ "$status" -eq 1 ]
  [[ "$output" == *"scalar is not a map"* && "$output" == *"next: cim validate site sg"* ]]
  ! grep -q '^plan' "$STUB_LOG"
  printf 'router: {kind: vyos\n' > "$SITES/sg/network.yml"
  run "$CIM" network list
  [ "$status" -eq 1 ]
  [[ "$output" == *"network.yml does not read as YAML"* && "$output" == *"next: cim validate site sg"* ]]
}

@test "validate site: the site's files by plan's and apply's rules, before any plan; static; the group's rows and exit" {
  layered_site
  : > "$STUB_LOG"
  run --separate-stderr "$CIM" validate site sg
  [ "$status" -eq 0 ] || { echo "$output $stderr"; false; }
  [[ "$output" == *$'sg\tsite.yml\tok\t'* && "$output" == *$'sg\tcluster.yml\tok\t'* ]]
  [[ "$output" == *$'sg network router\tentry\tok\ta vyos'* && "$output" == *$'sg service telemetry\tentry\tok\t'* ]]
  # the default: every site; a site's directory too; the group's default subject
  run --separate-stderr "$CIM" validate
  [ "$status" -eq 0 ]
  [[ "$output" == *$'sg network router\tentry\tok'* ]]
  run --separate-stderr bash -c "cd '$SITES/sg' && '$CIM' validate site ."
  [ "$status" -eq 0 ]
  [[ "$output" == *$'sg\tsite.yml\tok'* ]]
  # what a list says is invalid, and what plan and apply refuse, is a fail here, with its file and line
  yq -i '.nokind = {"receiver": "bp1"} | .Bad = {"kind": "vyos"}' "$SITES/sg/services.yml"
  printf 'name: "bad name!"\nmembers: [node2]\n' > "$SITES/sg/cluster.yml"
  run --separate-stderr env -u ANFS_TABLE "$CIM" validate site sg --json
  [ "$status" -eq 1 ]
  [ "$(yq -p=json -r '.[] | select(.thing == "sg service nokind") | [.rule, .status, .field, .fix] | join(" ")' <<< "$output")" = "entry fail nokind cim kinds" ]
  [ "$(yq -p=json -r '.[] | select(.thing == "sg service nokind") | .detail' <<< "$output")" = "services.yml: nokind names no kind (cim kinds)" ]
  [ "$(yq -p=json -r '.[] | select(.thing == "sg service nokind") | .line' <<< "$output")" -gt 1 ]
  [ "$(yq -p=json -r '.[] | select(.thing == "sg service Bad") | .status' <<< "$output")" = fail ]
  [ "$(yq -p=json -r '.[] | select(.thing == "sg" and .rule == "cluster.yml") | .status' <<< "$output")" = fail ]
  [ "$(yq -p=json -r '.[] | select(.thing == "sg service telemetry") | .status' <<< "$output")" = ok ]
  # a file that does not read; no all.yml once entries need it
  printf 'router: {kind: vyos\n' > "$SITES/sg/network.yml"
  rm "$SITES/sg/inventory/group_vars/all.yml"
  run --separate-stderr env -u ANFS_TABLE "$CIM" validate site sg --json
  [ "$status" -eq 1 ]
  [ "$(yq -p=json -r '.[] | select(.rule == "network.yml") | [.status, .detail] | join(" ")' <<< "$output")" = "fail network.yml does not read as YAML" ]
  [ "$(yq -p=json -r '.[] | select(.rule == "inventory") | .status' <<< "$output")" = fail ]
  # an unknown site, and a directory that is none
  run --separate-stderr "$CIM" validate site nosuch "$BATS_TEST_TMPDIR"
  [ "$status" -eq 1 ]
  [[ "$output" == *$'nosuch\tsite\tfail\tno site nosuch'* && "$output" == *$'\tsite\tfail\tno site.yml there'* ]]
  # static: no ssh, no tofu, no ansible, nothing recorded
  ! grep -q . "$STUB_LOG"
  [ ! -d "$(STATE_SG)/entries" ]
  run "$CIM" help validate site
  [[ "$output" == *"before any plan"* && "$output" == *"Examples:"* ]]
}

@test "each entry is fingerprinted on its own: editing one changes only it; the site's facts are every entry's" {
  layered_site
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x'
  yq -i '.other = {"kind": "telemetry", "receiver": "bp1"}' "$SITES/sg/services.yml"
  ok_record cluster cluster
  ok_record network router
  run "$CIM" service apply -y
  [ "$status" -eq 0 ]
  run "$CIM" service list
  [[ "$output" == *$'telemetry\tok\t-'* && "$output" == *$'other\tok\t-'* ]]
  # a comment, the order of the entries, another entry: none of them is telemetry's
  yq -i '.other.syslog_port = 1514 | . = (to_entries | reverse | from_entries)' "$SITES/sg/services.yml"
  echo '# a comment' >> "$SITES/sg/services.yml"
  run "$CIM" service list
  [[ "$output" == *$'other\tchanged\tcim service plan other'* ]]
  [[ "$output" == *$'telemetry\tok\t-'* ]]
  echo 'lan_mtu: 9000' >> "$SITES/sg/inventory/group_vars/all.yml"
  run "$CIM" service list
  [[ "$output" == *$'telemetry\tchanged\tcim service plan telemetry'* ]]
}

@test "an apply keeps what the entry put on the LAN, for discovery; a destroy takes it out" {
  layered_site
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x'
  ok_record cluster cluster
  local pub="$(STATE_SG)/tofu/network/router/lan_hosts.yml"
  run "$CIM" network apply router -y
  [ "$status" -eq 0 ]
  [ "$(yq -r '.hosts.vyos1.address' "$pub")" = 172.31.1.41 ]
  [ "$(yq -r '.hosts.vyos2.mac' "$pub")" = 02:AA:BB:CC:DD:02 ]
  ok_record network router
  run "$CIM" service apply telemetry -y
  [ "$(yq -o=json -I=0 '.hosts' "$(STATE_SG)/tofu/services/telemetry/lan_hosts.yml")" = '{}' ]
  lib 'cim_site sg; cim_lan_hosts'
  [ "$status" -eq 0 ]
  [[ "$output" == *"vyos1 172.31.1.41 02:AA:BB:CC:DD:01 network/router"* ]]
  # what it publishes: site show --json's outputs, and the entry's show
  run env -u ANFS_TABLE "$CIM" site show --json
  [ "$(yq -p=json -r '.outputs.network.router.lan_hosts.vyos1.address' <<< "$output")" = 172.31.1.41 ]
  [ "$(yq -p=json -r '.outputs.services.telemetry.otlp_http' <<< "$output")" = "http://172.31.1.11:4318" ]
  run "$CIM" site show
  [[ "$output" == *"Outputs:"*"  Network:"*"    router:"*"address: 172.31.1.41"* ]]
  # a destroy, confirmed by typing the entry's name, on a terminal
  command -v script >/dev/null || skip "no script(1) for a terminal"
  run script -qec "'$CIM' network destroy router" /dev/null <<< "router"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q '^plan -destroy -input=false -out=tfplan' "$STUB_LOG"
  grep -q '^apply -input=false tfplan' "$STUB_LOG"
  [ ! -f "$pub" ]
  [ ! -e "$(STATE_SG)/entries/network/router.state" ]
  run "$CIM" network list
  [[ "$output" == *$'router\tpending\tcim network apply router'* ]]
}

@test "destroy without a terminal is refused (77), and what it put on the LAN stays" {
  layered_site
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x'
  ok_record cluster cluster
  run "$CIM" network apply router -y
  [ "$status" -eq 0 ]
  run "$CIM" network destroy router </dev/null
  [ "$status" -eq 77 ]
  [ "$(yq -r '.hosts | keys | join(" ")' "$(STATE_SG)/tofu/network/router/lan_hosts.yml")" = "vyos1 vyos2" ]
  [ ! -e "$(STATE_SG)/tofu/network/router/tfplan" ]
}

@test "test of an entry: its kind's checks; a kind with none answers by its last apply" {
  layered_site
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x'
  run "$CIM" service test telemetry
  [ "$status" -eq 1 ]
  [[ "$output" == *"service telemetry  pending    no checks of its own (a telemetry): never applied"* ]]
  ok_record cluster cluster
  ok_record network router
  run "$CIM" service apply telemetry -y
  run "$CIM" service test
  [ "$status" -eq 0 ]
  ! grep -q '^apply.*verify\|^plan' <(sed -n '/verify/p' "$STUB_LOG")
}

# --- Status ----------------------------------------------------------------------------------

@test "status: the site's own steps first: the key, then the discovery; then the lowest layer's, then the devices'" {
  sg_site
  run "$CIM" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"site sg · RJ - SG · not discovered yet · no key · agent not running"* ]]
  [[ "$output" == *"next: cim site key --generate (the site has no key)"* ]]
  run "$CIM" site key --generate
  run "$CIM" status
  [[ "$output" == *"key authorized · agent 8h 00m left"* || "$output" == *"key authorized · agent 7h 59m left"* ]]
  [[ "$output" == *"next: cim device discover"* ]]
  discover
  run "$CIM" status
  [[ "$output" == *$'devices\tpending\t0 enrolled · 1 unmanaged · 5 on their way · 1 unknown\tcim device define node3 -i'* ]]
  [[ "$output" == *$'hosts\tnone\tno hosts yet'* ]]
  [[ "$output" == *"next: cim device define node3 -i (its install disk (installed already?"* ]]
  enrolled kvm1
  STUB_SSH_OK=172.31.1.21 run "$CIM" status
  [[ "$output" == *$'hosts\tenrolled\t1 hosts: 1 enrolled (kvm1)\tcim host apply kvm1'* ]]
  [[ "$output" == *"next: cim host apply kvm1"* ]]
  # an old discovery comes before the layers
  touch -d '2 hours ago' "$XDG_STATE_HOME/cim/sites/sg/discovered.yml"
  STUB_SSH_OK=172.31.1.21 run "$CIM" status
  [[ "$output" == *"next: cim device discover (the discovery is 2 h old)"* ]]
}

@test "status: each layer's STATUS from its entries; one above a layer that is not ok is blocked" {
  layered_site
  discover
  stub_venv
  enrolled kvm1 node2
  export STUB_SSH_OK="172.31.1.21 172.31.1.41"
  run "$CIM" status
  [ "$status" -eq 0 ]
  [[ "$output" == *$'hosts\tenrolled\t2 hosts: 2 enrolled (kvm1, node2)\tcim host apply kvm1'* ]]
  [[ "$output" == *$'cluster\tblocked\t1 members (node2) · qdevice bp1\t-'* ]]
  [[ "$output" == *$'network\tblocked\trouter\t-'* ]]
  [[ "$output" == *$'services\tblocked\ttelemetry\t-'* ]]
  ok_record hosts kvm1
  ok_record hosts node2
  run "$CIM" status
  # node2 is not at its target (the probe and the discovery): failed
  [[ "$output" == *$'hosts\tfailed\t2 hosts: 1 ok · 1 failed (node2)\tcim host apply node2'* ]]
  [[ "$output" == *"next: cim host apply node2 (it is at 172.31.1.41, not 172.31.1.102)"* ]]
  yq -i '.all.hosts.node2.target_ip = "172.31.1.41"' "$SITES/sg/inventory/hosts.yml"
  ok_record hosts node2
  run "$CIM" status
  [[ "$output" == *$'hosts\tok\t2 hosts: 2 ok\t-'* ]]
  [[ "$output" == *$'cluster\tpending\t1 members (node2) · qdevice bp1\tcim cluster apply'* ]]
  [[ "$output" == *$'network\tblocked'* ]]
  [[ "$output" == *"next: cim cluster apply"* ]]
  ok_record cluster cluster
  run "$CIM" status
  [[ "$output" == *$'network\tpending\trouter\tcim network apply router'* && "$output" == *$'services\tblocked'* ]]
  ok_record network router
  run "$CIM" status
  [[ "$output" == *$'services\tpending\ttelemetry\tcim service apply telemetry'* ]]
  yq -i '.bad = {"kind": "nope"}' "$SITES/sg/network.yml"
  run "$CIM" status
  [[ "$output" == *$'network\tinvalid\trouter · bad\tcim validate site sg'* ]]
}

@test "status --json: one object, the site's own state, each layer with its counts, entries and next" {
  layered_site
  discover
  stub_venv
  enrolled kvm1 node2
  export STUB_SSH_OK="172.31.1.21 172.31.1.41"
  run --separate-stderr env -u ANFS_TABLE "$CIM" status --json </dev/null
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -c .)" -eq 1 ]
  [ "$(echo "$output" | yq -p json -o json -I0 '[.site, .name, .discovered, .key_source, .key_authorized, .agent]')" = '["sg","RJ - SG",true,"file",true,"running"]' ]
  [ "$(echo "$output" | yq -p json -o json -I0 '[.layers[].layer]')" = '["devices","hosts","cluster","network","services"]' ]
  [ "$(echo "$output" | yq -p json -o json -I0 '[.layers[].status]')" = '["pending","enrolled","blocked","blocked","blocked"]' ]
  [ "$(echo "$output" | yq -p json '.layers[1].counts.enrolled | tag')" = '!!int' ]
  [ "$(echo "$output" | yq -p json '.layers[1].counts.enrolled')" -eq 2 ]
  [ "$(echo "$output" | yq -p json -o json -I0 '.layers[0].counts')" = '{"enrolled":2,"unmanaged":1,"pending":3,"unknown":1}' ]
  [ "$(echo "$output" | yq -p json -o json -I0 '.layers[1].entries[0]')" = '{"entry":"kvm1","status":"enrolled","next":"cim host apply kvm1"}' ]
  [ "$(echo "$output" | yq -p json '.layers[3].entries[0].entry')" = router ]
  [ "$(echo "$output" | yq -p json '.layers[3].entries[0].next')" = "cim network apply router" ]
  [ "$(echo "$output" | yq -p json .next)" = "cim host apply kvm1" ]
  [ "$(echo "$output" | yq -p json 'has("next_command")')" = false ]
  [ "$(echo "$output" | yq -p json '[.layers[] | has("next_command")] | any')" = false ]
  [ "$(echo "$output" | yq -p json '.agent_left | tag')" = '!!int' ]
  # a site with nothing: still one object, exit 0
  rm -rf "$SITES/sg"
  site sg "RJ - SG"
  : > "$SITES/sg/inventory/hosts.yml"
  run --separate-stderr env -u ANFS_TABLE "$CIM" status --json --site sg </dev/null
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json -o json -I0 '[.site, .layers[1].status]')" = '["sg","none"]' ]
}

@test "status --json: next is the command in full, a placeholder and all; the reason beside it" {
  sg_site
  run "$CIM" site key --generate
  discover
  run env -u ANFS_TABLE "$CIM" status --json
  [ "$(echo "$output" | yq -p json .next)" = "cim device define node3 -i" ]
  [ "$(echo "$output" | yq -p json .reason)" = "its install disk (installed already? its target_ip is where it is, then cim device adopt node3)" ]
  [ "$(echo "$output" | yq -p json '.layers[0].next')" = "cim device define node3 -i" ]
  # node1 alone, with no MAC: its next has a placeholder, the command all the same
  yq -i 'del(.all.hosts.gw1) | del(.all.hosts.kvm1) | del(.all.hosts.nas1) | del(.all.hosts.node2) | del(.all.hosts.node3)' "$SITES/sg/inventory/hosts.yml"
  yq -i 'del(.all.children)' "$XDG_STATE_HOME/cim/sites/sg/discovered.yml"
  run env -u ANFS_TABLE "$CIM" status --json
  [ "$(echo "$output" | yq -p json .next)" = "cim device define <MAC> node1" ]
  run "$CIM" status
  [[ "$output" == *$'devices\tpending\t'*$'\tcim device define <MAC> node1'* ]]
  [[ "$output" == *"next: cim device define <MAC> node1 (its MAC is not in hosts.yml yet)"* ]]
}

# --- The toolchain, and the Ansible ----------------------------------------------------------

@test "setup -n: the tools, the venv and collections to make, the providers' cache; nothing made, no key" {
  site sg
  cd "$SITES/sg"
  run "$CIM" setup -n
  [[ "$output" == *$'venv\twould be made'* && "$output" == *$'collections\twould be installed'* ]]
  [[ "$output" == *$'tofu\tok\tOpenTofu v1.13.9 (stand-in)'* && "$output" == *$'plugins\twould be made'* ]]
  [[ "$output" != *$'\nkey\t'* ]]
  [ ! -e "$XDG_DATA_HOME/cim/venv" ]
  [ ! -e "$XDG_DATA_HOME/cim/plugins" ]
  [ ! -e "$XDG_DATA_HOME/cim/sites/sg" ]
}

# The venv the Ansible checks run with: CIM_TEST_VENV (and CIM_TEST_COLLECTIONS), else the one
# cim setup made in the operator's HOME, read-only. Into REPLY and TEST_COLLECTIONS.
test_venv() {
  local home
  home="$(getent passwd "$(id -un)" | cut -d: -f6)"
  REPLY="${CIM_TEST_VENV:-$home/.local/share/cim/venv}"
  TEST_COLLECTIONS="${CIM_TEST_COLLECTIONS:-$(dirname "$REPLY")/collections}"
}

# Every task file, imported statically so Ansible parses it (a playbook's --syntax-check does not
# load what a role includes at run time). With the operator's real venv, when there is one.
@test "every playbook and role task file parses as Ansible" {
  local venv cols ans
  test_venv
  venv="$REPLY" cols="$TEST_COLLECTIONS"
  [[ -x "$venv/bin/ansible-playbook" ]] || skip "no cim venv at $venv (cim setup, or CIM_TEST_VENV)"
  ans="$CIM_LIB/ansible"
  for f in "$ans"/roles/*/tasks/*.yml; do
    printf -- '- hosts: localhost\n  gather_facts: false\n  tasks:\n    - ansible.builtin.import_tasks: %s\n' "$f" > "$HOME/p.yml"
    ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" PYTHONDONTWRITEBYTECODE=1 \
      run "$venv/bin/ansible-playbook" --syntax-check -i localhost, "$HOME/p.yml"
    [ "$status" -eq 0 ] || { echo "$f: $output"; false; }
  done
  for f in "$ans"/playbooks/*.yml "$CIM_LIB"/kinds/*/playbook.yml; do
    ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" PYTHONDONTWRITEBYTECODE=1 \
      run "$venv/bin/ansible-playbook" --syntax-check -i localhost, -e cluster_file=/dev/null "$f"
    [ "$status" -eq 0 ] || { echo "$f: $output"; false; }
  done
}

# Ansible itself refuses a host missing role or os: the skeleton's zz-groups.yml is strict, and
# cim's ansible.cfg makes a source that will not parse an error (by default only a warning)
@test "the site skeleton's groups are strict: Ansible will not load a host without os" {
  local venv
  test_venv
  venv="$REPLY"
  [[ -x "$venv/bin/ansible-inventory" ]] || skip "no cim venv at $venv (cim setup, or CIM_TEST_VENV)"
  mkdir -p "$HOME/inv"
  cp "$CIM_LIB/skel/site/inventory/zz-groups.yml" "$HOME/inv/"
  printf 'all:\n  hosts:\n    gw1: {role: unmanaged, os: unmanaged}\n    node2: {role: node, os: debian}\n' > "$HOME/inv/hosts.yml"
  export ANSIBLE_CONFIG="$CIM_LIB/ansible/ansible.cfg" PYTHONDONTWRITEBYTECODE=1
  run "$venv/bin/ansible-inventory" -i "$HOME/inv" --graph
  [ "$status" -eq 0 ]
  [[ "$output" == *"@unmanaged"* && "$output" == *"@debian"* && "$output" == *"@storage_network"* ]]
  printf 'all:\n  hosts:\n    gw1: {role: unmanaged}\n' > "$HOME/inv/hosts.yml"
  run "$venv/bin/ansible-inventory" -i "$HOME/inv" --graph
  [ "$status" -ne 0 ]
  [[ "$output" == *"'os' is undefined"* ]]
}

@test "the names on the hosts are cim's: the media, its mount, the export, the sudoers and sysctl files" {
  local a="$CIM_LIB/ansible"
  grep -q '^media_image: /srv/cim/media/ventoy.img$' "$a/roles/media/defaults/main.yml"
  grep -q '^media_mount: /run/cim-media$' "$a/roles/media/defaults/main.yml"
  grep -q "lookup('ansible.builtin.env', 'CIM_STATE')" "$a/roles/media/defaults/main.yml"
  grep -q '/etc/sudoers.d/90-cim-{{ automation_user }}' "$a/roles/media/templates/preseed.cfg.j2"
  grep -q 'dest: /etc/sudoers.d/90-cim-{{ automation_user }}' "$a/roles/bootstrap/tasks/debian.yml"
  grep -q 'sysctl_file: /etc/sysctl.d/90-cim.conf' "$a/roles/backplane/tasks/main.yml"
  grep -q 'dest: /etc/exports.d/cim-media.exports' "$a/roles/media/tasks/server.yml"
  grep -q 'ansible_remote_tmp: /tmp/.ansible-cim' "$a/playbooks/group_vars/pikvm.yml"
  # nothing renames or removes another tool's files on a host
  ! grep -rq 'state: absent' "$a/roles/bootstrap/tasks/debian.yml" "$a/roles/backplane/tasks/main.yml"
  ! grep -rqi 'old name' "$a"
}

@test "the cluster's play: its prerequisites as asserts, the members looked at, create and join guarded, then the site's checks" {
  local p="$CIM_LIB/ansible/playbooks/cluster.yml" r="$CIM_LIB/ansible/roles/cluster/tasks"
  [ "$(yq '.[0].hosts' "$p")" = localhost ]
  [ "$(yq '[.[0].tasks[] | keys | .[] | select(. == "ansible.builtin.assert")] | length' "$p")" -eq 5 ]
  [ "$(yq '.[0].tasks[-1]["ansible.builtin.include_role"].tasks_from' "$p")" = declare ]
  [ "$(yq '.[-1]["ansible.builtin.import_playbook"]' "$p")" = verify.yml ]
  [ "$(yq '.[1].hosts' "$p")" = cim_cluster ]
  [ "$(yq '.[1].tasks[0]["ansible.builtin.include_role"].tasks_from' "$p")" = detect ]
  [ "$(yq '.[2].tasks[0]["ansible.builtin.include_role"].tasks_from' "$p")" = compare ]
  # create and join: never in a check run, create only when no member is in a cluster, join one at a time
  [ "$(yq '.[3].tasks[0].when | contains(["not ansible_check_mode", "cluster_plan.create"])' "$p")" = true ]
  [ "$(yq '.[4].serial' "$p")" = 1 ]
  [ "$(yq '.[4].tasks[0].when | contains(["not ansible_check_mode"])' "$p")" = true ]
  # never over an existing cluster: pvecm create and add only where there is no corosync configuration
  [ "$(yq '.[] | select(.name == "Create the cluster {{ cluster_declared.name }}") | .["ansible.builtin.command"].creates' "$r/create.yml")" = /etc/corosync/corosync.conf ]
  [ "$(yq '.[] | select(.["ansible.builtin.command"].argv // "" | test("pvecm.*add")) | .["ansible.builtin.command"].creates' "$r/join.yml")" = /etc/corosync/corosync.conf ]
  # root's authorized_keys on Proxmox is a link into /etc/pve: followed, never replaced
  [ "$(yq '.[] | select(has("ansible.posix.authorized_key")) | .["ansible.posix.authorized_key"].follow' "$r/join.yml")" = true ]
  # a difference is refused for real, reported in a check run
  [ "$(yq '.[] | select(.name == "Refuse a cluster that differs from cluster.yml") | .when' "$r/compare.yml")" = "not ansible_check_mode" ]
  # verify.yml: the members' checks, skipped by a check run
  [ "$(yq '.[-1].hosts' "$CIM_LIB/ansible/playbooks/verify.yml")" = cim_cluster ]
  [ "$(yq '.[-1].tasks[0].when' "$CIM_LIB/ansible/playbooks/verify.yml")" = "not ansible_check_mode" ]
}

# The cluster role's filters, run by python3 alone (no Ansible): <python statements>, with c the
# module and the fixtures read: CONF (corosync.conf), STATUS (pvecm status), LINKS (corosync-cfgtool -s),
# D (rws-lab as declared: pve1-3, links [storage, compute])
corosync_py() {
  run python3 -B -c "
import sys, json
sys.path.insert(0, '$CIM_LIB/ansible/roles/cluster/filter_plugins')
import corosync as c
F = '$BATS_TEST_DIRNAME/fixtures/'
CONF = open(F + 'corosync-rws-lab.conf').read()
STATUS = open(F + 'quorum-status-rws-lab.txt').read()
LINKS = open(F + 'corosync-cfgtool-rws-lab.txt').read()
D = {'name': 'rws-lab', 'members': ['pve1', 'pve2', 'pve3'], 'links': ['storage', 'compute'],
     'addrs': {'pve%d' % i: ['10.41.0.1%d' % i, '10.40.0.1%d' % i] for i in (1, 2, 3)}}
P = c.corosync_conf(CONF)
$1"
}

@test "the cluster role's filters read corosync.conf, pvecm status and corosync-cfgtool -s" {
  corosync_py 'print(json.dumps(P))'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq -p json -o json -I0 '.' <<< "$output")" = '{"name":"rws-lab","version":3,"nodes":[{"name":"pve1","nodeid":1,"addrs":["10.41.0.11","10.40.0.11"]},{"name":"pve2","nodeid":2,"addrs":["10.41.0.12","10.40.0.12"]},{"name":"pve3","nodeid":3,"addrs":["10.41.0.13","10.40.0.13"]}]}' ]
  corosync_py 'print(json.dumps(c.pvecm_status(STATUS)), json.dumps(c.corosync_conf("")))'
  [ "$output" = '{"name": "rws-lab", "quorate": true, "nodes": 3, "expected": 3} {}' ]
  corosync_py 'print(json.dumps(c.corosync_links(LINKS), sort_keys=True))'
  [ "$output" = '{"links": {"0": {"addr": "10.41.0.11", "nodes": {"2": "connected", "3": "connected"}}, "1": {"addr": "10.40.0.11", "nodes": {"2": "connected", "3": "connected"}}}, "nodeid": 1}' ]
}

@test "the cluster role's compare: rws-lab as declared matches; none is create; a new member joins; a difference is said" {
  corosync_py 'r = c.cluster_compare({m: P for m in D["members"]}, D); print(r["state"], r["create"], r["join"], r["differences"])'
  [ "$output" = "matches False [] []" ]
  # no member in a cluster: create on the first, the rest join
  corosync_py 'r = c.cluster_compare({}, D); print(r["state"], r["create"], r["via"], r["join"])'
  [ "$output" = "none True pve1 ['pve2', 'pve3']" ]
  # a fourth member, in no cluster yet: it joins, through the first in it
  corosync_py 'd = dict(D, members=D["members"] + ["pve4"], addrs=dict(D["addrs"], pve4=["10.41.0.14", "10.40.0.14"]))
r = c.cluster_compare({"pve2": P}, d); print(r["state"], r["join"], r["via"])'
  [ "$output" = "join ['pve4'] pve1" ]
  # another name, the links the other way round, a member not declared: each said
  corosync_py 'd = dict(D, name="lab", members=["pve1", "pve2"], links=["compute", "storage"],
                addrs={m: list(reversed(a)) for m, a in D["addrs"].items()})
r = c.cluster_compare({m: P for m in d["members"]}, d); print(r["state"]); print("\n".join(r["differences"]))'
  [ "${lines[0]}" = differs ]
  [ "${lines[1]}" = "the cluster that runs is named rws-lab, cluster.yml says lab (cim never re-creates or renames a cluster)" ]
  [[ "$output" == *"pve3 is in the cluster, and not in cluster.yml's members (cim never takes one out by itself)"* ]]
  [[ "$output" == *"pve1's link0 (compute) is 10.41.0.11, cluster.yml says 10.40.0.11"* ]]
  # members in two clusters
  corosync_py 'q = dict(P, name="other"); r = c.cluster_compare({"pve1": P, "pve2": q}, D); print(r["state"], r["differences"][0])'
  [ "$output" = "differs the members are in different clusters: pve1 in rws-lab, pve2 in other" ]
}

@test "the cluster role's verify: quorate, its members, each link up to every other member at its address" {
  corosync_py 'print(c.cluster_verify("pve1", D, STATUS, LINKS, P))'
  [ "$output" = "[]" ]
  corosync_py 'print("\n".join(c.cluster_verify("pve1", D, STATUS.replace("Quorate:          Yes", "Quorate:          No").replace("Nodes:            3", "Nodes:            2"),
                                       LINKS.replace("3:	connected", "3:	disconnected", 1), P)))'
  [ "${lines[0]}" = "pve1: the cluster is not quorate" ]
  [ "${lines[1]}" = "pve1 sees 2 member(s) in it, cluster.yml declares 3" ]
  [ "${lines[2]}" = "pve1: link0 (storage) to nodeid 3 is disconnected" ]
  corosync_py 'print("\n".join(c.cluster_verify("pve1", dict(D, links=["storage", "compute", "compute"]), STATUS, LINKS.split("LINK ID 1")[0], P)))'
  [ "${lines[0]}" = "pve1: link1 (compute) is not up (corosync-cfgtool -s)" ]
  corosync_py 'print(c.cluster_verify("pve1", D, "", "", {}))'
  [ "$output" = "['pve1 is in no cluster (pvecm status)']" ]
}

# cim's API token, as the cluster layer keeps it: [<user@realm!name=secret>] (default the curl
# stand-in's)
token_file() {
  local d
  d="$(STATE_SG)/secrets/cluster"
  mkdir -p "$d" && chmod 700 "$(dirname "$d")" "$d"
  printf '%s\n' "${1:-cim@pve!cim=s3cret}" > "$d/proxmox-api-token"
  chmod 600 "$d/proxmox-api-token"
}

# cluster.yml's rws-lab on SG: name, members node2 and node3, links [storage, compute]; both hosts
# ok; cim's API token kept
rws_site() {
  layered_site
  discover
  stub_venv
  enrolled node2 node3
  ok_record hosts node2
  ok_record hosts node3
  printf 'name: rws-lab\nmembers: [node2, node3]\nlinks: [storage, compute]\n' > "$SITES/sg/cluster.yml"
  token_file
}

# What the cluster's check run leaves: <json>
observed() {
  printf '%s\n' "$1" > "$BATS_TEST_TMPDIR/observed.json"
  export STUB_OBSERVED="$BATS_TEST_TMPDIR/observed.json"
}

@test "cluster plan from what runs: rws-lab as declared is no change, and apply adopts it; a difference is a ~ line apply refuses" {
  rws_site
  observed '{"state": "matches", "name": "rws-lab", "create": false, "join": [], "via": "node2", "differences": []}'
  run "$CIM" cluster plan
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"No changes."* && "$output" == *"Plan: 0 to create, 0 to change, 0 to destroy."* ]]
  [[ "$output" == *"rws-lab runs as cluster.yml declares it: cim cluster apply adopts it (records it, changes nothing)"* ]]
  grep -qx "ARG cluster_file=$SITES/sg/cluster.yml" "$HOME/ansible-run"
  grep -qx 'ARG --check' "$HOME/ansible-run"
  # apply: the play, recorded; then the plan is quiet
  run "$CIM" cluster apply -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q '^members [0-9]* node2 node3$' "$(STATE_SG)/entries/cluster/cluster.state"
  run "$CIM" cluster plan
  [[ "$output" == *"No changes."* && "$output" != *"adopts it"* ]]
  # differs: a line per difference, a note that apply refuses it
  observed '{"state": "differs", "name": "rws-lab", "create": false, "join": [], "via": "node2",
             "differences": ["the cluster that runs is named lab, cluster.yml says rws-lab (cim never re-creates or renames a cluster)", "node3'"'"'s link0 (storage) is 172.31.2.99, cluster.yml says 172.31.2.103"]}'
  run "$CIM" cluster plan
  [ "$status" -eq 0 ]
  plan_lines
  [ "${#PL[@]}" -eq 2 ]
  [[ "${PL[0]}" == "~ cluster"*"differs: the cluster that runs is named lab, cluster.yml says rws-lab"* ]]
  [[ "${PL[1]}" == "~ cluster"*"differs: node3's link0 (storage) is 172.31.2.99"* ]]
  [[ "$output" == *"0 to create, 2 to change, 0 to destroy"* && "$output" == *"apply refuses it, and cim never re-creates"* ]]
  # none: create on the first, then the joins; join: a line per member
  observed '{"state": "none", "name": "rws-lab", "create": true, "join": ["node3"], "via": "node2", "differences": []}'
  run "$CIM" cluster plan
  plan_lines
  [[ "${PL[0]}" == "+ cluster"*"create rws-lab on node2, then join node3" ]]
  observed '{"state": "join", "name": "rws-lab", "create": false, "join": ["node3"], "via": "node2", "differences": []}'
  run "$CIM" cluster plan
  plan_lines
  [[ "${PL[0]}" == "~ cluster"*"join node3 to rws-lab (through node2)" ]]
  # an old one is never read: a run that leaves none is the record's plan
  unset STUB_OBSERVED
  run "$CIM" cluster plan
  [[ "$output" == *"No changes."* ]]
  [ ! -e "$HOME/.cache/cim/sites/sg/cluster/observed.json" ]
}

@test "cluster.yml is checked first: its name, and its links the site's networks, each once" {
  rws_site
  rm -f "$HOME/ansible-run"
  printf 'members: [node2]\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster plan
  [ "$status" -eq 1 ]
  [[ "$output" == *"name: (none) is not a cluster's name"* ]]
  printf 'name: rws-lab-is-much-too-long\nmembers: [node2]\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster apply -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"is not a cluster's name"* ]]
  printf 'name: rws-lab\nmembers: [node2]\nlinks: [ring]\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster plan
  [[ "$output" == *"links: ring is not one of the site's networks: compute (lan_cidr), storage (storage_cidr)"* ]]
  printf 'name: rws-lab\nmembers: [node2]\nlinks: [compute, compute]\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster plan
  [[ "$output" == *"links: compute twice"* ]]
  printf 'name: rws-lab\nmembers: [node2]\nlinks: compute\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster plan
  [[ "$output" == *"links: a list of the site's networks"* ]]
  yq -i 'del(.storage_cidr)' "$SITES/sg/inventory/group_vars/all.yml"
  printf 'name: rws-lab\nmembers: [node2]\nlinks: [storage, compute]\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster test
  [ "$status" -eq 1 ]
  [[ "$output" == *"links: storage, and the site has no storage network"* ]]
  [ ! -e "$HOME/ansible-run" ]
  # no members yet: nothing to check
  printf 'members: []\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster show
  [ "$status" -eq 0 ]
}

@test "cluster test: with members, through the key with cluster.yml; with none, here and keyless" {
  rws_site
  run "$CIM" cluster test
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q 'playbooks/verify.yml' "$HOME/ansible-run"
  grep -qx "ARG cluster_file=$SITES/sg/cluster.yml" "$HOME/ansible-run"
  grep -q '^KEY 256 SHA256:' "$HOME/ansible-run"
  run "$CIM" cluster show
  [[ "$output" == *"Cluster name:"*"rws-lab"* && "$output" == *"storage"*"compute"* ]]
  printf 'members: []\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster test
  [ "$status" -eq 0 ]
  ! grep -q 'cluster_file=' "$HOME/ansible-run"
  ! grep -q '^KEY 256 SHA256:' "$HOME/ansible-run"
}

@test "the cluster's play runs: its asserts pass for members at their targets, and say which is not" {
  local venv cols ans
  test_venv
  venv="$REPLY" cols="$TEST_COLLECTIONS"
  [[ -x "$venv/bin/ansible-playbook" ]] || skip "no cim venv at $venv (cim setup, or CIM_TEST_VENV)"
  ans="$CIM_LIB/ansible"
  sg_site
  discover
  yq -i '.all.hosts.node2.target_ip = "172.31.1.41" | .all.hosts.nas1.target_ip = "172.31.1.161" | .all.hosts.node3.target_ip = "172.31.1.14" | .all.hosts.node1.target_ip = "172.31.1.47" | .all.hosts.node1.mac_address = "6A:00:11:22:33:44"' "$SITES/sg/inventory/hosts.yml"
  discover
  printf 'name: sg\nmembers: [node2, node3]\nqdevice: kvm1\nstorage: {nas: nas1}\n' > "$SITES/sg/cluster.yml"
  export ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" PYTHONDONTWRITEBYTECODE=1
  local -a argv=("$venv/bin/ansible-playbook" -i "$SITES/sg/inventory" -i "$XDG_STATE_HOME/cim/sites/sg/discovered.yml"
    "$ans/playbooks/cluster.yml" -e "cluster_file=$SITES/sg/cluster.yml")
  # the members here, as this machine (no ssh, no sudo), in a check run: none is in a cluster, so
  # the compare says create, and leaves it for the plan; the members' checks are skipped
  export CIM_STATE="$XDG_STATE_HOME/cim/sites/sg"
  run "${argv[@]}" --check --diff -e ansible_connection=local -e ansible_become=false -e "ansible_python_interpreter=$(command -v python3)"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"every declared host is at its target address"* ]]
  [[ "$output" == *"no member is in a cluster: sg is to be created on node2, then node3 join it"* ]]
  [ "$(yq -p json -o json -I0 '[.state, .create, .via, .join]' "$CIM_STATE/cluster/observed.json")" = '["none",true,"node2",["node3"]]' ]
  # the links, and each member's address on them (storage: its .N on storage_cidr)
  printf 'name: sg\nmembers: [node2, node3]\nlinks: [storage, compute]\n' > "$SITES/sg/cluster.yml"
  run "${argv[@]}" --check -e ansible_connection=local -e ansible_become=false -e "ansible_python_interpreter=$(command -v python3)" -v
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"172.31.2.41"*"172.31.1.41"* ]]
  printf 'name: sg\nmembers: [node2]\nlinks: [ring]\n' > "$SITES/sg/cluster.yml"
  run "${argv[@]}" --check
  [ "$status" -ne 0 ]
  [[ "$output" == *"each one of the site's networks once"* ]]
  printf 'members: [node2]\n' > "$SITES/sg/cluster.yml"
  run "${argv[@]}" --check
  [ "$status" -ne 0 ]
  [[ "$output" == *"is not a cluster's name"* ]]
  printf 'name: sg\nmembers: [node2, nas1]\n' > "$SITES/sg/cluster.yml"
  run "${argv[@]}"
  [ "$status" -ne 0 ]
  [[ "$output" == *"nas1 is not a node in hosts.yml"* ]]
  printf 'name: sg\nmembers: [node2]\nqdevice: node2\n' > "$SITES/sg/cluster.yml"
  run "${argv[@]}"
  [ "$status" -ne 0 ]
  [[ "$output" == *"qdevice node2 is not a host in hosts.yml, or is a member"* ]]
  yq -i '.all.hosts.node2.target_ip = "172.31.1.102"' "$SITES/sg/inventory/hosts.yml"
  printf 'name: sg\nmembers: [node2]\n' > "$SITES/sg/cluster.yml"
  run "${argv[@]}"
  [ "$status" -ne 0 ]
  [[ "$output" == *"node2 is at 172.31.1.41"* ]]
}

# --- Last: the guard ---------------------------------------------------------------------------

# --- Storage: the guests' replication and HA, the NAS ----------------------------------------

# The cluster role's guests filter, run by python3 alone: <python statements>, with g the module;
# R the guests (pvesh's /cluster/resources), J the jobs, H the HA resources, D the cluster declared
guests_py() {
  run python3 -B -c "
import sys, json
sys.path.insert(0, '$CIM_LIB/ansible/roles/cluster/filter_plugins')
import guests as g
R = [{'vmid': 100, 'name': 'vyos1', 'node': 'pve1', 'type': 'qemu', 'tags': 'cim;router'},
     {'vmid': 101, 'name': 'tenant', 'node': 'pve2', 'type': 'qemu', 'tags': 'ctm'},
     {'vmid': 102, 'name': 'mine', 'node': 'pve3', 'type': 'qemu', 'tags': ''},
     {'vmid': 103, 'name': 'scratch', 'node': 'pve1', 'type': 'qemu', 'tags': 'cim;cim-local'},
     {'vmid': 9000, 'name': 'tpl', 'node': 'pve1', 'type': 'qemu', 'tags': 'cim', 'template': 1}]
J = [{'id': '100-0', 'guest': 100, 'target': 'pve2', 'schedule': '*/15', 'comment': 'cim'},
     {'id': '102-0', 'guest': 102, 'target': 'pve1', 'schedule': '*/15', 'comment': 'cim'},
     {'id': '101-0', 'guest': 101, 'target': 'pve3', 'schedule': '*/30', 'comment': 'by hand'}]
H = [{'sid': 'vm:102', 'comment': 'cim'}, {'sid': 'vm:100'}]
D = {'members': ['pve1', 'pve2', 'pve3'], 'replication': {'schedule': '*/5'}, 'ha': True}
$1"
}

@test "the guests filter: those cim and ctm make, to every other member; HA for them; only cim's taken away" {
  guests_py 'p = g.cluster_guests(D, R, J, H); print(p["guests"], [(c["id"], c["target"]) for c in p["create"]], p["reschedule"], p["remove"], p["ha_add"], p["ha_remove"])'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # 100 to pve3 (pve2 has cim's job, its schedule updated); 101 to pve1 (pve3 by hand, kept as it
  # is); 102 not picked, its cim job and HA taken away; 103 cim-local, 9000 a template: left out
  [ "$output" = "[100, 101] [('100-1', 'pve3'), ('101-1', 'pve1')] [{'id': '100-0', 'schedule': '*/5', 'rate': None}] ['102-0'] ['vm:101'] ['vm:102']" ]
  guests_py 'p = g.cluster_guests(D, R, J, H); print("\n".join(" ".join(l) for l in p["lines"]))'
  [ "${lines[0]}" = "~ replication 100-0 (vm 100 (vyos1) to pve2): every */5, was */15" ]
  [ "${lines[1]}" = "+ replicate vm 100 (vyos1) from pve1 to pve3, every */5 (job 100-1)" ]
  [[ "$output" == *"- replication 102-0 (guest 102 to pve1): no longer declared"* ]]
  [[ "$output" == *"+ ha vm:101 (tenant): restarted on another member from its replica"* && "$output" == *"- ha vm:102: no longer declared"* ]]
  # no replication: what cim made goes, what was made by hand stays; all picks every guest but the cim-local and the template
  guests_py 'p = g.cluster_guests(dict(D, replication=None, ha=False), R, J, H); print(p["guests"], p["create"], p["remove"], p["ha_remove"])'
  [ "$output" = "[] [] ['100-0', '102-0'] ['vm:102']" ]
  guests_py 'print([r["vmid"] for r in g.guests_selected(R, "all")], [r["vmid"] for r in g.guests_selected(R, ["mine", 101])])'
  [ "$output" = "[100, 101, 102] [101, 102]" ]
  # a guest on a node that is not a member: said, not replicated
  guests_py 'p = g.cluster_guests(dict(D, members=["pve1", "pve2"]), R, [], []); print(p["guests"], p["notes"])'
  [ "$output" = "[100, 101] []" ]
  guests_py 'p = g.cluster_guests(dict(D, members=["pve2", "pve3"]), R, [], []); print(p["guests"], p["notes"])'
  [ "$output" = "[101] ['vm 100 (vyos1) is on pve1, not a member of the cluster: not replicated']" ]
}

@test "the guests filter's verify: nothing left to do, no failed job, HA quorate with an active manager" {
  guests_py 'p = g.cluster_guests(D, R, J + [{"id": "100-1", "guest": 100, "target": "pve3", "comment": "cim"}, {"id": "101-1", "guest": 101, "target": "pve1", "comment": "cim"}], H + [{"sid": "vm:101"}])
p["lines"] = [l for l in p["lines"] if l[0] != "~" and l[0] != "-"]
ok = [{"type": "quorum", "status": "OK"}, {"type": "master", "node": "pve1", "status": "pve1 (active, Wed)"}, {"type": "lrm", "node": "pve1", "status": "pve1 (active, Wed)"}, {"type": "service", "sid": "vm:100", "state": "started"}]
print(g.cluster_guests_verify(p, {"pve1": [{"id": "100-1", "guest": 100, "target": "pve3", "fail_count": 0}]}, ok, True))
print("\n".join(g.cluster_guests_verify(dict(p, lines=[["+", "replicate x"]]), {"pve1": [{"id": "100-1", "guest": 100, "target": "pve3", "fail_count": 2, "error": "command zfs send failed\nexit 1"}]},
      [{"type": "quorum", "status": "No quorum"}, {"type": "master", "status": "pve1 (idle)"}, {"type": "lrm", "node": "pve2", "status": "pve2 (old timestamp - dead?)"}, {"type": "service", "sid": "vm:100", "state": "error"}], True)))'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[0]}" = "[]" ]
  [ "${lines[1]}" = "not as declared: replicate x" ]
  [ "${lines[2]}" = "pve1: replication 100-1 to pve3 failed 2 time(s): exit 1" ]
  [ "${lines[3]}" = "HA: no quorum (ha-manager status)" ]
  [ "${lines[4]}" = "HA: no active manager (ha-manager status: master pve1 (idle))" ]
  [ "${lines[5]}" = "HA: pve2's local resource manager is pve2 (old timestamp - dead?)" ]
  [ "${lines[6]}" = "HA: vm:100 is error" ]
}

@test "the cluster's play: replication and HA through one member of the running cluster, changed never in a check run; verified" {
  local p="$CIM_LIB/ansible/playbooks/cluster.yml" r="$CIM_LIB/ansible/roles/cluster/tasks"
  [ "$(yq '.[5].tasks[0]["ansible.builtin.include_role"].tasks_from' "$p")" = guests ]
  [ "$(yq '.[5].tasks[0].when | contains(["inventory_hostname == cluster_plan.via"])' "$p")" = true ]
  [ "$(yq '.[5].tasks[0].when[1]' "$p")" = "not ansible_check_mode or cluster_plan.state in ['matches', 'join']" ]
  # every task that changes a thing is pvesh create, set or delete, and never in a check run
  [ "$(yq '[.[] | select(.["ansible.builtin.command"].argv) | select(.when != "not ansible_check_mode")] | length' "$r/guests.yml")" -eq 0 ]
  [ "$(yq '[.[] | select(.["ansible.builtin.command"].argv)] | length' "$r/guests.yml")" -eq 5 ]
  # only what cim made is changed: the comment it writes, the filter's MARK
  grep -q -- "'--comment', 'cim'" "$r/guests.yml" && grep -q -- '--comment, cim' "$r/guests.yml"
  grep -qx 'MARK = "cim"' "$CIM_LIB/ansible/roles/cluster/filter_plugins/guests.py"
  [ "$(yq '.[] | select(has("block")) | .block[] | select(.name == "Replication and HA as cluster.yml declares them") | has("ansible.builtin.assert")' "$r/guests_verify.yml")" = true ]
  [ "$(yq '.[-1].tasks[1]["ansible.builtin.include_role"].tasks_from' "$CIM_LIB/ansible/playbooks/verify.yml")" = guests_verify ]
  [ "$(yq '.[] | select(.name == "The cluster declared") | .["ansible.builtin.set_fact"].cluster_declared | (has("replication") and has("ha"))' "$r/declare.yml")" = true ]
}

@test "cluster plan: the guests' replication and HA from the check run; a job no longer declared is a - line apply asks for" {
  rws_site
  printf 'name: rws-lab\nmembers: [node2, node3]\nlinks: [storage, compute]\nreplication: {schedule: "*/5"}\nha: true\n' > "$SITES/sg/cluster.yml"
  observed '{"state": "matches", "name": "rws-lab", "create": false, "join": [], "via": "node2", "differences": []}'
  printf '%s\n' '{"lines": [["+", "replicate vm 100 (vyos1) from node2 to node3, every */5 (job 100-0)"], ["+", "ha vm:100 (vyos1): restarted on another member from its replica"]], "notes": ["vm 120 (x) is on pve9, not a member of the cluster: not replicated"]}' > "$BATS_TEST_TMPDIR/guests.json"
  export STUB_GUESTS="$BATS_TEST_TMPDIR/guests.json"
  run "$CIM" cluster plan
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  plan_lines
  [ "${#PL[@]}" -eq 2 ]
  [[ "${PL[0]}" == "+ cluster"*"replicate vm 100 (vyos1) from node2 to node3, every */5 (job 100-0)" ]]
  [[ "${PL[1]}" == "+ cluster"*"ha vm:100 (vyos1): restarted on another member from its replica" ]]
  [[ "$output" == *"Plan: 2 to create, 0 to change, 0 to destroy."* && "$output" == *"vm 120 (x) is on pve9"* ]]
  [ -f "$HOME/.cache/cim/sites/sg/cluster/guests.json" ]
  # a job cim made and no longer declares: a - line; apply with no terminal and no -y is 64
  printf '%s\n' '{"lines": [["-", "replication 100-0 (guest 100 to node3): no longer declared"]], "notes": []}' > "$BATS_TEST_TMPDIR/guests.json"
  run "$CIM" cluster plan
  plan_lines
  [[ "${PL[0]}" == "- cluster"*"replication 100-0 (guest 100 to node3): no longer declared" ]]
  [[ "$output" == *"0 to create, 0 to change, 1 to destroy"* ]]
  run "$CIM" cluster apply
  [ "$status" -eq 64 ]
  [[ "$output" == *"takes something away"* ]]
  # a check run that leaves none (no cluster yet) says nothing of the guests
  unset STUB_GUESTS
  run "$CIM" cluster plan
  [[ "$output" != *replicat* ]]
  [ ! -e "$HOME/.cache/cim/sites/sg/cluster/guests.json" ]
}

@test "cluster.yml's replication and ha are checked first: a map, a quoted schedule, the guests' selectors; ha needs replication" {
  rws_site
  rm -f "$HOME/ansible-run"
  local base='name: rws-lab\nmembers: [node2, node3]\nlinks: [storage, compute]\n'
  printf "$base"'replication: [node2]\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster plan
  [ "$status" -eq 1 ]
  [[ "$output" == *"replication: a map, e.g. replication: {schedule: \"*/15\"}"* ]]
  printf "$base"'replication: {schedule: 5}\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster plan
  [[ "$output" == *"replication.schedule: a calendar event of pvesr's, quoted"* ]]
  printf "$base"'replication: {guests: [tag:cim, "two words"]}\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster plan
  [[ "$output" == *"replication.guests: two words is not all, tag:<tag>, a VM ID or a guest's name"* ]]
  printf "$base"'replication: {rate: fast}\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster plan
  [[ "$output" == *"replication.rate: MB/s, a number"* ]]
  printf "$base"'ha: true\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster plan
  [[ "$output" == *"ha: true needs replication"* ]]
  printf "$base"'ha: yes please\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster plan
  [[ "$output" == *"ha: true or false"* ]]
  [ ! -e "$HOME/ansible-run" ]
  printf "$base"'replication: {schedule: "*/5", rate: 50, guests: [tag:cim, 101, vyos1]}\nha: true\n' > "$SITES/sg/cluster.yml"
  run "$CIM" cluster plan
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q 'playbooks/cluster.yml' "$HOME/ansible-run"
  # the default skeleton says how
  grep -q 'replication' "$CIM_LIB/skel/site/cluster.yml" && grep -q 'ha       true' "$CIM_LIB/skel/site/cluster.yml"
}

# The truenas kind's script against the fake NAS (tests/fake-truenas.py, TLS with a certificate of
# the test's): FAKE (its directory), ENTRY (the run directory), SECRETS; the admin password in PW
fake_nas() {
  command -v openssl >/dev/null || skip "no openssl, for the fake NAS's certificate"
  FAKE="$BATS_TEST_TMPDIR/fake" ENTRY="$BATS_TEST_TMPDIR/entry" SECRETS="$BATS_TEST_TMPDIR/secrets" PW="$BATS_TEST_TMPDIR/admin-password"
  mkdir -p "$FAKE" "$ENTRY"
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$FAKE/key.pem" -out "$FAKE/cert.pem" -days 2 -subj /CN=nas >/dev/null 2>&1
  python3 -B "$BATS_TEST_DIRNAME/fake-truenas.py" "$FAKE" >/dev/null 2>&1 3>&- &
  FAKE_PID=$!
  local i
  for i in $(seq 50); do [ -f "$FAKE/port" ] && break; sleep 0.1; done
  printf 'pw-secret-123\n' > "$PW"
  chmod 600 "$PW"
  E="$BATS_TEST_TMPDIR/entry.yml"
  printf 'name: nas\nkind: truenas\naddress: 127.0.0.1\nport: %s\nadmin: {user: truenas_admin, password_file: %s}\nstorage_address: 10.41.0.20\npool: {name: tank, layout: mirror, disks: [tank1, tank2]}\n' \
    "$(cat "$FAKE/port")" "$PW" > "$E"
  yq -o=json '.' "$E" > "$ENTRY/entry.json"
  echo '{"name": "lab", "hosts": {"nas1": "127.0.0.1"}, "storage": {"cidr": "10.41.0.0/24"}}' > "$ENTRY/site.json"
}

truenas_run() {
  run --separate-stderr python3 -B "$CIM_LIB/kinds/truenas/truenas.py" "$1" "$ENTRY" "$SECRETS"
}

@test "the truenas kind: adopted by its admin password once, then cim's API key; pool, datasets, shares on the storage network, NFS; idempotent" {
  fake_nas
  # plan: the admin's password reads, nothing changes, nothing kept
  truenas_run plan
  [ "$status" -eq 0 ] || { echo "$output $stderr"; kill "$FAKE_PID"; false; }
  [ "$(yq -p=json '.changed' <<< "$output")" -eq 0 ]
  [ "$(yq -p=json -r '.lines[] | .[0] + " " + .[1]' <<< "$output" | cut -c1-40 | paste -sd'|')" = "+ api key cim-lab-nas for truenas_admin,|~ port enp0s4 (52:54:00:00:00:02): 10.41|+ pool tank: mirror of tank1, tank2 (wha|+ dataset tank/backups|+ nfs share /mnt/tank/backups for 10.41.|+ dataset tank/iso|+ nfs share /mnt/tank/iso for 10.41.0.0/|~ nfs service: bound to 10.41.0.20 (was |~ nfs service: started at boot|~ nfs service: running" ]
  [ ! -e "$SECRETS/api-key" ]
  ! grep -q 'pool.create\|sharing.nfs.create\|api_key.create' "$FAKE/calls"
  # apply: every step; the key and the certificate's pin kept 0600 in a 0700 directory
  truenas_run apply
  [ "$status" -eq 0 ] || { echo "$output $stderr"; kill "$FAKE_PID"; false; }
  [ "$(yq -p=json '.changed' <<< "$output")" -eq 10 ]
  [ "$(stat -c %a "$SECRETS")" = 700 ] && [ "$(stat -c %a "$SECRETS/api-key")" = 600 ] && [ "$(stat -c %a "$SECRETS/cert-sha256")" = 600 ]
  [ "$(yq -p=json -o=json -I0 '.shares | map({"path": .path, "networks": .networks, "maproot_user": .maproot_user})' "$FAKE/state.json")" = '[{"path":"/mnt/tank/backups","networks":["10.41.0.0/24"],"maproot_user":"root"},{"path":"/mnt/tank/iso","networks":["10.41.0.0/24"],"maproot_user":"root"}]' ]
  [ "$(yq -p=json -o=json -I0 '[.pools[0].topology.data[0].children[].disk, .nfs.bindip[0], .service.enable, .service.state, (.interfaces[1].aliases[0].address)]' "$FAKE/state.json")" = '["vdb","vdc","10.41.0.20",true,"RUNNING","10.41.0.20"]' ]
  [ "$(yq -p=json -o=json -I0 '.storages' <<< "$output")" = '[{"id":"nas-backups","server":"10.41.0.20","export":"/mnt/tank/backups","content":["backup"]},{"id":"nas-iso","server":"10.41.0.20","export":"/mnt/tank/iso","content":["iso"]}]' ]
  # the password never in what it says
  [[ "$output$stderr" != *pw-secret-123* && "$output$stderr" != *fakekey* ]]
  # then: no changes, verify passes, and the password is not read again (its file gone)
  rm "$PW"
  : > "$FAKE/calls"
  truenas_run plan
  [ "$status" -eq 0 ] || { echo "$output $stderr"; kill "$FAKE_PID"; false; }
  [ "$(yq -p=json -o=json -I0 '.lines' <<< "$output")" = '[]' ]
  grep -q '"mechanism": "API_KEY_PLAIN"' "$FAKE/calls"
  ! grep -q PASSWORD_PLAIN "$FAKE/calls"
  truenas_run verify
  [ "$status" -eq 0 ]
  [ "$(yq -p=json -o=json -I0 '.problems' <<< "$output")" = '[]' ]
  # a share changed by hand: verify says it, apply puts it back
  yq -i -p=json -o=json '.shares[1].networks = ["0.0.0.0/0"]' "$FAKE/state.json"
  truenas_run verify
  [[ "$(yq -p=json -r '.problems[0]' <<< "$output")" == "nfs share /mnt/tank/iso: networks ['0.0.0.0/0'] -> ['10.41.0.0/24']" ]]
  truenas_run apply
  [ "$(yq -p=json -r '.shares[1].networks[0]' "$FAKE/state.json")" = 10.41.0.0/24 ]
  kill "$FAKE_PID"
}

# The lines of a truenas.py run's output about the interfaces and the network, joined by |
nas_net_lines() {
  yq -p=json -r '.lines[] | select(.[1] | test("^(port|network)")) | .[0] + " " + .[1]' <<< "$output" | paste -sd'|' -
}

@test "the truenas kind's interfaces (anfs-pj692): by MAC; the lab's (mgmt DHCP at its address, storage static) no change; mgmt static, storage static alias, route and DNS; commit, checkin; idempotent" {
  fake_nas
  truenas_run plan   # the fake's state made
  # the lab's, as node2 left it: enp0s3 DHCP at the address, enp0s4 static on the storage network,
  # the lease's route and DNS the site's; the MACs from hosts.yml
  yq -i -p=json -o=json '.interfaces[1].aliases = [{"type": "INET", "address": "10.41.0.20", "netmask": 24}]
    | .network.state = {"ipv4gateway": "127.0.0.254", "nameserver1": "127.0.0.53", "nameserver2": "", "nameserver3": ""}' "$FAKE/state.json"
  echo '{"name": "lab", "hosts": {"nas1": "127.0.0.1"}, "storage": {"cidr": "10.41.0.0/24"}, "lan": {"cidr": "127.0.0.0/8", "gateway": "127.0.0.254", "dns": ["127.0.0.53"]}}' > "$ENTRY/site.json"
  export CIM_TRUENAS_HOST='{"mac": "52:54:00:00:00:01", "storage_mac": "52:54:00:00:00:02"}'
  truenas_run apply
  [ "$status" -eq 0 ] || { echo "$output $stderr"; kill "$FAKE_PID"; false; }
  [ -z "$(nas_net_lines)" ]
  ! grep -q 'interface.update\|interface.commit\|network.configuration.update' "$FAKE/calls"
  truenas_run plan
  [ "$(yq -p=json -o=json -I0 '.lines' <<< "$output")" = '[]' ]
  # a lease whose route is not the site's: a note, not a change (mgmt: static sets it)
  yq -i -p=json -o=json '.network.state.ipv4gateway = "127.0.0.9"' "$FAKE/state.json"
  truenas_run plan
  [ "$(yq -p=json -o=json -I0 '.lines' <<< "$output")" = '[]' ]
  [[ "$(yq -p=json -r '.notes[]' <<< "$output")" == *"default route: the DHCP lease's is 127.0.0.9, the site's 127.0.0.254 (mgmt: static sets it)"* ]]
  # mgmt: static; the storage port on DHCP (as an install leaves a second NIC): both staged, one
  # commit with a rollback, a checkin; then the route and DNS set
  yq -i -p=json -o=json '.interfaces[1].ipv4_dhcp = true | .interfaces[1].aliases = []' "$FAKE/state.json"
  yq -i -p=json -o=json '.mgmt = "static"' "$ENTRY/entry.json"
  : > "$FAKE/calls"
  truenas_run plan
  [ "$(nas_net_lines)" = "~ port enp0s3 (52:54:00:00:00:01): mgmt, 127.0.0.1/8 static; port enp0s4 (52:54:00:00:00:02): 10.41.0.20/24 static on the storage network (DHCP off) (interface.update, commit with a 60 s rollback, checkin)|~ network: nameserver1 - -> 127.0.0.53, ipv4gateway - -> 127.0.0.254" ]
  ! grep -q 'interface.update\|network.configuration.update' "$FAKE/calls"
  : > "$FAKE/calls"
  truenas_run apply
  [ "$status" -eq 0 ] || { echo "$output $stderr"; kill "$FAKE_PID"; false; }
  [ "$(grep -o '^interface\.[a-z_]*\|^network\.configuration\.update' "$FAKE/calls" | paste -sd' ' -)" = "interface.query interface.has_pending_changes interface.update interface.update interface.commit interface.checkin network.configuration.update" ]
  grep -qF 'interface.commit [{"rollback": true, "checkin_timeout": 60}]' "$FAKE/calls"
  [ "$(yq -p=json -o=json -I0 '[.interfaces[] | {"dhcp": .ipv4_dhcp, "aliases": [.aliases[] | .address + "/" + (.netmask | tostring)]}]' "$FAKE/state.json")" = '[{"dhcp":false,"aliases":["127.0.0.1/8"]},{"dhcp":false,"aliases":["10.41.0.20/24"]}]' ]
  [ "$(yq -p=json -o=json -I0 '.network | [.ipv4gateway, .nameserver1, .nameserver2]' "$FAKE/state.json")" = '["127.0.0.254","127.0.0.53",""]' ]
  truenas_run plan
  [ "$(yq -p=json -o=json -I0 '.lines' <<< "$output")" = '[]' ]
  truenas_run verify
  [ "$(yq -p=json -o=json -I0 '.problems' <<< "$output")" = '[]' ]
  # changes pending from the web UI: refused, nothing staged
  yq -i -p=json -o=json '.interfaces[1].aliases = [] | .pending = true' "$FAKE/state.json"
  truenas_run apply
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"has network changes pending (its web UI): commit or roll them back first"* ]]
  yq -i -p=json -o=json '.pending = false | .interfaces[1].aliases = [{"type": "INET", "address": "10.41.0.20", "netmask": 24}]' "$FAKE/state.json"
  # a MAC the NAS has no port with; both MACs one port
  CIM_TRUENAS_HOST='{"mac": "52:54:00:00:00:09"}' truenas_run plan
  [ "$status" -eq 1 ]
  [[ "$stderr" == "truenas: no port with mac 52:54:00:00:00:09 (the NAS's in hosts.yml, or the entry's mac): enp0s3 52:54:00:00:00:01, enp0s4 52:54:00:00:00:02" ]]
  CIM_TRUENAS_HOST='{"mac": "52:54:00:00:00:01", "storage_mac": "52:54:00:00:00:01"}' truenas_run plan
  [[ "$stderr" == *"port enp0s3 is both mgmt and the storage network's"* ]]
  # the entry's own mac comes before hosts.yml's
  yq -i -p=json -o=json '.mac = "52:54:00:00:00:01" | .storage_mac = "52:54:00:00:00:02"' "$ENTRY/entry.json"
  CIM_TRUENAS_HOST='{"mac": "52:54:00:00:00:09"}' truenas_run plan
  [ "$status" -eq 0 ] || { echo "$stderr"; kill "$FAKE_PID"; false; }
  # mgmt: something else
  yq -i -p=json -o=json '.mgmt = "bootp"' "$ENTRY/entry.json"
  truenas_run plan
  [[ "$stderr" == "truenas: nas: mgmt: static or dhcp (unset: either, as long as it is at 127.0.0.1)" ]]
  kill "$FAKE_PID"
}

@test "the truenas kind's playbook passes the NAS's MACs from hosts.yml (CIM_TRUENAS_HOST)" {
  local p="$CIM_LIB/kinds/truenas/playbook.yml"
  [ "$(yq '.[0].tasks[] | select(.name | test("The NAS")) | .environment.CIM_TRUENAS_HOST' "$p" | grep -c "hostvars\[nas_host\].mac_address")" -eq 1 ]
  grep -q "hostvars\[nas_host\].storage_mac" "$p"
}

@test "the truenas kind refuses: a password file others can read, no pool and no disks, a disk in use, a certificate not the pinned one, no storage network" {
  fake_nas
  chmod 644 "$PW"
  truenas_run plan
  [ "$status" -eq 1 ]
  [[ "$stderr" == "truenas: $PW (the admin's password) is readable by others (mode 0o644): chmod 600 it" ]]
  chmod 600 "$PW"
  yq -i -p=json -o=json 'del(.pool.disks)' "$ENTRY/entry.json"
  truenas_run plan
  [ "$status" -eq 1 ]
  [[ "$stderr" == "truenas: pool tank is not there and pool.disks names none to make it from; free: vdb (serial tank1), vdc (serial tank2)" ]]
  yq -i -p=json -o=json '.pool.disks = ["vda", "tank2"]' "$ENTRY/entry.json"
  truenas_run plan
  [[ "$stderr" == "truenas: pool.disks: vda (vda) is in another pool or the boot pool" ]]
  yq -i -p=json -o=json '.pool.disks = ["tank1", "tank2"] | .address = "nas1"' "$ENTRY/entry.json"
  truenas_run apply
  [ "$status" -eq 0 ] || { echo "$stderr"; kill "$FAKE_PID"; false; }
  # another certificate: refused, until its pin is removed
  echo 0000 > "$SECRETS/cert-sha256"
  truenas_run plan
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"127.0.0.1's certificate is not the one pinned at its adoption ($SECRETS/cert-sha256)"* ]]
  rm "$SECRETS/cert-sha256" "$SECRETS/api-key"
  # verify of a NAS not adopted: what to run
  truenas_run verify
  [[ "$stderr" == "truenas: nas is not adopted yet (no API key of cim's): cim service apply nas" ]]
  echo '{"name": "lab", "hosts": {}}' > "$ENTRY/site.json"
  yq -i -p=json -o=json '.address = "127.0.0.1"' "$ENTRY/entry.json"
  truenas_run plan
  [[ "$stderr" == *"the site has no storage network (storage_cidr in group_vars/all.yml) and the share names no networks"* ]]
  kill "$FAKE_PID"
}

@test "the truenas kind: a share that is not a Proxmox storage, its writer (mapall) made, the dataset theirs; idempotent" {
  fake_nas
  yq -i -p=json -o=json '.shares = {"backups": {"content": ["backup"]}, "snapshots": {"storage": false, "networks": ["10.41.0.1/32"], "mapall": {"uid": 1000, "gid": 1000, "name": "node2-snap"}}}' "$ENTRY/entry.json"
  truenas_run plan
  [ "$status" -eq 0 ] || { echo "$output $stderr"; kill "$FAKE_PID"; false; }
  [ "$(yq -p=json -r '.lines[] | .[0] + " " + .[1]' <<< "$output" | grep -v 'api key\|port enp0s4\|pool tank\|backups\|nfs service' | paste -sd'|')" = "+ group node2-snap (gid 1000)|+ user node2-snap (uid 1000, group node2-snap; no password, nologin)|+ dataset tank/snapshots|~ dataset tank/snapshots: owner 1000:1000, mode 750|+ nfs share /mnt/tank/snapshots for 10.41.0.1/32, every user mapped to node2-snap" ]
  ! grep -q 'group.create\|user.create\|filesystem.setperm' "$FAKE/calls"
  truenas_run apply
  [ "$status" -eq 0 ] || { echo "$output $stderr"; kill "$FAKE_PID"; false; }
  # the writer, the dataset theirs (0750), every user mapped to them, no root mapping
  [ "$(yq -p=json -o=json -I0 '[.groups[] | select(.group == "node2-snap") | .gid, (.users[] | select(.username == "node2-snap") | [.uid, .group.bsdgrp_gid, .password_disabled, .shell])]' "$FAKE/state.json")" = '[1000,[1000,1000,true,"/usr/sbin/nologin"]]' ]
  [ "$(yq -p=json -o=json -I0 '.perms["/mnt/tank/snapshots"]' "$FAKE/state.json")" = '{"uid":1000,"gid":1000,"mode":16872}' ]
  [ "$(yq -p=json -o=json -I0 '.shares[] | select(.path == "/mnt/tank/snapshots") | [.networks, .mapall_user, .mapall_group, .maproot_user]' "$FAKE/state.json")" = '[["10.41.0.1/32"],"node2-snap","node2-snap",null]' ]
  # not a Proxmox storage: no storage of its own; published with its writer
  [ "$(yq -p=json -o=json -I0 '[.storages[].id]' <<< "$output")" = '["nas-backups"]' ]
  [ "$(yq -p=json -o=json -I0 '.outputs.shares.snapshots | [.storage, .server, .path, .mapall.name]' <<< "$output")" = '[null,"10.41.0.20","/mnt/tank/snapshots","node2-snap"]' ]
  truenas_run plan
  [ "$(yq -p=json -o=json -I0 '.lines' <<< "$output")" = '[]' ]
  truenas_run verify
  [ "$status" -eq 0 ] && [ "$(yq -p=json -o=json -I0 '.problems' <<< "$output")" = '[]' ]
  # the dataset's mode changed by hand: verify says it, apply puts it back
  yq -i -p=json -o=json '.perms["/mnt/tank/snapshots"].mode = 16877' "$FAKE/state.json"
  truenas_run verify
  [[ "$(yq -p=json -r '.problems[0]' <<< "$output")" == "dataset tank/snapshots: owner 1000:1000, mode 750 (was 1000:1000 755)" ]]
  truenas_run apply
  [ "$(yq -p=json -r '.perms["/mnt/tank/snapshots"].mode' "$FAKE/state.json")" = 16872 ]
  kill "$FAKE_PID"
}

@test "the truenas kind: node2's share as made by hand (user, group, dataset, share) declared the same way plans no change" {
  fake_nas
  # what node2 did through the API: group and user 1000, tank/snapshots 1000:1000 0750, the share
  # with mapall and no maproot (TrueNAS's own null), its comment its own; the rest applied by cim
  yq -i -p=json -o=json '.shares = {"backups": {"content": ["backup"]}, "iso": {"content": ["iso"]}}' "$ENTRY/entry.json"
  truenas_run apply
  [ "$status" -eq 0 ] || { echo "$output $stderr"; kill "$FAKE_PID"; false; }
  yq -i -p=json -o=json '.groups += [{"id": 50, "group": "node2-snap", "gid": 1000}]
    | .users += [{"id": 80, "username": "node2-snap", "uid": 1000, "password_disabled": true, "shell": "/usr/sbin/nologin",
                  "group": {"id": 50, "bsdgrp_gid": 1000, "bsdgrp_group": "node2-snap"}}]
    | .datasets += [{"id": "tank/snapshots"}] | .perms["/mnt/tank/snapshots"] = {"uid": 1000, "gid": 1000, "mode": 16872}
    | .shares += [{"id": 9, "path": "/mnt/tank/snapshots", "networks": ["10.41.0.1/32"], "hosts": [], "comment": "",
                   "maproot_user": null, "maproot_group": null, "mapall_user": "node2-snap", "mapall_group": "node2-snap",
                   "enabled": true, "security": []}]' "$FAKE/state.json"
  yq -i -p=json -o=json '.shares.snapshots = {"storage": false, "networks": ["10.41.0.1/32"], "mapall": {"uid": 1000, "gid": 1000, "name": "node2-snap"}}' "$ENTRY/entry.json"
  : > "$FAKE/calls"
  truenas_run plan
  [ "$status" -eq 0 ] || { echo "$output $stderr"; kill "$FAKE_PID"; false; }
  [ "$(yq -p=json -o=json -I0 '.lines' <<< "$output")" = '[]' ]
  truenas_run verify
  [ "$status" -eq 0 ] && [ "$(yq -p=json -o=json -I0 '.problems' <<< "$output")" = '[]' ]
  # a maproot share of cim's (an empty string, not null) is the same as one with none
  yq -i -p=json -o=json '(.shares[] | select(.id == 9)) |= (.maproot_user = "" | .maproot_group = "")' "$FAKE/state.json"
  truenas_run plan
  [ "$(yq -p=json -o=json -I0 '.lines' <<< "$output")" = '[]' ]
  kill "$FAKE_PID"
}

@test "the truenas kind refuses a writer: on a Proxmox storage, without its ids, root's, or a name or id the NAS has otherwise" {
  fake_nas
  local m='{"uid": 1000, "gid": 1000, "name": "node2-snap"}'
  M="$m" yq -i -p=json -o=json '.shares = {"snapshots": {"mapall": (strenv(M) | from_json)}}' "$ENTRY/entry.json"
  truenas_run plan
  [ "$status" -eq 1 ]
  [[ "$stderr" == "truenas: nas: share snapshots: mapall is for a share that is not a Proxmox storage (storage: false): Proxmox writes as root" ]]
  yq -i -p=json -o=json '.shares.snapshots = {"storage": false, "mapall": {"name": "node2-snap"}}' "$ENTRY/entry.json"
  truenas_run plan
  [[ "$stderr" == *"mapall: {uid: <n>, gid: <n>, name: <user and group>}"* ]]
  yq -i -p=json -o=json '.shares.snapshots = {"storage": false, "mapall": {"uid": 0, "gid": 0, "name": "x"}}' "$ENTRY/entry.json"
  truenas_run plan
  [[ "$stderr" == *"uid and gid are above 0 (never root's)"* ]]
  yq -i -p=json -o=json '.shares.snapshots = {"storage": "no"}' "$ENTRY/entry.json"
  truenas_run plan
  [[ "$stderr" == *"share snapshots: storage: true (a Proxmox storage, the default) or false"* ]]
  M="$m" yq -i -p=json -o=json '.shares.snapshots = {"storage": false, "mapall": (strenv(M) | from_json)}' "$ENTRY/entry.json"
  truenas_run plan
  [ "$status" -eq 0 ] || { echo "$stderr"; kill "$FAKE_PID"; false; }
  yq -i -p=json -o=json '.users += [{"id": 80, "username": "node2-snap", "uid": 1001, "group": {"id": 1, "bsdgrp_gid": 0}}]' "$FAKE/state.json"
  truenas_run plan
  [ "$status" -eq 1 ]
  [[ "$stderr" == "truenas: user node2-snap on the NAS has uid 1001, not 1000: cim renumbers nothing" ]]
  yq -i -p=json -o=json '.users[-1].username = "someone" | .users[-1].uid = 1000' "$FAKE/state.json"
  truenas_run plan
  [[ "$stderr" == "truenas: uid 1000 on the NAS is user someone's, not node2-snap's" ]]
  yq -i -p=json -o=json 'del(.users[-1]) | .groups += [{"id": 50, "group": "node2-snap", "gid": 2000}]' "$FAKE/state.json"
  truenas_run plan
  [[ "$stderr" == "truenas: group node2-snap on the NAS has gid 2000, not 1000: cim renumbers nothing" ]]
  kill "$FAKE_PID"
}

@test "the truenas kind's storage filter: a share missing is added, its content set; another storage of its name is not touched" {
  run python3 -B -c "
import sys, json
sys.path.insert(0, '$CIM_LIB/kinds/truenas/filter_plugins')
from pve_storage import pve_storage_plan as p
W = [{'id': 'nas-backups', 'server': '10.41.0.20', 'export': '/mnt/tank/backups', 'content': ['backup']},
     {'id': 'nas-iso', 'server': '10.41.0.20', 'export': '/mnt/tank/iso', 'content': ['iso']}]
print(json.dumps(p(W, [{'storage': 'local-zfs', 'type': 'zfspool'}])['lines']))
print(json.dumps(p(W, [{'storage': 'nas-backups', 'type': 'nfs', 'server': '10.41.0.20', 'export': '/mnt/tank/backups', 'content': 'backup'},
                       {'storage': 'nas-iso', 'type': 'nfs', 'server': '10.41.0.20', 'export': '/mnt/tank/iso', 'content': 'iso,vztmpl'}])))
print(p(W, [{'storage': 'nas-iso', 'type': 'dir', 'path': '/srv'}])['differs'])"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[0]}" = '[["+", "proxmox storage nas-backups: nfs 10.41.0.20:/mnt/tank/backups (backup)"], ["+", "proxmox storage nas-iso: nfs 10.41.0.20:/mnt/tank/iso (iso)"]]' ]
  [ "${lines[1]}" = '{"add": [], "set": [{"id": "nas-iso", "content": ["iso"]}], "differs": [], "lines": [["~", "proxmox storage nas-iso: content iso, vztmpl -> iso"]]}' ]
  [ "${lines[2]}" = "['proxmox storage nas-iso is dir -:-, not nfs 10.41.0.20:/mnt/tank/iso: cim does not change it (pvesm remove nas-iso, then apply)']" ]
}

# SG with the NAS as its one service, on the cluster (network.yml declares nothing), the cluster ok
nas_site() {
  rws_site
  printf '{}\n' > "$SITES/sg/network.yml"
  cat > "$SITES/sg/services.yml" <<'YML'
nas:
  kind: truenas
  address: nas1
  admin: {user: truenas_admin, password_file: ~/admin-password}
  storage_address: 172.31.2.31
  pool: {name: tank, layout: mirror, disks: [tank1, tank2]}
YML
  ok_record cluster cluster
}

@test "a service of a playbook kind: plan its check run's plan.json, apply its run, verify with cim_verify; no API token; destroy refused" {
  nas_site
  printf '%s\n' '{"lines": [["+", "pool tank: mirror of tank1, tank2 (what is on them is lost)"], ["+", "proxmox storage nas-iso: nfs 172.31.2.31:/mnt/tank/iso (iso)"], ["~", "nfs service: running"]], "notes": ["nfs share /mnt/tank/old is no longer declared: left as it is (cim takes no data away)"]}' > "$BATS_TEST_TMPDIR/plan.json"
  export STUB_PLAY_PLAN="$BATS_TEST_TMPDIR/plan.json"
  run "$CIM" kinds
  [[ "$output" == *$'truenas\ta TrueNAS adopted through its API'* ]]
  run "$CIM" service plan nas
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  plan_lines
  [ "${#PL[@]}" -eq 3 ]
  [[ "${PL[0]}" == "+ service nas"*"pool tank: mirror of tank1, tank2 (what is on them is lost)" ]]
  [[ "${PL[2]}" == "~ service nas"*"nfs service: running" ]]
  [[ "$output" == *"Plan: 2 to create, 1 to change, 0 to destroy."* && "$output" == *"service nas: nfs share /mnt/tank/old is no longer declared"* ]]
  grep -q "kinds/truenas/playbook.yml" "$HOME/ansible-run" && grep -qx 'ARG --check' "$HOME/ansible-run"
  # a plan's run directory is in cim's cache; its secrets the state's, which a plan does not make
  grep -qx "ARG entry_dir=$HOME/.cache/cim/sites/sg/runs/services/nas" "$HOME/ansible-run"
  grep -qx "ARG secrets_dir=$(STATE_SG)/secrets/services/nas" "$HOME/ansible-run"
  grep -qx "ARG cluster_file=$SITES/sg/cluster.yml" "$HOME/ansible-run"
  [ ! -e "$(STATE_SG)/secrets/services/nas" ]
  # the run directory: the entry, its address a host of the site, the storage network
  [ "$(yq -p=json -r '.address' "$HOME/.cache/cim/sites/sg/runs/services/nas/entry.json")" = nas1 ]
  [ "$(yq -p=json -r '.storage.cidr + " " + .hosts.nas1' "$HOME/.cache/cim/sites/sg/runs/services/nas/site.json")" = "172.31.2.0/24 172.31.1.31" ]
  # apply: no API token asked for; recorded; what it publishes
  run "$CIM" service apply nas -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  ! grep -qx 'ARG --check' "$HOME/ansible-run"
  [ "$(stat -c %a "$(STATE_SG)/secrets/services/nas")" = 700 ]
  [[ "$output" == *"service nas"*" applied "* ]]
  run --separate-stderr "$CIM" service list
  [[ "$output" == *$'nas\tok\t-\ttruenas\t'* ]]
  run "$CIM" service show nas --json
  [ "$(yq -p=json -r '.outputs.storages | join(",")' <<< "$output")" = nas-backups,nas-iso ]
  [[ "$(yq -p=json -r '.by_hand' <<< "$output")" == *"kinds/truenas/playbook.yml -e entry_dir="*"-e secrets_dir="* ]]
  # verify: the same playbook, cim_verify
  run "$CIM" service test nas
  [ "$status" -eq 0 ]
  grep -qx 'ARG cim_verify=true' "$HOME/ansible-run"
  # an edit: changed
  yq -i '.nas.storage_address = "172.31.2.32"' "$SITES/sg/services.yml"
  run --separate-stderr "$CIM" service list
  [[ "$output" == *$'nas\tchanged\tcim service plan nas'* ]]
  # a failed run: failed, its log said
  STUB_RC=2 run "$CIM" service apply nas -y
  [ "$status" -eq 2 ]
  run --separate-stderr "$CIM" service list
  [[ "$output" == *$'nas\tfailed\tcim service apply nas'* ]]
  # destroy: refused, nothing run
  rm -f "$HOME/ansible-run"
  run "$CIM" service destroy nas
  [ "$status" -eq 1 ]
  [[ "$output" == *"service nas is a truenas: cim does not destroy what it made (it holds data)"* ]]
  [ ! -e "$HOME/ansible-run" ]
}

@test "the gate: the services stand on the cluster when network.yml declares nothing; a network that declares something gates them" {
  nas_site
  printf 'qdevice: bp1\n' >> "$SITES/sg/cluster.yml"
  run "$CIM" service apply nas -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"services is not applied: cluster, below it, is not all ok"* && "$output" == *"cluster changed: cim cluster plan"* ]]
  ok_record cluster cluster
  run "$CIM" service apply nas -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  run --separate-stderr "$CIM" status
  [[ "$output" == *$'services\tok'* ]]
  # a router declared, not applied: it gates them
  cat > "$SITES/sg/network.yml" <<'YML'
router: {kind: vyos, image: {file_id: "local:import/v.qcow2"}, members: {vyos1: {node: node2}}}
YML
  run "$CIM" service apply nas -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"services is not applied: network, below it, is not all ok"* && "$output" == *"network router pending"* ]]
}

# --- Telemetry: the site's receiver, and the signals each layer emits to it (sh/telemetry.sh) ----

# SG with pcm's telemetry on node2 (pcm-telemetry) as its service, on the cluster (network.yml
# declares nothing): node2 a Debian host, node3 a Proxmox one, both ok by their records
telemetry_site() {
  rws_site
  yq -i '.all.hosts.node3.os = "proxmox"' "$SITES/sg/inventory/hosts.yml"
  printf 'environment: lab\n' >> "$SITES/sg/site.yml"
  cat > "$SITES/sg/services.yml" <<'YML'
telemetry:
  kind: pcm-telemetry
  host: node2
YML
  printf '{}\n' > "$SITES/sg/network.yml"
  ok_record hosts node2
  ok_record hosts node3
}

@test "telemetry: the site's receiver, a pcm-telemetry entry first; its address the host's, or listen:; site.yml's environment" {
  layered_site
  lib 'cim_site sg; cim_telemetry_json'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # a telemetry entry: its receiver, a host's name or an address; no metric server of the cluster's
  [ "$(yq -p=json -o=json -I0 '[.kind, .entry, .address, .syslog_port, .metric_server, .environment]' <<< "$output")" = '["telemetry","telemetry","bp1",1514,false,""]' ]
  yq -i '.telemetry.receiver = "node3"' "$SITES/sg/services.yml"
  lib 'cim_site sg; cim_telemetry_json'
  [ "$(yq -p=json -r .address <<< "$output")" = 172.31.1.103 ]
  # a pcm-telemetry entry wins, whatever the order: its host's target_ip, its ports the container's
  printf 'environment: lab\n' >> "$SITES/sg/site.yml"
  printf 'site-telemetry: {kind: pcm-telemetry, host: node2}\n' >> "$SITES/sg/services.yml"
  lib 'cim_site sg; cim_telemetry_json'
  [ "$(yq -p=json -o=json -I0 '[.kind, .entry, .host, .address, .otlp_http_port, .vl_http_port, .graphite_port, .metric_server, .webhook, .environment, .site]' <<< "$output")" = '["pcm-telemetry","site-telemetry","node2","172.31.1.102",4318,9428,2003,true,true,"lab","sg"]' ]
  yq -i '.site-telemetry.listen = "10.40.0.1"' "$SITES/sg/services.yml"
  lib 'cim_site sg; cim_telemetry_json'
  [ "$(yq -p=json -r .address <<< "$output")" = 10.40.0.1 ]
  # none: {}; the file a play gets, made again every run
  printf '{}\n' > "$SITES/sg/services.yml"
  lib 'cim_site sg; cim_telemetry_json; f=$(cim_telemetry_vars); cat "$f"'
  [ "${lines[0]}" = '{}' ]
  [ "$(yq -p=json -o=json -I0 '.' "$(STATE_SG)/telemetry.json")" = '{"cim_telemetry":{}}' ]
  # the site's facts carry its environment (the telemetry kind's deployment.environment)
  lib 'cim_site sg; cim_site_json'
  [ "$(yq -p=json -r .environment <<< "$output")" = lab ]
}

@test "every play gets the site's telemetry (-e @telemetry.json), and what it shows to run by hand says so" {
  telemetry_site
  run "$CIM" host apply node2 -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(grep -A1 -x 'ARG -e' "$HOME/ansible-run" | grep -c "^ARG @$(STATE_SG)/telemetry.json$")" -eq 1 ]
  [ "$(yq -p=json -o=json -I0 '.cim_telemetry | [.kind, .address, .vl_http_port]' "$(STATE_SG)/telemetry.json")" = '["pcm-telemetry","172.31.1.102",9428]' ]
  run "$CIM" host show node2
  [[ "$output" == *"-e @~/.local/state/cim/sites/sg/telemetry.json "*"/playbooks/site.yml -l node2"* ]]
}

# Whether each entry named is as its last apply recorded (its fingerprint now the record's): a line
# "<name> same|changed" each; <layer> hosts or cluster
fp_state() {
  local layer="$1"
  shift
  lib "cim_site sg
    for n in $*; do
      cim_record_get $layer \$n applied
      if [ $layer = cluster ]; then fp=\$(cim_cluster_fp); else fp=\$(cim_host_fp \$n); fi
      if [ \"\${REPLY#* }\" = \"\$fp\" ]; then echo \"\$n same\"; else echo \"\$n changed\"; fi
    done"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "the receiver is in the fingerprints: a Debian host's and the cluster's change with its address, not with its retention" {
  telemetry_site
  ok_record cluster cluster
  fp_state hosts node2 node3
  [ "$output" = $'node2 same\nnode3 same' ]
  fp_state cluster cluster
  [ "$output" = "cluster same" ]
  # its retention: nothing below the services changes
  yq -i '.telemetry.retention = {"metrics": "30d"}' "$SITES/sg/services.yml"
  fp_state hosts node2 node3
  [ "$output" = $'node2 same\nnode3 same' ]
  fp_state cluster cluster
  [ "$output" = "cluster same" ]
  # its address: every Debian host (journal-upload) and the cluster (metric server, webhook)
  yq -i '.telemetry.listen = "10.40.0.1"' "$SITES/sg/services.yml"
  fp_state hosts node2 node3
  [ "$output" = $'node2 changed\nnode3 changed' ]
  fp_state cluster cluster
  [ "$output" = "cluster changed" ]
  # a host that is not Debian is not touched by it
  lib 'cim_site sg; a=$(cim_host_fp kvm1); yq -i ".telemetry.listen = \"10.40.0.2\"" "$SITE_SERVICES"; b=$(cim_host_fp kvm1); [ "$a" = "$b" ]; cim_telemetry_host_fp kvm1; cim_telemetry_host_fp node3'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[0]}" = - ] && [ "${lines[1]}" = "pcm-telemetry 10.40.0.2 9428" ]
}

# The cluster role's telemetry filter, run by python3 alone: <python statements>, with t the
# module and T the lab's pcm-telemetry (node2, 10.40.0.1)
telemetry_py() {
  run python3 -B -c "
import sys, json, base64
sys.path.insert(0, '$CIM_LIB/ansible/roles/cluster/filter_plugins')
import telemetry as t
T = {'kind': 'pcm-telemetry', 'entry': 'telemetry', 'site': 'sg', 'environment': 'lab', 'host': 'node2',
     'address': '10.40.0.1', 'otlp_http_port': 4318, 'vl_http_port': 9428, 'metric_server': True, 'webhook': True}
$1"
}

@test "the cluster's telemetry filter: Proxmox's metric server and webhook made, set, taken away; another kind's refused" {
  # none yet: the metric server (OpenTelemetry, OTLP/HTTP, the site and its environment), the
  # webhook to VictoriaLogs' JSON lines (body and header base64), its matcher
  telemetry_py '
r = t.cluster_telemetry(T, [], {}, [], [])
print(json.dumps([l[0] for l in r["lines"]]))
s = r["run"][0]
print(" ".join(s[:5]))
o = dict(zip(s[5::2], s[6::2]))
print(o["--server"], o["--port"], o["--otel-protocol"], o["--otel-path"], o["--otel-compression"])
print(base64.b64decode(o["--otel-resource-attributes"]).decode())
w = r["run"][1]
o = dict(zip(w[5::2], w[6::2]))
print(o["--url"])
print(json.loads(base64.b64decode(o["--body"]).decode().replace("{{ json fields }}", "{}").replace("{{ ", "").replace(" }}", ""))["source"])
print(base64.b64decode(o["--header"].split("value=")[1]).decode(), o["--comment"])
print(" ".join(r["run"][2]))'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[0]}" = '["+", "+", "+"]' ]
  [ "${lines[1]}" = "pvesh create /cluster/metrics/server/cim-otlp --type opentelemetry" ]
  [ "${lines[2]}" = "10.40.0.1 4318 http /v1/metrics gzip" ]
  [ "${lines[3]}" = '{"cim.site":"sg","deployment.environment":"lab"}' ]
  [ "${lines[4]}" = "http://10.40.0.1:9428/insert/jsonline?_stream_fields=source%2Cfields.hostname&_msg_field=message" ]
  [ "${lines[5]}" = proxmox ]
  [ "${lines[6]}" = "application/json cim" ]
  [ "${lines[7]}" = "pvesh create /cluster/notifications/matchers --name cim-events-all --target cim-events --comment cim" ]
  # as made: nothing to do (idempotent); the address moved: set, only what differs
  telemetry_py '
def made(T):
    r = t.cluster_telemetry(T, [], {}, [], [])
    srv = dict(zip([k[2:] for k in r["run"][0][5::2]], r["run"][0][6::2]), id="cim-otlp", type="opentelemetry")
    hook = dict(zip([k[2:] for k in r["run"][1][5::2]], r["run"][1][6::2]), name="cim-events")
    hook["header"] = [hook["header"]]
    return [srv], srv, [hook], [{"name": "cim-events-all", "target": ["cim-events"], "comment": "cim"}]
S, C, H, M = made(T)
r = t.cluster_telemetry(T, S, C, H, M)
print(json.dumps([r["lines"], r["run"], r["problems"]]))
r = t.cluster_telemetry(dict(T, address="10.40.0.2"), S, C, H, M)
print(json.dumps(r["lines"]))
print(" ".join(r["run"][0]))
print(json.dumps(t.cluster_telemetry(dict(T, environment=""), S, C, H, M)["lines"]))'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[0]}" = '[[], [], []]' ]
  [ "${lines[1]}" = '[["~", "metric server cim-otlp: server to 10.40.0.2:4318"], ["~", "notification webhook cim-events: url"]]' ]
  [ "${lines[2]}" = "pvesh set /cluster/metrics/server/cim-otlp --server 10.40.0.2" ]
  [ "${lines[3]}" = '[["~", "metric server cim-otlp: otel-resource-attributes to 10.40.0.1:4318"]]' ]
  # a metric server of that name of another type: refused; no pcm-telemetry: cim's taken away,
  # a matcher made by hand (no comment cim) kept; the telemetry kind: a note
  telemetry_py '
r = t.cluster_telemetry(T, [{"id": "cim-otlp", "type": "influxdb"}], {}, [], [])
print(json.dumps(r["refused"]))
S = [{"id": "cim-otlp", "type": "opentelemetry"}]
H = [{"name": "cim-events", "comment": "cim"}]
r = t.cluster_telemetry({}, S, {}, H, [{"name": "cim-events-all", "target": ["cim-events"]}])
print(json.dumps([l[0] + " " + l[1].split(":")[0] for l in r["lines"]]))
print(json.dumps(r["run"]))
r = t.cluster_telemetry({"kind": "telemetry", "address": "172.31.1.11"}, [], {}, [], [])
print(json.dumps([r["lines"], len(r["notes"])]))'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[0]}" = '["metric server cim-otlp is influxdb, not opentelemetry: cim does not change another kind'"'"'s; remove it (pvesh delete /cluster/metrics/server/cim-otlp), then apply"]' ]
  [ "${lines[1]}" = '["- metric server cim-otlp", "- notification webhook cim-events"]' ]
  [ "${lines[2]}" = '[["pvesh", "delete", "/cluster/metrics/server/cim-otlp"], ["pvesh", "delete", "/cluster/notifications/endpoints/webhook/cim-events"]]' ]
  [ "${lines[3]}" = '[[], 1]' ]
  # cim's matcher made by hand under the webhook's name is not cim's matcher; ours taken away by its own name
  telemetry_py '
r = t.cluster_telemetry({}, [], {}, [], [{"name": "cim-events-all", "target": ["cim-events"], "comment": "cim"}])
print(json.dumps(r["run"]))'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[0]}" = '[["pvesh", "delete", "/cluster/notifications/matchers/cim-events-all"]]' ]
}

@test "the cluster's telemetry filter: a webhook without its matcher gets the matcher alone; an unanswering collector defers the metric server" {
  # the webhook made, its matcher not (a run that failed between them): only the matcher, to the webhook
  telemetry_py '
r = t.cluster_telemetry(T, [], {}, [], [])
hook = dict(zip([k[2:] for k in r["run"][1][5::2]], r["run"][1][6::2]), name="cim-events")
hook["header"] = [hook["header"]]
S = [dict(zip([k[2:] for k in r["run"][0][5::2]], r["run"][0][6::2]), id="cim-otlp", type="opentelemetry")]
r = t.cluster_telemetry(T, S, S[0], [hook], [])
print(json.dumps(r["lines"]))
print(json.dumps(r["run"]))
# disabled, the matcher pointed elsewhere: set to the webhook, enabled
r = t.cluster_telemetry(T, S, S[0], [hook], [{"name": "cim-events-all", "target": ["mail-to-root"], "disable": 1}])
print(json.dumps(r["run"]))'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[0]}" = '[["+", "notification matcher cim-events-all: every notification to cim-events"]]' ]
  [ "${lines[1]}" = '[["pvesh", "create", "/cluster/notifications/matchers", "--name", "cim-events-all", "--target", "cim-events", "--comment", "cim"]]' ]
  [ "${lines[2]}" = '[["pvesh", "set", "/cluster/notifications/matchers/cim-events-all", "--target", "cim-events", "--disable", "0"]]' ]
  # the collector does not answer: no metric server made or set (PVE tests the connection, even a
  # disabled one's), a note and not a problem; the webhook and matcher made all the same
  telemetry_py '
r = t.cluster_telemetry(T, [], {}, [], [], False)
print(json.dumps([[l[0] + " " + l[1].split(":")[0] for l in r["lines"]], r["problems"] == [w for _, w in r["lines"]]]))
print(json.dumps([c[2] for c in r["run"]]))
print(r["notes"][0])
S = [{"id": "cim-otlp", "type": "opentelemetry", "disable": 1}]
C = dict(S[0], **t.want_server(T))
r = t.cluster_telemetry(T, S, C, [], [], reachable=False)
print(json.dumps([c[:3] for c in r["run"]]), r["notes"][0].split(": ")[-1])
r = t.cluster_telemetry(T, S, C, [], [], reachable=True)
print(json.dumps(r["run"][0]))
S = [{"id": "cim-otlp", "type": "opentelemetry"}]
r = t.cluster_telemetry(T, S, dict(S[0], **t.want_server(T)), [], [], reachable=False)
print(json.dumps([c[2] for c in r["run"]]), len(r["notes"]))'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[0]}" = '[["+ notification webhook cim-events", "+ notification matcher cim-events-all"], true]' ]
  [ "${lines[1]}" = '["/cluster/notifications/endpoints/webhook", "/cluster/notifications/matchers"]' ]
  [ "${lines[2]}" = "metric server cim-otlp waits for the site's telemetry (10.40.0.1:4318 does not answer from the cluster; PVE tests the connection on create and set): the next cim cluster apply makes it" ]
  [ "${lines[3]}" = '[["pvesh", "create", "/cluster/notifications/endpoints/webhook"], ["pvesh", "create", "/cluster/notifications/matchers"]] the next cim cluster apply sets it' ]
  [ "${lines[4]}" = '["pvesh", "set", "/cluster/metrics/server/cim-otlp", "--disable", "0"]' ]
  # as declared and enabled: nothing to say, reachable or not
  [ "${lines[5]}" = '["/cluster/notifications/endpoints/webhook", "/cluster/notifications/matchers"] 0' ]
}

@test "the cluster's play: the metric server and webhook through one member, changed never in a check run or a verify; verified" {
  local p="$CIM_LIB/ansible/playbooks/cluster.yml" r="$CIM_LIB/ansible/roles/cluster/tasks/telemetry.yml"
  [ "$(yq '.[6].tasks[0]["ansible.builtin.include_role"].tasks_from' "$p")" = telemetry ]
  [ "$(yq '.[6].tasks[0].when | contains(["inventory_hostname == cluster_plan.via"])' "$p")" = true ]
  [ "$(yq '.[6].tasks[0].when[1]' "$p")" = "not ansible_check_mode or cluster_plan.state in ['matches', 'join']" ]
  [ "$(yq '.[-1]["ansible.builtin.import_playbook"]' "$p")" = verify.yml ]
  # the one task that changes a thing runs the filter's pvesh commands, never in a check run or a verify
  [ "$(yq '[.[] | select(.["ansible.builtin.command"].argv)] | length' "$r")" -eq 1 ]
  [ "$(yq '.[] | select(.["ansible.builtin.command"].argv) | .when | contains(["not ansible_check_mode", "not (cluster_telemetry_verify | default(false) | bool)"])' "$r")" = true ]
  [ "$(yq '.[] | select(.["ansible.builtin.command"].argv) | .["ansible.builtin.command"].argv' "$r")" = "{{ item }}" ]
  # verify.yml: on the first member, the filter's problems asserted
  [ "$(yq '.[-1].tasks[] | select(.["ansible.builtin.include_role"].tasks_from == "telemetry") | .vars.cluster_telemetry_verify' "$CIM_LIB/ansible/playbooks/verify.yml")" = true ]
  [ "$(yq '.[] | select(.name == "The metric server and the webhook as the site'"'"'s telemetry declares them") | has("ansible.builtin.assert")' "$r")" = true ]
}

@test "verify.yml: replication and HA checked when either is declared, replication a mapping (a boolean conditional; real Ansible)" {
  local v="$CIM_LIB/ansible/playbooks/verify.yml" venv cols c
  c="$(yq '.[] | select(.hosts == "cim_cluster") | .tasks[] | select(.name == "Replication healthy, HA running") | .when[1]' "$v")"
  [ "$c" = "(cluster_declared.replication | default(false)) is truthy or (cluster_declared.ha | default(false)) is truthy" ]
  test_venv
  venv="$REPLY" cols="$TEST_COLLECTIONS"
  [[ -x "$venv/bin/ansible-playbook" ]] || skip "no cim venv at $venv (cim setup, or CIM_TEST_VENV)"
  printf -- '- hosts: localhost\n  gather_facts: false\n  tasks:\n    - ansible.builtin.debug: {msg: "checked {{ n }}"}\n      when: %s\n' "$c" > "$BATS_TEST_TMPDIR/p.yml"
  export ANSIBLE_CONFIG="$CIM_LIB/ansible/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" PYTHONDONTWRITEBYTECODE=1 PYTHONWARNINGS=ignore
  local d n
  for d in '{"n": 1, "cluster_declared": {"replication": {"schedule": "*/15"}, "ha": false}}' '{"n": 2, "cluster_declared": {"replication": null, "ha": true}}' \
           '{"n": 3, "cluster_declared": {"replication": null, "ha": false}}' '{"n": 4, "cluster_declared": {}}'; do
    run "$venv/bin/ansible-playbook" -i localhost, -e ansible_connection=local -e "ansible_python_interpreter=$venv/bin/python" -e "$d" "$BATS_TEST_TMPDIR/p.yml" </dev/null
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    n="$(yq -p=json .n <<< "$d")"
    if (( n <= 2 )); then [[ "$output" == *"checked $n"* ]]; else [[ "$output" != *"checked"* ]]; fi
  done
}

@test "cluster plan: the metric server and webhook from the check run, beside the guests'; taking them away is a - line" {
  telemetry_site
  observed '{"state": "matches", "name": "rws-lab", "create": false, "join": [], "via": "node2", "differences": []}'
  printf '%s\n' '{"lines": [["+", "metric server cim-otlp: OpenTelemetry to 172.31.1.102:4318/v1/metrics, every node'"'"'s"], ["+", "notification webhook cim-events: every notification to VictoriaLogs (http://172.31.1.102:9428/insert/jsonline)"]], "notes": []}' > "$BATS_TEST_TMPDIR/telemetry.json"
  export STUB_TELEMETRY="$BATS_TEST_TMPDIR/telemetry.json"
  run "$CIM" cluster plan
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  plan_lines
  [ "${#PL[@]}" -eq 2 ]
  [[ "${PL[0]}" == "+ cluster"*"metric server cim-otlp: OpenTelemetry to 172.31.1.102:4318/v1/metrics, every node's" ]]
  [[ "${PL[1]}" == "+ cluster"*"notification webhook cim-events: every notification to VictoriaLogs"* ]]
  [ -f "$HOME/.cache/cim/sites/sg/cluster/telemetry.json" ]
  printf '%s\n' '{"lines": [["-", "metric server cim-otlp: the site'"'"'s telemetry is no longer pcm-telemetry"]], "notes": []}' > "$BATS_TEST_TMPDIR/telemetry.json"
  run "$CIM" cluster plan
  [[ "$output" == *"0 to create, 0 to change, 1 to destroy"* ]]
  run "$CIM" cluster apply
  [ "$status" -eq 64 ]
  # a check run that leaves none says nothing of it
  unset STUB_TELEMETRY
  run "$CIM" cluster plan
  [[ "$output" != *"metric server"* ]]
  [ ! -e "$HOME/.cache/cim/sites/sg/cluster/telemetry.json" ]
}

@test "cluster plan: local storage's content types from the check run (anfs-gdchr); none to add, no line" {
  telemetry_site
  observed '{"state": "matches", "name": "rws-lab", "create": false, "join": [], "via": "node2", "differences": []}'
  printf '%s\n' '{"lines": [["~", "storage local: content + snippets, import (iso,vztmpl,backup -> iso,vztmpl,backup,snippets,import)"]], "notes": []}' > "$BATS_TEST_TMPDIR/storage.json"
  export STUB_STORAGE="$BATS_TEST_TMPDIR/storage.json"
  run "$CIM" cluster plan
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  plan_lines
  [ "${#PL[@]}" -eq 1 ]
  [[ "${PL[0]}" == "~ cluster"*"storage local: content + snippets, import (iso,vztmpl,backup -> iso,vztmpl,backup,snippets,import)" ]]
  [[ "$output" == *"0 to create, 1 to change, 0 to destroy"* ]]
  printf '%s\n' '{"lines": [], "notes": []}' > "$BATS_TEST_TMPDIR/storage.json"
  run "$CIM" cluster plan
  [[ "$output" == *"No changes."* ]]
  # the play: once, through the plan's via (the cluster's storage.cfg), and in verify
  [ "$(yq '.[] | select(.name | test("local storage")) | .tasks[0] | [.["ansible.builtin.include_role"].tasks_from, .when[0]] | join(" ")' "$CIM_LIB/ansible/playbooks/cluster.yml")" = "storage inventory_hostname == cluster_plan.via" ]
  [ "$(yq '.[] | .tasks[]? | select(.name | test("local storage allows")) | .vars.cluster_storage_verify' "$CIM_LIB/ansible/playbooks/verify.yml")" = true ]
}

@test "the cluster's local storage tasks run: snippets and import added through fake pvesh, what it allows kept; then no change; verify; a check run sets nothing" {
  local venv cols ans
  test_venv
  venv="$REPLY" cols="$TEST_COLLECTIONS"
  [[ -x "$venv/bin/ansible-playbook" ]] || skip "no cim venv at $venv (cim setup, or CIM_TEST_VENV)"
  ans="$CIM_LIB/ansible"
  mkdir -p "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/state/cluster"
  ln -s "$BATS_TEST_DIRNAME/fake-pvesh.py" "$BATS_TEST_TMPDIR/bin/pvesh"
  printf -- '- hosts: localhost\n  gather_facts: false\n  tasks:\n    - ansible.builtin.include_role: {name: cluster, tasks_from: storage}\n' > "$BATS_TEST_TMPDIR/p.yml"
  export ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" ANSIBLE_ROLES_PATH="$ans/roles" PYTHONDONTWRITEBYTECODE=1 PYTHONWARNINGS=ignore
  export FAKE_PVESH_STATE="$BATS_TEST_TMPDIR/pvesh.json" CIM_STATE="$BATS_TEST_TMPDIR/state" PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  local -a argv=("$venv/bin/ansible-playbook" -i localhost, -e ansible_connection=local -e "ansible_python_interpreter=$venv/bin/python" "$BATS_TEST_TMPDIR/p.yml")
  # a node's default: iso,vztmpl,backup
  run "${argv[@]}" -e cluster_storage_verify=true </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"storage local allows iso,vztmpl,backup, and cim's kinds need snippets, import"* ]]
  run "${argv[@]}" --check </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq -p=json -o=json -r '.lines[0][0] + " " + .lines[0][1]' "$CIM_STATE/cluster/storage.json")" = "~ storage local: content + snippets, import (iso,vztmpl,backup -> iso,vztmpl,backup,snippets,import)" ]
  ! grep -q '^set' "$FAKE_PVESH_STATE.calls"
  run "${argv[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(grep -c '^set /storage/local' "$FAKE_PVESH_STATE.calls")" -eq 1 ]
  [ "$(yq -p=json -o=json -r '.storage.local.content' "$FAKE_PVESH_STATE")" = "iso,vztmpl,backup,snippets,import" ]
  # again: nothing to do
  : > "$FAKE_PVESH_STATE.calls"
  run "${argv[@]}" </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"changed=0"* ]]
  ! grep -q '^set' "$FAKE_PVESH_STATE.calls"
  [ "$(yq -p=json -o=json -I0 '.lines' "$CIM_STATE/cluster/storage.json")" = '[]' ]
  run "${argv[@]}" -e cluster_storage_verify=true </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"storage local allows snippets, import"* ]]
  # pve1's, set by hand in another order with more: kept as it is
  yq -i -p=json -o=json '.storage.local.content = "import,iso,snippets,vztmpl,backup,rootdir"' "$FAKE_PVESH_STATE"
  : > "$FAKE_PVESH_STATE.calls"
  run "${argv[@]}" </dev/null
  [ "$status" -eq 0 ]
  ! grep -q '^set' "$FAKE_PVESH_STATE.calls"
}

@test "the hosts' telemetry agents: Debian's node_exporter on the target address, journal-upload to VictoriaLogs; checked by verify" {
  local s="$CIM_LIB/ansible/playbooks/site.yml" v="$CIM_LIB/ansible/playbooks/host-verify.yml" r="$CIM_LIB/ansible/roles/telemetry_agents"
  [ "$(yq '.[] | select(.name == "Telemetry agents") | [.hosts, .become, .roles[0]] | join(" ")' "$s")" = "debian:proxmox true telemetry_agents" ]
  # before the checks, which are last
  [ "$(yq '.[-1]["ansible.builtin.import_playbook"]' "$s")" = host-verify.yml ]
  [ "$(yq '.[] | select(.name == "Telemetry agents") | .tags[0]' "$s")" = telemetry ]
  [ "$(yq '.telemetry_packages | join(" ")' "$r/defaults/main.yml")" = "prometheus-node-exporter systemd-journal-remote" ]
  grep -q 'line: .ARGS="--web.listen-address={{ target_ip }}:{{ telemetry_node_exporter_port }}"' "$r/tasks/main.yml"
  grep -qx '          URL=http://{{ cim_telemetry.address }}:{{ cim_telemetry.vl_http_port }}/insert/journald' "$r/tasks/main.yml"
  grep -q 'dest: /etc/systemd/journal-upload.conf.d/cim.conf' "$r/tasks/main.yml"
  # nothing when the site declares no telemetry
  [ "$(yq '.[] | select(has("block")) | .when' "$r/tasks/main.yml")" = "cim_telemetry.address | default('') | length > 0" ]
  [ "$(yq '.cim_telemetry' "$r/defaults/main.yml")" = '{}' ]
  # verify: the services active, node_exporter answering, journal-upload's target
  [ "$(yq '.[] | select(.name | test("telemetry agents")) | .tasks[0]["ansible.builtin.include_role"].tasks_from' "$v")" = verify ]
  grep -q 'systemctl, is-active, prometheus-node-exporter, systemd-journal-upload' "$r/tasks/verify.yml"
}

# --- NFS mounts: a Debian host's mounts of the NAS's shares (roles/nfs_mounts, sh/mounts.sh) ---

@test "nfs mounts: the NAS's shares resolved from services.yml (storage_address, the pool), a host's in its fingerprint, every play gets them" {
  telemetry_site
  cat >> "$SITES/sg/services.yml" <<'YML'
nas:
  kind: truenas
  address: node3
  pool: {name: tank}
  shares: {snapshots: {storage: false}}
other:
  kind: truenas
  address: node3
  pool: {name: big}
YML
  lib 'cim_site sg; cim_nfs_shares_json'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # no storage_address: the address, a host's name made its target_ip; no shares: the default two
  [ "$output" = '{"nas/snapshots":{"server":"172.31.1.103","export":"/mnt/tank/snapshots"},"other/backups":{"server":"172.31.1.103","export":"/mnt/big/backups"},"other/iso":{"server":"172.31.1.103","export":"/mnt/big/iso"}}' ]
  yq -i '.nas.storage_address = "10.41.0.20"' "$SITES/sg/services.yml"
  lib 'cim_site sg; cim_nfs_shares_json'
  [ "$(yq -p=json -r '."nas/snapshots".server' <<< "$output")" = 10.41.0.20 ]
  # a host's fingerprint: the shares it mounts, resolved; "-" without
  lib 'cim_site sg; cim_nfs_mounts_host_fp node2'
  [ "$output" = - ]
  yq -i '.all.hosts.node2.nfs_mounts = {"/mnt/nas/snapshots": "nas/snapshots", "/mnt/x": "10.0.0.9:/x"}' "$SITES/sg/inventory/hosts.yml"
  lib 'cim_site sg; cim_nfs_mounts_host_fp node2'
  [ "$output" = '{"/mnt/nas/snapshots":{"server":"10.41.0.20","export":"/mnt/tank/snapshots"},"/mnt/x":"10.0.0.9:/x"}' ]
  # the NAS's storage address moved: node2 changed, node3 (no mounts) not
  ok_record hosts node2
  ok_record hosts node3
  fp_state hosts node2 node3
  [ "$output" = $'node2 same\nnode3 same' ]
  yq -i '.nas.storage_address = "10.41.0.21"' "$SITES/sg/services.yml"
  fp_state hosts node2 node3
  [ "$output" = $'node2 changed\nnode3 same' ]
  # every play gets them; the line to run by hand says so
  run "$CIM" host apply node2 -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(grep -A1 -x 'ARG -e' "$HOME/ansible-run" | grep -c "^ARG @$(STATE_SG)/nfs-shares.json$")" -eq 1 ]
  [ "$(yq -p=json -r '.cim_nfs_shares."nas/snapshots".server' "$(STATE_SG)/nfs-shares.json")" = 10.41.0.21 ]
  run "$CIM" host show node2
  [[ "$output" == *"-e @~/.local/state/cim/sites/sg/nfs-shares.json "*"/playbooks/site.yml -l node2"* ]]
  # none: {}
  printf '{}\n' > "$SITES/sg/services.yml"
  lib 'cim_site sg; cim_nfs_shares_json'
  [ "$output" = '{}' ]
}

@test "nfs mounts: a play of their own after the agents, checked by verify; rpcbind masked before nfs-common" {
  local s="$CIM_LIB/ansible/playbooks/site.yml" v="$CIM_LIB/ansible/playbooks/host-verify.yml" r="$CIM_LIB/ansible/roles/nfs_mounts"
  [ "$(yq '.[] | select(.name == "NFS mounts") | [.hosts, .become, .roles[0], .tags[0]] | join(" ")' "$s")" = "debian:proxmox true nfs_mounts nfs_mounts" ]
  [ "$(yq '[.[].name] | join(",")' "$s" | grep -o 'Telemetry agents,NFS mounts,The checks')" = "Telemetry agents,NFS mounts,The checks" ]
  [ "$(yq '.[] | select(.name | test("NFS mounts")) | .tasks[0]["ansible.builtin.include_role"] | [.name, .tasks_from] | join(" ")' "$v")" = "nfs_mounts verify" ]
  yq '[.[0].block[].name] | join(",")' "$r/tasks/main.yml" | grep -q 'rpcbind masked (NFSv4 alone),.*,The NFS client (nfs-common)'
  [ "$(yq '.nfs_mounts_masked | join(" ")' "$r/defaults/main.yml")" = "rpcbind.service rpcbind.socket" ]
  [ "$(yq '.nfs_mounts_opts' "$r/defaults/main.yml")" = "_netdev,nofail,x-systemd.automount" ]
  [ "$(yq '.nfs_mounts_fstype' "$r/defaults/main.yml")" = nfs4 ]
  # the skeleton says how
  grep -q 'nfs_mounts' "$CIM_LIB/skel/site/inventory/hosts.yml"
  grep -q 'storage: false, networks: \[10.41.0.1/32\], mapall:' "$CIM_LIB/skel/site/services.yml"
}

# The nfs_mounts role run for real on this machine (become off), its fstab and mount points in
# the test's directory; stand-ins for systemctl (rpcbind: $T/masked), dpkg-query ($T/installed),
# mount and findmnt ($T/mounted: "<path> <source>"), ss ($T/listen-111) and mktemp ($T/nowrite).
# NM the vars file, PLAY the command line (-e tf=main|verify)
nfs_mounts_play() {
  local venv cols ans
  test_venv
  venv="$REPLY" cols="$TEST_COLLECTIONS"
  [[ -x "$venv/bin/ansible-playbook" ]] || skip "no cim venv at $venv (cim setup, or CIM_TEST_VENV)"
  ans="$CIM_LIB/ansible"
  T="$BATS_TEST_TMPDIR" NM="$BATS_TEST_TMPDIR/nm.json"
  mkdir -p "$T/bin"
  cat > "$T/bin/systemctl" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$T/systemctl-calls"
case "\$1" in
  is-enabled) shift; for u in "\$@"; do if grep -qx "\$u" "$T/masked" 2>/dev/null; then echo masked; else echo enabled; fi; done ;;
  mask) shift; for u in "\$@"; do [ "\$u" = --now ] || echo "\$u" >> "$T/masked"; done ;;
esac
SH
  cat > "$T/bin/dpkg-query" <<SH
#!/usr/bin/env bash
if [ -f "$T/installed" ]; then echo "nfs-common installed"; else echo "dpkg-query: no packages found matching nfs-common" >&2; exit 1; fi
SH
  cat > "$T/bin/mount" <<SH
#!/usr/bin/env bash
echo "mount \$*" >> "$T/mount-calls"
[ ! -f "$T/mount-fails" ] || { echo "mount.nfs4: access denied by server while mounting" >&2; exit 32; }
src="\$(awk -v p="\$1" '\$2 == p { print \$1 }' "$T/fstab")"
echo "\$1 \$src" >> "$T/mounted"
SH
  cat > "$T/bin/findmnt" <<SH
#!/usr/bin/env bash
p="\${@: -1}"
awk -v p="\$p" '\$1 == p { print "nfs4 " \$2 }' "$T/mounted" 2>/dev/null
SH
  printf '#!/bin/sh\ncat "%s/listen-111" 2>/dev/null; exit 0\n' "$T" > "$T/bin/ss"
  printf '#!/bin/sh\n[ ! -f "%s/nowrite" ] || { echo "mktemp: Permission denied" >&2; exit 1; }\nexec /usr/bin/mktemp "$@"\n' "$T" > "$T/bin/mktemp"
  chmod +x "$T"/bin/*
  printf '{"nfs_mounts": {"%s/mnt/nas/snapshots": "nas/snapshots"}, "nfs_mounts_fstab": "%s/fstab",
    "cim_nfs_shares": {"nas/snapshots": {"server": "10.41.0.20", "export": "/mnt/tank/snapshots"}}}\n' "$T" "$T" > "$NM"
  printf -- '- hosts: localhost\n  gather_facts: false\n  tasks:\n    - ansible.builtin.include_role: {name: nfs_mounts, tasks_from: "{{ tf }}"}\n' > "$T/p.yml"
  export ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" ANSIBLE_ROLES_PATH="$ans/roles" PYTHONDONTWRITEBYTECODE=1 PYTHONWARNINGS=ignore
  export PATH="$T/bin:$PATH"
  PLAY=("$venv/bin/ansible-playbook" -i localhost, -e ansible_connection=local -e "ansible_python_interpreter=$venv/bin/python"
    -e "@$NM" "$T/p.yml")
}

@test "nfs mounts' role runs: rpcbind masked, the fstab line, mounted, written to; idempotent; verify: mounted, writable, nothing on 111" {
  nfs_mounts_play
  local mp="$T/mnt/nas/snapshots"
  touch "$T/installed"
  # plan: what it would do, nothing done
  run "${PLAY[@]}" -e tf=main --check </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  flat
  [[ "$FLAT" == *"rpcbind.service, rpcbind.socket: enabled, enabled -> masked"* ]]
  [[ "$FLAT" == *"$mp: not mounted -> nfs4 10.41.0.20:/mnt/tank/snapshots"* ]]
  [ ! -e "$T/masked" ] && [ ! -e "$T/fstab" ] && [ ! -e "$T/mounted" ] && [ ! -d "$mp" ]
  # apply: masked, the mount point, the fstab line, mounted, written to
  run "${PLAY[@]}" -e tf=main </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(cat "$T/masked")" = $'rpcbind.service\nrpcbind.socket' ]
  grep -qx 'mask --now rpcbind.service rpcbind.socket' "$T/systemctl-calls"
  [ "$(awk '{print $1, $2, $3, $4, $5, $6}' "$T/fstab")" = "10.41.0.20:/mnt/tank/snapshots $mp nfs4 _netdev,nofail,x-systemd.automount 0 0" ]
  grep -qx 'daemon-reload' "$T/systemctl-calls"
  [ "$(cat "$T/mount-calls")" = "mount $mp" ] && [ -d "$mp" ]
  flat
  [[ "$FLAT" == *"$mp: nfs4 10.41.0.20:/mnt/tank/snapshots, writable"* ]]
  [ -z "$(ls -A "$mp")" ]
  # again: nothing changes
  : > "$T/systemctl-calls"
  run "${PLAY[@]}" -e tf=main </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"changed=0"* ]]
  [ "$(cat "$T/mount-calls")" = "mount $mp" ] && ! grep -q 'mask\|daemon-reload' "$T/systemctl-calls"
  run "${PLAY[@]}" -e tf=verify </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  flat
  [[ "$FLAT" == *"$mp mounted (nfs4) and writable; rpcbind masked, nothing on port 111"* ]]
  # each wrong, said: not mounted, not writable, rpcbind back, something on 111
  : > "$T/mounted"
  touch "$T/nowrite"
  printf 'rpcbind.socket\n' > "$T/masked"
  printf 'tcp LISTEN 0 4096 0.0.0.0:111 0.0.0.0:*\n' > "$T/listen-111"
  run "${PLAY[@]}" -e tf=verify </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"$mp is not nfs4 10.41.0.20:/mnt/tank/snapshots (not mounted); $mp: the account cannot write there; rpcbind.service, rpcbind.socket are enabled, masked, not masked; port 111 is listened on: tcp LISTEN 0 4096 0.0.0.0:111 0.0.0.0:*"* ]]
}

@test "nfs mounts' role refuses: a share services.yml does not have, a relative mount point; a mount that fails is said with what to do" {
  nfs_mounts_play
  touch "$T/installed"
  yq -i -p=json -o=json '.nfs_mounts = {"mnt/x": "nas/nope"}' "$NM"
  run "${PLAY[@]}" -e tf=main --check </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"nas/nope is not a share; mnt/x is not an absolute path; the shares services.yml has: nas/snapshots"* ]]
  # a server:/export is taken as it is
  T="$T" yq -i -p=json -o=json '.nfs_mounts = {(strenv(T) + "/mnt/y"): "10.0.0.9:/srv/y"}' "$NM"
  touch "$T/mount-fails"
  run "${PLAY[@]}" -e tf=main </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"$T/mnt/y: not mounted (nothing, not nfs4 10.0.0.9:/srv/y: mount.nfs4: access denied by server while mounting): is the share there and open to this host?)"* ]]
  grep -q "^10.0.0.9:/srv/y $T/mnt/y nfs4" "$T/fstab"
  # none declared: nothing done
  yq -i -p=json -o=json '.nfs_mounts = {}' "$NM"
  rm -f "$T/systemctl-calls"
  run "${PLAY[@]}" -e tf=main </dev/null
  [ "$status" -eq 0 ] && [ ! -e "$T/systemctl-calls" ]
  run "${PLAY[@]}" -e tf=verify </dev/null
  [ "$status" -eq 0 ]
}

# --- Resolvers: each Debian host resolves through the site's DNS (roles/resolvers) -------------

@test "the hosts' resolvers: a play of their own before the agents (apt needs names); checked by verify; apt's refresh fails when it fails" {
  local s="$CIM_LIB/ansible/playbooks/site.yml" v="$CIM_LIB/ansible/playbooks/host-verify.yml" r="$CIM_LIB/ansible/roles"
  [ "$(yq '.[] | select(.name == "Resolvers") | [.hosts, .become, .roles[0], .tags[0]] | join(" ")' "$s")" = "debian:proxmox true resolvers resolvers" ]
  [ "$(yq '[.[].name] | join(",")' "$s" | grep -o 'Resolvers,Telemetry agents')" = "Resolvers,Telemetry agents" ]
  [ "$(yq '.[] | select(.name | test("resolvers are the site")) | .tasks[0]["ansible.builtin.include_role"] | [.name, .tasks_from] | join(" ")' "$v")" = "resolvers verify" ]
  [ "$(yq '.resolvers_dns' "$r/resolvers/defaults/main.yml")" = "{{ lan_dns | default([]) }}" ]
  # both refreshes go through apt_refresh, and nothing tolerates a failed one any more
  [ "$(yq '.[] | select(has("block")) | .block[] | select(.name == "Refresh package lists") | .["ansible.builtin.include_role"].name' "$r/telemetry_agents/tasks/main.yml")" = apt_refresh ]
  [ "$(yq '.[] | select(.name == "Refresh package lists") | .["ansible.builtin.include_role"].name' "$r/bootstrap/tasks/debian.yml")" = apt_refresh ]
  ! grep -rn -A3 'apt-get update' "$r"/telemetry_agents "$r"/bootstrap | grep -q 'failed_when: false'
}

@test "a check run's plan line names the tasks that would change (cim_changed_tasks)" {
  cat > "$BATS_TEST_TMPDIR/log" <<'LOG'
TASK [resolvers : The site's resolvers, through Proxmox (would set)] ***********
changed: [pve1]
ok: [pve2]

TASK [telemetry_agents : The packages] *****************************************
changed: [pve1] => (item=x)
changed: [pve2]
changed: [pve1] => (item=y)
LOG
  lib "cim_changed_tasks '$BATS_TEST_TMPDIR/log' pve1"
  [ "$output" = "resolvers : The site's resolvers, through Proxmox (would set), telemetry_agents : The packages" ]
  lib "cim_changed_tasks '$BATS_TEST_TMPDIR/log' pve3"
  [ -z "$output" ]
  grep -q 'task(s) would change (approximate)${tasks:+: $tasks}' "$CIM_LIB/sh/cmd/layered.sh"
}

# The resolvers role run for real on this machine (become off), its files in the test's directory,
# stand-ins for pvesh (tests/fake-pvesh.py), dhcpcd and getent. RV the vars file (-e @), PLAY the
# command line; <tasks_from> main or verify
resolvers_play() {
  local venv cols ans
  test_venv
  venv="$REPLY" cols="$TEST_COLLECTIONS"
  [[ -x "$venv/bin/ansible-playbook" ]] || skip "no cim venv at $venv (cim setup, or CIM_TEST_VENV)"
  ans="$CIM_LIB/ansible"
  T="$BATS_TEST_TMPDIR" RV="$BATS_TEST_TMPDIR/rv.json"
  mkdir -p "$T/bin" "$T/hooks"
  ln -sf "$BATS_TEST_DIRNAME/fake-pvesh.py" "$T/bin/pvesh"
  printf '#!/bin/sh\nexit "${FAKE_GETENT_RC:-0}"\n' > "$T/bin/getent"
  # dhcpcd --rebind: each lease's resolv.conf, the isolated network's resolver unless dhcpcd.conf
  # says static domain_name_servers; none with nohook resolv.conf
  cat > "$T/bin/dhcpcd" <<'SH'
#!/bin/sh
echo "dhcpcd $*" >> "$FAKE_DHCPCD_RESOLV.calls"
! grep -qx 'nohook resolv.conf' "$FAKE_DHCPCD_CONF" || exit 0
ns="$(sed -n 's/^static domain_name_servers=//p' "$FAKE_DHCPCD_CONF")"
{ echo "# Generated by dhcpcd"; for n in ${ns:-10.41.0.1}; do echo "nameserver $n"; done; } > "$FAKE_DHCPCD_RESOLV"
SH
  chmod +x "$T/bin/getent" "$T/bin/dhcpcd"
  printf -- '- hosts: localhost\n  gather_facts: false\n  tasks:\n    - ansible.builtin.include_role: {name: resolvers, tasks_from: "{{ tf }}"}\n' > "$T/p.yml"
  export ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" ANSIBLE_ROLES_PATH="$ans/roles" PYTHONDONTWRITEBYTECODE=1 PYTHONWARNINGS=ignore
  export FAKE_PVESH_STATE="$T/pvesh.json" FAKE_PVESH_RESOLV="$T/resolv.conf" FAKE_DHCPCD_CONF="$T/dhcpcd.conf"
  export FAKE_DHCPCD_RESOLV="$T/resolv.conf" PATH="$T/bin:$PATH"
  PLAY=("$venv/bin/ansible-playbook" -i localhost, -e ansible_connection=local -e "ansible_python_interpreter=$venv/bin/python"
    -e "@$RV" "$T/p.yml")
}

# The vars: <os> <role> <target_ip> <mode>, the site's lan_dns 10.40.0.1 and domain lab.internal
resolvers_vars() {
  printf '{"os": "%s", "role": "%s", "target_ip": "%s", "resolvers_mode": "%s", "lan_dns": ["10.40.0.1"], "site_domain": "lab.internal",
    "resolvers_resolv_conf": "%s", "resolvers_dhcpcd_conf": "%s", "resolvers_dhclient": "%s", "resolvers_dhclient_hook": "%s",
    "resolvers_dhclient_hook_old": "%s", "resolvers_dhclient_conf": "%s", "resolvers_wait": 5}\n' "$1" "$2" "$3" "$4" \
    "$T/resolv.conf" "$T/dhcpcd.conf" "$T/bin/dhclient" "$T/hooks/zz-cim-resolvers" "$T/hooks/cim-resolvers" "$T/dhclient.conf" > "$RV"
}

@test "resolvers on a Proxmox node: pvesh set /nodes/<node>/dns, the plan says it would; dhclient (its last hook, supersede) and dhcpcd (never rebound) leave the file; idempotent; verify" {
  resolvers_play
  resolvers_vars proxmox node 10.40.0.11 proxmox
  # what node2 found: the ring NIC's lease, the isolated storage network's resolver
  printf 'search lab.internal\nnameserver 10.41.0.1\n' > "$T/resolv.conf"
  printf '#!/bin/sh\n' > "$T/bin/dhclient"; chmod +x "$T/bin/dhclient"
  printf 'hostname\n' > "$T/dhcpcd.conf"
  # PVE 9's: resolved-enter, and cim 0.8's hook, which sorted before it (anfs-gibtt)
  printf 'make_resolv_conf() { resolvectl ...; }\n' > "$T/hooks/resolved-enter"
  printf 'make_resolv_conf() { :; }\n' > "$T/hooks/cim-resolvers"
  printf 'request subnet-mask;\n' > "$T/dhclient.conf"
  # verify first: the wrong resolver is said, and fails
  run "${PLAY[@]}" -e tf=verify </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"resolv.conf names 10.41.0.1, the site's are 10.40.0.1"* ]]
  # the plan: a check run changes nothing and says the task that would
  run "${PLAY[@]}" -e tf=main --check </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"through Proxmox (would set)"* && "$output" == *"changed=5"* ]]
  grep -qx 'nameserver 10.41.0.1' "$T/resolv.conf"
  [ ! -e "$T/hooks/zz-cim-resolvers" ] && [ -e "$T/hooks/cim-resolvers" ]
  # apply
  run "${PLAY[@]}" -e tf=main </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(cat "$T/resolv.conf")" = $'search lab.internal\nnameserver 10.40.0.1' ]
  grep -q "^set /nodes/$(hostname -s)/dns" "$FAKE_PVESH_STATE.calls"
  grep -qx 'make_resolv_conf() { :; }' "$T/hooks/zz-cim-resolvers"
  [ ! -e "$T/hooks/cim-resolvers" ]
  [ "$(ls "$T/hooks" | LC_ALL=C sort | tail -n1)" = zz-cim-resolvers ]
  grep -qx 'supersede domain-name-servers 10.40.0.1;' "$T/dhclient.conf"
  grep -qx 'supersede domain-search "lab.internal";' "$T/dhclient.conf"
  grep -qx 'request subnet-mask;' "$T/dhclient.conf"
  grep -qx 'nohook resolv.conf' "$T/dhcpcd.conf"
  # dhclient owns the interfaces: dhcpcd is never rebound (it would start, and write the file)
  [ ! -e "$T/resolv.conf.calls" ]
  # again: nothing changes, pvesh set is not run
  : > "$FAKE_PVESH_STATE.calls"
  run "${PLAY[@]}" -e tf=main </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"changed=0"* ]]
  ! grep -q '^set' "$FAKE_PVESH_STATE.calls"
  run "${PLAY[@]}" -e tf=main --check </dev/null
  [[ "$output" == *"changed=0"* ]]
  # verify passes; a lookup that fails is said
  run "${PLAY[@]}" -e tf=verify </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"resolves through 10.40.0.1 (proxmox); deb.debian.org resolves"* ]]
  [[ "$output" == *"dhclient leaves them (zz-cim-resolvers last; dhclient.conf supersedes)"* ]]
  # a hook that sorts after cim's, or no supersede, is said
  printf 'x\n' > "$T/hooks/zzz-other"
  run "${PLAY[@]}" -e tf=verify </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"dhclient's last enter hook is zzz-other"* ]]
  rm "$T/hooks/zzz-other"
  FAKE_GETENT_RC=2 run "${PLAY[@]}" -e tf=verify </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"deb.debian.org does not resolve"* ]]
}

@test "resolvers on a Debian host: dhcpcd's static resolvers and a rebind (not the file), or the file when nothing manages it; idempotent" {
  resolvers_play
  resolvers_vars debian node 10.40.0.12 dhcpcd
  printf 'hostname\nclientid\n' > "$T/dhcpcd.conf"
  printf '# Generated by dhcpcd\nnameserver 10.41.0.1\n' > "$T/resolv.conf"
  run "${PLAY[@]}" -e tf=main --check </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"changed=1"* ]]
  [ ! -e "$T/resolv.conf.calls" ]
  run "${PLAY[@]}" -e tf=main </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'static domain_name_servers=10.40.0.1' "$T/dhcpcd.conf"
  grep -qx 'static domain_search=lab.internal' "$T/dhcpcd.conf"
  grep -qx 'dhcpcd --rebind' "$T/resolv.conf.calls"
  [ "$(grep '^nameserver' "$T/resolv.conf")" = "nameserver 10.40.0.1" ]
  run "${PLAY[@]}" -e tf=main </dev/null
  [[ "$output" == *"changed=0"* ]]
  [ "$(grep -c rebind "$T/resolv.conf.calls")" -eq 1 ]
  run "${PLAY[@]}" -e tf=verify </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"(dhcpcd)"* ]]
  # nothing manages it: the file, cim's
  resolvers_vars debian node 10.40.0.12 file
  printf 'nameserver 10.41.0.1\n' > "$T/resolv.conf"
  run "${PLAY[@]}" -e tf=main </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(grep -v '^#' "$T/resolv.conf")" = $'search lab.internal\nnameserver 10.40.0.1' ]
  run "${PLAY[@]}" -e tf=main </dev/null
  [[ "$output" == *"changed=0"* ]]
}

@test "resolvers leave alone, and say so: the backplane, a host that is the site's resolver, a site with no lan_dns" {
  resolvers_play
  printf 'nameserver 127.0.0.53\n' > "$T/resolv.conf"
  resolvers_vars debian backplane 10.40.0.1 file
  run "${PLAY[@]}" -e tf=main </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"left as it is: its network is its own (the backplane)"* && "$output" == *"changed=0"* ]]
  resolvers_vars debian node 10.40.0.1 file
  run "${PLAY[@]}" -e tf=main </dev/null
  # (the callback quotes the message: site\''s)
  [[ "$output" == *"left as it is: it is one of the site"*"resolvers (10.40.0.1)"* ]]
  run "${PLAY[@]}" -e tf=verify </dev/null
  [ "$status" -eq 0 ]
  resolvers_vars debian node 10.40.0.12 file
  run "${PLAY[@]}" -e tf=main -e '{"lan_dns": []}' </dev/null
  [[ "$output" == *"left as it is: the site declares no lan_dns"* ]]
  [ "$(cat "$T/resolv.conf")" = "nameserver 127.0.0.53" ]
}

@test "apt_refresh fails when apt update fails, with its first error; Proxmox's enterprise repository alone is tolerated; no lists is a failure" {
  resolvers_play
  mkdir -p "$T/lists"
  # apt-get update: FAKE_APT_OUT on stdout, exit FAKE_APT_RC
  printf '#!/bin/sh\nprintf "%%b" "$FAKE_APT_OUT"\nexit "${FAKE_APT_RC:-0}"\n' > "$T/bin/apt-get"
  chmod +x "$T/bin/apt-get"
  printf -- '- hosts: localhost\n  gather_facts: false\n  tasks:\n    - ansible.builtin.include_role: {name: apt_refresh}\n' > "$T/a.yml"
  local -a argv=("${PLAY[@]:0:${#PLAY[@]}-3}" -e "apt_refresh_lists=$T/lists" "$T/a.yml")
  # node2's: nothing resolves (apt says W: and exits 0), and no lists
  export FAKE_APT_OUT="Err:1 http://deb.debian.org/debian trixie InRelease\n  Temporary failure resolving 'deb.debian.org'\nW: Failed to fetch http://deb.debian.org/debian/dists/trixie/InRelease  Temporary failure resolving 'deb.debian.org'\nW: Some index files failed to download. They have been ignored, or old ones used instead.\n"
  run "${argv[@]}" </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"apt update failed: W: Failed to fetch http://deb.debian.org/debian/dists/trixie/InRelease  Temporary failure resolving 'deb.debian.org'"* ]]
  # the enterprise repository alone, with the lists there: tolerated
  : > "$T/lists/deb.debian.org_debian_dists_trixie_main_binary-amd64_Packages"
  export FAKE_APT_RC=100 FAKE_APT_OUT="Err:4 https://enterprise.proxmox.com/debian/pve trixie InRelease\n  401  Unauthorized\nE: Failed to fetch https://enterprise.proxmox.com/debian/pve/dists/trixie/InRelease  401  Unauthorized\nE: Some index files failed to download. They have been ignored, or old ones used instead.\n"
  run "${argv[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # apt content, but no lists: a failure all the same
  rm "$T/lists"/*
  export FAKE_APT_RC=0 FAKE_APT_OUT="Hit:1 http://deb.debian.org/debian trixie InRelease\n"
  run "${argv[@]}" </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"apt update failed: no package lists in $T/lists (apt-get update exited 0)"* ]]
}

@test "pcm-telemetry: a playbook kind; plan, apply and verify through it; the receiver it publishes; destroy refused" {
  telemetry_site
  ok_record cluster cluster
  printf '%s\n' '{"lines": [["~", "local.env: TELEMETRY_LISTEN=172.31.1.102"], ["~", "pcm up telemetry on node2: its settings changed"]], "notes": []}' > "$BATS_TEST_TMPDIR/plan.json"
  export STUB_PLAY_PLAN="$BATS_TEST_TMPDIR/plan.json"
  run "$CIM" kinds
  [[ "$output" == *$'pcm-telemetry\tpcm\'s telemetry on a host of the site'* && "$output" == *$'telemetry\tProxmox\'s metrics'* ]]
  run "$CIM" service plan telemetry
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  plan_lines
  [[ "${PL[0]}" == "~ service telemetry"*"local.env: TELEMETRY_LISTEN=172.31.1.102" ]]
  grep -q "kinds/pcm-telemetry/playbook.yml" "$HOME/ansible-run"
  [ "$(yq -p=json -o=json -I0 '.telemetry | [.kind, .address]' "$HOME/.cache/cim/sites/sg/runs/services/telemetry/site.json")" = '["pcm-telemetry","172.31.1.102"]' ]
  run "$CIM" service apply telemetry -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  run "$CIM" service test telemetry
  [ "$status" -eq 0 ]
  grep -qx 'ARG cim_verify=true' "$HOME/ansible-run"
  run "$CIM" service destroy telemetry
  [ "$status" -eq 1 ]
  [[ "$output" == *"service telemetry is a pcm-telemetry: cim does not destroy what it made"* ]]
}

@test "a playbook kind's run: what the entry keeps in its secrets is masked in the output and the run's log" {
  telemetry_site
  ok_record cluster cluster
  local sec="$(STATE_SG)/secrets/services/telemetry"
  mkdir -p "$sec" && chmod 700 "$sec"
  printf 'glsa_0123456789abcdef\n' > "$sec/grafana-token"
  printf 'Adm1nPassw0rdLong\n' > "$sec/grafana-admin-password"
  printf 'TASK [x]\nfatal: [node2]: FAILED! => {"msg": "curl -H Authorization: Bearer glsa_0123456789abcdef, Adm1nPassw0rdLong"}\nPLAY RECAP stub\n' > "$BATS_TEST_TMPDIR/out"
  STUB_OUTPUT="$BATS_TEST_TMPDIR/out" run "$CIM" service apply telemetry -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"Bearer <CIM_SECRET_GRAFANA_TOKEN>, <CIM_SECRET_GRAFANA_ADMIN_PASSWORD>"* ]]
  [[ "$output" != *glsa_0123456789abcdef* && "$output" != *Adm1nPassw0rdLong* ]]
  local log
  log="$(ls -t "$(STATE_SG)"/logs/runs/*services-telemetry-apply*.log | head -1)"
  grep -q 'Bearer <CIM_SECRET_GRAFANA_TOKEN>' "$log"
  ! grep -q -e glsa_0123456789abcdef -e Adm1nPassw0rdLong "$log"
}

# Ansible's output on one line (it folds a long message): FLAT
flat() {
  FLAT="$(tr '\n' ' ' <<< "$output" | tr -s ' ')"
}

# A file's permission bits, in octal (GNU's stat -c %a; BSD's stat differs: the real plays run
# on a Mac too)
file_mode() {
  python3 -c 'import os, sys; print(format(os.stat(sys.argv[1]).st_mode & 0o777, "o"))' "$1"
}

# The pcm-telemetry kind's playbook, run by Ansible for real against this machine as the site host:
# a fake pcm in the test's HOME, the fake telemetry's HTTP (tests/fake-telemetry.py). FAKE its
# directory, PLAY the ansible-playbook command line, ENTRY the run directory. With a socket's
# path, the fake answers on it too (Grafana's, GRAFANA_SOCKET)
pcm_telemetry_play() {
  local venv cols ans sock="${1:-}"
  test_venv
  venv="$REPLY" cols="$TEST_COLLECTIONS"
  [[ -x "$venv/bin/ansible-playbook" ]] || skip "no cim venv at $venv (cim setup, or CIM_TEST_VENV)"
  ans="$CIM_LIB/ansible"
  FAKE="$BATS_TEST_TMPDIR/fake" ENTRY="$BATS_TEST_TMPDIR/entry"
  mkdir -p "$FAKE/def" "$ENTRY" "$HOME/.local/bin" "$BATS_TEST_TMPDIR/linger" "$BATS_TEST_TMPDIR/secrets"
  chmod 700 "$BATS_TEST_TMPDIR/secrets"
  touch "$BATS_TEST_TMPDIR/linger/$(id -un)"
  printf 'version: 0.4.1\n' > "$FAKE/def/container.yml"
  python3 -B "$BATS_TEST_DIRNAME/fake-telemetry.py" "$FAKE" ${sock:+"$sock"} >/dev/null 2>&1 3>&- &
  FAKE_PID=$!
  local i
  for i in $(seq 100); do [ -f "$FAKE/port" ] && break; sleep 0.1; done
  [ -f "$FAKE/port" ] || { echo "the fake telemetry did not start"; false; }
  # pcm: path, ps --json (all five once up), up, exec (Grafana's password reset from local.env)
  cat > "$HOME/.local/bin/pcm" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$FAKE/pcm-calls"
case "\$1" in
  path) echo "$FAKE/def" ;;
  ps) if [ -f "$FAKE/up" ]; then echo '[{"service":"tempo"},{"service":"victoriametrics"},{"service":"victorialogs"},{"service":"otel-collector"},{"service":"grafana"}]'; else echo '[]'; fi ;;
  up) touch "$FAKE/up" ;;
  exec) sed -n 's/^GRAFANA_ADMIN_PASSWORD=//p' "$HOME/.config/pcm/containers/telemetry/local.env" > "$FAKE/grafana-password" ;;
esac
SH
  chmod +x "$HOME/.local/bin/pcm"
  cat > "$BATS_TEST_TMPDIR/hosts.yml" <<YML
all:
  hosts:
    node2: {target_ip: 127.0.0.1, os: debian, ansible_connection: local}
    pve1: {target_ip: 10.40.0.11, os: proxmox}
  children:
    debian: {hosts: {node2: {}}}
    proxmox: {hosts: {pve1: {}}}
YML
  local port
  port="$(cat "$FAKE/port")"
  printf '{"name": "telemetry", "kind": "pcm-telemetry", "host": "node2"}\n' > "$ENTRY/entry.json"
  printf '{"name": "sg", "hosts": {"node2": "127.0.0.1", "pve1": "10.40.0.11"}}\n' > "$ENTRY/site.json"
  printf '{"cim_telemetry": {"kind": "pcm-telemetry", "entry": "telemetry", "site": "sg", "host": "node2", "address": "127.0.0.1", "otlp_http_port": 4318, "vm_http_port": %s, "vl_http_port": %s, "grafana_port": %s, "graphite_port": 2003, "syslog_port": 1514}}\n' \
    "$port" "$port" "$port" > "$BATS_TEST_TMPDIR/telemetry.json"
  export ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" PYTHONDONTWRITEBYTECODE=1 PYTHONWARNINGS=ignore
  PLAY=("$venv/bin/ansible-playbook" -i "$BATS_TEST_TMPDIR/hosts.yml" -e "@$BATS_TEST_TMPDIR/telemetry.json"
    "$CIM_LIB/kinds/pcm-telemetry/playbook.yml" -e "entry_dir=$ENTRY" -e "secrets_dir=$BATS_TEST_TMPDIR/secrets"
    -e "tel_linger_dir=$BATS_TEST_TMPDIR/linger" -e "ansible_python_interpreter=$venv/bin/python")
}

@test "pcm-telemetry's play runs: local.env, the scrape file, pcm up, Grafana's password; idempotent; verify wants data from every host" {
  pcm_telemetry_play
  local env="$HOME/.config/pcm/containers/telemetry/local.env" scrape="$HOME/.local/share/pcm/volumes/telemetry/scrape.d/cim-sg.yml"
  printf 'MY_OWN=kept\nVM_RETENTION=1d\n' > "$BATS_TEST_TMPDIR/person.env"
  mkdir -p "${env%/*}" && cp "$BATS_TEST_TMPDIR/person.env" "$env"
  # plan: what it would do, nothing done, no secret made
  run "${PLAY[@]}" --check --diff </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq -p=json -r '.lines[] | .[0] + " " + .[1]' "$ENTRY/plan.json" | paste -sd'|' -)" = "~ local.env: TELEMETRY_LISTEN=127.0.0.1|~ local.env: GRAFANA_ANONYMOUS=false|~ local.env: TEMPO_RETENTION=168h|~ local.env: VM_RETENTION=90d|~ local.env: VL_RETENTION=30d|~ local.env: GRAFANA_ADMIN_PASSWORD (cim's, made once; never shown)|~ scrape.d/cim-sg.yml: node_exporter on node2, pve1|~ pcm up telemetry on node2: tempo, victoriametrics, victorialogs, otel-collector, grafana not running; its settings changed; its resource changed (none recorded -> 0.4.1)|~ grafana: the admin password set to cim's" ]
  cmp "$BATS_TEST_TMPDIR/person.env" "$env"
  [ ! -e "$scrape" ] && [ ! -e "$BATS_TEST_TMPDIR/secrets/grafana-admin-password" ]
  ! grep -qx 'up telemetry' "$FAKE/pcm-calls"
  # apply: the settings (the person's line kept), the scrape file, pcm up, Grafana's password set
  run "${PLAY[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'MY_OWN=kept' "$env" && grep -qx 'TELEMETRY_LISTEN=127.0.0.1' "$env" && grep -qx 'GRAFANA_ANONYMOUS=false' "$env" && grep -qx 'VM_RETENTION=90d' "$env"
  [ "$(file_mode "$env")" = 600 ] && [ "$(file_mode "$BATS_TEST_TMPDIR/secrets/grafana-admin-password")" = 600 ]
  [ "$(grep -c '^VM_RETENTION=' "$env")" -eq 1 ]
  grep -qx 'up telemetry' "$FAKE/pcm-calls"
  [ "$(cat "$FAKE/grafana-password")" = "$(cat "$BATS_TEST_TMPDIR/secrets/grafana-admin-password")" ]
  [ "$(yq '.[0].job_name + " " + (.[0].static_configs | map(.targets[0] + "=" + .labels.host) | join(","))' "$scrape")" = "cim-node 127.0.0.1:9100=node2,10.40.0.11:9100=pve1" ]
  [ "$(yq -p=json -r '.journald + " " + .syslog' "$ENTRY/outputs.json")" = "http://127.0.0.1:$(cat "$FAKE/port")/insert/journald 127.0.0.1:1514" ]
  # never the password in what it said
  [[ "$output" != *"$(cat "$BATS_TEST_TMPDIR/secrets/grafana-admin-password")"* ]]
  # again: nothing to do, pcm not started again
  : > "$FAKE/pcm-calls"
  run "${PLAY[@]}" --check </dev/null
  [ "$(yq -p=json -o=json -I0 '.lines' "$ENTRY/plan.json")" = '[]' ]
  run "${PLAY[@]}" </dev/null
  [ "$status" -eq 0 ]
  ! grep -qx 'up telemetry' "$FAKE/pcm-calls"
  [ "$(yq -p=json -r '.version' "$ENTRY/pcm-resource.json")" = 0.4.1 ]
  # a new resource (anfs-fmeta: telemetry 0.5.0, a new mount): a pcm up in the plan, made by apply, recorded
  printf 'version: 0.5.0\n' > "$FAKE/def/container.yml"
  printf 'services: {grafana: {volumes: [./grafana/dashboards:/d:ro]}}\n' > "$FAKE/def/compose.yml"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq -p=json -r '.lines[] | .[0] + " " + .[1]' "$ENTRY/plan.json")" = "~ pcm up telemetry on node2: its resource changed (0.4.1 -> 0.5.0)" ]
  ! grep -qx 'up telemetry' "$FAKE/pcm-calls"
  run "${PLAY[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'up telemetry' "$FAKE/pcm-calls"
  [ "$(yq -p=json -r '.version' "$ENTRY/pcm-resource.json")" = 0.5.0 ]
  run "${PLAY[@]}" --check </dev/null
  [ "$(yq -p=json -o=json -I0 '.lines' "$ENTRY/plan.json")" = '[]' ]
  # a file it mounts, the version the same
  mkdir -p "$FAKE/def/grafana" && echo x > "$FAKE/def/grafana/provider.yml"
  run "${PLAY[@]}" --check </dev/null
  [ "$(yq -p=json -r '.lines[] | .[1]' "$ENTRY/plan.json")" = "pcm up telemetry on node2: its resource changed (0.5.0: its files)" ]
  run "${PLAY[@]}" </dev/null
  : > "$FAKE/pcm-calls"
  # verify: no data yet from anyone; then pve1's push and both hosts' node_exporter and logs
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"no proxmox_node_* in the last 5 minutes from pve1"*"no node_* in the last 5 minutes from node2, pve1"*"no logs in the last 15 minutes from node2, pve1"* ]]
  printf '{"proxmox": ["pve1"], "node": ["node2", "pve1"], "logs": ["node2", "pve1.sg.rws.internal"]}\n' > "$FAKE/seen.json"
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  flat
  [[ "$FLAT" == *"proxmox_node_* from pve1; node_* from node2, pve1; logs from node2, pve1"* ]]
  # a setting changed by hand: verify says it, apply puts it back and starts it again
  sed 's/^GRAFANA_ANONYMOUS=false/GRAFANA_ANONYMOUS=true/' "$env" > "$env.new" && mv "$env.new" "$env" && chmod 600 "$env"
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"local.env: GRAFANA_ANONYMOUS=false"* ]]
  run "${PLAY[@]}" </dev/null
  grep -qx 'GRAFANA_ANONYMOUS=false' "$env" && grep -qx 'up telemetry' "$FAKE/pcm-calls"
}

@test "pcm-telemetry's play: a router's members (lan_agents) are scraped, and verify wants their node_* and logs" {
  pcm_telemetry_play
  local scrape="$HOME/.local/share/pcm/volumes/telemetry/scrape.d/cim-sg.yml"
  printf '{"name": "sg", "hosts": {"node2": "127.0.0.1", "pve1": "10.40.0.11"}, "lan_agents": [{"name": "router1", "address": "172.31.1.41", "port": 9100, "entry": "network/router"}]}\n' > "$ENTRY/site.json"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  yq -p=json -r '.lines[] | .[1]' "$ENTRY/plan.json" | grep -qx 'scrape.d/cim-sg.yml: node_exporter on node2, pve1, router1'
  run "${PLAY[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq '.[0].static_configs | map(.targets[0] + "=" + .labels.host + "/" + (.labels.cim_entry // "")) | join(",")' "$scrape")" = "127.0.0.1:9100=node2/,10.40.0.11:9100=pve1/,172.31.1.41:9100=router1/network/router" ]
  # the hosts' data, not the router's: verify names it, for node_* and for logs
  printf '{"proxmox": ["pve1"], "node": ["node2", "pve1"], "logs": ["node2", "pve1"]}\n' > "$FAKE/seen.json"
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"no node_* in the last 5 minutes from router1 "*"no logs in the last 15 minutes from router1 "* ]]
  printf '{"proxmox": ["pve1"], "node": ["node2", "pve1", "router1"], "logs": ["node2", "pve1", "router1"]}\n' > "$FAKE/seen.json"
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  flat
  [[ "$FLAT" == *"node_* from node2, pve1, router1; logs from node2, pve1, router1"* ]]
}

# grafana.socket true: the stand-ins the socket's tasks reach. tailscale (status: the host's
# tailnet name), tsm (serve list from $FAKE/served.json; serve apply serves serve.yml's unix:
# entries, recorded), sudo (runs the rest), pcm exec (the command, with the container's GF_* of
# the fake's socket: the service account's calls). SOCK the socket (a short path: a unix socket's
# is at most 104 bytes on a Mac), its dir 0700 with the account's group, as Grafana's; PLAY with
# the checks as this account (no become; the socket's owner this uid)
pcm_telemetry_socket_play() {
  SOCKDIR="$(mktemp -d /tmp/cim-sock.XXXXXX)"
  mkdir -m 700 "$SOCKDIR/grafana-run"
  chgrp "$(id -g)" "$SOCKDIR/grafana-run"
  SOCK="$SOCKDIR/grafana-run/grafana.sock"
  pcm_telemetry_play "$SOCK"
  # the real curl: the socket's checks reach the fake through it (the stand-in is Proxmox's API)
  rm -f "$STUBS/curl"
  for i in $(seq 50); do [ -S "$SOCK" ] && break; sleep 0.1; done
  cat > "$HOME/.local/bin/tailscale" <<'SH'
#!/usr/bin/env bash
[ "$1" = status ] && echo '{"BackendState": "Running", "Self": {"DNSName": "node2.example.ts.net."}}'
SH
  cat > "$HOME/.local/bin/tsm" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$FAKE/tsm-calls"
case "\$1 \$2" in
  "serve list") cat "$FAKE/served.json" 2>/dev/null || echo '[]' ;;
  "serve apply") yq -o=json -I0 '[to_entries | .[] | .value | to_entries | .[] | select(.value | test("^unix:")) | {"path": .key, "target": .value, "kind": "unix"}]' "\$HOME/.config/tailscale/serve.yml" > "$FAKE/served.json" ;;
esac
SH
  cat > "$HOME/.local/bin/sudo" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$FAKE/sudo-calls"
[ "\$1" = -n ] && shift
exec "\$@"
SH
  cat > "$HOME/.local/bin/pcm" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$FAKE/pcm-calls"
case "\$1" in
  path) echo "$FAKE/def" ;;
  ps) if [ -f "$FAKE/up" ]; then echo '[{"service":"tempo"},{"service":"victoriametrics"},{"service":"victorialogs"},{"service":"otel-collector"},{"service":"grafana"}]'; else echo '[]'; fi ;;
  up) touch "$FAKE/up" ;;
  exec) while [ "\$1" != -- ]; do shift; done; shift
        GF_SERVER_SOCKET="$SOCK" GF_AUTH_PROXY_HEADER_NAME=Tailscale-User-Login GF_SECURITY_ADMIN_USER=admin exec "\$@" ;;
esac
SH
  chmod +x "$HOME/.local/bin/tailscale" "$HOME/.local/bin/tsm" "$HOME/.local/bin/sudo" "$HOME/.local/bin/pcm"
  printf '{"name": "telemetry", "kind": "pcm-telemetry", "host": "node2", "grafana": {"socket": true}}\n' > "$ENTRY/entry.json"
  PLAY+=(-e tel_become=false -e "tel_socket_uid=$(id -u)" -e "tel_sock=$SOCK"
    -e "{\"tel_root_api_sockets\": [\"$SOCKDIR/podman.sock\", \"$SOCKDIR/docker.sock\"]}")
}

@test "pcm-telemetry's play, grafana.socket: local.env, serve.yml, tsm serve apply, the socket checked as root sees it, a token for the password" {
  pcm_telemetry_socket_play
  local env="$HOME/.config/pcm/containers/telemetry/local.env" serve="$HOME/.config/tailscale/serve.yml"
  local url=https://node2.example.ts.net/grafana/ token="$BATS_TEST_TMPDIR/secrets/grafana-token"
  mkdir -p "${serve%/*}"
  printf '# the ui\n443:\n  /: http://127.0.0.1:9292\n' > "$serve"
  cp "$serve" "$BATS_TEST_TMPDIR/serve.before"
  # plan: the socket's settings, serve.yml's entry, serve, the token; no password login or reset
  run "${PLAY[@]}" --check --diff </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  run yq -p=json -r '.lines[] | .[0] + " " + .[1]' "$ENTRY/plan.json"
  [[ "$output" == *"~ local.env: GRAFANA_SOCKET=true"*"~ local.env: GRAFANA_ROOT_URL=$url"*"~ local.env: GRAFANA_AUTH_PROXY=true"* ]] || { echo "$output"; false; }
  [[ "$output" == *"~ serve.yml: 443 /grafana -> unix:$SOCK"*"~ tsm serve apply on node2: /grafana -> unix:$SOCK (sudo)"*"~ grafana: cim's service-account token, made over the socket (kept in secrets, never shown)" ]]
  [[ "$output" != *"admin password set"* ]]
  cmp "$serve" "$BATS_TEST_TMPDIR/serve.before"
  [ ! -e "$token" ] && [ ! -e "$FAKE/tsm-calls" ] || ! grep -q 'serve apply' "$FAKE/tsm-calls"
  # apply: all of it; the person's serve entry and comment kept; the token cim's, never shown
  run "${PLAY[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'GRAFANA_SOCKET=true' "$env" && grep -qx "GRAFANA_ROOT_URL=$url" "$env" && grep -qx 'GRAFANA_AUTH_PROXY=true' "$env"
  [ "$(yq -r '.[443]["/grafana"] + " " + .[443]["/"]' "$serve")" = "unix:$SOCK http://127.0.0.1:9292" ]
  grep -qx '# the ui' "$serve"
  grep -qx 'serve apply' "$FAKE/tsm-calls" && grep -qx -- '-n true' "$FAKE/sudo-calls"
  [ "$(file_mode "$token")" = 600 ] && [[ "$(cat "$token")" == glsa_* ]]
  [[ "$output" != *"$(cat "$token")"* ]]
  [ "$(yq -p=json -r '.accounts | map(.name + "/" + .role) | join(",")' "$FAKE/accounts.json")" = cim/Viewer ]
  ! grep -q 'reset-admin-password' "$FAKE/pcm-calls"
  ! grep -q '^GET /api/user' "$FAKE/calls"
  [ "$(yq -p=json -r '.grafana + " " + .grafana_socket + " " + .grafana_token_file' "$ENTRY/outputs.json")" = "$url $SOCK $token" ]
  # again: nothing to do; no serve, no new account
  : > "$FAKE/tsm-calls"
  run "${PLAY[@]}" --check </dev/null
  [ "$(yq -p=json -o=json -I0 '.lines' "$ENTRY/plan.json")" = '[]' ]
  run "${PLAY[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  ! grep -qx 'serve apply' "$FAKE/tsm-calls"
  [ "$(yq -p=json -r '.next' "$FAKE/accounts.json")" = 2 ]
  # verify: the data, the socket, serve, and Grafana by the token
  printf '{"proxmox": ["pve1"], "node": ["node2", "pve1"], "logs": ["node2", "pve1"]}\n' > "$FAKE/seen.json"
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  flat
  [[ "$FLAT" == *"Grafana on its socket at $url, 1 dashboards by its token"* ]]
  # Grafana recreated (its database new): the token is refused; verify says so, apply makes another
  rm "$FAKE/accounts.json"
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"grafana: cim's service-account token, made over the socket"* ]]
  local was; was="$(cat "$token")"
  run "${PLAY[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(cat "$token")" != "$was" ]
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # the socket as root sees it: its mode, the dir's, its owner, a symlink
  chmod 660 "$SOCK"
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"the socket is mode 0660, not 0600"* ]]
  chmod 600 "$SOCK" && chmod 750 "$SOCKDIR/grafana-run"
  run "${PLAY[@]}" -e cim_verify=true -e tel_socket_uid=4242 </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"grafana-run is mode 0750, not 0700"*"the socket is owned by uid $(id -u), not Grafana's (4242)"* ]]
  chmod 700 "$SOCKDIR/grafana-run"
  ln -s "$SOCK" "$SOCKDIR/link.sock"
  run "${PLAY[@]}" -e cim_verify=true -e "tel_sock=$SOCKDIR/link.sock" </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"link.sock is a symlink, not the socket"* ]]
  # a root HTTP API socket on the host: refused, the plan too
  touch "$SOCKDIR/docker.sock"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"$SOCKDIR/docker.sock exists: a host that serves a unix: target must have no root HTTP API socket"* ]]
}

@test "pcm-telemetry's play, grafana: socket false is GRAFANA_SOCKET=false alone, and the password as before; a bad grafana refused" {
  pcm_telemetry_play
  printf '{"name": "telemetry", "kind": "pcm-telemetry", "host": "node2", "grafana": {"socket": false}}\n' > "$ENTRY/entry.json"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  run yq -p=json -r '.lines[] | .[1]' "$ENTRY/plan.json"
  [[ "$output" == *"local.env: GRAFANA_SOCKET=false"*"grafana: the admin password set to cim's" ]]
  [[ "$output" != *GRAFANA_ROOT_URL* && "$output" != *GRAFANA_AUTH_PROXY* && "$output" != *serve* && "$output" != *token* ]]
  printf '{"name": "telemetry", "kind": "pcm-telemetry", "host": "node2", "grafana": {"socket": "yes", "serve_path": "/grafana/"}}\n' > "$ENTRY/entry.json"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"grafana: takes socket (true or false), serve_path"* ]]
}

@test "pcm-telemetry's play refuses: a host that is not Debian, no pcm, telemetry older than 0.4.0" {
  pcm_telemetry_play
  printf '{"name": "telemetry", "kind": "pcm-telemetry", "host": "pve1"}\n' > "$ENTRY/entry.json"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"host: pve1 is not a host in hosts.yml with os debian"* ]]
  printf '{"name": "telemetry", "kind": "pcm-telemetry", "host": "node2"}\n' > "$ENTRY/entry.json"
  printf 'version: 0.3.0\n' > "$FAKE/def/container.yml"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"telemetry is 0.3.0, and cim needs 0.4.0 or later"* ]]
  rm "$HOME/.local/bin/pcm"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"has no pcm"* ]]
}

@test "pcm-openbao: a playbook kind; plan, apply and verify through it; destroy refused" {
  telemetry_site
  printf 'openbao: {kind: pcm-openbao, host: node2, snapshots: /mnt/nas/snapshots/openbao}\n' > "$SITES/sg/services.yml"
  ok_record cluster cluster
  printf '%s\n' '{"lines": [["~", "local.env: OPENBAO_LISTEN=172.31.1.102"], ["~", "pcm up openbao on node2: server, snapshots not running"]], "notes": []}' > "$BATS_TEST_TMPDIR/plan.json"
  export STUB_PLAY_PLAN="$BATS_TEST_TMPDIR/plan.json"
  run "$CIM" kinds
  [[ "$output" == *$'pcm-openbao\tpcm\'s OpenBao on a host of the site'* ]]
  run "$CIM" service plan openbao
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  plan_lines
  [[ "${PL[0]}" == "~ service openbao"*"local.env: OPENBAO_LISTEN=172.31.1.102" ]]
  grep -q "kinds/pcm-openbao/playbook.yml" "$HOME/ansible-run"
  run "$CIM" service apply openbao -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  run "$CIM" service test openbao
  [ "$status" -eq 0 ]
  grep -qx 'ARG cim_verify=true' "$HOME/ansible-run"
  run "$CIM" service destroy openbao
  [ "$status" -eq 1 ]
  [[ "$output" == *"service openbao is a pcm-openbao: cim does not destroy what it made"* ]]
}

# The pcm-openbao kind's playbook, run by Ansible for real against this machine as the site host:
# a fake pcm, systemctl and findmnt in the test's HOME, the fake OpenBao's TLS health
# (tests/fake-openbao.py, its CA where the container keeps it). FAKE its directory, SNAPS the
# snapshots directory, PLAY the ansible-playbook command line, ENTRY the run directory
pcm_openbao_play() {
  local venv cols ans
  test_venv
  venv="$REPLY" cols="$TEST_COLLECTIONS"
  [[ -x "$venv/bin/ansible-playbook" ]] || skip "no cim venv at $venv (cim setup, or CIM_TEST_VENV)"
  ans="$CIM_LIB/ansible"
  FAKE="$BATS_TEST_TMPDIR/fake" ENTRY="$BATS_TEST_TMPDIR/entry" SNAPS="$BATS_TEST_TMPDIR/nas/snapshots"
  mkdir -p "$FAKE/def" "$ENTRY" "$SNAPS" "$HOME/.local/bin" "$BATS_TEST_TMPDIR/linger" "$BATS_TEST_TMPDIR/secrets" \
    "$HOME/.local/share/pcm/volumes/openbao/state/tls"
  chmod 700 "$BATS_TEST_TMPDIR/secrets"
  touch "$BATS_TEST_TMPDIR/linger/$(id -un)"
  cp "$BATS_TEST_DIRNAME/fixtures/openbao-tls/ca.pem" "$HOME/.local/share/pcm/volumes/openbao/state/tls/ca.pem"
  python3 -B "$BATS_TEST_DIRNAME/fake-openbao.py" "$FAKE" >/dev/null 2>&1 3>&- &
  FAKE_PID=$!
  local i
  for i in $(seq 100); do [ -f "$FAKE/port" ] && break; sleep 0.1; done
  [ -f "$FAKE/port" ] || { echo "the fake openbao did not start"; false; }
  # pcm: path, ps --json (both once up), up, run (the drill: $FAKE/drill-rc)
  cat > "$HOME/.local/bin/pcm" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$FAKE/pcm-calls"
case "\$1" in
  path) echo "$FAKE/def" ;;
  ps) if [ -f "$FAKE/up" ]; then echo '[{"service":"server"},{"service":"snapshots"}]'; else echo '[]'; fi ;;
  up) touch "$FAKE/up" ;;
  run) rc=\$(cat "$FAKE/drill-rc" 2>/dev/null || echo 0)
       if [ "\$rc" = 0 ]; then echo "drill: openbao-x.snap restored into a fresh OpenBao"; else echo "openbao-pcm: the restore failed" >&2; fi
       exit "\$rc" ;;
esac
SH
  # systemctl --user is-enabled|enable podman-restart.service; findmnt -n -o FSTYPE --target <dir>
  cat > "$HOME/.local/bin/systemctl" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$FAKE/systemctl-calls"
case "\$2" in
  is-enabled) if [ -f "$FAKE/restart-enabled" ]; then echo enabled; else echo disabled; exit 1; fi ;;
  enable) touch "$FAKE/restart-enabled" ;;
esac
SH
  cat > "$HOME/.local/bin/findmnt" <<SH
#!/usr/bin/env bash
cat "$FAKE/fstype" 2>/dev/null || echo nfs4
SH
  chmod +x "$HOME/.local/bin/pcm" "$HOME/.local/bin/systemctl" "$HOME/.local/bin/findmnt"
  cat > "$BATS_TEST_TMPDIR/hosts.yml" <<YML
all:
  hosts:
    node2: {target_ip: 127.0.0.1, os: debian, ansible_connection: local}
    pve1: {target_ip: 10.40.0.11, os: proxmox}
  children:
    debian: {hosts: {node2: {}}}
    proxmox: {hosts: {pve1: {}}}
YML
  printf '{"name": "openbao", "kind": "pcm-openbao", "host": "node2", "port": %s, "names": ["node2"], "snapshots": "%s"}\n' \
    "$(cat "$FAKE/port")" "$SNAPS" > "$ENTRY/entry.json"
  printf '{"name": "sg", "hosts": {"node2": "127.0.0.1", "pve1": "10.40.0.11"}}\n' > "$ENTRY/site.json"
  export ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" PYTHONDONTWRITEBYTECODE=1 PYTHONWARNINGS=ignore
  PLAY=("$venv/bin/ansible-playbook" -i "$BATS_TEST_TMPDIR/hosts.yml"
    "$CIM_LIB/kinds/pcm-openbao/playbook.yml" -e "entry_dir=$ENTRY" -e "secrets_dir=$BATS_TEST_TMPDIR/secrets"
    -e "obo_linger_dir=$BATS_TEST_TMPDIR/linger" -e "ansible_python_interpreter=$venv/bin/python")
}

@test "pcm-openbao's play runs: local.env, podman-restart, pcm up, TLS health; idempotent; verify wants NFS, a fresh snapshot and the drill" {
  pcm_openbao_play
  local env="$HOME/.config/pcm/containers/openbao/local.env" port
  port="$(cat "$FAKE/port")"
  mkdir -p "${env%/*}" && printf 'MY_OWN=kept\n' > "$env"
  # plan: what it would do, nothing done
  run "${PLAY[@]}" --check --diff </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq -p=json -r '.lines[] | .[0] + " " + .[1]' "$ENTRY/plan.json" | paste -sd'|' -)" = "+ podman-restart.service enabled for $(id -un): OpenBao starts at boot|~ local.env: OPENBAO_LISTEN=127.0.0.1|~ local.env: OPENBAO_PORT=$port|~ local.env: OPENBAO_TLS_SANS=127.0.0.1,node2|~ local.env: OPENBAO_SNAPSHOT_DIR=$SNAPS|~ pcm up openbao on node2: server, snapshots not running; its settings changed; its resource changed (none recorded -> unversioned)" ]
  [ "$(cat "$env")" = MY_OWN=kept ] && [ ! -f "$FAKE/restart-enabled" ]
  ! grep -qx 'up openbao' "$FAKE/pcm-calls"
  # apply: the settings (the person's line kept), podman-restart enabled, pcm up, health over TLS
  run "${PLAY[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'MY_OWN=kept' "$env" && grep -qx "OPENBAO_SNAPSHOT_DIR=$SNAPS" "$env" && grep -qx 'OPENBAO_TLS_SANS=127.0.0.1,node2' "$env"
  [ "$(file_mode "$env")" = 600 ]
  grep -qx 'up openbao' "$FAKE/pcm-calls" && [ -f "$FAKE/restart-enabled" ]
  grep -qx 'GET /v1/sys/health' "$FAKE/calls"
  [ "$(yq -p=json -r '.address + " " + .snapshots' "$ENTRY/outputs.json")" = "https://127.0.0.1:$port $SNAPS" ]
  [[ "$(yq -p=json -r '.ca_cert' "$ENTRY/outputs.json")" == */pcm/volumes/openbao/state/tls/ca.pem ]]
  # again: nothing to do
  : > "$FAKE/pcm-calls"
  run "${PLAY[@]}" --check </dev/null
  [ "$(yq -p=json -o=json -I0 '.lines' "$ENTRY/plan.json")" = '[]' ]
  run "${PLAY[@]}" </dev/null
  [ "$status" -eq 0 ] && ! grep -qx 'up openbao' "$FAKE/pcm-calls"
  # verify: no snapshot yet; then a fresh one and the drill passes
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"no snapshot in $SNAPS"* ]]
  touch "$SNAPS/openbao-20261218T000000Z.snap"
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  flat
  [[ "$FLAT" == *"unsealed; 1 snapshots in $SNAPS (nfs4); drill: openbao-x.snap restored into a fresh OpenBao"* ]]
  grep -qx 'run openbao -s snapshots -- drill' "$FAKE/pcm-calls"
  # an automounted share (x-systemd.automount): findmnt lists autofs under the NFS mount on top
  printf 'autofs\nnfs4\n' > "$FAKE/fstype"
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  flat
  [[ "$FLAT" == *"1 snapshots in $SNAPS (nfs4)"* ]]
  # an old snapshot, a failed drill, a local directory, a sealed OpenBao: each said
  touch -d '3 days ago' "$SNAPS/openbao-20261218T000000Z.snap"
  echo 1 > "$FAKE/drill-rc" && echo ext4 > "$FAKE/fstype" && echo 503 > "$FAKE/health"
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"is on ext4, not NFS"*"answers 503, not 200"*"h old (every 24 h"*"the restore drill failed: openbao-pcm: the restore failed"* ]]
}

@test "pcm-openbao's play makes the snapshots directory on the NFS mount when it is missing (0700), not elsewhere; an automount's NFS read" {
  pcm_openbao_play
  printf '{"name": "openbao", "kind": "pcm-openbao", "host": "node2", "port": %s, "snapshots": "%s/openbao"}\n' \
    "$(cat "$FAKE/port")" "$SNAPS" > "$ENTRY/entry.json"
  printf 'autofs\nnfs4\n' > "$FAKE/fstype"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq -p=json -r '.lines[0] | .[0] + " " + .[1]' "$ENTRY/plan.json")" = "+ snapshots directory $SNAPS/openbao (0700, $(id -un)'s), on the NAS's share" ]
  [ ! -e "$SNAPS/openbao" ]
  run "${PLAY[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -d "$SNAPS/openbao" ] && [ "$(file_mode "$SNAPS/openbao")" = 700 ]
  grep -qx "OPENBAO_SNAPSHOT_DIR=$SNAPS/openbao" "$HOME/.config/pcm/containers/openbao/local.env"
  run "${PLAY[@]}" --check </dev/null
  [ "$(yq -p=json -o=json -I0 '.lines' "$ENTRY/plan.json")" = '[]' ]
}

@test "pcm-openbao's play refuses: a host that is not Debian, no snapshots path, a snapshots path that is not there, no pcm" {
  pcm_openbao_play
  printf '{"name": "openbao", "kind": "pcm-openbao", "host": "pve1", "snapshots": "/x"}\n' > "$ENTRY/entry.json"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"host: pve1 is not a host in hosts.yml with os debian"* ]]
  printf '{"name": "openbao", "kind": "pcm-openbao", "host": "node2"}\n' > "$ENTRY/entry.json"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"snapshots: the absolute path of the host's NFS mount"* ]]
  printf '{"name": "openbao", "kind": "pcm-openbao", "host": "node2", "snapshots": "%s/none"}\n' "$SNAPS" > "$ENTRY/entry.json"
  echo ext4 > "$FAKE/fstype"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"$SNAPS/none is not a directory"*"can write, nor on an NFS mount it can be made on"*"nfs_mounts"* ]]
  rm "$FAKE/fstype"
  rm "$HOME/.local/bin/pcm"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"has no pcm"* ]]
}

@test "pcm-dnsmasq: a playbook kind; plan, apply and verify through it; entries.json for it alone; destroy refused" {
  telemetry_site
  cat > "$SITES/sg/services.yml" <<'YML'
dns: {kind: pcm-dnsmasq, host: node2, listen: 172.31.1.102, upstream: [172.31.1.1]}
openbao: {kind: pcm-openbao, host: node2, names: [vault], snapshots: /mnt/nas/snapshots/openbao}
YML
  ok_record cluster cluster
  printf '%s\n' '{"lines": [["~", "dnsmasq.d/cim.conf: 4 names in sg.rws.internal, forwarding to 172.31.1.1, on 172.31.1.102:53"]], "notes": []}' > "$BATS_TEST_TMPDIR/plan.json"
  export STUB_PLAY_PLAN="$BATS_TEST_TMPDIR/plan.json"
  run "$CIM" kinds
  [[ "$output" == *$'pcm-dnsmasq\tpcm\'s dnsmasq on a host of the site, the site\'s DNS, its names from the inventory'* ]]
  run "$CIM" service plan dns
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  plan_lines
  [[ "${PL[0]}" == "~ service dns"*"dnsmasq.d/cim.conf: 4 names"* ]]
  grep -q "kinds/pcm-dnsmasq/playbook.yml" "$HOME/ansible-run"
  # its run directory has the services and network entries; another kind's has none
  local wd
  wd="$HOME/.cache/cim/sites/sg/runs/services/dns"
  [ "$(yq -p=json -r '.services.openbao.names[0] + " " + .services.dns.listen + " " + (.network | keys | length | tostring) + " " + (.lan_hosts | length | tostring)' "$wd/entries.json")" = "vault 172.31.1.102 0 0" ]
  run "$CIM" service plan openbao
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ ! -e "$HOME/.cache/cim/sites/sg/runs/services/openbao/entries.json" ]
  run "$CIM" service apply dns -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  run "$CIM" service test dns
  [ "$status" -eq 0 ]
  grep -qx 'ARG cim_verify=true' "$HOME/ansible-run"
  # another service's edit is the dns entry's change (its names come from it)
  run --separate-stderr "$CIM" service list
  [[ "$output" == *$'dns\tok'* ]] || { echo "$output"; false; }
  yq -i '.openbao.names = ["vault", "secrets"]' "$SITES/sg/services.yml"
  run --separate-stderr "$CIM" service list
  [[ "$output" == *$'dns\tchanged\tcim service plan dns'* ]] || { echo "$output"; false; }
  run "$CIM" service destroy dns
  [ "$status" -eq 1 ]
  [[ "$output" == *"service dns is a pcm-dnsmasq: cim does not destroy what it made"* ]]
}

# The pcm-dnsmasq kind's filters, plain Python: the site's names, in order, the first of a name
# winning; and cim.conf
dnsmasq_filter() {
  python3 -B -c '
import json, sys
sys.path.insert(0, sys.argv[1])
from dnsmasq_site import dnsmasq_records, dnsmasq_conf
site, entries = json.loads(sys.argv[2]), json.loads(sys.argv[3])
r = dnsmasq_records(site, entries)
if sys.argv[4] == "conf":
    print(dnsmasq_conf(r["records"], "10.40.0.2", ["10.40.0.1"], site["domain"]), end="")
else:
    for x in r["records"]: print(" ".join(x))
    for n in r["notes"]: print("NOTE " + n)
' "$CIM_LIB/kinds/pcm-dnsmasq/filter_plugins" "$1" "$2" "$3"
}

@test "pcm-dnsmasq's names: hosts, the VMs on the LAN, a router's shared address, services' listen, address and names; a second address noted; cim.conf" {
  local site entries
  site='{"domain": "lab.internal", "lan": {"cidr": "10.40.0.0/24", "dns": ["10.40.0.1"]}, "ip_blocks": {"routing": [40, 49]},
         "hosts": {"node2": "10.40.0.1", "pve1": "10.40.0.11", "pve2": "10.40.0.12"}}'
  entries='{"lan_hosts": [{"name": "router1", "address": "10.40.0.41", "entry": "network/router"}],
            "network": {"router": {"kind": "router"}, "legs": {"kind": "something"}},
            "services": {"dns": {"kind": "pcm-dnsmasq", "host": "node2", "listen": "10.40.0.2"},
                         "telemetry": {"kind": "pcm-telemetry", "host": "node2"},
                         "openbao": {"kind": "pcm-openbao", "host": "node2", "listen": "10.40.0.3", "names": ["node2", "vault", "bao.lab.internal", "x.example.com"]},
                         "nas": {"kind": "truenas", "address": "10.40.0.20", "storage_address": "10.41.0.20"},
                         "far": {"kind": "telemetry", "receiver": "bp1"}}}'
  run dnsmasq_filter "$site" "$entries" records
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(paste -sd'|' <<< "$output")" = "node2.lab.internal 10.40.0.1 hosts.yml|pve1.lab.internal 10.40.0.11 hosts.yml|pve2.lab.internal 10.40.0.12 hosts.yml|router1.lab.internal 10.40.0.41 network network/router|router.lab.internal 10.40.0.40 network router (its shared address)|dns.lab.internal 10.40.0.2 service dns|nas.lab.internal 10.40.0.20 service nas|openbao.lab.internal 10.40.0.3 service openbao|vault.lab.internal 10.40.0.3 service openbao|bao.lab.internal 10.40.0.3 service openbao|telemetry.lab.internal 10.40.0.1 service telemetry|NOTE service openbao: node2.lab.internal -> 10.40.0.3 left out: node2.lab.internal already names 10.40.0.1 (hosts.yml)|NOTE service openbao: x.example.com -> 10.40.0.3 is not a name and an IPv4 address dnsmasq can serve: left out" ]
  run dnsmasq_filter "$site" '{}' conf
  [ "$status" -eq 0 ]
  [ "$(grep -v '^#' <<< "$output" | paste -sd'|' -)" = "listen-address=10.40.0.2|bind-interfaces|no-resolv|no-hosts|domain-needed|domain=lab.internal|local=/lab.internal/|server=10.40.0.1|host-record=node2.lab.internal,10.40.0.1|host-record=pve1.lab.internal,10.40.0.11|host-record=pve2.lab.internal,10.40.0.12" ]
}

@test "pcm-dnsmasq's dnsq.py: who holds the port, named from /proc; A records asked of a server; no answer is null" {
  local proc="$BATS_TEST_TMPDIR/proc" d="$BATS_TEST_TMPDIR/fake" i
  mkdir -p "$proc/net" "$proc/1" "$proc/77" "$d"
  {
    echo '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode ref pointer drops'
    echo '  1: 0100280A:0035 00000000:0000 07 00000000:00000000 00:00000000 00000000     0        0 111 2 0000000000000000 0'
    echo '  2: 0200280A:0035 00000000:0000 07 00000000:00000000 00:00000000 00000000  '"$(id -u)"'        0 112 2 0000000000000000 0'
    echo '  3: 0100007F:0035 00000000:0000 07 00000000:00000000 00:00000000 00000000     0        0 113 2 0000000000000000 0'
  } > "$proc/net/udp"
  {
    echo '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode'
    echo '  1: 00000000:0035 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 114 1 0000000000000000 100 0 0 10 0'
    echo '  2: 00000000:0016 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 115 1 0000000000000000 100 0 0 10 0'
  } > "$proc/net/tcp"
  printf 'Name:\tdnsmasq\nUmask:\t0022\nState:\tS\nUid:\t0\t0\t0\t0\n' > "$proc/1/status"
  printf 'Name:\tsshd\nUid:\t0\t0\t0\t0\n' > "$proc/77/status"
  run python3 -B "$CIM_LIB/kinds/pcm-dnsmasq/dnsq.py" holders 10.40.0.1 53 --proc "$proc"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq -p=json -o=json -I0 '[.[] | [.proto, .address, .user, (.mine | tostring), (.processes | join(","))] | join(" ")]' <<< "$output")" = '["udp 10.40.0.1 root false dnsmasq,sshd","tcp 0.0.0.0 root false dnsmasq,sshd"]' ]
  run python3 -B "$CIM_LIB/kinds/pcm-dnsmasq/dnsq.py" holders 10.40.0.2 53 --proc "$proc"
  [ "$(yq -p=json -o=json -I0 '[.[] | .address + " " + (.mine | tostring)]' <<< "$output")" = '["10.40.0.2 true","0.0.0.0 false"]' ]
  # query: the fake answers as a cim.conf says
  printf 'local=/lab.internal/\nserver=10.40.0.1\nhost-record=pve1.lab.internal,10.40.0.11\n' > "$d/cim.conf"
  python3 -B "$BATS_TEST_DIRNAME/fake-dnsmasq.py" "$d" "$d/cim.conf" >/dev/null 2>&1 3>&- &
  FAKE_PID=$!
  for i in $(seq 100); do [ -f "$d/port" ] && break; sleep 0.1; done
  run python3 -B "$CIM_LIB/kinds/pcm-dnsmasq/dnsq.py" query 127.0.0.1 "$(cat "$d/port")" pve1.lab.internal nope.lab.internal deb.debian.org
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq -p=json -o=json -I0 '.' <<< "$output")" = '{"pve1.lab.internal":{"rcode":0,"addresses":["10.40.0.11"]},"nope.lab.internal":{"rcode":3,"addresses":[]},"deb.debian.org":{"rcode":0,"addresses":["192.0.2.53"]}}' ]
  touch "$d/down"
  run python3 -B "$CIM_LIB/kinds/pcm-dnsmasq/dnsq.py" query 127.0.0.1 "$(cat "$d/port")" pve1.lab.internal
  [ "$(yq -p=json -o=json -I0 '.' <<< "$output")" = '{"pve1.lab.internal":{"rcode":null,"addresses":[]}}' ]
}

# The pcm-dnsmasq kind's playbook, run by Ansible for real against this machine as the site host:
# a fake pcm, systemctl and sysctl in the test's HOME, tests/fake-dnsmasq.py answering as the
# cim.conf the play writes says. FAKE its directory, CONF that cim.conf, PORT the fake's, PLAY the
# ansible-playbook command line, ENTRY the run directory
pcm_dnsmasq_play() {
  local venv cols ans i
  test_venv
  venv="$REPLY" cols="$TEST_COLLECTIONS"
  [[ -x "$venv/bin/ansible-playbook" ]] || skip "no cim venv at $venv (cim setup, or CIM_TEST_VENV)"
  ans="$CIM_LIB/ansible"
  FAKE="$BATS_TEST_TMPDIR/fake" ENTRY="$BATS_TEST_TMPDIR/entry"
  CONF="${XDG_DATA_HOME:-$HOME/.local/share}/pcm/volumes/dnsmasq/dnsmasq.d/cim.conf"
  mkdir -p "$FAKE/def" "$FAKE/sysctl.d" "$ENTRY" "$HOME/.local/bin" "$BATS_TEST_TMPDIR/linger" "$BATS_TEST_TMPDIR/secrets"
  chmod 700 "$BATS_TEST_TMPDIR/secrets"
  touch "$BATS_TEST_TMPDIR/linger/$(id -un)"
  printf 'version: 0.3.0\n' > "$FAKE/def/container.yml"
  echo 65535 > "$FAKE/port_start"
  python3 -B "$BATS_TEST_DIRNAME/fake-dnsmasq.py" "$FAKE" "$CONF" >/dev/null 2>&1 3>&- &
  FAKE_PID=$!
  for i in $(seq 100); do [ -f "$FAKE/port" ] && break; sleep 0.1; done
  [ -f "$FAKE/port" ] || { echo "the fake dnsmasq did not start"; false; }
  PORT="$(cat "$FAKE/port")"
  # pcm: path, ps --json (once up), up, down
  cat > "$HOME/.local/bin/pcm" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$FAKE/pcm-calls"
case "\$1" in
  path) echo "$FAKE/def" ;;
  ps) if [ -f "$FAKE/up" ]; then echo '[{"service":"dnsmasq"}]'; else echo '[]'; fi ;;
  up) touch "$FAKE/up" ;;
  down) rm -f "$FAKE/up" ;;
esac
SH
  cat > "$HOME/.local/bin/systemctl" <<SH
#!/usr/bin/env bash
case "\$2" in
  is-enabled) if [ -f "$FAKE/restart-enabled" ]; then echo enabled; else echo disabled; exit 1; fi ;;
  enable) touch "$FAKE/restart-enabled" ;;
esac
SH
  # sysctl -p <file>: its value, running
  cat > "$HOME/.local/bin/sysctl" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$FAKE/sysctl-calls"
sed -n 's/^net.ipv4.ip_unprivileged_port_start = //p' "\$2" > "$FAKE/port_start"
SH
  chmod +x "$HOME/.local/bin/pcm" "$HOME/.local/bin/systemctl" "$HOME/.local/bin/sysctl"
  cat > "$BATS_TEST_TMPDIR/hosts.yml" <<YML
all:
  hosts:
    node2: {target_ip: 127.0.0.1, os: debian, ansible_connection: local}
    pve1: {target_ip: 10.40.0.11, os: proxmox}
  children:
    debian: {hosts: {node2: {}}}
    proxmox: {hosts: {pve1: {}}}
YML
  printf '{"name": "dns", "kind": "pcm-dnsmasq", "host": "node2", "listen": "127.0.0.1", "port": %s}\n' "$PORT" > "$ENTRY/entry.json"
  printf '%s\n' '{"name": "sg", "domain": "lab.internal", "lan": {"cidr": "10.40.0.0/24", "dns": ["10.40.0.1"]},
    "ip_blocks": {"routing": [40, 49]}, "hosts": {"node2": "127.0.0.1", "pve1": "10.40.0.11"}}' > "$ENTRY/site.json"
  printf '%s\n' '{"services": {"dns": {"kind": "pcm-dnsmasq", "host": "node2", "listen": "127.0.0.1"}, "nas": {"kind": "truenas", "address": "10.40.0.20"}},
    "network": {"router": {"kind": "router"}}, "lan_hosts": [{"name": "router1", "address": "10.40.0.41", "entry": "network/router"}]}' > "$ENTRY/entries.json"
  export ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" PYTHONDONTWRITEBYTECODE=1 PYTHONWARNINGS=ignore
  PLAY=("$venv/bin/ansible-playbook" -i "$BATS_TEST_TMPDIR/hosts.yml"
    "$CIM_LIB/kinds/pcm-dnsmasq/playbook.yml" -e "entry_dir=$ENTRY" -e "secrets_dir=$BATS_TEST_TMPDIR/secrets"
    -e "dns_linger_dir=$BATS_TEST_TMPDIR/linger" -e "ansible_python_interpreter=$venv/bin/python"
    -e dns_privileged_below=65536 -e "unprivileged_ports_proc=$FAKE/port_start"
    -e "unprivileged_ports_dropin=$FAKE/sysctl.d/60-cim-unprivileged-ports.conf"
    -e "unprivileged_ports_sysctl=$HOME/.local/bin/sysctl" -e unprivileged_ports_become=false)
}

@test "pcm-dnsmasq's play runs: the sysctl, cim.conf, local.env, pcm up, the names answered; idempotent; a changed config restarts it; verify asks every name and an outside one" {
  pcm_dnsmasq_play
  local env="$HOME/.config/pcm/containers/dnsmasq/local.env" me
  me="$(id -un)"
  mkdir -p "${env%/*}" && printf 'MY_OWN=kept\n' > "$env"
  # plan: what it would do, nothing done
  run "${PLAY[@]}" --check --diff </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq -p=json -r '.lines[] | .[0] + " " + .[1]' "$ENTRY/plan.json" | paste -sd'|' -)" = "+ podman-restart.service enabled for $me: dnsmasq starts at boot|~ $FAKE/sysctl.d/60-cim-unprivileged-ports.conf: net.ipv4.ip_unprivileged_port_start = $PORT (now 65535): rootless podman binds :$PORT|~ dnsmasq.d/cim.conf: 6 names in lab.internal, forwarding to 10.40.0.1, on 127.0.0.1:$PORT|~ local.env: DNSMASQ_DNS_PORT=$PORT|~ pcm up dnsmasq on node2: not running: cim.conf changed; its settings changed; its resource changed (none recorded -> 0.3.0)" ]
  [ ! -e "$CONF" ] && [ "$(cat "$env")" = MY_OWN=kept ] && [ "$(cat "$FAKE/port_start")" = 65535 ]
  ! grep -qx 'up dnsmasq' "$FAKE/pcm-calls"
  # apply: the sysctl, the config, the settings (the person's line kept), pcm up, every name answered
  run "${PLAY[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(cat "$FAKE/port_start")" = "$PORT" ] && grep -qx "net.ipv4.ip_unprivileged_port_start = $PORT" "$FAKE/sysctl.d/60-cim-unprivileged-ports.conf"
  [ "$(grep -v '^#' "$CONF" | paste -sd'|' -)" = "listen-address=127.0.0.1|bind-interfaces|no-resolv|no-hosts|domain-needed|domain=lab.internal|local=/lab.internal/|server=10.40.0.1|host-record=node2.lab.internal,127.0.0.1|host-record=pve1.lab.internal,10.40.0.11|host-record=router1.lab.internal,10.40.0.41|host-record=router.lab.internal,10.40.0.40|host-record=dns.lab.internal,127.0.0.1|host-record=nas.lab.internal,10.40.0.20" ]
  grep -qx 'MY_OWN=kept' "$env" && grep -qx "DNSMASQ_DNS_PORT=$PORT" "$env" && [ "$(file_mode "$env")" = 600 ]
  grep -qx 'up dnsmasq' "$FAKE/pcm-calls" && ! grep -qx 'down dnsmasq' "$FAKE/pcm-calls" && [ -f "$FAKE/restart-enabled" ]
  grep -qx 'nas.lab.internal' "$FAKE/calls"
  [ "$(yq -p=json -r '.address + " " + (.port | tostring) + " " + .domain + " " + (.names | tostring)' "$ENTRY/outputs.json")" = "127.0.0.1 $PORT lab.internal 6" ]
  # again: nothing to do
  : > "$FAKE/pcm-calls" && : > "$FAKE/sysctl-calls"
  run "${PLAY[@]}" --check </dev/null
  [ "$(yq -p=json -o=json -I0 '.lines' "$ENTRY/plan.json")" = '[]' ] || { cat "$ENTRY/plan.json"; false; }
  run "${PLAY[@]}" </dev/null
  [ "$status" -eq 0 ] && ! grep -q dnsmasq "$FAKE/pcm-calls" && [ ! -s "$FAKE/sysctl-calls" ]
  # verify: every name and an outside one
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  flat
  [[ "$FLAT" == *"node2 (127.0.0.1:$PORT): 6 names in lab.internal answered; deb.debian.org resolves (through 10.40.0.1)"* ]]
  grep -qx 'deb.debian.org' "$FAKE/calls"
  # another forwarder: cim.conf changes, so pcm down and up
  printf '{"name": "dns", "kind": "pcm-dnsmasq", "host": "node2", "listen": "127.0.0.1", "port": %s, "upstream": ["10.40.0.9"]}\n' "$PORT" > "$ENTRY/entry.json"
  run "${PLAY[@]}" --check </dev/null
  [ "$(yq -p=json -r '.lines[] | .[0] + " " + .[1]' "$ENTRY/plan.json" | paste -sd'|' -)" = "~ dnsmasq.d/cim.conf: 6 names in lab.internal, forwarding to 10.40.0.9, on 127.0.0.1:$PORT|~ pcm down and up dnsmasq on node2: cim.conf changed" ]
  : > "$FAKE/pcm-calls"
  run "${PLAY[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(grep dnsmasq "$FAKE/pcm-calls" | paste -sd'|' -)" = "ps dnsmasq --json|down dnsmasq|up dnsmasq" ]
  grep -qx 'server=10.40.0.9' "$CONF"
  # a hand edit, an outside name that does not resolve, a server that does not answer: each said
  sed -i '/^host-record=pve1/d; /^server=/d' "$CONF"
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"dnsmasq.d/cim.conf: 6 names"*"pve1.lab.internal is not found (rcode 3) at 127.0.0.1, not 10.40.0.11"*"deb.debian.org does not resolve through 127.0.0.1 (rcode 5"* ]] || { echo "$FLAT"; false; }
  touch "$FAKE/down"
  run "${PLAY[@]}" -e cim_verify=true </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"node2.lab.internal: no answer from 127.0.0.1:$PORT"* ]]
}

@test "pcm-dnsmasq's play refuses: no listen, listen not the host's, upstream itself, its port held by another process (named), an old dnsmasq" {
  pcm_dnsmasq_play
  printf '{"name": "dns", "kind": "pcm-dnsmasq", "host": "node2"}\n' > "$ENTRY/entry.json"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"listen: (none) must be an address of the host's (required"* ]]
  printf '{"name": "dns", "kind": "pcm-dnsmasq", "host": "node2", "listen": "10.40.0.1"}\n' > "$ENTRY/entry.json"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"upstream: 10.40.0.1 IPv4 forwarders, never listen itself"* ]]
  printf '{"name": "dns", "kind": "pcm-dnsmasq", "host": "node2", "listen": "192.0.2.77", "port": %s}\n' "$PORT" > "$ENTRY/entry.json"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"listen: 192.0.2.77 is not an address of the host's"* ]]
  # 127.0.0.1:PORT held by root's dnsmasq (a /proc of the test's)
  mkdir -p "$FAKE/proc/net" "$FAKE/proc/1"
  printf '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n  1: 0100007F:%04X 00000000:0000 07 00000000:00000000 00:00000000 00000000     0        0 111 2 0000000000000000 0\n' "$PORT" > "$FAKE/proc/net/udp"
  printf 'Name:\tdnsmasq\nUid:\t0\t0\t0\t0\n' > "$FAKE/proc/1/status"
  printf '{"name": "dns", "kind": "pcm-dnsmasq", "host": "node2", "listen": "127.0.0.1", "port": %s}\n' "$PORT" > "$ENTRY/entry.json"
  for mode in --check "" "-e cim_verify=true"; do
    # shellcheck disable=SC2086 # mode is one argument or two, or none
    run "${PLAY[@]}" -e "dns_proc=$FAKE/proc" $mode </dev/null
    [ "$status" -ne 0 ]
    flat
    [[ "$FLAT" == *"127.0.0.1:$PORT/udp is held by another process: root (uid 0), running dnsmasq"*"listen on another address of the host's, or turn that one off"* ]] || { echo "$FLAT"; false; }
  done
  [ ! -e "$CONF" ] && ! grep -qx 'up dnsmasq' "$FAKE/pcm-calls"
  printf 'version: 0.2.0\n' > "$FAKE/def/container.yml"
  run "${PLAY[@]}" --check </dev/null
  [ "$status" -ne 0 ]
  flat
  [[ "$FLAT" == *"pcm's dnsmasq is 0.2.0, and cim needs 0.3.0 or later"* ]]
}

@test "the cluster's telemetry tasks run: made through fake pvesh, the metric server once the collector answers, then no change; verify passes; a moved receiver set; none taken away" {
  local venv cols ans p1 p2 closed
  test_venv
  venv="$REPLY" cols="$TEST_COLLECTIONS"
  [[ -x "$venv/bin/ansible-playbook" ]] || skip "no cim venv at $venv (cim setup, or CIM_TEST_VENV)"
  ans="$CIM_LIB/ansible"
  mkdir -p "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/state/cluster"
  ln -s "$BATS_TEST_DIRNAME/fake-pvesh.py" "$BATS_TEST_TMPDIR/bin/pvesh"
  # the collector: two ports that accept (fake pvesh's connection test and the play's wait_for), and one that does not
  python3 -B -c '
import socket, sys, select
ls = [socket.create_server(("127.0.0.1", 0)) for _ in range(2)]
c = socket.create_server(("127.0.0.1", 0)); closed = c.getsockname()[1]; c.close()
open(sys.argv[1] + ".tmp", "w").write(" ".join(str(x) for x in [l.getsockname()[1] for l in ls] + [closed]) + "\n")
__import__("os").rename(sys.argv[1] + ".tmp", sys.argv[1])
while True:
    for l in select.select(ls, [], [])[0]:
        l.accept()[0].close()' "$BATS_TEST_TMPDIR/ports" >/dev/null 2>&1 3>&- &
  FAKE_PID=$!
  local i
  for i in $(seq 50); do [ -f "$BATS_TEST_TMPDIR/ports" ] && break; sleep 0.1; done
  read -r p1 p2 closed < "$BATS_TEST_TMPDIR/ports"
  tj() { printf '{"cim_telemetry": {"kind": "pcm-telemetry", "site": "sg", "environment": "lab", "address": "127.0.0.1", "otlp_http_port": %s, "vl_http_port": %s, "webhook": true}}\n' "$1" "$2" > "$BATS_TEST_TMPDIR/t.json"; }
  printf -- '- hosts: localhost\n  gather_facts: false\n  tasks:\n    - ansible.builtin.include_role: {name: cluster, tasks_from: telemetry}\n' > "$BATS_TEST_TMPDIR/p.yml"
  export ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" ANSIBLE_ROLES_PATH="$ans/roles" PYTHONDONTWRITEBYTECODE=1 PYTHONWARNINGS=ignore
  export FAKE_PVESH_STATE="$BATS_TEST_TMPDIR/pvesh.json" CIM_STATE="$BATS_TEST_TMPDIR/state" PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  local -a argv=("$venv/bin/ansible-playbook" -i localhost, -e ansible_connection=local -e "ansible_python_interpreter=$venv/bin/python"
    -e "@$BATS_TEST_TMPDIR/t.json" "$BATS_TEST_TMPDIR/p.yml")
  # the collector not listening yet (the cluster layer runs before the services layer): the
  # webhook and its matcher (names apart: PVE's one namespace), the metric server a note
  tj "$closed" 9428
  run "${argv[@]}" --check </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq -p=json -r '.lines[][0]' "$CIM_STATE/cluster/telemetry.json" | paste -sd' ' -)" = "+ +" ]
  [[ "$(yq -p=json -r '.notes[0]' "$CIM_STATE/cluster/telemetry.json")" == "metric server cim-otlp waits for the site's telemetry"* ]]
  [ ! -e "$FAKE_PVESH_STATE" ]
  run "${argv[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(grep -c '^create' "$FAKE_PVESH_STATE.calls")" -eq 2 ]
  [ "$(yq -p=json -o=json -I0 '[.[] | length]' "$FAKE_PVESH_STATE")" = '[0,1,1]' ]
  run "${argv[@]}" -e cluster_telemetry_verify=true </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  flat
  [[ "$FLAT" == *"the next cim cluster apply makes it"* ]]
  # it answers: the metric server made, alone
  tj "$p1" 9428
  : > "$FAKE_PVESH_STATE.calls"
  run "${argv[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(grep '^create\|^set\|^delete' "$FAKE_PVESH_STATE.calls")" = "create /cluster/metrics/server/cim-otlp --type" ]
  [ "$(yq -p=json -r '."/cluster/metrics/server"[0] | .server + ":" + .port + " " + .type' "$FAKE_PVESH_STATE")" = "127.0.0.1:$p1 opentelemetry" ]
  : > "$FAKE_PVESH_STATE.calls"
  run "${argv[@]}" </dev/null
  [ "$status" -eq 0 ]
  ! grep -q '^create\|^set\|^delete' "$FAKE_PVESH_STATE.calls"
  run "${argv[@]}" -e cluster_telemetry_verify=true </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  flat
  [[ "$FLAT" == *"metric server cim-otlp to 127.0.0.1:$p1, webhook cim-events to VictoriaLogs"* ]]
  [[ "$FLAT" != *"waits for"* ]]
  tj "$p2" 9429
  run "${argv[@]}" -e cluster_telemetry_verify=true </dev/null
  [ "$status" -ne 0 ]
  run "${argv[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(grep -c '^set' "$FAKE_PVESH_STATE.calls")" -eq 2 ]
  printf '{"cim_telemetry": {}}\n' > "$BATS_TEST_TMPDIR/t.json"
  run "${argv[@]}" </dev/null
  [ "$status" -eq 0 ]
  [ "$(yq -p=json -o=json -I0 '[.[] | length]' "$FAKE_PVESH_STATE")" = '[0,0,0]' ]
}

@test "the truenas kind: the Graphite exporter to the site's telemetry, made then left; a NAS without the API is said, not a failure" {
  fake_nas
  printf '{"name": "lab", "hosts": {"nas1": "127.0.0.1"}, "storage": {"cidr": "10.41.0.0/24"}, "telemetry": {"kind": "pcm-telemetry", "address": "10.40.0.1", "graphite_port": 2003}}\n' > "$ENTRY/site.json"
  truenas_run plan
  [ "$status" -eq 0 ] || { echo "$output $stderr"; kill "$FAKE_PID"; false; }
  [ "$(yq -p=json -r '.lines[-1] | .[0] + " " + .[1]' <<< "$output")" = "+ reporting: Graphite exporter cim to 10.40.0.1:2003 (the site's telemetry)" ]
  truenas_run apply
  [ "$status" -eq 0 ] || { echo "$output $stderr"; kill "$FAKE_PID"; false; }
  [ "$(yq -p=json -o=json -I0 '.exporters[0] | [.name, .enabled, .attributes.exporter_type, .attributes.destination_ip, .attributes.destination_port, .attributes.namespace]' "$FAKE/state.json")" = '["cim",true,"GRAPHITE","10.40.0.1",2003,"nas"]' ]
  [ "$(yq -p=json -r '.outputs.graphite' <<< "$output")" = 10.40.0.1:2003 ]
  truenas_run verify
  [ "$(yq -p=json -o=json -I0 '.problems' <<< "$output")" = '[]' ]
  # changed on the NAS: put back
  yq -i -p=json -o=json '.exporters[0].attributes.destination_port = 2004' "$FAKE/state.json"
  truenas_run plan
  [ "$(yq -p=json -r '.lines[-1][1]' <<< "$output")" = "reporting: Graphite exporter cim: destination_port (to 10.40.0.1:2003)" ]
  # a NAS without reporting.exporters: a note; verify counts it
  yq -i -p=json -o=json 'del(.exporters)' "$FAKE/state.json"
  truenas_run apply
  [ "$status" -eq 0 ]
  [[ "$(yq -p=json -r '.notes[-1]' <<< "$output")" == "reporting: this TrueNAS has no reporting.exporters API"* ]]
  truenas_run verify
  [[ "$(yq -p=json -r '.problems[-1]' <<< "$output")" == "reporting: this TrueNAS has no reporting.exporters API"* ]]
  kill "$FAKE_PID"
}

@test "the telemetry kind: deployment.environment is site.yml's, syslog VictoriaLogs' 1514 (its tofu test)" {
  local k="$CIM_LIB/kinds/telemetry"
  ! grep -q '"lab"' "$k/main.tf"
  grep -q 'var.site.environment' "$k/main.tf"
  grep -q 'syslog_port = optional(number, 1514)' "$k/variables.tf"
  grep -q 'run "environment_from_the_site"' "$k/tests/telemetry.tftest.hcl"
  grep -q '^environment: production' "$CIM_LIB/skel/site/site.yml"
  grep -q 'kind: pcm-telemetry' "$CIM_LIB/skel/site/services.yml"
}

@test "guard: no ssh-agent started by this run is left (every test's teardown stopped its own)" {
  local left
  left="$(cim_test_agent_pids "$BATS_RUN_TMPDIR")"
  [ -z "$left" ] || { ps -o pid=,args= -p "${left//$'\n'/,}"; false; }
}

# --- One run at a time, and what it tells the bus ------------------------------------------------

@test "one run at a time changes a site: another holding its lock is 75; reads take none; a dead holder's is taken" {
  ready_site
  stub_venv
  enrolled kvm1
  export STUB_SSH_OK=172.31.1.21
  sleep 60 &
  holder=$!
  mkdir -p "$(STATE_SG)/run.lock"
  echo "$holder" > "$(STATE_SG)/run.lock/pid"
  run "$CIM" host apply kvm1 -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"another cim run is changing sg (pid $holder"* ]]
  [ ! -e "$HOME/ansible-run" ]
  run --separate-stderr "$CIM" host ls                    # a read: no lock
  [ "$status" -eq 0 ]
  run "$CIM" status
  [ "$status" -eq 0 ]
  kill "$holder"; wait "$holder" 2>/dev/null || true
  # its holder gone: taken, and let go at the end
  stub_recap "kvm1 : ok=1 changed=0 unreachable=0 failed=0"
  run "$CIM" host apply kvm1 -y
  [ "$status" -eq 0 ]
  [ ! -e "$(STATE_SG)/run.lock" ]
}

# What a plan leaves in the site's files that is tofu's, not cim's: site_files' lines, each with
# why. Directories alone (site_files gives them without a time): a file in one is cim's, as the
# run directories a plan used to make there were.
plan_tofu_owns() {
  local s="${XDG_STATE_HOME#"$HOME"/}/cim/sites/sg/tofu"
  local lock="tofu's state lock: tofu's own, made by every plan of an entry whose state is local to lock its state file in, and left (its .terraform.tfstate.lock.info, and the empty state it made, removed when it unlocks)"
  printf '%s\t%s\n' \
    "$s"                     "$lock" \
    "$s/network"             "$lock" \
    "$s/network/router"      "$lock" \
    "$s/services"            "$lock" \
    "$s/services/telemetry"  "$lock"
}

# site_files but what tofu owns after a plan (plan_tofu_owns)
site_files_cims() {
  site_files | grep -vxF -f <(plan_tofu_owns | cut -f1) || true
}

# What a site has that a plan or a read must leave as it is: every file and link in the state,
# the sites, the settings and the site's key, with its contents' hash and its modification time
# (to the nanosecond: a file written again with the same bytes counts), and every directory
site_files() {
  local f
  ( cd "$HOME" || exit 1
    find .local/state .config sites .local/share/cim/sites \( -type f -o -type l \) -print 2>/dev/null | LC_ALL=C sort |
      while IFS= read -r f; do printf '%s %s %s\n' "$(sha256sum < "$f" | cut -c1-16)" "$(stat -c %y "$f")" "$f"; done
    find .local/state .config sites .local/share/cim/sites -type d -print 2>/dev/null | LC_ALL=C sort )
}

# SG's layers with a service of a playbook kind beside them (pcm-dnsmasq: its run directory has
# entries.json too), the cluster and its token ok, kvm1 and node2 enrolled
reads_site() {
  layered_site
  discover
  stub_venv
  enrolled kvm1 node2
  cat >> "$SITES/sg/services.yml" <<'YML'
dns:
  kind: pcm-dnsmasq
  host: node2
YML
  printf '%s\n' '{"lines": [["+", "dnsmasq on node2"]], "notes": []}' > "$BATS_TEST_TMPDIR/plan.json"
  export STUB_PLAY_PLAN="$BATS_TEST_TMPDIR/plan.json" CIM_PROXMOX_API_TOKEN='cim@pve!t=x' STUB_SSH_OK="172.31.1.21 172.31.1.102"
  ok_record cluster cluster
  # the site's agent up, as a person's is (starting it writes its files in the state's ssh/)
  run "$CIM" site agent
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "plan changes nothing: the site's files byte for byte as they were but tofu's state lock's; what it makes is in cim's cache, and apply uses its plan there" {
  reads_site
  # kvm1 applied from another fingerprint, nothing to change on it (what a plan used to record);
  # node2 would change; the discovery old (a plan used to discover again)
  ok_record hosts kvm1
  sed -i "s/^applied \([0-9]*\) .*/applied \1 0000000000000000/" "$(STATE_SG)/entries/hosts/kvm1.state"
  stub_recap "kvm1 : ok=3 changed=0 unreachable=0 failed=0" "node2 : ok=3 changed=1 unreachable=0 failed=0"
  touch -d '3 days ago' "$(STATE_SG)/discovered.yml"
  before="$(site_files_cims)"
  run "$CIM" plan
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  plan_lines
  [[ "${PL[*]}" == *"~ host node2"* && "${PL[*]}" == *"+ network router"* && "${PL[*]}" == *"+ service dns"* ]]
  [[ "$output" == *"host kvm1: its plan found nothing to change"*"cim host apply kvm1 records it"* ]]
  [[ "$output" == *"the discovery is "*" old: the plan uses it as it is"* ]]
  [ "$(site_files_cims)" = "$before" ]
  # one layer's plan, and the whole site's again: the same
  run "$CIM" host plan
  [ "$status" -eq 0 ]
  run "$CIM" network plan router
  [ "$status" -eq 0 ]
  run "$CIM" service plan
  [ "$status" -eq 0 ]
  run "$CIM" cluster plan
  [ "$status" -eq 0 ]
  [ "$(site_files_cims)" = "$before" ]
  # tofu's own lock, taken and let go: held (a tofu apply by hand in the run directory: its lock
  # file beside the empty state it made), tofu refuses the plan and cim says it failed, the lock
  # the holder's still
  l="$(STATE_SG)/tofu/network/router/.terraform.tfstate.lock.info"
  mkdir -p "${l%/*}"
  : > "$(STATE_SG)/tofu/network/router/terraform.tfstate"
  echo '{"Operation":"OperationTypeApply"}' > "$l"
  run "$CIM" network plan router
  [ "$status" -ne 0 ]
  [[ "$output" == *"Error acquiring the state lock"*"the plan of network router failed"* ]] || { echo "$output"; false; }
  [ "$(cat "$l")" = '{"Operation":"OperationTypeApply"}' ]
  # let go (the holder's lock and empty state gone): the plan again, and its lock gone with it
  rm "$l" "$(STATE_SG)/tofu/network/router/terraform.tfstate"
  run "$CIM" network plan router
  [ "$status" -eq 0 ] && [ ! -e "$l" ]
  [ "$(site_files_cims)" = "$before" ]
  # what it made: in the site's cache, said in its help
  c="$HOME/.cache/cim/sites/sg"
  ls "$c"/logs/runs/*-plan-hosts-*.log "$c"/logs/runs/*-network-router-plan.log "$c"/logs/runs/*-services-dns-plan.log >/dev/null
  [ -f "$c/tofu/network/router/tfplan" ] && [ -f "$c/tofu/network/router/main.tf" ]
  [ -f "$c/runs/services/dns/plan.json" ] && [ -f "$c/runs/services/dns/entries.json" ]
  grep -qx "ARG entry_dir=$c/runs/services/dns" "$HOME/ansible-runs"
  grep -qx "ENV CIM_FOUND=$c/cluster" "$HOME/ansible-runs"
  grep -qx "ARG @$c/telemetry.json" "$HOME/ansible-runs"
  # its local state where an apply keeps it, the state's run directory
  grep -qx "path = \"$(STATE_SG)/tofu/network/router/terraform.tfstate\"" "$c/tofu/network/router/backend.hcl"
  run "$CIM" plan --help
  [[ "$output" == *"Changes nothing"*"~/.cache/cim/sites/<site>"* ]]
  # the plan's fingerprint is the one an apply's run directory gives
  lib 'cim_site sg
    for e in "network router" "services telemetry" "services dns"; do
      set -- $e
      cim_entry_render "$1" "$2" -; a=$FP
      cim_entry_render "$1" "$2" "$SITE_CACHE"; b=$FP
      cim_entry_render "$1" "$2"; echo "$a $b $FP"
    done'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  for l in "${lines[@]}"; do read -r a b c <<< "$l"; [ "$a" = "$b" ] && [ "$b" = "$c" ]; done
  # apply takes the cache's plan, unasked (fresh, no - line), and the state moves
  : > "$STUB_LOG"
  run "$CIM" network apply router
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"the plan cim network plan router saved"* ]]
  ! grep -q '^plan -input=false -out=tfplan$' "$STUB_LOG"
  [ ! -e "$c/tofu/network/router/tfplan" ]
  grep -q '^applied ' "$(STATE_SG)/entries/network/router.state"
  # with a state (the apply wrote it): a plan leaves it as it was, byte for byte and mtime
  grep -q . "$(STATE_SG)/tofu/network/router/terraform.tfstate"
  before="$(site_files_cims)"
  run "$CIM" network plan router
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(site_files_cims)" = "$before" ]
  # cim's cache taken away: a plan makes it again, apply plans again
  rm -rf "$HOME/.cache/cim"
  : > "$STUB_LOG"
  run "$CIM" service apply telemetry -y
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q '^plan -input=false -out=tfplan' "$STUB_LOG"
}

@test "reads write nothing: list, show and status while an apply holds the site's lock and reads its run directories" {
  reads_site
  # the run directories as an apply made them
  lib 'cim_site sg; cim_entry_render network router; cim_entry_render services telemetry; cim_entry_render services dns'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  local s
  s="$(STATE_SG)"
  [ -f "$s/runs/services/dns/entries.json" ] && [ -f "$s/tofu/network/router/main.tf" ]
  # a fake apply: takes the lock (lib/anfs's, as cim_site_lock does) and reads the run
  # directories until it is told to stop, noting any file gone or changed under it
  cat > "$BATS_TEST_TMPDIR/fake-apply" <<'SH'
#!/usr/bin/env bash
lock="$1"; shift
mkdir "$lock" && echo $$ > "$lock/pid" || exit 1
want="$(cat "$@" | sha256sum)"
: > "$HOME/apply-holds"
while [ ! -e "$HOME/apply-stop" ]; do
  [ "$(cat "$@" 2>/dev/null | sha256sum)" = "$want" ] || echo "a run directory changed under the apply" >> "$HOME/apply-saw"
done
rm -r "$lock"
SH
  chmod +x "$BATS_TEST_TMPDIR/fake-apply"
  "$BATS_TEST_TMPDIR/fake-apply" "$s/run.lock" "$s"/tofu/network/router/{main.tf,backend.hcl,entry.auto.tfvars.json,site.auto.tfvars.json,proxmox.auto.tfvars.json} \
    "$s"/runs/services/dns/{entry,site,entries}.json 3>&- &
  holder=$!
  for _ in $(seq 50); do [ -e "$HOME/apply-holds" ] && break; sleep 0.1; done
  [ -e "$HOME/apply-holds" ]
  before="$(site_files)"
  for cmd in "network list" "service list" "network show router" "service show dns" "service show telemetry" status; do
    run --separate-stderr $CIM $cmd
    [ "$status" -eq 0 ] || { echo "$cmd: $output $stderr"; false; }
    run --separate-stderr $CIM $cmd --json
    [ "$status" -eq 0 ] || { echo "$cmd --json: $output $stderr"; false; }
  done
  # not refused, and the lock still the apply's
  [ "$(cat "$s/run.lock/pid")" = "$holder" ]
  # an apply under the lock is refused
  run "$CIM" network apply router -y
  [ "$status" -eq 75 ]
  touch "$HOME/apply-stop"
  wait "$holder"
  [ ! -e "$HOME/apply-saw" ]
  [ "$(site_files | grep -v 'sites/sg/run\.lock')" = "$(grep -v 'sites/sg/run\.lock' <<< "$before")" ]
  # what they said is the record's: pending, the run directory the state's
  run --separate-stderr "$CIM" network show router --json
  [ "$(yq -p=json -r '.status + " " + .dir' <<< "$output")" = "pending $s/tofu/network/router" ]
}

@test "events: an apply that passes is site.applied, one that fails site.failed, the gate's refusal site.blocked" {
  layered_site
  export CIM_PROXMOX_API_TOKEN='cim@pve!t=x'
  unset ANFS_EVENT_LOG
  log() { cat "$XDG_STATE_HOME"/anfs/events/machine/*.jsonl 2>/dev/null; }
  # the gate: the cluster is not there
  run "$CIM" network apply router -y
  [ "$status" -eq 75 ]
  [ "$(log | yq -p json -r 'select(.type == "io.anfs.site.blocked") | .subject')" = sg/network ]
  [ "$(log | yq -p json -r 'select(.type == "io.anfs.site.blocked") | .data.below')" = cluster ]
  ok_record cluster cluster
  ok_record network router
  run "$CIM" service apply telemetry -y
  [ "$status" -eq 0 ]
  e="$(log | yq -p json -o json -I0 'select(.type == "io.anfs.site.applied" and .subject == "sg/services/telemetry")')"
  [ "$(yq -p json -r .data.layer <<< "$e")" = services ]
  [ "$(yq -p json -r .data.entry <<< "$e")" = telemetry ]
  [ "$(yq -p json -r .data.version <<< "$e")" = "$(sed -n 's/^version: *//p' "$BATS_TEST_DIRNAME/../package.yml")" ]
  [[ "$(yq -p json -r .data.fingerprint <<< "$e")" =~ ^[0-9a-f]{16}$ ]]
  STUB_TOFU_FAIL=apply run "$CIM" network apply router -y
  [ "$status" -ne 0 ]
  [ "$(log | yq -p json -r 'select(.type == "io.anfs.site.failed") | .subject')" = sg/network/router ]
  # and off, nothing
  n="$(log | wc -l)"
  ANFS_EVENT_LOG=off run "$CIM" service apply telemetry -y
  [ "$(log | wc -l)" -eq "$n" ]
}

# --- cim's API token (the cluster layer's) ----------------------------------------------------

apitoken_py() {
  run python3 -B -c "
import sys, json
sys.path.insert(0, '$CIM_LIB/ansible/roles/cluster/filter_plugins')
import apitoken as k
ADMIN9 = {'roleid': 'Administrator', 'privs': ','.join(p for p in k.PRIVS if p != 'VM.Monitor') + ',VM.Backup,Sys.Console'}
ADMIN8 = {'roleid': 'Administrator', 'privs': ','.join(p for p in k.PRIVS if p != 'VM.GuestAgent.Audit') + ',VM.Backup'}
USERS = [{'userid': 'root@pam'}, {'userid': 'cim@pve'}]
ACLS = [{'path': '/', 'type': 'user', 'ugid': 'cim@pve', 'roleid': 'cim', 'propagate': 1},
        {'path': '/', 'type': 'token', 'ugid': 'cim@pve!cim', 'roleid': 'cim', 'propagate': 1}]
TOK = [{'tokenid': 'cim', 'privsep': 1}]
$1"
}

@test "the apitoken filter: cim@pve, the role cim (least privilege, PVE 9's or 8's guest agent privilege), the token privilege-separated; a token with no kept secret deleted and made again" {
  apitoken_py 'r = k.cluster_token([{"userid": "root@pam"}], [ADMIN9], [], [], False)
print(json.dumps([" ".join(l) for l in r["lines"]]))
print(json.dumps([c[:4] for c in r["pre"]]), r["remove"], r["create"])
print(json.dumps(r["post"]))
print(r["pre"][1][5])'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "${lines[0]}" = '["+ user cim@pve: the API token'"'"'s", "+ role cim: 20 privileges (VMs, datastores, SDN, Sys.Audit, Sys.Modify)", "+ acl / cim@pve: role cim", "+ api token cim@pve!cim"]' ]
  [ "${lines[1]}" = '[["pveum", "user", "add", "cim@pve"], ["pveum", "role", "add", "cim"], ["pveum", "acl", "modify", "/"]] False True' ]
  [ "${lines[2]}" = '[["pveum", "acl", "modify", "/", "--tokens", "cim@pve!cim", "--roles", "cim", "--propagate", "1"]]' ]
  [[ "${lines[3]}" == *VM.GuestAgent.Audit* && "${lines[3]}" != *VM.Monitor* && "${lines[3]}" != *VM.Backup* && "${lines[3]}" == *Sys.Modify* ]]
  # PVE 8: VM.Monitor instead
  apitoken_py 'print(",".join(k.want_privs([ADMIN8])))'
  [[ "$output" == *VM.Monitor* && "$output" != *VM.GuestAgent* ]]
  # all as it should be, the secret kept: nothing
  apitoken_py 'role = {"roleid": "cim", "privs": ",".join(k.want_privs([ADMIN9]))}
r = k.cluster_token(USERS, [ADMIN9, role], ACLS, TOK, True)
print(json.dumps(r["lines"]), json.dumps(r["pre"]), r["remove"], r["create"], json.dumps(r["post"]))'
  [ "$output" = '[] [] False False []' ]
  # no secret kept (a restore): deleted and made again, a - line, said; its ACL again
  apitoken_py 'role = {"roleid": "cim", "privs": ",".join(k.want_privs([ADMIN9]))}
r = k.cluster_token(USERS, [ADMIN9, role], ACLS, TOK, False)
print(json.dumps([l[0] for l in r["lines"]]), r["remove"], r["create"], len(r["post"]))
print(r["lines"][0][1])
print(r["notes"][0])'
  [ "${lines[0]}" = '["-", "+"] True True 1' ]
  [[ "${lines[1]}" == "api token cim@pve!cim: its secret is not in cim's state"*"deleted and made again"* ]]
  [[ "${lines[2]}" == *"apply deletes it and makes it again"* ]]
  # a role that differs is set to exactly cim's; a token without its ACL gets it
  apitoken_py 'role = {"roleid": "cim", "privs": "VM.Audit,Sys.PowerMgmt"}
r = k.cluster_token(USERS, [ADMIN9, role], ACLS[:1], TOK, True)
print(json.dumps([" ".join(l)[:40] for l in r["lines"]]))
print(r["pre"][0][:4], len(r["post"]))'
  [[ "${lines[0]}" == '["~ role cim: +Datastore.Allocate'*'", "+ acl / cim@pve!cim: role cim"]' ]]
  [ "${lines[1]}" = "['pveum', 'role', 'modify', 'cim'] 1" ]
  apitoken_py 'r = k.cluster_token(USERS, [ADMIN9, {"roleid": "cim", "privs": "VM.Audit,Sys.PowerMgmt"}], [], TOK, True)
print([l for l in r["lines"] if l[0] == "~"][0][1])'
  [[ "$output" == *"-Sys.PowerMgmt"* ]]
}

@test "cluster plan: cim's API token from the check run (+ api token cim@pve!cim); one made again is a - line apply asks for" {
  rws_site
  observed '{"state": "matches", "name": "rws-lab", "create": false, "join": [], "via": "node2", "differences": []}'
  printf '%s\n' '{"lines": [["+", "user cim@pve: the API token'"'"'s"], ["+", "api token cim@pve!cim"]], "notes": []}' > "$BATS_TEST_TMPDIR/token.json"
  export STUB_TOKEN="$BATS_TEST_TMPDIR/token.json"
  run "$CIM" cluster plan
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  plan_lines
  [ "${#PL[@]}" -eq 2 ]
  [[ "${PL[0]}" == "+ cluster"*"user cim@pve: the API token's" ]]
  [[ "${PL[1]}" == "+ cluster"*"api token cim@pve!cim" ]]
  [ -f "$HOME/.cache/cim/sites/sg/cluster/token.json" ]
  printf '%s\n' '{"lines": [["-", "api token cim@pve!cim: its secret is not in cim'"'"'s state"], ["+", "api token cim@pve!cim"]], "notes": ["api token cim@pve!cim exists and cim keeps no secret for it"]}' > "$BATS_TEST_TMPDIR/token.json"
  run "$CIM" cluster plan
  [[ "$output" == *"1 to create, 0 to change, 1 to destroy"* ]]
  [[ "$output" == *"cim keeps no secret for it"* ]]
  run "$CIM" cluster apply
  [ "$status" -eq 64 ]
  unset STUB_TOKEN
  run "$CIM" cluster plan
  [[ "$output" != *"api token"* ]]
  [ ! -e "$HOME/.cache/cim/sites/sg/cluster/token.json" ]
}

@test "cluster test: cim's API token authenticates, from here (GET /api2/json/version, its header on curl's stdin); none kept, refused or no answer fails" {
  rws_site
  run "$CIM" cluster test
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"ok: cim's API token (cim@pve!cim) authenticates at https://172.31.1.100:8006/api2/json/version"* ]]
  [ "$(tail -n1 "$HOME/curl-run")" = "-sS -o /dev/null -w %{http_code} --max-time 10 -k -K - https://172.31.1.100:8006/api2/json/version" ]
  ! grep -q s3cret "$HOME/curl-run"
  [[ "$output" != *s3cret* ]]
  # TLS checked when site.yml says so; its endpoint when it names one
  printf 'proxmox: {endpoint: "https://pve.sg.rws.internal:8006/", insecure: false}\n' >> "$SITES/sg/site.yml"
  run "$CIM" cluster test
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(tail -n1 "$HOME/curl-run")" = "-sS -o /dev/null -w %{http_code} --max-time 10 -K - https://pve.sg.rws.internal:8006/api2/json/version" ]
  # refused
  token_file 'cim@pve!cim=stale'
  run "$CIM" cluster test
  [ "$status" -ne 0 ]
  [[ "$output" == *"cim's API token is refused at https://pve.sg.rws.internal:8006/api2/json/version (401): take ~/.local/state/cim/sites/sg/secrets/cluster/proxmox-api-token away, then cim cluster apply makes it again"* ]]
  # no answer
  token_file
  STUB_API_DOWN=1 run "$CIM" cluster test
  [ "$status" -ne 0 ]
  [[ "$output" == *"does not answer"* ]]
  # none kept
  rm "$(STATE_SG)/secrets/cluster/proxmox-api-token"
  run "$CIM" cluster test
  [ "$status" -ne 0 ]
  [[ "$output" == *"cim's API token: none kept (~/.local/state/cim/sites/sg/secrets/cluster/proxmox-api-token): cim cluster apply makes it"* ]]
  # no cluster: not checked
  printf 'members: []\n' > "$SITES/sg/cluster.yml"
  : > "$HOME/curl-run"
  run "$CIM" cluster test
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/curl-run" ]
}

@test "the cluster's play: cim's API token through one member, after the telemetry, before the checks; changed never in a check run; the secret never logged" {
  local p="$CIM_LIB/ansible/playbooks/cluster.yml" r="$CIM_LIB/ansible/roles/cluster/tasks/token.yml"
  [ "$(yq '.[7].tasks[0]["ansible.builtin.include_role"].tasks_from' "$p")" = storage ]
  [ "$(yq '.[8].tasks[0]["ansible.builtin.include_role"].tasks_from' "$p")" = token ]
  [ "$(yq '.[8].tasks[0].when[0]' "$p")" = "inventory_hostname == cluster_plan.via" ]
  [ "$(yq '.[-1]["ansible.builtin.import_playbook"]' "$p")" = verify.yml ]
  # every task that changes a thing: not in a check run
  [ "$(yq '[.[] | select(.["ansible.builtin.command"] or .["ansible.builtin.file"] or .["ansible.builtin.copy"]) | select(.check_mode != false) | select([.when] | flatten | contains(["not ansible_check_mode"]) | not)] | length' "$r")" -eq 0 ]
  # what holds the secret: no_log, and kept 0600
  [ "$(yq '[.[] | select(.register == "cluster_k_made" or .name == "Its secret, kept on the site host (0600)") | .no_log] | all' "$r")" = true ]
  [ "$(yq '.[] | select(.name == "Its secret, kept on the site host (0600)") | .["ansible.builtin.copy"].mode' "$r")" = 0600 ]
}

@test "the cluster's token tasks run: made through fake pveum, the secret kept 0600 and never printed; then no change; a missing secret makes it again" {
  local venv cols ans secret
  test_venv
  venv="$REPLY" cols="$TEST_COLLECTIONS"
  [[ -x "$venv/bin/ansible-playbook" ]] || skip "no cim venv at $venv (cim setup, or CIM_TEST_VENV)"
  ans="$CIM_LIB/ansible"
  mkdir -p "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/state/cluster"
  ln -s "$BATS_TEST_DIRNAME/fake-pveum.py" "$BATS_TEST_TMPDIR/bin/pveum"
  printf -- '- hosts: localhost\n  gather_facts: false\n  tasks:\n    - ansible.builtin.include_role: {name: cluster, tasks_from: token}\n' > "$BATS_TEST_TMPDIR/p.yml"
  export ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" ANSIBLE_ROLES_PATH="$ans/roles" PYTHONDONTWRITEBYTECODE=1 PYTHONWARNINGS=ignore
  export FAKE_PVEUM_STATE="$BATS_TEST_TMPDIR/pveum.json" CIM_STATE="$BATS_TEST_TMPDIR/state" PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  local f="$CIM_STATE/secrets/cluster/proxmox-api-token"
  local -a argv=("$venv/bin/ansible-playbook" -i localhost, -e ansible_connection=local -e "ansible_python_interpreter=$venv/bin/python" "$BATS_TEST_TMPDIR/p.yml")
  # a check run: the lines, nothing made
  run "${argv[@]}" --check </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq -p=json -r '.lines[] | .[0] + " " + .[1]' "$CIM_STATE/cluster/token.json" | tail -n1)" = "+ api token cim@pve!cim" ]
  [ ! -e "$f" ]
  ! grep -q '^user add\|^role add\|^acl modify\|^user token add' "$FAKE_PVEUM_STATE.calls"
  # apply: made, its secret kept (0600, its directories 0700), and in no output
  run "${argv[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  secret="$(yq -p=json -r '.secrets["cim@pve!cim"]' "$FAKE_PVEUM_STATE")"
  [ "$(cat "$f")" = "cim@pve!cim=$secret" ]
  [ "$(file_mode "$f")" = 600 ]
  [ "$(file_mode "$(dirname "$f")")" = 700 ]
  [ "$(file_mode "$CIM_STATE/secrets")" = 700 ]
  [[ "$output" != *"$secret"* ]]
  [ "$(yq -p=json -o=json -I0 '[.acls[] | .type + " " + .ugid + " " + .path + " " + .roleid]' "$FAKE_PVEUM_STATE")" = '["user cim@pve / cim","token cim@pve!cim / cim"]' ]
  [ "$(yq -p=json -o=json -I0 '.tokens["cim@pve"][0].privsep' "$FAKE_PVEUM_STATE")" = 1 ]
  # again: nothing to do
  : > "$FAKE_PVEUM_STATE.calls"
  run "${argv[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(yq -p=json -o=json -I0 '.lines' "$CIM_STATE/cluster/token.json")" = '[]' ]
  ! grep -q 'add\|modify\|remove' "$FAKE_PVEUM_STATE.calls"
  # the secret lost (a restore): deleted and made again, a new secret kept
  rm "$f"
  run "${argv[@]}" --check </dev/null
  [ "$(yq -p=json -r '[.lines[][0]] | join(" ")' "$CIM_STATE/cluster/token.json")" = "- +" ]
  run "${argv[@]}" </dev/null
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'user token remove cim@pve cim' "$FAKE_PVEUM_STATE.calls"
  [ "$(cat "$f")" = "cim@pve!cim=$(yq -p=json -r '.secrets["cim@pve!cim"]' "$FAKE_PVEUM_STATE")" ]
  [ "$(cat "$f")" != "cim@pve!cim=$secret" ]
  [ "$(yq -p=json -r '[.acls[] | select(.type == "token")] | length' "$FAKE_PVEUM_STATE")" -eq 1 ]
}
