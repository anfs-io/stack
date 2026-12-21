#!/usr/bin/env bats
# dvm.d/tailscale/tailnet, core/dvm's tailnet adapter: offline. tailscale, curl and fnox are
# stubs on PATH (curl logs its method, URL and the config it read on stdin, the key masked), and
# every run is in a temp HOME. Nothing touches a tailnet or the network.
#
#   timeout 120 bats packages/tailscale/tests/tailnet.bats </dev/null

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  AD="$PKG/home/.local/lib/dvm.d/tailscale/tailnet"
  T="$BATS_TEST_TMPDIR"
  export HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config"
  mkdir -p "$HOME/.config/tailscale" "$T/bin"
  unset TS_API_KEY TSM_TAILSCALE_HOME
  export TAILSCALE_BIN="$T/bin/tailscale" TSM_API_URL="https://api.example.com/api/v2"
  printf '#!/bin/sh\necho "$*" >> "%s/ts.log"\n[ "$1 $2" = "status --json" ] && cat "%s/status.json"\n' "$T" "$T" > "$T/bin/tailscale"
  printf '{"BackendState":"Running","Self":{"ID":"nAbC123CNTRL","HostName":"third","OS":"macOS","TailscaleIPs":["100.64.0.3"]}}\n' > "$T/status.json"
  # curl: what it was asked (the key masked), and $T/code for the status (200 by default)
  cat > "$T/bin/curl" <<STUB
#!/usr/bin/env bash
cfg=\$(cat)
args="\$*"
printf '%s | %s\n' "\$(sed 's/tskey-api-[A-Za-z0-9-]*/KEY/' <<< "\$cfg")" "\$args" >> "$T/curl.log"
[[ "\$args" != *"\$(sed -n 's/.*Bearer //p' <<< "\$cfg" | tr -d '"')"* ]] || echo "KEY IN ARGV" >> "$T/curl.log"
printf '{"message":"nope"}\n%s' "\$(cat "$T/code" 2>/dev/null || echo 200)"
STUB
  chmod +x "$T/bin/"*
  export PATH="$T/bin:$PATH"
}

@test "facts: the node from tailscale status --json, read only" {
  run "$AD" facts
  [ "$status" -eq 0 ]
  [ "$output" = '{"node":"nAbC123CNTRL","name":"third","os":"macOS"}' ]
  [ "$(cat "$T/ts.log")" = "status --json" ]
  # logged out: no node, 69
  printf '{"BackendState":"NeedsLogin","Self":{"ID":""}}\n' > "$T/status.json"
  run "$AD" facts
  [ "$status" -eq 69 ]
  # no CLI: 69
  TAILSCALE_BIN="$T/none" PATH="/usr/bin:/bin" run "$AD" facts
  [ "$status" -eq 69 ] || [[ -x /usr/bin/tailscale || -x /usr/local/bin/tailscale || -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ]]
}

@test "approve and remove: Tailscale's API, the key on curl's stdin only, never printed" {
  export TS_API_KEY=tskey-api-kTEST-SECRETVALUE
  run "$AD" approve nAbC123CNTRL
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" != *SECRETVALUE* ]]
  grep -q 'header = "Authorization: Bearer KEY" | .*-X POST .*--data {"authorized":true}.* https://api.example.com/api/v2/device/nAbC123CNTRL/authorized' "$T/curl.log"
  run "$AD" remove nAbC123CNTRL
  [ "$status" -eq 0 ]
  grep -q -- '-X DELETE .*https://api.example.com/api/v2/device/nAbC123CNTRL$' "$T/curl.log"
  ! grep -q 'KEY IN ARGV\|SECRETVALUE' "$T/curl.log"
  # gone already: done
  echo 404 > "$T/code"
  run "$AD" remove nAbC123CNTRL
  [ "$status" -eq 0 ]
  # refused: 1, the status and the API's message, never the key
  echo 403 > "$T/code"
  run "$AD" approve nAbC123CNTRL
  [ "$status" -eq 1 ]
  [[ "$output" == *"HTTP 403 (nope)"* && "$output" != *SECRETVALUE* ]]
}

@test "the key from fnox in ~/.config/tailscale; none, or not an API token, is 69; a bad node or verb is 64" {
  printf '#!/bin/sh\n[ "$1 $2" = "get TS_API_KEY" ] && [ "$PWD" = "%s" ] && echo tskey-api-kFNOX-SECRET\n' "$HOME/.config/tailscale" > "$T/bin/fnox"
  chmod +x "$T/bin/fnox"
  run "$AD" approve nX1CNTRL
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q 'device/nX1CNTRL/authorized' "$T/curl.log"
  rm "$T/bin/fnox"
  run "$AD" approve nX1CNTRL
  [ "$status" -eq 69 ]
  [[ "$output" == *"no Tailscale API key"* ]]
  TS_API_KEY=tskey-client-abc run "$AD" approve nX1CNTRL
  [ "$status" -eq 69 ]
  TS_API_KEY=tskey-api-x run "$AD" approve 'n1;rm'
  [ "$status" -eq 64 ]
  run "$AD" sideways
  [ "$status" -eq 64 ]
  run "$AD" approve
  [ "$status" -eq 64 ]
  # it never runs tailscale up, set or serve
  [ ! -f "$T/ts.log" ] || ! grep -qE '^(up|set|serve)' "$T/ts.log"
}
