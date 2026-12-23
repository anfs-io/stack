#!/usr/bin/env bats
# The home adapter (home/.local/lib/wsm.d/claude/home): when wsm home move moves a directory
# (~/spaces to ~/.local/share/anfs/spaces), Claude Code's records of the projects in it follow:
# their project directories (transcripts, memory) and .claude.json's per-project keys. plan says
# them and changes nothing; move moves them; a name already taken stays. HOME in the temp dir.
# Run: bats packages/claude/tests/home.bats

HM="$BATS_TEST_DIRNAME/../home/.local/lib/wsm.d/claude/home"

setup() {
  mkdir -p "$BATS_TEST_TMPDIR/home"
  HOME="$BATS_TEST_TMPDIR/home"
  unset CLAUDE_CONFIG_DIR
  export HOME
  P="$HOME/.claude/projects" O="/u/me/spaces" N="/u/me/.local/share/anfs/spaces"
  mkdir -p "$P/-u-me-spaces-anfs/memory" "$P/-u-me-spaces" "$P/-u-me-spacesx" "$P/-u-me-work-j1"
  echo note > "$P/-u-me-spaces-anfs/memory/MEMORY.md"
  printf '{"projects":{"/u/me/spaces/anfs":{"t":1},"/u/me/spaces":{"t":2},"/u/me/spacesx":{"t":3},"/u/me/work/j1":{"t":4}},"other":5}\n' > "$HOME/.claude.json"
}

@test "plan: what it would move, nothing moved" {
  run "$HM" plan "$O" "$N"
  [ "$status" -eq 0 ]
  [[ "$output" == *"$P/-u-me-spaces-anfs	$P/-u-me--local-share-anfs-spaces-anfs"* ]]
  [[ "$output" == *"$P/-u-me-spaces	$P/-u-me--local-share-anfs-spaces"* ]]
  [[ "$output" == *".claude.json: /u/me/spaces/anfs	$N/anfs"* ]]
  [[ "$output" != *spacesx* && "$output" != *work* ]]
  [ -d "$P/-u-me-spaces-anfs" ]
  [ "$(jq -r '.projects | keys | join(" ")' "$HOME/.claude.json")" = "/u/me/spaces /u/me/spaces/anfs /u/me/spacesx /u/me/work/j1" ]
}

@test "move: the project directories and keys follow, the rest stays" {
  run "$HM" move "$O" "$N"
  [ "$status" -eq 0 ]
  [ -f "$P/-u-me--local-share-anfs-spaces-anfs/memory/MEMORY.md" ] && [ ! -e "$P/-u-me-spaces-anfs" ]
  [ -d "$P/-u-me-spacesx" ] && [ -d "$P/-u-me-work-j1" ]
  [ "$(jq -r '.projects["'"$N"'/anfs"].t, .projects["'"$N"'"].t, .projects["/u/me/spacesx"].t, .other' "$HOME/.claude.json" | tr '\n' ' ')" = "1 2 3 5 " ]
  [ "$(jq -r '.projects | has("/u/me/spaces/anfs")' "$HOME/.claude.json")" = false ]
}

@test "a name already taken stays, said; the others move" {
  mkdir -p "$P/-u-me--local-share-anfs-spaces-anfs"
  run "$HM" move "$O" "$N"
  [ "$status" -eq 0 ]
  [[ "$output" == *"there already"* ]]
  [ -d "$P/-u-me-spaces-anfs" ] && [ -d "$P/-u-me--local-share-anfs-spaces" ]
}
