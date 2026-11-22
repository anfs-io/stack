#!/usr/bin/env bats
# chm — offline: a temp HOME, sites in a temp CM_SITES_DIR, keys made with the real ssh-keygen,
# cm's library (and cm itself, for the site's key) from the stack checkout beside this package.
#
#   bats packages/cluster-host-manager/tests </dev/null

unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)

setup() {
  CHM="$BATS_TEST_DIRNAME/../home/.local/bin/chm"
  CM="$BATS_TEST_DIRNAME/../../cluster-manager/home/.local/bin/cm"
  [[ -x "$CM" ]] || skip "stack/cluster-manager is not beside this package"
  # cm's library: the checkout's, never one installed in the operator's HOME
  export CM_LIB_DIR="$(cd "$BATS_TEST_DIRNAME/../../cluster-manager/home/.local/lib/cm" && pwd -P)"
  local lib="${ANFS_TEST_LIB:-$HOME/.local/lib/anfs}"
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" && -f "$lib/cli.sh" ]] || skip "anfs's libraries are not installed at $lib"
  mkdir -p "$BATS_TEST_TMPDIR/home/.local/lib"
  ln -s "$(cd "$lib" && pwd -P)" "$BATS_TEST_TMPDIR/home/.local/lib/anfs"
  HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset CM_SITE CM_SITES_DIR CM_SSH_PRIVATE_KEY CM_AGENT_LIFETIME ANFS_DEBUG ANFS_JSON
  unset CM_CONFIG_HOME CM_DATA_HOME CM_STATE_HOME CM_CACHE_HOME
  unset CHM_CONFIG_HOME CHM_DATA_HOME CHM_STATE_HOME CHM_CACHE_HOME CHM_STATE CHM_PYTHON CHM_UV_VERSION
  export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  export ANFS_LOG=off ANFS_TABLE=tsv
  # the sites' agents: the test's own runtime dir, never the operator's
  export CM_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"
  # ssh never leaves the test: a stand-in that logs in to the addresses in STUB_SSH_OK alone
  mkdir -p "$BATS_TEST_TMPDIR/stubs"
  cat > "$BATS_TEST_TMPDIR/stubs/ssh" <<'SH'
#!/usr/bin/env bash
for a in "$@"; do
  for ok in ${STUB_SSH_OK:-}; do [[ "$a" != *"@$ok" ]] || exit 0; done
done
echo "ssh: connect: no route to host (test stand-in)" >&2
exit 255
SH
  chmod +x "$BATS_TEST_TMPDIR/stubs/ssh"
  export PATH="$BATS_TEST_TMPDIR/stubs:$PATH"
  SITES="$HOME/sites"
  mkdir -p "$SITES"
  export CM_SITES_DIR="$SITES"
  cd "$HOME"
}

# The site agents a test started are stopped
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
  printf 'lan_cidr: %s\n' "${3:-10.9.1.0/24}" > "$d/inventory/group_vars/all.yml"
}

@test "help lists the commands; an unknown one is a usage error; --version is the package's" {
  run "$CHM" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"setup "* && "$output" == *"status "* && "$output" == *"device <discover|list|show|define|adopt>"* ]]
  [[ "$output" == *"host <list|show|update|verify|upgrade|ssh>"* && "$output" == *"CM_SITES_DIR"* && "$output" == *"CHM_PYTHON"* ]]
  [[ "$output" != *"site <"* ]]
  run "$CHM" bogus
  [ "$status" -eq 64 ]
  run "$CHM" --version
  [ "$status" -eq 0 ]
  [[ "$output" == "chm $(sed -n 's/^version: *//p' "$BATS_TEST_DIRNAME/../package.yml")" ]]
}

@test "every summary is a line that stands alone, the details after a blank line (core's rule)" {
  local name summary first bad=""
  while IFS=$'\t' read -r -d '' name summary; do
    first="${summary%%$'\n'*}"
    (( ${#first} < 72 )) || bad+="$name: ${#first} characters"$'\n'
    [[ "$summary" != *$'\n'* || "${summary#*$'\n'}" == $'\n'* ]] || bad+="$name: no blank line"$'\n'
  done < <("$CHM" __summaries)
  [ -z "$bad" ] || { printf '%s' "$bad"; false; }
}

@test "the sites are cm's: chm has no site commands; the help says where they are" {
  site sg "RJ - SG" 172.31.1.0/24
  for c in "site ls" "site list" "site show" "site key" "site agent" "site new roc" "site status"; do
    run "$CHM" $c
    [ "$status" -eq 64 ] || { echo "chm $c: $status"; false; }
  done
  run "$CHM" help
  [[ "$output" == *"cm site new makes one"* && "$output" == *"cm site key and cm site agent"* ]]
  # and cm sees the site chm works on
  run "$CM" site ls
  [ "$status" -eq 0 ]
  [[ "$output" == *$'sg\tok\tRJ - SG\t172.31.1.0/24'* ]]
}

@test "the site (cm_site): --site, else CM_SITE, else the directory it is run in, else the only one" {
  site sg
  run env -u ANFS_TABLE "$CHM" status --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .site)" = sg ]
  site roc
  run "$CHM" status
  [ "$status" -eq 2 ]
  [[ "$output" == *"several sites (roc, sg)"* && "$output" == *"run chm inside a site's directory"* ]]
  run "$CHM" status --site roc --json
  [ "$(echo "$output" | yq -p json .site)" = roc ]
  CM_SITE=sg run "$CHM" status --json
  [ "$(echo "$output" | yq -p json .site)" = sg ]
  cd "$SITES/roc/inventory/group_vars"
  run "$CHM" status --json
  [ "$(echo "$output" | yq -p json .site)" = roc ]
  run "$CHM" status --site nope
  [ "$status" -eq 1 ]
  [[ "$output" == *"(cm site ls)"* ]]
  run "$CHM" status --site NOPE
  [ "$status" -eq 64 ]
}

@test "no CM_SITES_DIR: a site is still found from the directory it is run in; else it says how to set it" {
  site sg
  unset CM_SITES_DIR
  cd "$SITES/sg"
  run "$CHM" status --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .site)" = sg ]
  cd "$HOME"
  run "$CHM" status
  [ "$status" -eq 1 ]
  [[ "$output" == *"CM_SITES_DIR is not set (cm config set CM_SITES_DIR="* ]]
}

@test "status says the discovery's age; host show, the line to run a playbook by hand, with chm's state" {
  site sg "RJ - SG"
  run "$CHM" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"sg (RJ - SG) · not discovered yet"* ]]
  mkdir -p "$XDG_STATE_HOME/cm/sg/hosts"
  echo "all: {hosts: {bp1: {ansible_host: 10.9.1.11}}}" > "$XDG_STATE_HOME/cm/sg/discovered.yml"
  echo "adopted 1 test" > "$XDG_STATE_HOME/cm/sg/hosts/bp1.state"
  run "$CHM" status
  [[ "$output" == *"discovered 0 min ago"* ]]
  run "$CHM" host show bp1
  [ "$status" -eq 0 ]
  [[ "$output" == *"CHM_STATE=~/.local/state/cm/sg/chm ANSIBLE_CONFIG="*"/lib/chm/ansible/ansible.cfg"* ]]
  [[ "$output" == *"ANSIBLE_COLLECTIONS_PATH=~/.local/share/cm/chm/collections ~/.local/share/cm/chm/venv/bin/ansible-playbook"* ]]
  [[ "$output" == *"-i ~/sites/sg/inventory -i ~/.local/state/cm/sg/discovered.yml "*"/playbooks/site.yml -l bp1"* ]]
}

@test "the key is cm's: none is cm site key --generate; the key it makes is the one chm uses" {
  site sg
  run env -u ANFS_TABLE "$CHM" status --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json .next_command)" = "cm site key --generate" ]
  run "$CHM" status
  [[ "$output" == *"key    none: cm site key --generate makes ~/.local/share/cm/sg/ssh/id_ed25519"* ]]
  run "$CM" site key --generate
  [ "$status" -eq 0 ]
  [ -f "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519" ]
  grep -q "cm@sg" "$SITES/sg/ssh/authorized_keys"
  run env -u ANFS_TABLE "$CHM" status --json
  [ "$(echo "$output" | yq -p json .next_command)" = "chm device discover" ]
  run "$CHM" status
  [[ "$output" == *"in the site's ssh/authorized_keys (1 keys)"* ]]
}

@test "a key the site does not allow: status says so, no command to run; allowed, it goes on" {
  site sg
  mkdir -p "$SITES/sg/ssh" "$XDG_DATA_HOME/cm/sg/ssh"
  ssh-keygen -q -t ed25519 -N "" -C other -f "$HOME/other"
  cat "$HOME/other.pub" > "$SITES/sg/ssh/authorized_keys"
  ssh-keygen -q -t ed25519 -N "" -C mine -f "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519"
  run env -u ANFS_TABLE "$CHM" status --json
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | yq -p json .next)" == "add the key's public half to the site's ssh/authorized_keys (cm site key)" ]]
  [ "$(echo "$output" | yq -p json .next_command)" = "" ]
  run "$CHM" status
  [[ "$output" == *"NOT in the site's ssh/authorized_keys"* ]]
  # with options before the key on its line, and a comment line, it is found
  { echo "# operators"; echo "from=\"10.0.0.0/8\" $(cat "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519.pub")"; } >> "$SITES/sg/ssh/authorized_keys"
  run env -u ANFS_TABLE "$CHM" status --json
  [ "$(echo "$output" | yq -p json .next)" = "chm device discover" ]
}

