#!/usr/bin/env bats
# agents/<name>/agent.yml, this source's agent definitions (the catalog kind agents/, agm help
# agents): each checked against agm's schema (agent.schema.yml) with core's schema.sh, from the
# core checkout beside this one (a job's worktrees, the anfs space's links) or ANFS_TEST_LIB's;
# each one's instructions beside it and not empty.
# Run: timeout 120 bats agents/tests/agents.bats </dev/null

setup() {
  local lib="${ANFS_TEST_LIB:-}" b
  for b in "$BATS_TEST_DIRNAME/../../../agm-kernel/distro/lib/anfs" "$BATS_TEST_DIRNAME/../../../kernel/distro/lib/anfs"; do
    [[ -n "$lib" || ! -f "$b/schema.sh" ]] || lib="$b"
  done
  if [[ -z "$lib" ]]; then
    lib="${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}"
  fi
  [[ -f "$lib/schema.sh" ]] || skip "anfs's libraries are not at $lib"
  LIB=$(cd -P "$lib" && pwd -P)
  SCHEMA="$LIB/../../../packages/agm/home/.local/share/agm/agent.schema.yml"
  [[ -f "$SCHEMA" ]] || skip "no agm schema beside $LIB"
  AGENTS=$(cd "$BATS_TEST_DIRNAME/.." && pwd)
}

@test "every agent.yml is valid against agm's schema" {
  local f n=0
  for f in "$AGENTS"/*/agent.yml; do
    run bash -c 'source "$1/bash.sh" 2>/dev/null || true; source "$1/schema.sh"
      anfs_schema_check "$2" "$3" . agent || exit 2
      for i in "${!ANFS_SCHEMA_F_PATH[@]}"; do echo "${ANFS_SCHEMA_F_LEVEL[i]} ${ANFS_SCHEMA_F_PATH[i]}: ${ANFS_SCHEMA_F_MSG[i]}"; done' _ "$LIB" "$SCHEMA" "$f"
    [ "$status" -eq 0 ] || { echo "$f: $output"; false; }
    [ -z "$output" ] || { echo "$f: $output"; false; }
    n=$((n + 1))
  done
  [ "$n" -ge 1 ]
}

@test "every agent's instructions are beside it, not empty" {
  local f ins
  for f in "$AGENTS"/*/agent.yml; do
    ins=$(yq -r '.instructions // ""' "$f")
    [[ -z "$ins" ]] || [ -s "${f%/*}/$ins" ] || { echo "$f: $ins missing"; false; }
  done
}

@test "anfs/coordinator: the coordinator role, always running, interactive, on a budget" {
  f="$AGENTS/coordinator/agent.yml"
  [ "$(yq -r '[.role, .run, .session, .budget_usd] | join(" ")' "$f")" = "coordinator always interactive 5" ]
}

@test "anfs/context-keeper: one headless turn per changed context, writing through cxm summary set only" {
  f="$AGENTS/context-keeper/agent.yml"
  [ "$(yq -r '[.role, .run, .session, .budget_usd, (.wake | join(","))] | join(" ")' "$f")" = "context event headless 0.5 context.gathered" ]
  [ "$(yq -r '.tools[] | select(test("^Bash")) | select(test("^Bash\\((cxm (show|history|path|summary show|summary set)|dsm (show|list)|git log):\\*\\)$") | not)' "$f")" = "" ]
  [ "$(yq -r '.skills | join(" ")' "$f")" = "anfs/cxm anfs/dsm" ]
}
