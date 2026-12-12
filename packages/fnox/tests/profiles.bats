#!/usr/bin/env bats
# fnox's profiles, as the real fnox (mise's, 1.52) does them: what a per-command value through
# `[profiles.<command>.secrets]` would get (secrets/01-contract, section 0). Each case pins one
# behaviour, so a fnox upgrade that changes it fails here.
#
# The real fnox in a temp HOME, every XDG_* and FNOX_CONFIG_DIR inside it, under `env -i`: no
# config of the person's is read. Plain values only (the `plain` provider): no 1Password, no
# network. The daemon is off, so no daemon outlives a test. The global config is the one
# fnox.sh generates (_fnox_state_config), importing ~/.config/fnox/*.toml and imports.d/*.toml.
# Run: bats packages/fnox/tests/profiles.bats

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  FNOX_SH="$PKG/home/.config/sh/20-tools/fnox.sh"
  # The real binary, found with the real HOME (mise's shim needs it)
  FNOX_BIN=$(mise which fnox 2>/dev/null) || FNOX_BIN=$(command -v fnox) || skip "no fnox"
  case $("$FNOX_BIN" --version 2>/dev/null) in
    'fnox 1.'*) ;;
    *) skip "these pin fnox 1.x" ;;
  esac
  T="$BATS_TEST_TMPDIR/t"
  CFG="$T/config/fnox"
  STATE="$T/state/fnox"
  PROJ="$T/proj"
  mkdir -p "$CFG" "$STATE/imports.d" "$T/home" "$T/data" "$T/cache" "$T/runtime" "$PROJ"
  printf '[daemon]\nenabled = false\n' > "$CFG/config.toml"
}

# fx [VAR=value...] <command...>: run <command> in the temp HOME, fnox's dir first on PATH
fx() {
  env -i PATH="${FNOX_BIN%/*}:/usr/bin:/bin" HOME="$T/home" \
    XDG_CONFIG_HOME="$T/config" XDG_STATE_HOME="$T/state" XDG_DATA_HOME="$T/data" \
    XDG_CACHE_HOME="$T/cache" XDG_RUNTIME_DIR="$T/runtime" \
    FNOX_CONFIG_DIR="$STATE" FNOX_DAEMON_SOCKET_DIR="$STATE/daemon" "$@"
}

# The generated global config, as a shell start writes it
generate() {
  fx bash --norc --noprofile -c '. "$1"' _ "$FNOX_SH"
  [ -f "$STATE/config.toml" ]
}

# show <fnox flags...>: what `fnox <flags> exec` gives a command, one VAR=value per name
show() {
  fx fnox "$@" exec -- sh -c 'for v in SHARED KEY OTHER BOTH GEN; do eval "printf \"%s=%s \" $v \"\${$v-unset}\""; done; echo'
}

# A values file: a provider, two top-level secrets, a `pi` profile overriding one of them
person() {
  cat > "$CFG/person.toml" <<'EOF'
[providers.plain]
type = "plain"

[secrets]
SHARED = { provider = "plain", value = "person-shared" }
KEY = { provider = "plain", value = "person-key" }

[profiles.pi.secrets]
KEY = { provider = "plain", value = "person-pi-key" }
EOF
}

@test "1. a profile falls back to top-level [secrets] for the names it doesn't define" {
  person
  generate
  run show
  [ "$output" = "SHARED=person-shared KEY=person-key OTHER=unset BOTH=unset GEN=unset " ]
  run show -P pi
  [ "$output" = "SHARED=person-shared KEY=person-pi-key OTHER=unset BOTH=unset GEN=unset " ]
  run fx FNOX_PROFILE=pi fnox exec -- sh -c 'echo "$SHARED $KEY"'
  [ "$output" = "person-shared person-pi-key" ]
  run fx fnox --if-missing error get --profile pi SHARED
  [ "$status" -eq 0 ] && [ "$output" = person-shared ]
  run fx fnox --if-missing error get --profile pi KEY
  [ "$status" -eq 0 ] && [ "$output" = person-pi-key ]
  run fx FNOX_PROFILE=pi fnox --if-missing error get KEY
  [ "$output" = person-pi-key ]
  # --no-defaults is the opt-out: the profile's own names only
  run show -P pi --no-defaults
  [ "$output" = "SHARED=unset KEY=person-pi-key OTHER=unset BOTH=unset GEN=unset " ]
}

