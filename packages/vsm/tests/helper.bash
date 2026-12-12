# vsm's suites: a temp HOME with every XDG_* inside it, a fake source checkout (a git repo), the
# plugin under test (the fake one, or VSM_TEST_PLUGIN's), and stubs for anfs, ppm and op. PATH
# holds the stubs and the few tools vsm runs, never ~/.local/bin, mise's shims or Homebrew's bin
# (where the real op is). No backend, no network.

# A person's or a run's variables never reach a test
unset ANFS_WORK ANFS_WORK_SAID ANFS_RUN ANFS_AS ANFS_ACTOR ANFS_SPACE ANFS_EVENTS_SPOOL
unset "${!CLAUDE@}"
unset "${!VSM_@}"
unset "${!OP_@}"

# not <command> [args...]: succeeds when the command fails (a bare `! cmd` only counts last)
not() { ! "$@"; }

vsm_setup() {
  # this file's package (another package's suite may load it: stack/op's)
  VSM_PKG=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd -P)
  VSM="$VSM_PKG/home/.local/bin/vsm"
  STACK=$(cd "$VSM_PKG/../.." && pwd -P)
  local lib="${ANFS_TEST_LIB:-$HOME/.local/lib/anfs}" t
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" && -f "$lib/cli.sh" ]] || skip "anfs's libraries are not installed at $lib"
  ANFS_LIB_REAL=$(cd "$lib" && pwd -P)
  # The tools vsm and the stubs use, found before PATH changes
  TOOLS="$BATS_TEST_TMPDIR/tools"
  mkdir -p "$TOOLS"
  for t in yq jq git script fnox; do
    command -v "$t" >/dev/null 2>&1 && ln -sf "$(command -v "$t")" "$TOOLS/$t"
  done
  # fnox only for the test that asks for it (fnox_on_path)
  FNOX_REAL=$(readlink "$TOOLS/fnox" 2>/dev/null || true)
  rm -f "$TOOLS/fnox"

  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.local/lib/vsm.d" "$HOME/.config/vsm"
  HOME=$(cd "$HOME" && pwd -P)
  ln -s "$ANFS_LIB_REAL" "$HOME/.local/lib/anfs"
  ln -s "$VSM_PKG/home/.local/lib/vsm" "$HOME/.local/lib/vsm"
  export HOME XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset ANFS_CONFIG_HOME ANFS_DATA_HOME ANFS_CACHE_HOME ANFS_STATE_HOME ANFS_DEBUG ANFS_JSON
  unset ANFS_TEST_TERMINAL FNOX_CONFIG_DIR FNOX_DAEMON_SOCKET_DIR
  export ANFS_LOG=off ANFS_EVENTS=off ANFS_TABLE=tsv

  STUB="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$STUB"
  export PATH="$STUB:$TOOLS:/usr/bin:/bin:/usr/sbin:/sbin"
  export STUBLOG="$BATS_TEST_TMPDIR/stub.log"
  : > "$STUBLOG"
  # anfs: `src list --json` from $ANFS_SRC_JSON; ppm: logs its argv; op: must never run unless a
  # plugin's setup replaces it with its own stub
  export ANFS_SRC_JSON="$BATS_TEST_TMPDIR/sources.json"
  printf '[{"source":"me","status":"clean","list":"user"},{"source":"stack","status":"clean","list":"system"}]\n' > "$ANFS_SRC_JSON"
  cat > "$STUB/anfs" <<'EOF'
#!/usr/bin/env bash
echo "anfs $*" >> "$STUBLOG"
[[ "$1 $2" == "src list" ]] && { cat "$ANFS_SRC_JSON"; exit 0; }
exit 1
EOF
  cat > "$STUB/ppm" <<'EOF'
#!/usr/bin/env bash
echo "ppm $*" >> "$STUBLOG"
EOF
  cat > "$STUB/op" <<'EOF'
#!/usr/bin/env bash
echo "REAL-OP-GUARD $*" >> "$STUBLOG"
echo "op must not run in this suite" >&2
exit 99
EOF
  chmod +x "$STUB/anfs" "$STUB/ppm" "$STUB/op"

  # The person's source: a git checkout in the sources directory
  SRC="$XDG_DATA_HOME/anfs/sources/me"
  mkdir -p "$SRC/packages"
  git -C "$SRC" init -q
  git -C "$SRC" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init
  SRC_FILES="$SRC/packages/vsm/home/.config/vsm"

  # The backend
  export VSM_TEST_BACKEND="$BATS_TEST_TMPDIR/backend"
  mkdir -p "$VSM_TEST_BACKEND/vaults"

  # The plugin under test
  # shellcheck source=/dev/null
  source "${VSM_TEST_PLUGIN:-$VSM_PKG/tests/fake/plugin.bash}"
  plugin_setup
  cd "$HOME"
}