@test "CM_SSH_PRIVATE_KEY wins over the file, and never reaches the output" {
  site sg
  mkdir -p "$SITES/sg/ssh"
  ssh-keygen -q -t ed25519 -N "" -C env -f "$HOME/envkey"
  cat "$HOME/envkey.pub" > "$SITES/sg/ssh/authorized_keys"
  CM_SSH_PRIVATE_KEY="$(cat "$HOME/envkey")" run "$CHM" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"from CM_SSH_PRIVATE_KEY, in the site's ssh/authorized_keys"* ]]
  [[ "$output" != *"PRIVATE KEY-"* ]]
  CM_SSH_PRIVATE_KEY="not a key" run "$CHM" status
  [ "$status" -eq 1 ]
  [[ "$output" == *"CM_SSH_PRIVATE_KEY is not a private key"* ]]
}

@test "setup -n: the tools, the venv and collections to make, the key to make; nothing made" {
  site sg
  cd "$SITES/sg"
  run "$CHM" setup -n
  [[ "$output" == *$'venv\twould be made'* && "$output" == *$'collections\twould be installed'* ]]
  [[ "$output" == *$'key\twould be made\tsg: ~/.local/share/cm/sg/ssh/id_ed25519'* ]]
  [ ! -e "$XDG_DATA_HOME/cm/chm/venv" ]
  [ ! -e "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519" ]
}

@test "config: chm's own settings, from chm.env (core's lib/anfs/config.sh); the shared ones are cm's" {
  [[ -f "$HOME/.local/lib/anfs/config.sh" ]] || skip "core has no config.sh"
  mkdir -p "$XDG_CONFIG_HOME/chm"
  cp "$BATS_TEST_DIRNAME/../home/.config/chm/chm.env" "$XDG_CONFIG_HOME/chm/chm.env"
  run "$CHM" config set CHM_PYTHON=3.12
  [ "$status" -eq 0 ]
  run "$CHM" config get CHM_PYTHON
  [ "$output" = 3.12 ]
  ! grep -q '^#CM_\|^#CHM_SITE\|^#CHM_AGENT' "$BATS_TEST_DIRNAME/../home/.config/chm/chm.env"
}

# A site like SG, with hosts declared, an IP plan, and the saved scan of tests/fixtures
sg_site() {
  local d="$SITES/sg"
  mkdir -p "$d/inventory/group_vars"
  printf 'name: "RJ - SG"\nchm: ">=0.2"\n' > "$d/cm.yml"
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
  run "$CHM" device discover --from "$BATS_TEST_DIRNAME/fixtures/nmap-sg.txt" --site sg
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "device discover --from: the site's discovered.yml in its state directory, known MACs by name" {
  sg_site
  discover
  [[ "$output" == *"Reading saved nmap output"* && "$output" == *"Found 5 known and 1 unknown device(s)"* ]]
  f="$XDG_STATE_HOME/cm/sg/discovered.yml"
  [ "$(yq '.all.hosts.node2.ansible_host' "$f")" = 172.31.1.41 ]
  [ "$(yq '.all.children.unknown.hosts.host_172_31_1_47.discovered_mac' "$f")" = "6A:00:11:22:33:44" ]
  [ "$(yq '.all.hosts.nas1.discovered_vendor' "$f")" = "Shenzhen AZW Technology" ]
}

@test "device ls: every device, defined or discovered, its STATUS and NEXT; --unknown, --pending" {
  sg_site
  # before any discovery: what hosts.yml defines
  run "$CHM" device ls
  [ "$status" -eq 0 ]
  [[ "$output" == *$'kvm1\tdefined\tdiscover\tkvm\tpikvm'* ]]
  discover
  run "$CHM" device ls
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == gw1$'\t'present$'\t'-$'\t'unmanaged* ]]
  [[ "$output" == *$'kvm1\tpresent\tadopt\tkvm\tpikvm\tD8:3A:DD:E3:E6:89\t172.31.1.21\t172.31.1.21\tRaspberry Pi Trading'* ]]
  [[ "$output" == *$'nas1\tpresent\tadopt\tnas\ttruenas\tE8:FF:1E:DF:94:05\t172.31.1.161\t172.31.1.31'* ]]
  # a node is filled in first (its install disk); one with no MAC too
  [[ "$output" == *$'node2\tpresent\tdefine\tnode\tdebian\t70:70:FC:05:2D:69\t172.31.1.41\t172.31.1.102'* ]]
  [[ "$output" == *$'node1\tdefined\tdefine\tnode\tdebian\t-\t-\t172.31.1.101'* ]]
  [[ "$output" == *$'172.31.1.47\tdiscovered\tdefine\t-\t-\t6A:00:11:22:33:44\t172.31.1.47'* ]]
  run "$CHM" device ls --unknown
  [ "${#lines[@]}" -eq 1 ]
  [[ "${lines[0]}" == 172.31.1.47$'\t'discovered* ]]
  adopted kvm1
  run "$CHM" device ls
  [[ "$output" == *$'kvm1\tadopted\t-'* ]]
  run "$CHM" device ls --pending
  [[ "$output" != *kvm1* ]]
}

@test "device show: a defined device's STATUS and NEXT in full and its definition; a discovered one by address" {
  sg_site
  discover
  run "$CHM" device show node2
  [ "$status" -eq 0 ]
  [[ "$output" == *"Status:   present"* && "$output" == *"Next:     chm device define node2 -i (its install disk)"* ]]
  [[ "$output" == *'mac_address: "70:70:FC:05:2D:69"'* ]]
  run "$CHM" device show 172.31.1.47
  [ "$status" -eq 0 ]
  [[ "$output" == *"Status:   discovered"* && "$output" == *"chm device define 172.31.1.47 --role <kind>"* ]]
  run env -u ANFS_TABLE "$CHM" device show kvm1 --json
  [ "$(echo "$output" | yq -p json .next)" = adopt ]
  run "$CHM" device show nope
  [ "$status" -eq 1 ]
}

@test "host ls: the adopted devices alone; adopted, then online by an update, changed, failed, missing" {
  ready_site
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  h="$SITES/sg/inventory/hosts.yml"
  run "$CHM" host ls
  [ -z "$output" ]
  adopted kvm1 node2
  export STUB_SSH_OK="172.31.1.21 172.31.1.41"
  run "$CHM" host ls
  [ "${#lines[@]}" -eq 2 ]
  [[ "$output" == *$'kvm1\tadopted\tupdate\tkvm\tpikvm'* ]]
  # a dry run records nothing; a real one each host its recap says passed
  stub_recap "kvm1 : ok=3 changed=1 unreachable=0 failed=0" "node2 : ok=2 changed=0 unreachable=0 failed=0"
  run "$CHM" host update kvm1 node2 -n
  run "$CHM" host ls
  [[ "$output" == *$'kvm1\tadopted\tupdate'* ]]
  run "$CHM" host update kvm1 node2 -y
  [ "$status" -eq 0 ]
  run "$CHM" host ls
  [[ "$output" == *$'kvm1\tonline\t-'* ]]
  # updated, but not at its target
  [[ "$output" == *$'node2\tfailed\tupdate'* ]]
  run "$CHM" host show node2
  [[ "$output" == *"it is at 172.31.1.41, not 172.31.1.102"* ]]
  # a verify that fails makes it failed; one that passes, online again
  stub_recap "kvm1 : ok=1 changed=0 unreachable=0 failed=1"
  run "$CHM" host verify kvm1
  run "$CHM" host ls
  [[ "$output" == *$'kvm1\tfailed\tupdate'* ]]
  run "$CHM" host show kvm1
  [[ "$output" == *"its last verify failed"* ]]
  stub_recap "kvm1 : ok=3 changed=0 unreachable=0 failed=0"
  run "$CHM" host verify kvm1
  grep -q 'playbooks/host-verify.yml -l kvm1' "$HOME/ansible-run" || grep -q 'host-verify.yml' "$HOME/ansible-run"
  run "$CHM" host ls
  [[ "$output" == *$'kvm1\tonline\t-'* ]]
  # its entry edited since: changed
  yq -i '.all.hosts.kvm1.atx = true' "$h"
  run "$CHM" host ls
  [[ "$output" == *$'kvm1\tchanged\tupdate'* ]]
  # the site key no longer logs in: failed, adopt
  export STUB_SSH_OK="172.31.1.41"
  run "$CHM" host ls
  [[ "$output" == *$'kvm1\tfailed\tadopt'* ]]
  # not on the LAN: missing
  yq -i 'del(.all.hosts.kvm1)' "$XDG_STATE_HOME/cm/sg/discovered.yml"
  run "$CHM" host ls
  [[ "$output" == *$'kvm1\tmissing\tdiscover'* ]]
}

