#!/bin/bash
# solana-dev: runs as root in a throwaway boot of the build. debian-13's checks that still
# matter, then the Solana toolchain as the image's user, in a login shell (as a machine's user
# gets it), at the versions anfs/solana pins (its package.yml in the guest's stack clone)
set -uo pipefail
u="${ANFS_IMAGE_USER:-pmm}" rc=0
ok()   { echo "ok  $*"; }
bad()  { echo "not ok  $*"; rc=1; }
as()   { su -l "$u" -c "bash -lc $(printf '%q' "$1")" </dev/null 2>&1; }

test -f /etc/pmm-image && ok "built by pmm: $(tr '\n' ' ' < /etc/pmm-image)" || bad "no /etc/pmm-image"
systemctl is-active --quiet ssh && ok "ssh is running" || bad "ssh is not running"
sudo -n -u "$u" sudo -n true && ok "$u has passwordless sudo" || bad "$u has no passwordless sudo"

pkg=$(as "anfs source ls --json | yq -p json -r '.[] | select(.source == \"anfs/extensions\") | .path'")/packages/solana/package.yml
pin() { as "yq -r '.meta.solana.$1' '$pkg'"; }
agave=$(pin agave) sbf=$(pin sbf) anchor=$(pin anchor)
[[ -n "$agave" && "$agave" != null ]] && ok "anfs/solana pins Agave $agave, cargo-build-sbf $sbf, Anchor $anchor" ||
  bad "no anfs/solana pins in $pkg"

v=$(as 'solana --version');          [[ "$v" == "solana-cli $agave"* ]]      && ok "$v" || bad "solana: $v"
v=$(as 'cargo-build-sbf --version'); [[ "$v" == *"$sbf"* ]]                 && ok "${v%%$'\n'*}" || bad "cargo-build-sbf: $v"
v=$(as 'anchor --version');          [[ "$v" == "anchor-cli $anchor"* ]]     && ok "$v (avm's proxy)" || bad "anchor: $v"
v=$(as 'agave-install list');        [[ "$v" == *"$agave"* ]]                && ok "agave-install lists $agave" || bad "agave-install: $v"
v=$(as 'node --version');            [[ "$v" == v* ]]                        && ok "node $v" || bad "node: $v"
# what goes in no VM: the image carries core and stack only (anfs-j9p7)
v=$(as "anfs source ls --json | yq -p json -r '.[].source' | sort | paste -sd' ' -")
[[ "$v" == "anfs/kernel anfs/extensions" ]] && ok "sources: anfs/kernel anfs/extensions" || bad "sources: $v (want anfs/kernel and anfs/extensions only)"
exit $rc
