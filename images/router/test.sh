#!/bin/bash
# router: runs as root in a throwaway boot of the build. debian-13's checks that still matter,
# then the static router: packages, forwarding sysctls, the services enabled (dnsmasq not), the
# default ruleset loaded and keeping ssh open, unattended-upgrades for Debian-Security only
set -uo pipefail
u="${ANFS_IMAGE_USER:-pmm}" rc=0
ok()  { echo "ok  $*"; }
bad() { echo "not ok  $*"; rc=1; }

test -f /etc/pmm-image && ok "built by pmm: $(tr '\n' ' ' < /etc/pmm-image)" || bad "no /etc/pmm-image"
systemctl is-active --quiet ssh && ok "ssh is running" || bad "ssh is not running"
sudo -n -u "$u" sudo -n true && ok "$u has passwordless sudo" || bad "$u has no passwordless sudo"

for p in nftables keepalived frr dnsmasq wireguard-tools conntrack unattended-upgrades; do
  v=$(dpkg-query -W -f '${db:Status-Status} ${Version}' "$p" 2>/dev/null)
  [[ "$v" == installed\ * ]] && ok "$p ${v#installed }" || bad "$p is not installed"
done
modinfo wireguard >/dev/null 2>&1 && ok "the kernel has wireguard" || bad "no wireguard module"

want() { local got; got=$(sysctl -n "$1" 2>/dev/null)
  [[ "$got" == "$2" ]] && ok "$1 = $2" || bad "$1 = ${got:-?}, want $2"; }
want net.ipv4.ip_forward 1
want net.ipv6.conf.all.forwarding 1
want net.ipv4.conf.all.rp_filter 2
want net.ipv4.conf.default.rp_filter 2
want net.ipv4.ip_nonlocal_bind 1

for s in nftables keepalived frr unattended-upgrades apt-daily.timer apt-daily-upgrade.timer; do
  systemctl is-enabled --quiet "$s" && ok "$s is enabled" || bad "$s is not enabled"
done
systemctl is-enabled --quiet dnsmasq && bad "dnsmasq is enabled (cim's kind enables it per site)" ||
  ok "dnsmasq is not enabled (cim's kind enables it per site)"

nft -c -f /etc/nftables.conf && ok "/etc/nftables.conf parses" || bad "/etc/nftables.conf does not parse"
systemctl is-active --quiet nftables && ok "nftables loaded the ruleset at boot" || bad "nftables is not active"
in=$(nft list chain inet filter input 2>/dev/null)
grep -q 'policy drop' <<<"$in" && grep -q 'tcp dport 22 accept' <<<"$in" &&
  ok "input: policy drop, ssh accepted" || bad "input chain: ${in:-missing}"
grep -q 'policy drop' <<<"$(nft list chain inet filter forward 2>/dev/null)" &&
  ok "forward: policy drop" || bad "forward is not policy drop"

# unattended-upgrades: on, and every origin it takes is the security suite
[[ "$(apt-config dump APT::Periodic::Unattended-Upgrade)" == *'"1"'* ]] &&
  ok "APT::Periodic::Unattended-Upgrade 1" || bad "APT::Periodic::Unattended-Upgrade is not 1"
mapfile -t o < <(apt-config dump Unattended-Upgrade::Origins-Pattern | sed -n 's/^Unattended-Upgrade::Origins-Pattern:: "\(.*\)";$/\1/p')
n=0; for x in "${o[@]}"; do [[ "$x" == *-security*Debian-Security* ]] && n=$((n + 1)); done
(( ${#o[@]} > 0 && n == ${#o[@]} )) && ok "unattended-upgrades takes the security suite only: ${o[*]}" ||
  bad "unattended-upgrades origins: ${o[*]:-none}"
[[ "$(apt-config dump Unattended-Upgrade::Automatic-Reboot)" == *'"false"'* ]] &&
  ok "no automatic reboot" || bad "Unattended-Upgrade::Automatic-Reboot is not false"
grep -rqsE '^[^#]*-security' /etc/apt/sources.list /etc/apt/sources.list.d/ &&
  ok "a security source is configured" || bad "no -security apt source"
exit $rc