@test "host ls: a reinstalled host's changed key says so; a device is not a host" {
  ready_site
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  adopted node2
  printf '#!/bin/sh\necho "WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!" >&2\nexit 255\n' > "$BATS_TEST_TMPDIR/stubs/ssh"
  run "$CHM" host ls
  [[ "$output" == *$'node2\tfailed\tforget-key'* ]]
  run "$CHM" host show node2
  [[ "$output" == *"ssh-keygen -f"*"-R 172.31.1.41"* ]]
  run "$CHM" host show kvm1
  [ "$status" -eq 1 ]
  [[ "$output" == *"kvm1 is not a host yet: chm device show kvm1"* ]]
  run "$CHM" host update kvm1 -y
  [ "$status" -eq 1 ]
}

@test "host show: the definition, where it is, its FQDN and playbook line; an unknown host fails" {
  sg_site
  discover
  adopted node2
  run "$CHM" host show node2
  [ "$status" -eq 0 ]
  [[ "$output" == *"node2 (node2.sg.rws.internal)"* && "$output" == *"Current:  172.31.1.41"* && "$output" == *"-l node2"* ]]
  run env -u ANFS_TABLE "$CHM" host show node2 --json
  [ "$(echo "$output" | yq -p json .storage)" = 172.31.2.102 ]
  run "$CHM" host show nope
  [ "$status" -eq 1 ]
}

@test "device define: a new node gets the kind's next name and its block's address; -n changes nothing" {
  sg_site
  discover
  before="$(cat "$SITES/sg/inventory/hosts.yml")"
  run "$CHM" device define 172.31.1.47 --role node -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"node4:"* && "$output" == *"target_ip: 172.31.1.104"* && "$output" == *"os: debian"* ]]
  [ "$(cat "$SITES/sg/inventory/hosts.yml")" = "$before" ]
  run "$CHM" device define 172.31.1.47 --role node --os proxmox -y
  [ "$status" -eq 0 ]
  h="$SITES/sg/inventory/hosts.yml"
  grep -q '# hand-written: this comment stays' "$h"
  grep -q 'mac_address: "6A:00:11:22:33:44"' "$h"          # quoted: never a base-60 integer
  [ "$(yq '.all.hosts.node4.target_ip' "$h")" = 172.31.1.104 ]
  [ "$(yq '.all.hosts.node4.os' "$h")" = proxmox ]
  # its discovery entry moved to its name: ls shows it at once
  run "$CHM" device ls
  [[ "$output" == *$'node4\tpresent\tdefine\tnode\tproxmox\t6A:00:11:22:33:44\t172.31.1.47\t172.31.1.104'* ]]
  run "$CHM" device ls --unknown
  [ -z "$output" ]
}

@test "device define refuses: no kind, a bad kind or os, the DHCP pool, another's target, a known device" {
  sg_site
  discover
  run "$CHM" device define 172.31.1.47 -y
  [ "$status" -eq 64 ]
  [[ "$output" == *"--role is needed"* ]]
  run "$CHM" device define 172.31.1.47 --role server -y
  [ "$status" -eq 64 ]
  run "$CHM" device define 172.31.1.47 --role truenas --os debian -y
  [ "$status" -eq 64 ]
  [[ "$output" == *"--os is a node's"* ]]
  run "$CHM" device define 172.31.1.47 --role node --target-ip 172.31.1.210 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"DHCP pool"* ]]
  run "$CHM" device define 172.31.1.47 --role node --target-ip 172.31.1.102 -y
  [ "$status" -eq 73 ]
  [[ "$output" == *"already the target of node2"* ]]
  run "$CHM" device define 172.31.1.41 --role node -y
  [ "$status" -eq 73 ]
  [[ "$output" == *"is node2 already"* ]]
  run "$CHM" device define 172.31.1.99 --role node -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"no discovered device at 172.31.1.99"* ]]
  run "$CHM" device define 172.31.1.47 pve_9 --role node -y
  [ "$status" -eq 64 ]
}

@test "device define <mac> <host>: fills in the MAC of a host declared without one, nothing else" {
  sg_site
  discover
  run "$CHM" device define 70:70:fc:00:00:01 node1 --role node -y
  [ "$status" -eq 64 ]
  run "$CHM" device define 70:70:fc:00:00:01 node1 -y
  [ "$status" -eq 0 ]
  h="$SITES/sg/inventory/hosts.yml"
  grep -q 'mac_address: "70:70:FC:00:00:01"' "$h"
  grep -q 'node1: *# off at discovery' "$h"                 # its comment kept (yq: alignment not)
  run "$CHM" device define 70:70:fc:00:00:02 node1 -y
  [ "$status" -eq 73 ]
}

@test "device define asks first, and without a terminal or -y it needs one" {
  sg_site
  discover
  run "$CHM" device define 172.31.1.47 --role node
  [ "$status" -eq 77 ]
  [ "$(yq '.all.hosts | has("node4")' "$SITES/sg/inventory/hosts.yml")" = false ]
}

@test "a site cm site new made has what chm reads: the IP plan, the groups, the automation account" {
  sg_site
  run "$CM" site new roc --name "RJ - US - ROC" --lan 172.31.9.0/24 --gateway 172.31.9.1 --storage 172.31.10.0/24
  [ "$status" -eq 0 ]
  gv="$SITES/roc/inventory/group_vars/all.yml"
  [ "$(yq .ip_blocks.node[0] "$gv")" = 100 ]
  [ "$(yq '.ansible_user' "$gv")" = '{{ automation_user }}' ]
  [ "$(yq .plugin "$SITES/roc/inventory/zz-groups.yml")" = ansible.builtin.constructed ]
  [ -f "$SITES/roc/inventory/group_vars/truenas.yml" ]
  [[ "$(yq '.chm' "$SITES/roc/cm.yml")" == ">="* ]]
  run "$CHM" status --site roc
  [ "$status" -eq 0 ]
  [[ "$output" == *"roc (RJ - US - ROC) · not discovered yet"* ]]
  run "$CHM" device ls --site roc
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a site is a directory with a cm.yml: one without is none; --site refuses a bad name" {
  site sg
  mkdir -p "$SITES/old/inventory"
  cp "$SITES/sg/inventory/hosts.yml" "$SITES/old/inventory/"
  run "$CHM" status --site old
  [ "$status" -eq 1 ]
  run env -u ANFS_TABLE "$CHM" status --json
  [ "$(echo "$output" | yq -p json .site)" = sg ]
  run "$CHM" device ls --site Bad
  [ "$status" -eq 64 ]
}

@test "a new site goes end to end: new, discover, define, ls" {
  run "$CM" site new lab --lan 172.31.1.0/24 --gateway 172.31.1.1 --domain lab.example.internal
  [ "$status" -eq 0 ]
  run "$CHM" device discover --site lab --from "$BATS_TEST_DIRNAME/fixtures/nmap-sg.txt"
  [ "$status" -eq 0 ]
  run "$CHM" device define 172.31.1.41 --role node --site lab -y
  [ "$status" -eq 0 ]
  run "$CHM" device define 172.31.1.161 --role truenas --site lab -y
  [ "$status" -eq 0 ]
  run "$CHM" device ls --site lab
  [[ "$output" == *$'node1\tpresent\tdefine\tnode\tdebian\t70:70:FC:05:2D:69\t172.31.1.41\t172.31.1.101'* ]]
  [[ "$output" == *$'nas1\tpresent\tadopt\tnas\ttruenas\tE8:FF:1E:DF:94:05\t172.31.1.161\t172.31.1.31'* ]]
}

@test "status: the hosts, the devices on their way, the key, and the next thing to do" {
  sg_site
  run "$CHM" status
  [[ "$output" == *"not discovered yet"* && "$output" == *"next: cm site key --generate (the site has no key)"* ]]
  run "$CM" site key --generate
  run "$CHM" status
  [[ "$output" == *"next: chm device discover"* ]]
  discover
  run "$CHM" status
  [[ "$output" == *"devices on their way: 5 present · 1 defined · 1 discovered"* ]]
  [[ "$output" != *"hosts:"* && "$output" == *"next: chm device define node3 -i (its install disk)"* ]]
  adopted kvm1
  STUB_SSH_OK=172.31.1.21 run "$CHM" status
  [[ "$output" == *"hosts: 1 adopted"* && "$output" == *"next: chm host update kvm1"* ]]
}

@test "device define takes the address from the site's own ip_blocks; a role with no block keeps its address" {
  sg_site
  discover
  # the site's plan, not chm's: nodes moved to .60-.69
  yq -i '.ip_blocks.node = [60, 69]' "$SITES/sg/inventory/group_vars/all.yml"
  run "$CHM" device define 172.31.1.47 --role node -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"target_ip: 172.31.1.64"* ]]
  # unmanaged has no block: the device keeps the address it has
  run "$CHM" device define 172.31.1.47 sw1 --role unmanaged -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"target_ip: 172.31.1.47"* ]]
  [[ "$output" == *"os: unmanaged"* ]]
  # a role whose block was removed: the same, and one that is off needs --target-ip
  yq -i 'del(.ip_blocks.nas)' "$SITES/sg/inventory/group_vars/all.yml"
  run "$CHM" device define 70:70:fc:00:00:07 nas2 --role truenas -n
  [ "$status" -eq 64 ]
  [[ "$output" == *"no block for nas"* ]]
}

