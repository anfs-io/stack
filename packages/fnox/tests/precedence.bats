#!/usr/bin/env bats
# fnox's precedence, as the real fnox (mise's, 1.52) does it (secrets/01-contract, section 1):
# a secret with no provider, the same name in two places, a project's provider of a global
# provider's name, reading a values file before any shell ran fnox.sh, and what fnox's prompt hook
# resolves on `cd`. Each case pins one behaviour, so a fnox upgrade that changes it fails here.
#
# The real fnox under `env -i`: a temp HOME, every XDG_* and FNOX_CONFIG_DIR inside it, PATH the
# stubs, fnox's dir and the system's. Providers are stubs that log each call: `pass` (fnox's
# password-store provider) and `op` (its 1password provider) print `<tool>:<what was asked>`.
# The real op is never on PATH. The daemon is off.
# Run: bats packages/fnox/tests/precedence.bats

setup() {
  PKG="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  FNOX_SH="$PKG/home/.config/sh/20-tools/fnox.sh"
  FNOX_BIN=$(mise which fnox 2>/dev/null) || FNOX_BIN=$(command -v fnox) || skip "no fnox"
  case $("$FNOX_BIN" --version 2>/dev/null) in
    'fnox 1.'*) ;;
    *) skip "these pin fnox 1.x" ;;
  esac
  T="$BATS_TEST_TMPDIR/t"
  CFG="$T/config/fnox"
  STATE="$T/state/fnox"
  PROJ="$T/proj"
  STUB="$T/bin"
  LOG="$T/calls.log"
  mkdir -p "$CFG" "$STATE/imports.d" "$T/home" "$T/data" "$T/cache" "$T/runtime" "$PROJ/sub" "$STUB"
  printf '[daemon]\nenabled = false\n' > "$CFG/config.toml"
  cat > "$STUB/pass" <<'EOF'
#!/bin/sh
echo "pass $*" >> "$STUB_LOG"
[ "$1" = show ] && printf 'pass:%s\n' "$2"
EOF
  cat > "$STUB/op" <<'EOF'
#!/bin/sh
echo "op $*" >> "$STUB_LOG"
for a; do case $a in op://*) printf 'op:%s' "$a"; exit 0 ;; esac; done
exit 1
EOF
  chmod +x "$STUB/pass" "$STUB/op"
  : > "$LOG"
  [ "$(fx sh -c 'command -v op')" = "$STUB/op" ]
}

# fx [VAR=value...] <command...>: run <command> in the temp HOME
fx() {
  env -i PATH="$STUB:${FNOX_BIN%/*}:/usr/bin:/bin" HOME="$T/home" \
    XDG_CONFIG_HOME="$T/config" XDG_STATE_HOME="$T/state" XDG_DATA_HOME="$T/data" \
    XDG_CACHE_HOME="$T/cache" XDG_RUNTIME_DIR="$T/runtime" STUB_LOG="$LOG" \
    FNOX_CONFIG_DIR="$STATE" FNOX_DAEMON_SOCKET_DIR="$STATE/daemon" "$@"
}

generate() {
  fx bash --norc --noprofile -c '. "$1"' _ "$FNOX_SH"
}

# A source's values file (no provider block: a named and a bare secret), and vsm's import with the
# one account's 1Password provider
values() {
  cat > "$CFG/me.toml" <<'EOF'
[secrets]
NAMED = { provider = "personal", value = "op://v/named/token", env = "exec" }
BARE = { value = "op://v/bare/token", env = "exec" }
EOF
  printf '[providers.personal]\ntype = "1password"\n' > "$STATE/imports.d/vsm.toml"
}

