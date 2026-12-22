# guard.bats's setup (the same file in anfs/opencode and anfs/pi): a temp HOME, a git work tree at
# ~/r, and a stub agm on PATH that answers `guard check --json` by the path (main/: block, warn/:
# warn, skip/: a skip, else not governed) and records AGM_AGENT and its arguments in calls.

guard_setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  command -v node >/dev/null || skip "no node"
  command -v jq >/dev/null || skip "no jq"
  export HOME="$BATS_TEST_TMPDIR/home" XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/home/.config" XDG_CACHE_HOME="$BATS_TEST_TMPDIR/home/.cache"
  unset AGM_CACHE_HOME AGM_AGENT DSM_AGENT PI_CODING_AGENT_DIR
  mkdir -p "$BATS_TEST_TMPDIR/bin" "$HOME/r/.git"
  F="$PKG/home/.local/lib/agm.d/$1/agm-guard.ts"
  AD="$PKG/home/.local/lib/agm.d/$1/adapter"
  cat > "$BATS_TEST_TMPDIR/bin/agm" <<STUB
#!/bin/sh
echo "\$AGM_AGENT \$*" >> "$BATS_TEST_TMPDIR/calls"
p=\$5
case "\$p" in
  */main/*) echo '{"path":"'"\$p"'","verdict":"block","reason":"on the default branch (main) of acme/app: work on a branch","skip":null}'; exit 1 ;;
  */warn/*) echo '{"path":"'"\$p"'","verdict":"warn","reason":"on the default branch (main) of acme/app","skip":null}' ;;
  */skip/*) echo '{"path":"'"\$p"'","verdict":"allowed","reason":"under a skip","skip":{"space":"acme"}}' ;;
  *) echo '{"path":"'"\$p"'","verdict":"not governed","reason":"","skip":null}' ;;
esac
STUB
  chmod +x "$BATS_TEST_TMPDIR/bin/agm"
  # no agm of the machine's: only the stub's directory and the system's (node and jq beside them)
  PATH="$BATS_TEST_TMPDIR/bin:$(dirname "$(command -v node)"):$(dirname "$(command -v jq)"):/usr/bin:/bin"
  export PATH
}

jf() { jq -r "$2" <<< "$1"; }

# The adapter on its link at <shown> ($T): missing, synced, up to date, checked, a person's file kept
adapter_cases() {
  run "$AD" guard check
  [ "$status" -eq 1 ] && [[ "$output" == *"not linked (missing): $1 (agm sync)" ]]
  run "$AD" hooks sync
  [ "$status" -eq 0 ] && [ "$(readlink "$T")" = "$F" ]
  run "$AD" hooks sync
  [[ "$output" == *"up to date"* ]]
  run "$AD" guard check
  [ "$status" -eq 0 ] && [[ "$output" == "agm's guard plugin is linked: $1" ]]
  run "$AD" turn
  [ "$status" -eq 69 ]
  "$AD" hooks remove
  [ ! -e "$T" ] && [ ! -L "$T" ]
  echo mine > "$T"
  run "$AD" hooks sync
  [ "$status" -eq 1 ] && [ "$(cat "$T")" = mine ]
  "$AD" hooks remove
  [ "$(cat "$T")" = mine ]
}
