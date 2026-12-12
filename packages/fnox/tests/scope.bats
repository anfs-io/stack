#!/usr/bin/env bats
# fnox_wrap's per-command prefix against a project's value, with the real fnox (mise's, 1.52):
# the most specific scope wins first (a project's fnox.toml over the person's files), then the
# prefix within a scope. The scope comes from `fnox list --sources`, so these pin its format too.
#
# Each case runs fnox.sh under bash 5.2+ and `zsh -f` with `env -i`: a temp HOME, every XDG_* and
# FNOX_CONFIG_DIR inside it, PATH only fnox's dir and the system's. Plain values (the `plain`
# provider), no 1Password, no network, the daemon off.
# Run: bats packages/fnox/tests/scope.bats

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  FNOX_SH="$PKG/home/.config/sh/20-tools/fnox.sh"
  FNOX_BIN=$(mise which fnox 2>/dev/null) || FNOX_BIN=$(command -v fnox) || skip "no fnox"
  case $("$FNOX_BIN" --version 2>/dev/null) in
    'fnox 1.'*) ;;
    *) skip "these pin fnox 1.x" ;;
  esac
  BASH5=bash
  [ -x "${HOMEBREW_PREFIX:-/nonexistent}/bin/bash" ] && BASH5="$HOMEBREW_PREFIX/bin/bash"
  "$BASH5" -c '[ "${BASH_VERSINFO[0]}${BASH_VERSINFO[1]}" -ge 52 ]' || skip "$BASH5 is older than 5.2"
  ZSH=$(command -v zsh) || skip "no zsh"
  T="$BATS_TEST_TMPDIR/t"
  CFG="$T/config/fnox"
  PROJ="$T/proj"
  mkdir -p "$CFG" "$T/state" "$T/home" "$T/data" "$T/cache" "$PROJ/sub"
  printf '[daemon]\nenabled = false\n' > "$CFG/config.toml"
  # The person's values file: a shared key, and pi's own
  cat > "$CFG/person.toml" <<'EOF'
[providers.plain]
type = "plain"

[secrets]
KEY = { provider = "plain", value = "person-key", env = "exec" }
PI__KEY = { provider = "plain", value = "person-pi-key", env = "exec" }
EOF
  # A stand-in for each command: what reached it
  for c in pi opencode; do
    printf '#!/bin/sh\necho "%s: KEY=${KEY-unset} PI__KEY=${PI__KEY-unset}"\n' "$c" > "$T/home/$c"
    chmod +x "$T/home/$c"
  done
}

# run_in <dir>: run the script on stdin there, under bash and zsh; each prints the same
run_in() {
  local dir=$1 sh out first='' body
  body=$(cat)
  for sh in "$BASH5" "$ZSH"; do
    out=$(cd "$dir" && env -i PATH="$T/home:${FNOX_BIN%/*}:/usr/bin:/bin" HOME="$T/home" \
      XDG_CONFIG_HOME="$T/config" XDG_STATE_HOME="$T/state" XDG_DATA_HOME="$T/data" \
      XDG_CACHE_HOME="$T/cache" "$sh" -c '. "$1"; fnox_wrap pi KEY; fnox_wrap opencode KEY
'"$body"'
echo "shell: KEY=${KEY-unset}"' "$sh" "$FNOX_SH" 2>&1)
    if [ -z "$first" ]; then first=$out
    elif [ "$out" != "$first" ]; then echo "bash and zsh differ:"; diff <(echo "$first") <(echo "$out"); return 1
    fi
  done
  printf '%s\n' "$first"
}

@test "outside a project: pi gets its prefixed value as KEY, opencode the shared one" {
  run run_in "$T/home" <<<'pi; opencode'
  [ "$status" -eq 0 ]
  [ "$output" = "pi: KEY=person-pi-key PI__KEY=unset
opencode: KEY=person-key PI__KEY=unset
shell: KEY=unset" ]
}

@test "in a project that declares KEY, pi gets the project's, in a subdirectory too" {
  printf '[providers.plain]\ntype = "plain"\n[secrets]\nKEY = { provider = "plain", value = "project-key", env = "exec" }\n' > "$PROJ/fnox.toml"
  run run_in "$PROJ/sub" <<<'pi; opencode'
  [ "$output" = "pi: KEY=project-key PI__KEY=unset
opencode: KEY=project-key PI__KEY=unset
shell: KEY=unset" ]
  # The same from .config/fnox.toml
  mv "$PROJ/fnox.toml" "$PROJ/fnox.tmp"; mkdir "$PROJ/.config"; mv "$PROJ/fnox.tmp" "$PROJ/.config/fnox.toml"
  run run_in "$PROJ" <<<'pi'
  [ "${lines[0]}" = "pi: KEY=project-key PI__KEY=unset" ]
}

@test "within one scope the prefix wins: a project's own PI__KEY over its KEY" {
  printf '[providers.plain]\ntype = "plain"\n[secrets]\nKEY = { provider = "plain", value = "project-key", env = "exec" }\nPI__KEY = { provider = "plain", value = "project-pi-key", env = "exec" }\n' > "$PROJ/fnox.toml"
  run run_in "$PROJ" <<<'pi; opencode'
  [ "$output" = "pi: KEY=project-pi-key PI__KEY=unset
opencode: KEY=project-key PI__KEY=unset
shell: KEY=unset" ]
}

@test "a nearer project's KEY beats a parent project's PI__KEY" {
  printf '[providers.plain]\ntype = "plain"\n[secrets]\nPI__KEY = { provider = "plain", value = "parent-pi-key", env = "exec" }\n' > "$PROJ/fnox.toml"
  printf '[secrets]\nKEY = { provider = "plain", value = "sub-key", env = "exec" }\n' > "$PROJ/sub/fnox.toml"
  run run_in "$PROJ/sub" <<<'pi'
  [ "${lines[0]}" = "pi: KEY=sub-key PI__KEY=unset" ]
  run run_in "$PROJ" <<<'pi'
  [ "${lines[0]}" = "pi: KEY=parent-pi-key PI__KEY=unset" ]
}

@test "fnox list --sources: a header with 'Source File', each row the declaring file in that column" {
  run_in "$T/home" <<<':' >/dev/null
  run env -i PATH="${FNOX_BIN%/*}:/usr/bin:/bin" HOME="$T/home" XDG_CONFIG_HOME="$T/config" \
    XDG_STATE_HOME="$T/state" FNOX_CONFIG_DIR="$T/state/fnox" "$FNOX_BIN" --no-color list --sources
  [ "$status" -eq 0 ]
  col=$(awk 'NR == 1 { print index($0, "Source File") }' <<<"$output")
  [ "$col" -gt 0 ]
  [ "$(awk -v c="$col" -v f="$CFG/person.toml" '$1 == "PI__KEY" { print substr($0, c, length(f)) }' <<<"$output")" = "$CFG/person.toml" ]
}