@test "completion: commands, sub-commands, and the values of --role and --os (cli.sh lowercases a kind)" {
  run "$CHM" __complete ""
  [[ "$output" == *host* && "$output" == *device* && "$output" == *media* ]]
  [[ "$output" != *backplane* ]]
  [[ "$output" != *network* ]]
  run "$CHM" __complete device ""
  [[ "$output" == *define* && "$output" == *adopt* && "$output" == *discover* ]]
  run "$CHM" __complete host ""
  [[ "$output" == *update* && "$output" == *upgrade* && "$output" == *verify* ]]
  [[ "$output" != *add* && "$output" != *bootstrap* && "$output" != *apply* ]]
  run "$CHM" __complete device define --role ""
  [[ "$output" == *node* && "$output" == *truenas* && "$output" == *unmanaged* ]]
  run "$CHM" __complete device define --os ""
  [ "$output" = $'debian\nproxmox' ]
}

@test "status --json: next_command is the command alone; none when it is not one to type as it is" {
  sg_site
  run "$CM" site key --generate
  discover
  run env -u ANFS_TABLE "$CHM" status --json
  [ "$(echo "$output" | yq -p json .next)" = "chm device define node3 -i (its install disk)" ]
  [ "$(echo "$output" | yq -p json .next_command)" = "chm device define node3 -i" ]
  # node1 alone, with no MAC: its next has a placeholder, said but not a command
  yq -i 'del(.all.hosts.gw1) | del(.all.hosts.kvm1) | del(.all.hosts.nas1) | del(.all.hosts.node2) | del(.all.hosts.node3)' "$SITES/sg/inventory/hosts.yml"
  yq -i 'del(.all.children)' "$XDG_STATE_HOME/cm/sg/discovered.yml"
  run env -u ANFS_TABLE "$CHM" status --json
  [ "$(echo "$output" | yq -p json .next)" = "chm device define <its MAC> node1" ]
  [ "$(echo "$output" | yq -p json .next_command)" = "" ]
}

@test "package.yml is valid YAML that ppm can read: on cluster-manager, its links, no sshpass" {
  pkg="$BATS_TEST_DIRNAME/../package.yml"
  yq -e '.version and .description' "$pkg" >/dev/null
  (( $(yq '.description | length' "$pkg") < 80 ))
  ! grep -q sshpass <(yq '.system, .brew, .depends' "$pkg")
  [ "$(yq '.depends[0]' "$pkg")" = cluster-manager ]
  [ "$(yq -o json -I0 '.links' "$pkg")" = '[".local/lib/chm/",".local/lib/cm.d/cluster-host-manager/"]' ]
  # what cm ships is not chm's: no ssh include, no site skeleton
  [ ! -e "$BATS_TEST_DIRNAME/../home/.ssh" ]
  [ ! -e "$BATS_TEST_DIRNAME/../home/.local/lib/chm/skel" ]
}

# A stand-in for chm's venv: ansible-playbook records its arguments, the environment chm gives it
# and the keys in the agent it sees, then exits with $STUB_RC (default 0)
stub_venv() {
  local bin="$XDG_DATA_HOME/cm/chm/venv/bin"
  mkdir -p "$bin"
  cat > "$bin/ansible-playbook" <<'SH'
#!/usr/bin/env bash
out="$HOME/ansible-run"
{ printf 'ARG %s\n' "$@"
  printf 'ENV ANSIBLE_CONFIG=%s\nENV ANSIBLE_COLLECTIONS_PATH=%s\n' "$ANSIBLE_CONFIG" "$ANSIBLE_COLLECTIONS_PATH"
  printf 'ENV ANSIBLE_PRIVATE_KEY_FILE=%s\nENV ANSIBLE_SSH_COMMON_ARGS=%s\n' "${ANSIBLE_PRIVATE_KEY_FILE:-}" "${ANSIBLE_SSH_COMMON_ARGS:-}"
  printf 'AGENT_PID %s\n' "${SSH_AGENT_PID:-}"
  printf 'ENV PIKVM_SSH_OPTS=%s\n' "${PIKVM_SSH_OPTS:-}"
  printf 'ENV CHM_STATE=%s\n' "${CHM_STATE:-}"
  ssh-add -l 2>&1 | sed 's/^/KEY /'
} > "$out"
echo "PLAY RECAP stub"
exit "${STUB_RC:-0}"
SH
  chmod +x "$bin/ansible-playbook"
}

# The stand-in ansible-playbook's PLAY RECAP: one line per argument
stub_recap() {
  local bin="$XDG_DATA_HOME/cm/chm/venv/bin" line
  sed -i '/^echo "PLAY RECAP stub"$/,/^exit/{/^exit/!d}' "$bin/ansible-playbook"
  { echo 'echo "PLAY RECAP stub"'
    for line in "$@"; do printf 'echo %q\n' "$line"; done
  } > "$BATS_TEST_TMPDIR/recap"
  sed -i "/^exit/e cat $BATS_TEST_TMPDIR/recap" "$bin/ansible-playbook"
}

# Hosts the site has adopted (what a passing chm device adopt records)
adopted() {
  local h d="$XDG_STATE_HOME/cm/sg/hosts"
  mkdir -p "$d"
  for h in "$@"; do echo "adopted 1 test" > "$d/$h.state"; done
}

# The site like SG, discovered, with its key made and allowed
ready_site() {
  sg_site
  discover
  run "$CM" site key --generate sg
  [ "$status" -eq 0 ] || { echo "cm site key: $output"; false; }
  stub_venv
}

@test "device adopt refuses: no venv, no key, a key the site does not allow, an unknown host, a non-node" {
  sg_site
  discover
  run "$CHM" device adopt node2 -y
  [ "$status" -eq 69 ]
  [[ "$output" == *"chm setup"* ]]
  stub_venv
  run "$CHM" device adopt node2 -y
  [ "$status" -eq 69 ]
  [[ "$output" == *"has no key"* ]]
  mkdir -p "$XDG_DATA_HOME/cm/sg/ssh" "$SITES/sg/ssh"
  ssh-keygen -q -t ed25519 -N "" -f "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519"
  echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOtheroperatorkeyonlyxxxxxxxxxxxxxxxxxxxxxx other" > "$SITES/sg/ssh/authorized_keys"
  run "$CHM" device adopt node2 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"lock itself out"* ]]
  [ ! -e "$HOME/ansible-run" ]
  cat "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519.pub" >> "$SITES/sg/ssh/authorized_keys"
  run "$CHM" device adopt node9 -y
  [ "$status" -eq 1 ]
  yq -i '.all.hosts.kvm2 = {"mac_address": "30:52:53:0E:90:B6", "target_ip": "172.31.1.22", "role": "kvm", "os": "jetkvm"}' "$SITES/sg/inventory/hosts.yml"
  run "$CHM" device adopt kvm2 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"kvm2 is a kvm (jetkvm)"* ]]
}

@test "device adopt -n: adopt.yml for the devices, the site's inventory then its discovery, --check --diff" {
  ready_site
  export STUB_SSH_OK="172.31.1.21 172.31.1.161"
  run "$CHM" device adopt kvm1 nas1 -n
  [ "$status" -eq 0 ]
  [[ "$output" == *'$ ansible-playbook -i '* ]]
  [[ "$output" == *"adopt.yml -l kvm1,nas1 --check --diff"* ]]
  args="$(grep '^ARG ' "$HOME/ansible-run" | cut -c5- | paste -sd' ')"
  [[ "$args" == "-i $SITES/sg/inventory -i $XDG_STATE_HOME/cm/sg/discovered.yml "*"/ansible/playbooks/adopt.yml -l kvm1,nas1 --check --diff" ]]
  # a dry run adopts nothing
  run "$CHM" host ls
  [ -z "$output" ]
  grep -q "^ENV ANSIBLE_CONFIG=.*/lib/chm/ansible/ansible.cfg" "$HOME/ansible-run"
  grep -q "^ENV ANSIBLE_COLLECTIONS_PATH=$XDG_DATA_HOME/cm/chm/collections" "$HOME/ansible-run"
}

@test "a run uses the site's agent: only the site's key in it, ssh pinned to it, kept for its lifetime" {
  ready_site
  export STUB_SSH_OK=172.31.1.21
  run "$CHM" device adopt kvm1 -y
  [ "$status" -eq 0 ]
  [ "$(grep -c '^KEY ' "$HOME/ansible-run")" -eq 1 ]
  fp="$(ssh-keygen -lf "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519.pub" | awk '{ print $2 }')"
  grep -q "^KEY .*$fp" "$HOME/ansible-run"
  grep -q "^ENV ANSIBLE_SSH_COMMON_ARGS=-o IdentitiesOnly=yes -o UserKnownHostsFile=$XDG_STATE_HOME/cm/sg/ssh/known_hosts$" "$HOME/ansible-run"
  pub="$(sed -n 's/^ENV ANSIBLE_PRIVATE_KEY_FILE=//p' "$HOME/ansible-run")"
  [ "$(awk '{ print $2 }' "$pub")" = "$(awk '{ print $2 }' "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519.pub")" ]
  ! grep -q 'PRIVATE KEY' "$pub"
  # the site's agent, still there after the run, with the key
  [ -S "$CM_RUNTIME_DIR/sg/agent.sock" ]
  SSH_AUTH_SOCK="$CM_RUNTIME_DIR/sg/agent.sock" ssh-add -l | grep -q "$fp"
}

