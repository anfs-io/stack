#!/bin/bash
# rails-dev: runs as root in a throwaway boot of the build. debian-13's checks that still matter,
# then Ruby, Rails, the pg gem, psql and Node as the image's user, in a login shell (as a
# machine's user gets them)
set -uo pipefail
u="${ANFS_IMAGE_USER:-pmm}" rc=0
ok()   { echo "ok  $*"; }
bad()  { echo "not ok  $*"; rc=1; }
as()   { su -l "$u" -c "bash -lc $(printf '%q' "$1")" </dev/null 2>&1; }

test -f /etc/pmm-image && ok "built by pmm: $(tr '\n' ' ' < /etc/pmm-image)" || bad "no /etc/pmm-image"
systemctl is-active --quiet ssh && ok "ssh is running" || bad "ssh is not running"
sudo -n -u "$u" sudo -n true && ok "$u has passwordless sudo" || bad "$u has no passwordless sudo"

v=$(as 'ruby --version');   [[ "$v" == ruby\ * ]]  && ok "$v" || bad "ruby: $v"
v=$(as 'rails --version');  [[ "$v" == Rails\ * ]] && ok "$v" || bad "rails: $v"
v=$(as 'ruby -e "require %q(pg); puts PG.library_version"') && [[ "$v" =~ ^[0-9]+$ ]] &&
  ok "the pg gem loads (libpq $v)" || bad "pg: $v"
v=$(as 'psql --version');   [[ "$v" == psql* ]]    && ok "$v" || bad "psql: $v"
v=$(as 'node --version');   [[ "$v" == v* ]]       && ok "node $v" || bad "node: $v"
# what goes in no VM: the image carries core and stack only (anfs-j9p7)
v=$(as "anfs source ls --json | yq -p json -r '.[].source' | sort | paste -sd' ' -")
[[ "$v" == "anfs/kernel anfs/extensions" ]] && ok "sources: anfs/kernel anfs/extensions" || bad "sources: $v (want anfs/kernel and anfs/extensions only)"
exit $rc
