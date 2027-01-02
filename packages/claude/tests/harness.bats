#!/usr/bin/env bats
# anfs/claude's harness block (meta.harness.model, effort, dirs, options; basin 99da0b2c6m): what
# core's agm makes of it. No claude runs.
#   bats packages/claude/tests/harness.bats </dev/null

H=claude
bats_require_minimum_version 1.5.0

# core's agm, from the core checkout ANFS_TEST_LIB names (its distro/lib/anfs) or the one beside
# this checkout (a job's worktrees, the anfs space's links); ppm a stub listing this package's
# meta.harness, as ppm list --meta harness gives it; a temp HOME with every XDG directory in it
setup() {
  local lib="${ANFS_TEST_LIB:-$BATS_TEST_DIRNAME/../../../../kernel/distro/lib/anfs}"
  [[ -f "$lib/cli.sh" ]] || skip "no core checkout at $lib"
  KERNEL=$(cd -P "$lib/../../.." && pwd -P)
  [[ -f "$KERNEL/packages/agm/home/.local/lib/anfs/tools/agm/harness.sh" ]] || skip "core's agm has no harness blocks (basin stage 2)"
  PKG=$(cd -P "$BATS_TEST_DIRNAME/.." && pwd -P)
  T=$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)
  unset ANFS_JOB ANFS_RUN ANFS_ACTOR ANFS_SPACE "${!ANFS_AGM_@}" $(for _p in ${_ANFS_TEST_UNSET:-}; do compgen -v "$_p"; done)
  export HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" XDG_DATA_HOME="$T/home/.local/share"
  export XDG_STATE_HOME="$T/home/.local/state" XDG_CACHE_HOME="$T/home/.cache" XDG_RUNTIME_DIR="$T/run"
  export ANFS_LIB="$lib" ANFS_LOG=off ANFS_EVENT_LOG=off _ANFS_TABLE= _ANFS_MACHINE_DEFAULT=
  [ "$HOME" != /Users/robertroach ] && [ "$HOME" != "/home/${USER:-}" ]
  mkdir -p "$HOME/.local/bin" "$HOME/.local/lib/anfs/tools" "$T/bin"
  ln -s "$KERNEL/packages/agm/home/.local/bin/agm" "$HOME/.local/bin/agm"
  ln -s "$KERNEL/packages/agm/home/.local/lib/anfs/tools/agm" "$HOME/.local/lib/anfs/tools/agm"
  P="$PKG/package.yml" yq -o json -I0 '[{"package": "anfs/" + (strenv(P) | sub(".*/packages/"; "") | sub("/package.yml$"; "")),
    "status": "installed", "version": .version, "value": (.meta.harness | to_json(0))}]' "$PKG/package.yml" > "$T/harness.json"
  printf '#!/usr/bin/env bash\n[[ "$*" == *"--meta harness"* ]] && cat "%s" || echo "[]"\n' "$T/harness.json" > "$T/bin/ppm"
  printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/bin/psm"; cp "$T/bin/psm" "$T/bin/wsm"
  chmod +x "$T/bin/ppm" "$T/bin/psm" "$T/bin/wsm"
  ln -s "$(command -v bash)" "$T/bin/bash"; ln -s "$(command -v yq)" "$T/bin/yq"
  export PATH="$T/bin:/usr/bin:/bin:/usr/sbin:/sbin"
}

agm() { run --separate-stderr "$HOME/.local/bin/agm" "$@" </dev/null; }
# the argv agm builds for <args> (agm harness show --json's), one JSON array
argv() { agm --json harness show "$@"; [ "$status" -eq 0 ] || { echo "$status: $stderr"; return 1; }; yq -p json -o json -I0 '.argv' <<< "$output"; }

@test "meta.harness's block: agm's check passes it (installation validate, RULE block)" {
  agm --json installation validate "$H"
  [ "$(yq -p json -r '.[] | select(.rule == "block") | .status' <<< "$output")" = ok ] || { echo "$output"; false; }
}

@test "argv: a bare id for Anthropic's models, --effort, --add-dir a directory, permissions" {
  run argv claude --model anthropic/claude-opus-5-6 --effort high --dir /a --option permissions=skip
  [ "$output" = '["--model","claude-opus-5-6","--effort","high","--add-dir","/a","--dangerously-skip-permissions"]' ] || { echo "$output"; false; }
  run argv claude --model 'opus[1m]' --option permissions=accept-edits
  [ "$output" = '["--model","opus[1m]","--permission-mode","acceptEdits"]' ] || { echo "$output"; false; }
  agm harness show claude --model openrouter/anthropic/claude-opus-5.6
  [ "$status" -eq 64 ] && [[ "$stderr" == *"takes no provider openrouter (its providers: anthropic)"* ]] || { echo "$stderr"; false; }
  agm harness show claude --effort minimal
  [ "$status" -eq 64 ] && [[ "$stderr" == *"cannot pass effort minimal"* ]] || { echo "$stderr"; false; }
}
