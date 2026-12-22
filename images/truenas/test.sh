#!/bin/bash
# truenas: runs on the host, not in the guest: pmm has no login in an installer image (anfs/pmm's
# install.sh). A throwaway boot of the build is running; its port 80 is forwarded to this host
# ($ANFS_TEST_FORWARD), and the first boot (the middleware's setup, DHCP) is waited for up to
# $ANFS_TEST_TIMEOUT. The web API and the web UI answer.
set -uo pipefail
rc=0
ok()  { echo "ok  $*"; }
bad() { echo "not ok  $*"; rc=1; }
wait_s="${ANFS_TEST_TIMEOUT:-900}"

port=$($ANFS_TEST_FORWARD 80) || { bad "no forward to the guest's port 80"; exit 1; }
ok "the guest's port 80 is 127.0.0.1:$port"
start=$(date +%s)
until v=$(curl -fsS --max-time 5 "http://127.0.0.1:$port/api/versions" 2>/dev/null); do
  if (( $(date +%s) - start >= wait_s )); then
    bad "/api/versions did not answer in ${wait_s}s (the console: ${ANFS_TEST_SERIAL_LOG:-?})"
    exit 1
  fi
  sleep 5
done
ok "/api/versions answers after $(( $(date +%s) - start ))s: $v"
code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 "http://127.0.0.1:$port/ui/" 2>/dev/null)
[[ "$code" == 200 ]] && ok "the web UI answers (/ui/: 200)" || bad "the web UI: /ui/ gave ${code:-nothing}"
exit $rc