@test "1. a secret with no provider: the only provider resolves it; with two anywhere, neither does" {
  values
  generate
  run fx fnox --if-missing error get BARE
  [ "$status" -eq 0 ] && [ "$output" = "op:op://v/bare/token" ]
  # A second provider, from a project's fnox.toml
  printf '[providers.pw]\ntype = "password-store"\n' > "$PROJ/fnox.toml"
  cd "$PROJ"
  : > "$LOG"
  run fx fnox get BARE
  [ "$status" -eq 0 ] && [[ "$output" == *"Secret 'BARE' not found"* ]] && [[ "$output" != *op:* ]]
  run fx fnox --if-missing error get BARE
  [ "$status" -eq 1 ]
  run fx fnox exec -- sh -c 'echo "${BARE-unset}"'
  [ "${lines[${#lines[@]}-1]}" = unset ]
  [ "$(grep -c bare "$LOG")" = 0 ]
  # A named one still resolves
  run fx fnox --if-missing error get NAMED
  [ "$output" = "op:op://v/named/token" ]
  # Or a second account in imports.d (vsm's providers): the same, everywhere
  cd "$T/home"
  printf '[providers.roteoh]\ntype = "password-store"\n' >> "$STATE/imports.d/vsm.toml"
  generate
  run fx fnox --if-missing error get BARE
  [ "$status" -eq 1 ]
  # default_provider, in any imported file, picks one
  printf 'default_provider = "personal"\n' > "$CFG/aa-default.toml"
  generate
  run fx fnox --if-missing error get BARE
  [ "$output" = "op:op://v/bare/token" ]
}

@test "2. the same name: a project's fnox.toml beats the person's file; between imports, the first" {
  printf '[providers.pw]\ntype = "password-store"\n[secrets]\nKEY = { provider = "pw", value = "a-key" }\n' > "$CFG/a.toml"
  printf '[providers.pw]\ntype = "password-store"\n[secrets]\nKEY = { provider = "pw", value = "b-key" }\n' > "$CFG/b.toml"
  generate
  run fx fnox get KEY
  [ "$output" = "pass:a-key" ]
  printf 'import = ["%s", "%s"]\n' "$CFG/b.toml" "$CFG/a.toml" > "$STATE/config.toml"
  run fx fnox get KEY
  [ "$output" = "pass:b-key" ]
  generate
  printf '[secrets]\nKEY = { provider = "pw", value = "project-key" }\n' > "$PROJ/fnox.toml"
  cd "$PROJ/sub"
  run fx fnox get KEY
  [ "$output" = "pass:project-key" ]
}

@test "4. a project's provider of a global provider's name replaces it for every secret there" {
  printf '[providers.acct]\ntype = "password-store"\nprefix = "global/"\n[secrets]\nMINE = { provider = "acct", value = "mine" }\n' > "$CFG/person.toml"
  generate
  run fx fnox get MINE
  [ "$output" = "pass:global/mine" ]
  printf '[providers.acct]\ntype = "password-store"\nprefix = "project/"\n' > "$PROJ/fnox.toml"
  cd "$PROJ"
  run fx fnox get MINE
  [ "$output" = "pass:project/mine" ]
  # Even of another type
  printf '[providers.acct]\ntype = "1password"\nvault = "projvault"\n' > "$PROJ/fnox.toml"
  run fx fnox get MINE
  [ "$output" = "op:op://projvault/mine/password" ]
}

@test "5. a values file read alone needs its own provider; with the generated config it needs none" {
  printf '[secrets]\nGH_TOKEN = { provider = "acct", value = "gh", env = "exec" }\n' > "$CFG/git.toml"
  printf '[providers.acct]\ntype = "password-store"\n' > "$STATE/imports.d/vsm.toml"
  # Before any shell: no generated config
  run fx env -u FNOX_CONFIG_DIR fnox --config "$CFG/git.toml" --if-missing error get GH_TOKEN
  [ "$status" -ne 0 ] && [[ "$output" == *"No providers configured"* ]]
  generate
  run fx fnox --config "$CFG/git.toml" --if-missing error get GH_TOKEN
  [ "$output" = "pass:gh" ]
  run fx fnox --if-missing error get GH_TOKEN
  [ "$output" = "pass:gh" ]
}