@test "a run with CM_SSH_PRIVATE_KEY puts that key in the agent, and the key is in no file chm wrote" {
  sg_site
  discover
  stub_venv
  mkdir -p "$SITES/sg/ssh"
  ssh-keygen -q -t ed25519 -N "" -C env -f "$HOME/envkey"
  cat "$HOME/envkey.pub" > "$SITES/sg/ssh/authorized_keys"
  export CM_SSH_PRIVATE_KEY="$(cat "$HOME/envkey")"
  rm "$HOME/envkey"
  STUB_SSH_OK=172.31.1.21 run "$CHM" device adopt kvm1 -y
  [ "$status" -eq 0 ]
  grep -q "^KEY .*$(ssh-keygen -lf "$HOME/envkey.pub" | awk '{ print $2 }')" "$HOME/ansible-run"
  ! grep -rq 'PRIVATE KEY' "$XDG_STATE_HOME/cm"
}

@test "the run is logged with its command and exit, and ansible-playbook's status is chm's" {
  ready_site
  adopted node2
  STUB_RC=2 run "$CHM" host update node2 -y --tags address
  [ "$status" -eq 2 ]
  [ "$(grep '^ARG ' "$HOME/ansible-run" | tail -4 | cut -c5- | paste -sd' ')" = "-l node2 --tags address" ]
  log="$(ls "$XDG_STATE_HOME"/cm/sg/chm/logs/*-update-node2.log)"
  grep -q '^\$ ansible-playbook ' "$log"
  grep -q 'PLAY RECAP stub' "$log"
  grep -q '^# exit 2$' "$log"
}

@test "host update and device adopt ask first; with no terminal and no -y they need one" {
  ready_site
  adopted node2
  run "$CHM" host update node2
  [ "$status" -eq 77 ]
  STUB_SSH_OK=172.31.1.21 run "$CHM" device adopt kvm1
  [ "$status" -eq 77 ]
  [ ! -e "$HOME/ansible-run" ]
}

@test "host update of the backplane: site.yml, here, with sudo, which needs a terminal when it asks; adopt too" {
  ready_site
  yq -i '.all.hosts.bp1 = {"mac_address": "88:A2:9E:A1:59:2A", "target_ip": "172.31.1.11", "role": "backplane", "os": "raspios"}' "$SITES/sg/inventory/hosts.yml"
  adopted bp1 node2
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\n[ "$1" = -n ] && exit 1\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/sudo"
  chmod +x "$BATS_TEST_TMPDIR/bin/sudo"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$CHM" host update bp1 -y
  [ "$status" -eq 77 ]
  [[ "$output" == *"needs sudo"* ]]
  # a run without the backplane does not ask
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$CHM" host update node2 -y
  [ "$status" -eq 0 ]
  ! grep -q -- '--ask-become-pass' "$HOME/ansible-run"
  printf '#!/bin/sh\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/sudo"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$CHM" host update bp1 -n
  [ "$status" -eq 0 ]
  grep -q 'playbooks/site.yml' "$HOME/ansible-run"
  grep -q '^ARG bp1$' "$HOME/ansible-run"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$CHM" device adopt bp1 -n
  [ "$status" -eq 0 ]
  grep -q 'playbooks/adopt.yml' "$HOME/ansible-run"
  grep -q '^ARG bp1$' "$HOME/ansible-run"
  # the old commands are gone
  run "$CHM" backplane apply -y
  [ "$status" -eq 64 ]
}

@test "an old discovery is run again first; live, that is sudo nmap, which needs a terminal" {
  ready_site
  touch -d '2 hours ago' "$XDG_STATE_HOME/cm/sg/discovered.yml"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\n[ "$1" = -n ] && exit 1\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/sudo"
  chmod +x "$BATS_TEST_TMPDIR/bin/sudo"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$CHM" device adopt kvm1 -y
  [ "$status" -eq 77 ]
  [[ "$output" == *"discovering again first"* && "$output" == *"nmap under sudo"* ]]
  [ ! -e "$HOME/ansible-run" ]
}

@test "a command is printed as a person would type it: quoted only where it has to be" {
  source "$BATS_TEST_DIRNAME/../home/.local/lib/chm/sh/setup.sh" 2>/dev/null || true
  [ "$(chm_cmdline ansible-playbook -l node2,node3 --check)" = "ansible-playbook -l node2,node3 --check" ]
  [ "$(chm_cmdline echo "a b" "it's")" = "echo 'a b' 'it'\\''s'" ]
}

@test "a printed command shows paths under HOME as ~/, which the shell expands back" {
  source "$BATS_TEST_DIRNAME/../home/.local/lib/chm/sh/setup.sh" 2>/dev/null || true
  [ "$(chm_cmdline ansible-playbook -i "$HOME/sites/sg/inventory")" = "ansible-playbook -i ~/sites/sg/inventory" ]
  [ "$(chm_cmdline ls "$HOME/a b")" = "ls '$HOME/a b'" ]
  eval "[ $(chm_cmdline "$HOME/x") = $HOME/x ]"
}

# ssh and pikvm stand-ins: ssh exits $SSH_RC (0: root takes the site key), pikvm records its args
kvm_stubs() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho "ssh $*" >> "$HOME/ssh-run"\nexit "${SSH_RC:-0}"\n' > "$BATS_TEST_TMPDIR/bin/ssh"
  # like the real one: -H is an option of each command, after it
  printf '#!/bin/sh\n[ "$1" = -H ] && { echo "pikvm: unknown command -H" >&2; exit 64; }\necho "pikvm $*" >> "$HOME/pikvm-run"\n' > "$BATS_TEST_TMPDIR/bin/pikvm"
  printf '#!/bin/sh\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/sudo"
  chmod +x "$BATS_TEST_TMPDIR/bin"/*
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "device adopt of a PiKVM: the site key tried as root first, only the play when it works" {
  ready_site
  kvm_stubs
  SSH_RC=0 run "$CHM" device adopt kvm1 -y
  [ "$status" -eq 0 ]
  grep -q 'IdentitiesOnly=yes' "$HOME/ssh-run"
  grep -q 'root@172.31.1.21 true' "$HOME/ssh-run"
  [ ! -e "$HOME/pikvm-run" ]
  grep -q 'adopt.yml' "$HOME/ansible-run"
  grep -q '^ARG kvm1$' "$HOME/ansible-run"
}

@test "device adopt of a PiKVM that does not take the key: copy-id needs a terminal; -n says it would run it" {
  ready_site
  kvm_stubs
  SSH_RC=255 run "$CHM" device adopt kvm1 -y
  [ "$status" -eq 77 ]
  [[ "$output" == *"pikvm copy-id asks for root's password"* ]]
  [ ! -e "$HOME/ansible-run" ]
  SSH_RC=255 run "$CHM" device adopt kvm1 -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"would run pikvm copy-id -H root@172.31.1.21"* ]]
  grep -q -- '--check' "$HOME/ansible-run"
}

@test "host update takes a PiKVM and a TrueNAS; device adopt still refuses a JetKVM" {
  ready_site
  kvm_stubs
  adopted kvm1 nas1
  run "$CHM" host update kvm1 nas1 -y
  [ "$status" -eq 0 ]
  grep -q 'site.yml' "$HOME/ansible-run"
  grep -q '^ARG kvm1,nas1$' "$HOME/ansible-run"
  yq -i '.all.hosts.kvm2 = {"mac_address": "30:52:53:0E:90:B6", "target_ip": "172.31.1.22", "role": "kvm", "os": "jetkvm"}' "$SITES/sg/inventory/hosts.yml"
  run "$CHM" device adopt kvm2 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"kvm2 is a kvm (jetkvm): adopt is for node, pikvm, truenas, backplane hosts only"* ]]
}

@test "media apply: media.yml for the site; it needs a backplane defined" {
  ready_site
  kvm_stubs
  run "$CHM" media apply -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"defines no backplane"* ]]
  yq -i '.all.hosts.bp1 = {"mac_address": "88:A2:9E:A1:59:2A", "target_ip": "172.31.1.11", "role": "backplane", "os": "raspios"}' "$SITES/sg/inventory/hosts.yml"
  run "$CHM" media apply -n
  [ "$status" -eq 0 ]
  grep -q 'playbooks/media.yml' "$HOME/ansible-run"
  grep -q -- '--check' "$HOME/ansible-run"
  # the stack tools the play runs (pikvm) get chm's ssh options: the site key only
  grep -q '^ENV PIKVM_SSH_OPTS=-o IdentitiesOnly=yes -o IdentityFile=.*/site.pub' "$HOME/ansible-run"
  # the media role's staging is chm's state for the site (CHM_STATE), not the repo's
  grep -qx "ENV CHM_STATE=$XDG_STATE_HOME/cm/sg/chm" "$HOME/ansible-run"
  ! grep -qx 'ARG --tags' "$HOME/ansible-run"
  # --boot-config: the boot configuration alone, its tag
  run "$CHM" media apply --boot-config -n
  [ "$status" -eq 0 ]
  [ "$(grep '^ARG ' "$HOME/ansible-run" | grep -A1 -x 'ARG --tags' | tail -1)" = "ARG boot-config" ]
}