@test "2. a profile's secrets merge across the generated config's imports; the first import wins a name" {
  person
  # Another source's values file: imported after person.toml (the glob's order)
  cat > "$CFG/z-other.toml" <<'EOF'
[providers.plain]
type = "plain"

[secrets]
SHARED = { provider = "plain", value = "other-shared" }

[profiles.pi.secrets]
OTHER = { provider = "plain", value = "other-pi-other" }
KEY = { provider = "plain", value = "other-pi-key" }
EOF
  # A generated file with no provider of its own: it uses the one the others declare
  cat > "$STATE/imports.d/gen.toml" <<'EOF'
[profiles.pi.secrets]
GEN = { provider = "plain", value = "gen-pi" }
EOF
  generate
  run fx fnox config-files
  [ "${lines[1]}" = "$CFG/config.toml" ]
  [ "${lines[2]}" = "$CFG/person.toml" ]
  [ "${lines[3]}" = "$CFG/z-other.toml" ]
  [ "${lines[4]}" = "$STATE/imports.d/gen.toml" ]
  run show -P pi
  [ "$output" = "SHARED=person-shared KEY=person-pi-key OTHER=other-pi-other BOTH=unset GEN=gen-pi " ]
  run show
  [ "$output" = "SHARED=person-shared KEY=person-key OTHER=unset BOTH=unset GEN=unset " ]
  # The order is the import list's, not the names': reversed, the other file wins both
  printf 'import = ["%s", "%s"]\n' "$CFG/z-other.toml" "$CFG/person.toml" > "$STATE/config.toml"
  run show -P pi
  [ "$output" = "SHARED=other-shared KEY=other-pi-key OTHER=other-pi-other BOTH=unset GEN=unset " ]
}

@test "3. in a project, the person's profile value beats the project fnox.toml's top-level one" {
  person
  generate
  cat > "$PROJ/fnox.toml" <<'EOF'
[providers.plain]
type = "plain"

[secrets]
KEY = { provider = "plain", value = "project-key" }
EOF
  cd "$PROJ"
  # Without a profile the project wins, as everywhere
  run show
  [ "$output" = "SHARED=person-shared KEY=project-key OTHER=unset BOTH=unset GEN=unset " ]
  # With one, the person's global [profiles.pi.secrets] beats the nearer top-level value
  run show -P pi
  [ "$output" = "SHARED=person-shared KEY=person-pi-key OTHER=unset BOTH=unset GEN=unset " ]
  run fx fnox --if-missing error get -P pi KEY
  [ "$output" = person-pi-key ]
  # list --sources names the file each secret comes from
  run fx fnox -P pi list --sources
  [[ "$output" == *"KEY "*"$CFG/person.toml"* ]]
  run fx fnox list --sources
  [[ "$output" == *"KEY "*"$PROJ/fnox.toml"* ]]
  # The project wins only from fnox.local.toml's top level, or its own profile of that name
  printf '[secrets]\nKEY = { provider = "plain", value = "local-key" }\n' > "$PROJ/fnox.local.toml"
  run show -P pi
  [ "$output" = "SHARED=person-shared KEY=local-key OTHER=unset BOTH=unset GEN=unset " ]
  rm "$PROJ/fnox.local.toml"
  printf '\n[profiles.pi.secrets]\nKEY = { provider = "plain", value = "project-pi-key" }\n' >> "$PROJ/fnox.toml"
  run show -P pi
  [ "$output" = "SHARED=person-shared KEY=project-pi-key OTHER=unset BOTH=unset GEN=unset " ]
}

@test "4. a profile no file names is an error, for exec, get and FNOX_PROFILE" {
  person
  generate
  run fx fnox exec -P nosuch -- true
  [ "$status" -eq 1 ] && [[ "$output" == *"Profile 'nosuch' not found"* ]]
  run fx FNOX_PROFILE=nosuch fnox exec -- true
  [ "$status" -eq 1 ] && [[ "$output" == *"Profile 'nosuch' not found"* ]]
  run fx fnox --if-missing ignore get -P nosuch SHARED
  [ "$status" -eq 1 ] && [[ "$output" == *"Profile 'nosuch' not found"* ]]
  # Layered after one that exists, too
  run fx fnox exec -P pi,nosuch -- true
  [ "$status" -eq 1 ]
  # The same exit as an undeclared name: the status alone can't tell them apart
  run fx fnox --if-missing error get NOPE
  [ "$status" -eq 1 ]
  # Where no file has any profile, too
  rm "$CFG/person.toml"
  printf '[providers.plain]\ntype = "plain"\n[secrets]\nSHARED = { provider = "plain", value = "s" }\n' > "$CFG/person.toml"
  run fx fnox exec -P pi -- true
  [ "$status" -eq 1 ] && [[ "$output" == *"Profile 'pi' not found"* ]]
  # `fnox profiles` lists the defined ones (default always)
  run fx fnox profiles
  [[ "$output" == *"default ("* ]] && [[ "$output" != *"pi ("* ]]
}

@test "a profile with no provider anywhere fails get, for every profile, but not exec" {
  printf '[secrets]\nSHARED = { default = "d" }\n[profiles.pi.secrets]\nKEY = { default = "p" }\n' > "$CFG/person.toml"
  generate
  run fx fnox get SHARED
  [ "$status" -ne 0 ] && [[ "$output" == *"Profile 'pi' has no providers configured"* ]]
  run fx fnox -P pi exec -- sh -c 'echo "$SHARED $KEY"'
  [ "$status" -eq 0 ] && [ "$output" = "d p" ]
}