@test "the prompt hook fetches env-default secrets on entering a directory, never env = exec or false" {
  cat > "$CFG/person.toml" <<'EOF'
[providers.pw]
type = "password-store"

[secrets]
EXEC = { provider = "pw", value = "exec", env = "exec" }
EOF
  cat > "$PROJ/fnox.toml" <<'EOF'
[secrets]
HIDDEN = { provider = "pw", value = "hidden", env = false }
EXPORTED = { provider = "pw", value = "exported" }
EOF
  generate
  run fx zsh -f -c '
    eval "$(fnox activate zsh)"
    calls() { echo "$1 calls=$(grep -c . "$STUB_LOG") EXPORTED=${EXPORTED:+set} EXEC=${EXEC:+set}"; }
    cd "$1"; _fnox_hook; calls home
    cd "$2"; _fnox_hook; calls proj
    _fnox_hook; calls "next prompt"
    cd sub; _fnox_hook; calls sub
    cd "$1"; _fnox_hook; calls "back home"
    cd "$2"; _fnox_hook; calls "proj again"' _ "$T/home" "$PROJ"
  [ "$status" -eq 0 ]
  [ "$(grep calls= <<<"$output")" = "home calls=0 EXPORTED= EXEC=
proj calls=1 EXPORTED=set EXEC=
next prompt calls=1 EXPORTED=set EXEC=
sub calls=1 EXPORTED=set EXEC=
back home calls=1 EXPORTED= EXEC=
proj again calls=2 EXPORTED=set EXEC=" ]
  [ "$(sort -u "$LOG")" = "pass show exported" ]
}

@test "a top-level env = \"exec\" in an imported file keeps the hook from fetching any file's secrets" {
  printf 'env = "exec"\n[daemon]\nenabled = false\n' > "$CFG/config.toml"
  printf '[providers.pw]\ntype = "password-store"\n[secrets]\nPERSON = { provider = "pw", value = "person" }\n' > "$CFG/person.toml"
  printf '[secrets]\nEXPORTED = { provider = "pw", value = "exported" }\n' > "$PROJ/fnox.toml"
  generate
  cd "$PROJ"
  run fx fnox hook-env -s zsh
  [ "$status" -eq 0 ] && [[ "$output" != *EXPORTED* ]] && [[ "$output" != *PERSON* ]]
  [ ! -s "$LOG" ]
  # fnox exec still gives them
  run fx fnox exec -- sh -c 'echo "$EXPORTED $PERSON"'
  [ "$output" = "pass:exported pass:person" ]
}

@test "fnox reads any fnox.toml where it runs: so mise's conf.d file is fnox-tool.toml, which fnox ignores and mise reads" {
  printf '[providers.pw]\ntype = "password-store"\n[secrets]\nKEY = { provider = "pw", value = "k", env = "exec" }\n' > "$CFG/person.toml"
  generate
  mkdir -p "$T/config/mise/conf.d"
  printf '[tools]\nfnox = "latest"\n' > "$T/config/mise/conf.d/fnox.toml"
  cd "$T/config/mise/conf.d"
  run fx fnox get KEY
  [ "$status" -ne 0 ] && [[ "$output" == *"unknown field \`tools\`"* ]]
  run fx fnox list --sources
  [ "$status" -ne 0 ]
  # The package ships the name fnox does not read
  [ ! -e "$PKG/home/.config/mise/conf.d/fnox.toml" ]
  cp "$PKG/home/.config/mise/conf.d/fnox-tool.toml" .
  rm fnox.toml
  run fx fnox get KEY
  [ "$status" -eq 0 ] && [ "$output" = "pass:k" ]
  # and mise reads it (any *.toml in conf.d/)
  MISE_BIN=$(command -v mise) || skip "no mise"
  run fx MISE_OFFLINE=1 "$MISE_BIN" config ls
  [[ "$output" == *"conf.d/fnox-tool.toml"* ]]
}