# --- The backend, the same for every plugin ------------------------------------------------------

# backend_account <id> <url> <email> <plan: business, teams, individual, families>
backend_account() { printf '%s\t%s\t%s\t%s\n' "$@" >> "$VSM_TEST_BACKEND/accounts.tsv"; }
# backend_vault <account id> <name> [description] [kind: private, shared]
backend_vault() { printf '%s\t%s\t%s\n' "$2" "${3:-}" "${4:-}" >> "$VSM_TEST_BACKEND/vaults/$1.tsv"; }
# vsm's own TSV reader (lib/vsm/plugin.sh: empty fields kept), for the backend's files
vsm_tsv() {
  local _vsm_l
  IFS= read -r _vsm_l || [[ -n "$_vsm_l" ]] || return 1
  _vsm_l=${_vsm_l//$'\t'/$'\x1f'}
  IFS=$'\x1f' read -r "$@" <<< "$_vsm_l"
}

# The description of a vault in the backend; 1 when there is no such vault
backend_desc() {
  local name desc kind
  [[ -f "$VSM_TEST_BACKEND/vaults/$1.tsv" ]] || return 1
  while vsm_tsv name desc kind; do
    [[ "$name" == "$2" ]] && { printf '%s\n' "$desc"; return 0; }
  done < "$VSM_TEST_BACKEND/vaults/$1.tsv"
  return 1
}
# backend_down accounts|vaults|info: listing them, or reading an account, fails
backend_down() { touch "$VSM_TEST_BACKEND/down-$1"; }

# Two accounts the backend sees: roteoh (Business) and a personal one on my.1password.com
two_accounts() {
  backend_account ACC1ROTEOH roteoh.1password.com me@roteoh.example business
  backend_account ACC2PERSONAL my.1password.com me@personal.example individual
}

# --- The person's files --------------------------------------------------------------------------

# Write a file of the source's package from stdin, and link it into ~/.config/vsm as ppm would
# Usage: vsm_file accounts.yml <<EOF ... EOF
vsm_file() {
  mkdir -p "$SRC_FILES"
  cat > "$SRC_FILES/$1"
  [[ -L "$XDG_CONFIG_HOME/vsm/$1" ]] || ln -s "$SRC_FILES/$1" "$XDG_CONFIG_HOME/vsm/$1"
}

# Link the source's files as `ppm install me/vsm` would
vsm_link_files() {
  local f
  for f in accounts.yml vaults.yml; do
    [[ -f "$SRC_FILES/$f" && ! -L "$XDG_CONFIG_HOME/vsm/$f" ]] && ln -s "$SRC_FILES/$f" "$XDG_CONFIG_HOME/vsm/$f"
  done
  return 0
}

# accounts.yml with roteoh (remote, the default) and personal (not remote)
std_accounts() {
  vsm_file accounts.yml <<EOF
# my accounts
- name: roteoh
  type: $PT
  id: ACC1ROTEOH
  url: roteoh.1password.com
  remote: true
  default: true
- name: personal
  type: $PT
  id: ACC2PERSONAL
  url: my.1password.com
  remote: false
EOF
  [[ -f "$SRC_FILES/vaults.yml" ]] || vsm_file vaults.yml <<'EOF'
# my vaults
[]
EOF
}

# Commit the source's files
src_commit() {
  git -C "$SRC" add -A
  git -C "$SRC" -c user.name=t -c user.email=t@example.invalid commit -q -m files
}

# Put the real fnox on PATH (skip without one)
fnox_on_path() {
  [[ -n "$FNOX_REAL" ]] || skip "no fnox on PATH"
  ln -sf "$FNOX_REAL" "$TOOLS/fnox"
}

# The field <n> (1-based) of the TSV line whose first field is <key>, from $output
field() {
  local line
  while IFS= read -r line; do
    [[ "${line%%$'\t'*}" == "$1" ]] || continue
    cut -f"$2" <<< "$line"
    return 0
  done <<< "$output"
  return 1
}