@test "the agent is cm's: a chm run starts it for CM_AGENT_LIFETIME, cm site agent sees it and stops it" {
  ready_site
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  run "$CM" site agent --status
  [ "$status" -eq 1 ]
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/ssh"
  chmod +x "$BATS_TEST_TMPDIR/bin/ssh"
  CM_AGENT_LIFETIME=2h PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$CHM" host ssh node2 -- true
  [ "$status" -eq 0 ]
  run "$CM" site agent --status
  [ "$status" -eq 0 ]
  [[ "$output" == *"the site key loaded, 1h 59m left"* || "$output" == *"the site key loaded, 2h 00m left"* ]]
  sock="$CM_RUNTIME_DIR/sg/agent.sock"
  [ "$(SSH_AUTH_SOCK="$sock" ssh-add -l | grep -c .)" -eq 1 ]
  [ "$(stat -c %a "$XDG_STATE_HOME/cm/sg/ssh")" = 700 ]
  run "$CM" site agent --stop
  [ "$status" -eq 0 ]
  [ ! -e "$sock" ]
}

@test "a run's agent: another key in it (the site key changed) is replaced by the site's" {
  ready_site
  run "$CM" site agent
  sock="$CM_RUNTIME_DIR/sg/agent.sock"
  ssh-keygen -q -t ed25519 -N "" -f "$HOME/stray"
  SSH_AUTH_SOCK="$sock" ssh-add -D >/dev/null 2>&1
  SSH_AUTH_SOCK="$sock" ssh-add -q "$HOME/stray"
  STUB_SSH_OK=172.31.1.21 run "$CHM" device adopt kvm1 -y
  [ "$status" -eq 0 ]
  [ "$(SSH_AUTH_SOCK="$sock" ssh-add -l | grep -c .)" -eq 1 ]
  SSH_AUTH_SOCK="$sock" ssh-add -l | grep -q "$(ssh-keygen -lf "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519.pub" | awk '{ print $2 }')"
}

@test "the site's ssh config: <host>.<site> and the FQDN, where the discovery saw it, the right user" {
  sg_site
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  discover
  c="$XDG_STATE_HOME/cm/sg/ssh/config"
  [ -f "$c" ]
  grep -q '^Host node2.sg node2.sg.rws.internal$' "$c"
  grep -A2 '^Host node2.sg ' "$c" | grep -q 'HostName 172.31.1.41'      # where it is now
  grep -A2 '^Host node2.sg ' "$c" | grep -q 'User ansible'
  grep -A2 '^Host kvm1.sg ' "$c" | grep -q 'User root'
  grep -A2 '^Host node1.sg ' "$c" | grep -q 'HostName 172.31.1.101'     # not seen: its target
  ! grep -q '^Host gw1' "$c"                                            # unmanaged: no entry
  ! grep -q '^Host node2 ' "$c"                                          # never a bare name
  grep -A5 '^Host \*.sg \*.sg.rws.internal' "$c" | grep -q "IdentityAgent $CM_RUNTIME_DIR/sg/agent.sock"
  grep -A5 '^Host \*.sg ' "$c" | grep -q 'IdentitiesOnly yes'
  [ "$(stat -c %a "$c")" = 600 ]
  # adding a host puts it in
  run "$CHM" device define 172.31.1.47 --role node -y
  grep -q '^Host node4.sg ' "$c"
}

@test "chm host ssh <host>: through the site's agent, the site key alone, words after it go on to ssh" {
  ready_site
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "$HOME/ssh-args"\n' > "$BATS_TEST_TMPDIR/bin/ssh"
  chmod +x "$BATS_TEST_TMPDIR/bin/ssh"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run "$CHM" host ssh node2 -- uptime
  [ "$status" -eq 0 ]
  grep -qx "IdentityAgent=$CM_RUNTIME_DIR/sg/agent.sock" "$HOME/ssh-args"
  grep -qx 'IdentitiesOnly=yes' "$HOME/ssh-args"
  grep -qx 'ansible@172.31.1.41' "$HOME/ssh-args"
  [ "$(tail -1 "$HOME/ssh-args")" = uptime ]
  run "$CHM" host ssh gw1
  [ "$status" -eq 1 ]
  [[ "$output" == *"chm does not ssh to it"* ]]
}

@test "a site with no hosts yet: host ls is empty, not a blank row; discovery and its ssh config work" {
  run "$CM" site new lab --lan 172.31.1.0/24 --gateway 172.31.1.1 --domain lab.example.internal
  run "$CHM" host ls --site lab
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run "$CHM" device discover --site lab --from "$BATS_TEST_DIRNAME/fixtures/nmap-sg.txt"
  [ "$status" -eq 0 ]
  [ -f "$XDG_STATE_HOME/cm/lab/ssh/config" ]
}

@test "the host entries are where cm's ssh include reads them; chm ships no include of its own" {
  sg_site
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  discover
  c="$XDG_STATE_HOME/cm/sg/ssh/config"
  [ -f "$c" ]
  inc="$(sed -n 's/^Include //p' "$BATS_TEST_DIRNAME/../../cluster-manager/home/.ssh/config.d/05-cm.conf")"
  [ "$inc" = "~/.local/state/cm/*/ssh/config" ]
  compgen -G "$HOME/${inc#\~/}" | grep -qx "$c"
  grep -q "Included by ~/.ssh/config.d/05-cm.conf" "$c"
  grep -q "(cm site agent)" "$c"
}

@test "the agent's files are runtime: in CM_RUNTIME_DIR, the live one refused under a test" {
  ready_site
  STUB_SSH_OK=172.31.1.21 run "$CHM" device adopt kvm1 -y
  [ "$status" -eq 0 ]
  [ -S "$CM_RUNTIME_DIR/sg/agent.sock" ]
  [ ! -e "$XDG_STATE_HOME/cm/sg/ssh/agent.sock" ]
  [ "$(stat -c %a "$CM_RUNTIME_DIR/sg")" = 700 ]
  grep -q "IdentityAgent $CM_RUNTIME_DIR/sg/agent.sock" "$XDG_STATE_HOME/cm/sg/ssh/config"
  CM_RUNTIME_DIR="/tmp/cm-$(id -u)" STUB_SSH_OK=172.31.1.21 run "$CHM" device adopt kvm1 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"refusing /tmp/cm-$(id -u) under a test"* ]]
}

@test "host upgrade -n: upgrade.yml for the hosts, --check; it asks first; PiKVMs only, for now" {
  ready_site
  kvm_stubs
  adopted kvm1 node2
  run "$CHM" host upgrade kvm1 -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"upgrade.yml -l kvm1 --check --diff"* ]]
  [[ "$output" == *"DRY RUN"* ]]
  rm "$HOME/ansible-run"
  run "$CHM" host upgrade kvm1
  [ "$status" -eq 77 ]
  [ ! -e "$HOME/ansible-run" ]
  run "$CHM" host upgrade node2 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"node2 is a node (debian): upgrade is for pikvm hosts only, for now"* ]]
}

# The venv the Ansible checks run with: CHM_TEST_VENV (and CHM_TEST_COLLECTIONS), else the one
# chm setup made in the operator's HOME, read-only. Into REPLY and TEST_COLLECTIONS.
test_venv() {
  local home
  home="$(getent passwd "$(id -un)" | cut -d: -f6)"
  REPLY="${CHM_TEST_VENV:-$home/.local/share/cm/chm/venv}"
  TEST_COLLECTIONS="${CHM_TEST_COLLECTIONS:-$(dirname "$REPLY")/collections}"
}

# Every task file, imported statically so Ansible parses it (a playbook's --syntax-check does not
# load what a role includes at run time). With the operator's real chm venv, when there is one.
@test "every playbook and role task file parses as Ansible" {
  local venv cols ans
  test_venv
  venv="$REPLY" cols="$TEST_COLLECTIONS"
  [[ -x "$venv/bin/ansible-playbook" ]] || skip "no chm venv at $venv (chm setup, or CHM_TEST_VENV)"
  ans="$BATS_TEST_DIRNAME/../home/.local/lib/chm/ansible"
  for f in "$ans"/roles/*/tasks/*.yml; do
    printf -- '- hosts: localhost\n  gather_facts: false\n  tasks:\n    - ansible.builtin.import_tasks: %s\n' "$f" > "$HOME/p.yml"
    ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" \
      run "$venv/bin/ansible-playbook" --syntax-check -i localhost, "$HOME/p.yml"
    [ "$status" -eq 0 ] || { echo "$f: $output"; false; }
  done
  for f in "$ans"/playbooks/*.yml; do
    ANSIBLE_CONFIG="$ans/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$cols" \
      run "$venv/bin/ansible-playbook" --syntax-check -i localhost, "$f"
    [ "$status" -eq 0 ] || { echo "$f: $output"; false; }
  done
}

@test "every host declares a role and an os chm knows, or no play runs" {
  ready_site
  yq -i 'del(.all.hosts.gw1.os)' "$SITES/sg/inventory/hosts.yml"
  adopted node2
  run "$CHM" host update node2 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"gw1 declares no os"* ]]
  [[ "$output" == *"role and os unmanaged"* ]]
  [ ! -e "$HOME/ansible-run" ]
  yq -i '.all.hosts.gw1.os = "unmanaged" | .all.hosts.node3.os = "debain"' "$SITES/sg/inventory/hosts.yml"
  run "$CHM" host update node2 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"node3: os debain is not one chm knows"* ]]
  yq -i '.all.hosts.node3.os = "debian" | .all.hosts.node3.role = "nodes"' "$SITES/sg/inventory/hosts.yml"
  run "$CHM" cluster verify
  [ "$status" -eq 1 ]
  [[ "$output" == *"node3: role nodes is not one chm knows"* ]]
}

# Ansible itself refuses a host missing role or os: the skeleton's zz-groups.yml is strict, and
# chm's ansible.cfg makes a source that will not parse an error (by default only a warning)
@test "cm's site skeleton's groups are strict: Ansible will not load a host without os" {
  local venv
  test_venv
  venv="$REPLY"
  [[ -x "$venv/bin/ansible-inventory" ]] || skip "no chm venv at $venv (chm setup, or CHM_TEST_VENV)"
  mkdir -p "$HOME/inv"
  cp "$CM_LIB_DIR/skel/site/inventory/zz-groups.yml" "$HOME/inv/"
  printf 'all:\n  hosts:\n    gw1: {role: unmanaged, os: unmanaged}\n    node2: {role: node, os: debian}\n' > "$HOME/inv/hosts.yml"
  export ANSIBLE_CONFIG="$BATS_TEST_DIRNAME/../home/.local/lib/chm/ansible/ansible.cfg"
  run "$venv/bin/ansible-inventory" -i "$HOME/inv" --graph
  [ "$status" -eq 0 ]
  [[ "$output" == *"@unmanaged"* && "$output" == *"@debian"* && "$output" == *"@storage_network"* ]]
  printf 'all:\n  hosts:\n    gw1: {role: unmanaged}\n' > "$HOME/inv/hosts.yml"
  run "$venv/bin/ansible-inventory" -i "$HOME/inv" --graph
  [ "$status" -ne 0 ]
  [[ "$output" == *"'os' is undefined"* ]]
}

@test "the commands moved: status is chm's top-level one now; ssh is host ssh; the site's are cm's" {
  ready_site
  run "$CHM" status
  [ "$status" -eq 0 ]
  run "$CHM" ssh node2
  [ "$status" -eq 64 ]
  run "$CHM" site status
  [ "$status" -eq 64 ]
}

@test "media verify: host-verify.yml for the site, with sudo; it needs a backplane" {
  ready_site
  kvm_stubs
  run "$CHM" media verify
  [ "$status" -eq 1 ]
  [[ "$output" == *"defines no backplane"* ]]
  yq -i '.all.hosts.bp1 = {"mac_address": "88:A2:9E:A1:59:2A", "target_ip": "172.31.1.11", "role": "backplane", "os": "raspios"}' "$SITES/sg/inventory/hosts.yml"
  run "$CHM" media verify
  [ "$status" -eq 0 ]
  grep -q 'playbooks/host-verify.yml' "$HOME/ansible-run"
  ! grep -q -- '--check' "$HOME/ansible-run"
}

@test "host bootstrap of a TrueNAS that does not take the key: the web UI's first-contact steps and the site's key, exit 75" {
  ready_site
  kvm_stubs
  printf 'bootstrap_user: truenas_admin\n' > "$SITES/sg/inventory/group_vars/truenas.yml"
  SSH_RC=255 run "$CHM" device adopt nas1 -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"First contact is by hand, once, in its web UI"* ]]
  [[ "$output" == *"https://172.31.1.161 (log in as truenas_admin)"* ]]
  [[ "$output" == *"Allow all sudo commands with no password"* ]]
  [[ "$output" == *"$(cat "$XDG_DATA_HOME/cm/sg/ssh/id_ed25519.pub" | awk '{ print $2 }')"* ]]
  grep -q 'truenas_admin@172.31.1.161 true' "$HOME/ssh-run"
  [ ! -e "$HOME/ansible-run" ]
  SSH_RC=0 run "$CHM" device adopt nas1 -y
  [ "$status" -eq 0 ]
  grep -q 'adopt.yml' "$HOME/ansible-run"
}

@test "device define fills in a declared host: its install disk, only that line, the rest of hosts.yml as written" {
  sg_site
  discover
  # hand formatting: a blank line and an aligned comment
  yq -i '.all.hosts.node3.storage_mac = ""' "$SITES/sg/inventory/hosts.yml"
  sed -i 's/^    node3:$/\n    node3:                  # Maxtang mini PC/; s/^      storage_mac: ""$/      storage_mac: ""                    # USB, later/' "$SITES/sg/inventory/hosts.yml"
  cp "$SITES/sg/inventory/hosts.yml" "$HOME/before.yml"
  run "$CHM" device define node3 --install-disk /dev/disk/by-id/nvme-TEST_SSD_1TB_S123 -y
  [ "$status" -eq 0 ]
  [[ "$output" == *"Fill in node3's definition"* && "$output" == *"install_disk: /dev/disk/by-id/nvme-TEST_SSD_1TB_S123"* ]]
  [ "$(yq '.all.hosts.node3.install_disk' "$SITES/sg/inventory/hosts.yml")" = /dev/disk/by-id/nvme-TEST_SSD_1TB_S123 ]
  # one line added, nothing else touched
  [ "$(diff "$HOME/before.yml" "$SITES/sg/inventory/hosts.yml" | grep -c '^[<>]')" -eq 1 ]
  # a set one is changed on its line, the comment in its column
  run "$CHM" device define node3 --install-disk /dev/disk/by-id/nvme-OTHER -y
  [ "$status" -eq 0 ]
  [ "$(diff "$HOME/before.yml" "$SITES/sg/inventory/hosts.yml" | grep -c '^[<>]')" -eq 1 ]
  # nothing to fill in, a non-node's disk, a /dev/sdX name warned about
  run "$CHM" device define node3 -y
  [ "$status" -eq 64 ]
  [[ "$output" == *"nothing to fill in"* ]]
  run "$CHM" device define nas1 --install-disk /dev/disk/by-id/x -y
  [ "$status" -eq 64 ]
  run "$CHM" device define node3 --install-disk /dev/sda -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"not a /dev/disk/by-id/ name"* ]]
}

@test "device define -i asks for what is not given, the install disk too" {
  sg_site
  discover
  printf '\n\n\n\n/dev/disk/by-id/nvme-ASKED\n\n' > "$HOME/answers"
  ANFS_TEST_TERMINAL=1 run "$CHM" device define node3 -i -n < "$HOME/answers"
  [ "$status" -eq 0 ]
  [[ "$output" == *"install disk"* ]]
  [[ "$output" == *"install_disk: /dev/disk/by-id/nvme-ASKED"* ]]
}

@test "device define of a new device: a block after the last host, in the file's indentation, the rest as written" {
  sg_site
  discover
  printf '\n    # the last host\n' >> "$SITES/sg/inventory/hosts.yml"
  cp "$SITES/sg/inventory/hosts.yml" "$HOME/before.yml"
  run "$CHM" device define 172.31.1.47 --role node --install-disk /dev/disk/by-id/nvme-NEW -y
  [ "$status" -eq 0 ]
  [ "$(yq '.all.hosts.node4.target_ip' "$SITES/sg/inventory/hosts.yml")" = 172.31.1.104 ]
  [ "$(yq '.all.hosts.node4.install_disk' "$SITES/sg/inventory/hosts.yml")" = /dev/disk/by-id/nvme-NEW ]
  [ "$(yq '.all.hosts.node4.mac_address | style' "$SITES/sg/inventory/hosts.yml")" = double ]
  # only added lines
  ! diff "$HOME/before.yml" "$SITES/sg/inventory/hosts.yml" | grep -q '^<'
  grep -q '^    # the last host$' "$SITES/sg/inventory/hosts.yml"
}


@test "device adopt of a node: its install first (no disk: define it; -n says; no terminal: 77); installed, the play" {
  ready_site
  yq -i '.all.hosts.bp1 = {"mac_address": "88:A2:9E:A1:59:2A", "target_ip": "172.31.1.11", "role": "backplane", "os": "raspios"}' "$SITES/sg/inventory/hosts.yml"
  # not at its target with the key, and no install disk
  run "$CHM" device adopt node2 -y
  [ "$status" -eq 75 ]
  [[ "$output" == *"chm device define node2 -i"* ]]
  yq -i '.all.hosts.node2.install_disk = "/dev/disk/by-id/nvme-X"' "$SITES/sg/inventory/hosts.yml"
  run "$CHM" device adopt node2 -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"ALL OF /dev/disk/by-id/nvme-X IS ERASED"* && "$output" == *"adopt would: make the boot media"* ]]
  [ ! -e "$HOME/ansible-run" ]
  # the erase is confirmed by name, -y or not: that needs a terminal
  run "$CHM" device adopt node2 -y
  [ "$status" -eq 77 ]
  [ ! -e "$HOME/ansible-run" ]
  # alongside another device: on its own
  run "$CHM" device adopt node2 kvm1 -y
  [ "$status" -eq 1 ]
  [[ "$output" == *"adopt it on its own"* ]]
  # installed: at its target, taking the site key as root; adopt is the play, and records it
  yq -i '.all.hosts.node2.target_ip = "172.31.1.41"' "$SITES/sg/inventory/hosts.yml"
  stub_recap "node2 : ok=4 changed=2 unreachable=0 failed=0"
  STUB_SSH_OK=172.31.1.41 run "$CHM" device adopt node2 -y
  [ "$status" -eq 0 ]
  grep -q 'playbooks/adopt.yml' "$HOME/ansible-run"
  [[ "$output" == *"Next: chm host update node2"* ]]
  STUB_SSH_OK=172.31.1.41 run "$CHM" host ls
  [[ "$output" == *$'node2\tadopted\tupdate'* ]]
  run "$CHM" device ls
  [[ "$output" == *$'node2\tadopted\t-'* ]]
}

@test "device adopt --reinstall: one node; a failed adopt records nothing" {
  ready_site
  run "$CHM" device adopt kvm1 --reinstall -y
  [ "$status" -eq 64 ]
  run "$CHM" device adopt node2 node3 --reinstall -y
  [ "$status" -eq 64 ]
  yq -i '.all.hosts.node2.install_disk = "/dev/disk/by-id/nvme-X"' "$SITES/sg/inventory/hosts.yml"
  run "$CHM" device adopt node2 --reinstall -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"is to be reinstalled"* ]]
  stub_recap "kvm1 : ok=1 changed=0 unreachable=1 failed=0"
  STUB_SSH_OK=172.31.1.21 run "$CHM" device adopt kvm1 -y
  run "$CHM" device ls
  [[ "$output" == *$'kvm1\tpresent\tadopt'* ]]
}

@test "status --json: the layer's object cm status reads, its counts by STATUS, exit 0 whatever the state" {
  # a site with nothing: still one object, exit 0
  site sg "RJ - SG"
  : > "$SITES/sg/inventory/hosts.yml"
  run env -u ANFS_TABLE "$CHM" status --json --site sg </dev/null
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json -o json -I0 '[.tool, .title, .site]')" = '["chm","hosts","sg"]' ]
  [ "$(echo "$output" | yq -p json -o json -I0 '.counts')" = '{}' ]
  rm -rf "$SITES/sg"
  sg_site
  run "$CM" site key --generate
  discover
  printf 'automation_user: ansible\n' >> "$SITES/sg/inventory/group_vars/all.yml"
  adopted kvm1 node2
  STUB_SSH_OK="172.31.1.21 172.31.1.41" run env -u ANFS_TABLE "$CHM" status --json </dev/null
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -c .)" -eq 1 ]
  [ "$(echo "$output" | yq -p json .counts.adopted)" -eq 2 ]
  [ "$(echo "$output" | yq -p json .counts.present)" -eq 3 ]
  [ "$(echo "$output" | yq -p json .counts.defined)" -eq 1 ]
  [ "$(echo "$output" | yq -p json .counts.discovered)" -eq 1 ]
  [ "$(echo "$output" | yq -p json '.counts.adopted | tag')" = '!!int' ]
  [ "$(echo "$output" | yq -p json .summary)" = "2 adopted · 3 present · 1 defined · 1 discovered" ]
  [ "$(echo "$output" | yq -p json .next)" = "chm host update kvm1" ]
  [ "$(echo "$output" | yq -p json .next_command)" = "chm host update kvm1" ]
  # online: the counts follow, and the next is the first host that has one
  echo "updated 1 $(cd "$SITES/sg" && H=kvm1 yq -o=json -I=0 '.all.hosts[strenv(H)]' inventory/hosts.yml | sha256sum | cut -c1-16)" >> "$XDG_STATE_HOME/cm/sg/hosts/kvm1.state"
  STUB_SSH_OK="172.31.1.21 172.31.1.41" run env -u ANFS_TABLE "$CHM" status --json </dev/null
  [ "$(echo "$output" | yq -p json .counts.online)" -eq 1 ]
  [ "$(echo "$output" | yq -p json .counts.adopted)" -eq 1 ]
  [ "$(echo "$output" | yq -p json .next_command)" = "chm host update node2" ]
  [[ "$(echo "$output" | yq -p json .summary)" == "1 online · 1 adopted · "* ]]
}

# What csm publishes after an apply: its VMs on the LAN, in the site's state (cm's hosts.d)
published() {
  mkdir -p "$XDG_STATE_HOME/cm/sg/hosts.d"
  cat > "$XDG_STATE_HOME/cm/sg/hosts.d/csm.yml" <<'YAML'
hosts:
  vyos1:
    address: 172.31.1.41
    mac: "6a:00:11:22:33:44"
YAML
}

@test "a MAC another tool published is that tool's: device ls shows it present, its ROLE the tool, NEXT -; never unknown" {
  sg_site
  discover
  published
  run "$CHM" device ls
  [ "$status" -eq 0 ]
  [[ "$output" == *$'vyos1\tpresent\t-\tcsm\t-\t6A:00:11:22:33:44\t172.31.1.47\t172.31.1.41'* ]]
  [[ "$output" != *$'172.31.1.47\tdiscovered'* ]]
  run "$CHM" device ls --unknown
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run env -u ANFS_TABLE "$CHM" device ls --json
  [ "$(echo "$output" | yq -p json '.[] | select(.device == "vyos1") | .tool')" = csm ]
  [ "$(echo "$output" | yq -p json '.[] | select(.device == "node2") | .tool // ""')" = "" ]
  run "$CHM" device show vyos1
  [ "$status" -eq 0 ]
  [[ "$output" == *"Published by csm"* ]]
  # not a device for hosts.yml, and not one on its way
  run "$CHM" device define 172.31.1.47 --role node -y
  [ "$status" -eq 73 ]
  [[ "$output" == *"vyos1, which csm published"* ]]
  run "$CM" site key --generate
  run "$CHM" status
  [[ "$output" == *"devices on their way: 5 present · 1 defined"$'\n'* && "$output" != *vyos1* ]]
  run env -u ANFS_TABLE "$CHM" status --json
  [ "$(echo "$output" | yq -p json '.counts.discovered // 0')" -eq 0 ]
}

@test "the library is found through CM_LIB_DIR; without stack/cluster-manager chm says so, 69" {
  site sg
  CM_LIB_DIR="$HOME/nowhere" run "$CHM" status
  [ "$status" -eq 69 ]
  [ "$output" = "chm: stack/cluster-manager is not installed" ]
  # unset, it is ~/.local/lib/cm: the package's link
  ( unset CM_LIB_DIR; run "$CHM" status; [ "$status" -eq 69 ] )
  ln -s "$CM_LIB_DIR" "$HOME/.local/lib/cm"
  env -u CM_LIB_DIR "$CHM" status >/dev/null
  run "$CHM" status
  [ "$status" -eq 0 ]
}

@test "the layer: chm registers with cm (cm.d/cluster-host-manager/layer), and cm status shows its counts and next" {
  f="$BATS_TEST_DIRNAME/../home/.local/lib/cm.d/cluster-host-manager/layer"
  grep -qx 'CM_LAYER_TOOL=chm' "$f"
  grep -qx 'CM_LAYER_ORDER=10' "$f"
  grep -qx 'CM_LAYER_TITLE=hosts' "$f"
  sg_site
  run "$CM" site key --generate
  discover
  mkdir -p "$HOME/.local/lib/cm.d"
  ln -s "$(dirname "$f")" "$HOME/.local/lib/cm.d/cluster-host-manager"
  ln -s "$CHM" "$BATS_TEST_TMPDIR/stubs/chm"
  run env -u ANFS_TABLE "$CM" status --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | yq -p json '.layers[0].tool')" = chm ]
  [ "$(echo "$output" | yq -p json '.layers[0].status')" = ok ]
  [ "$(echo "$output" | yq -p json '.layers[0].counts.present')" -eq 5 ]
  [ "$(echo "$output" | yq -p json '.layers[0].next_command')" = "chm device define node3 -i" ]
}

@test "the names on the hosts are chm's: no cim in chm's code, plays or files but the removal of the old ones" {
  local lib="$BATS_TEST_DIRNAME/../home/.local/lib/chm" bad
  bad="$(grep -rniI 'cim' "$lib" "$BATS_TEST_DIRNAME/../home" "$BATS_TEST_DIRNAME/../package.yml" "$BATS_TEST_DIRNAME/../README.md" |
    grep -v -e '90-cim-{{ automation_user }}' -e '90-cim\.conf' -e 'cim-media\.exports' -e "old name (cim, before chm" -e "(cim, before chm, of /srv/cim/media)" || true)"
  [ -z "$bad" ] || { echo "$bad"; false; }
  grep -q '^media_image: /srv/chm/media/ventoy.img$' "$lib/ansible/roles/media/defaults/main.yml"
  grep -q '^media_mount: /run/chm-media$' "$lib/ansible/roles/media/defaults/main.yml"
  grep -q '/etc/sudoers.d/90-chm-{{ automation_user }}' "$lib/ansible/roles/media/templates/preseed.cfg.j2"
  grep -q 'dest: /etc/sudoers.d/90-chm-{{ automation_user }}' "$lib/ansible/roles/bootstrap/tasks/debian.yml"
  grep -A2 'path: /etc/sudoers.d/90-cim-{{ automation_user }}' "$lib/ansible/roles/bootstrap/tasks/debian.yml" | grep -q 'state: absent'
}
