# vsm's suites: a temp HOME with every XDG_* inside it, a fake source checkout (a git repo), the
# plugin under test (the fake one, or VSM_TEST_PLUGIN's), and stubs for anfs, ppm, op and jq. PATH
# holds the stubs and the few tools vsm runs, never ~/.local/bin, mise's shims or Homebrew's bin
# (where the real op is). No backend, no network.

# A person's or a run's variables never reach a test
unset ANFS_WORK ANFS_WORK_SAID ANFS_RUN ANFS_AS ANFS_ACTOR ANFS_SPACE ANFS_EVENT_SPOOL
unset "${!CLAUDE@}"
# every VSM_* but the plugin a suite runs against (anfs/1password's and anfs/bitwarden's nested
# runs set it; unset with the rest, they ran the fake plugin until vsm/05)
_VSM_TEST_PLUGIN_KEEP=${VSM_TEST_PLUGIN:-}
unset "${!VSM_@}"
[[ -z "$_VSM_TEST_PLUGIN_KEEP" ]] || export VSM_TEST_PLUGIN=$_VSM_TEST_PLUGIN_KEEP
unset "${!OP_@}"

# not <command> [args...]: succeeds when the command fails (a bare `! cmd` only counts last)
not() { ! "$@"; }

vsm_setup() {
  # this file's package (another package's suite may load it: anfs/1password's)
  VSM_PKG=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd -P)
  VSM="$VSM_PKG/home/.local/bin/vsm"
  STACK=$(cd "$VSM_PKG/../.." && pwd -P)
  local lib="${ANFS_TEST_LIB:-${ANFS_LIB:-$(a=$(command -v anfs) && a=$(readlink -f "$a") && echo "${a%/*/*}/lib/anfs")}}" t
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" && -f "$lib/cli.sh" ]] || skip "anfs's libraries are not installed at $lib"
  ANFS_LIB_REAL=$(cd "$lib" && pwd -P)
  # The tools vsm and the stubs use, found before PATH changes
  TOOLS="$BATS_TEST_TMPDIR/tools"
  mkdir -p "$TOOLS"
  # no jq: vsm and its plugins read JSON with yq (core installs it); a jq call fails here
  for t in yq git script fnox; do
    command -v "$t" >/dev/null 2>&1 && ln -sf "$(command -v "$t")" "$TOOLS/$t"
  done
  # fnox only for the test that asks for it (fnox_on_path)
  FNOX_REAL=$(readlink "$TOOLS/fnox" 2>/dev/null || true)
  rm -f "$TOOLS/fnox"

  HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.local/lib/vsm.d" "$HOME/.config/vsm"
  HOME=$(cd "$HOME" && pwd -P)
  ln -s "$ANFS_LIB_REAL" "$HOME/.local/lib/anfs"
  export ANFS_LIB="$(cd -P "$HOME/.local/lib/anfs" && pwd)"
  ln -s "$VSM_PKG/home/.local/lib/vsm" "$HOME/.local/lib/vsm"
  export HOME XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset ANFS_CONFIG_HOME ANFS_DATA_HOME ANFS_CACHE_HOME ANFS_STATE_HOME ANFS_DEBUG ANFS_JSON
  unset ANFS_TEST_TERMINAL FNOX_CONFIG_DIR FNOX_DAEMON_SOCKET_DIR
  export ANFS_LOG=off ANFS_EVENT_LOG=off ANFS_TABLE=tsv

  STUB="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$STUB"
  export PATH="$STUB:$TOOLS:/usr/bin:/bin:/usr/sbin:/sbin"
  export STUBLOG="$BATS_TEST_TMPDIR/stub.log"
  : > "$STUBLOG"
  # anfs: `source list --json` from $ANFS_SRC_JSON; ppm: logs its argv; op: must never run unless a
  # plugin's setup replaces it with its own stub
  export ANFS_SRC_JSON="$BATS_TEST_TMPDIR/sources.json"
  # the person's organisation me (machine.yml) and anfs/extensions (the tool's own list)
  printf '[{"source":"me/anfs","status":"clean","layer":"machine","path":"%s"},{"source":"anfs/extensions","status":"clean","layer":"default","path":"%s"}]\n' \
    "$XDG_DATA_HOME/anfs/sources/me/anfs" "$XDG_DATA_HOME/anfs/sources/anfs/extensions" > "$ANFS_SRC_JSON"
  cat > "$STUB/anfs" <<'EOF'
#!/usr/bin/env bash
echo "anfs $*" >> "$STUBLOG"
[[ "$1 $2" == "source list" ]] && { cat "$ANFS_SRC_JSON"; exit 0; }
exit 1
EOF
  cat > "$STUB/ppm" <<'EOF'
#!/usr/bin/env bash
echo "ppm $*" >> "$STUBLOG"
# ppm list --all --meta vsm.backend --value=<type> --columns=package: the package, when a test says
[[ "$1" == list && -n "${STUB_PPM_BACKEND_PKG:-}" ]] && echo "$STUB_PPM_BACKEND_PKG"
exit 0
EOF
  cat > "$STUB/op" <<'EOF'
#!/usr/bin/env bash
echo "REAL-OP-GUARD $*" >> "$STUBLOG"
echo "op must not run in this suite" >&2
exit 99
EOF
  # jq: never (macOS has /usr/bin/jq on PATH; this stub comes first)
  cat > "$STUB/jq" <<'EOF'
#!/usr/bin/env bash
echo "JQ-GUARD $*" >> "$STUBLOG"
echo "jq must not run: vsm reads JSON with yq" >&2
exit 99
EOF
  chmod +x "$STUB/anfs" "$STUB/ppm" "$STUB/op" "$STUB/jq"

  # The person's source: a git checkout in the sources directory, the default source of the
  # organisation me (sources/<org>/anfs)
  SRC="$XDG_DATA_HOME/anfs/sources/me/anfs"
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

# backend_account <id> <url> <email> <plan: business, teams, individual, families> (and the plugin's
# plugin_account_added, when it has one: bitwarden's makes bw's directory for the profile)
backend_account() {
  printf '%s\t%s\t%s\t%s\n' "$@" >> "$VSM_TEST_BACKEND/accounts.tsv"
  ! declare -F plugin_account_added >/dev/null || plugin_account_added "$1"
}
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
# backend_item <account id> <vault> <id> <title> [<label> <value>]...: an item, its fields' values
backend_item() {
  local a="$1" v="$2" line
  line="$3"$'\t'"$4"$'\tAPI_CREDENTIAL\t2026-12-01T10:00:00Z'
  shift 4
  while (( $# )); do line+=$'\t'"$1"$'\t'"${2:-}"; shift 2 || shift; done
  mkdir -p "$VSM_TEST_BACKEND/items/$a"
  printf '%s\n' "$line" >> "$VSM_TEST_BACKEND/items/$a/$v.tsv"
}
# backend_items <account id> <vault>: the items there, "id title" a line
backend_items() {
  local f="$VSM_TEST_BACKEND/items/$1/$2.tsv"
  [[ -f "$f" ]] || return 0
  cut -f1,2 "$f" | tr '\t' ' '
}
# backend_value <account id> <vault> <title> [label]: a field's value (default: the plugin's
# TEST_FIELD, where an item keeps its value when no field is named)
backend_value() {
  local f="$VSM_TEST_BACKEND/items/$1/$2.tsv" line i
  local -a c
  [[ -f "$f" ]] || return 1
  while IFS= read -r line; do
    line=${line//$'\t'/$'\x1f'}
    IFS=$'\x1f' read -ra c <<< "$line"
    [[ "${c[1]}" == "$3" ]] || continue
    for (( i = 4; i < ${#c[@]}; i += 2 )); do
      [[ "${c[i]}" == "${4:-$TEST_FIELD}" ]] && { printf '%s\n' "${c[i+1]:-}"; return 0; }
    done
  done < "$f"
  return 1
}
# backend_down accounts|vaults|info|items: listing them, or reading an account, fails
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

# fnox's providers as accounts.yml gives them: any vsm command writes them when they are not, and
# says so on stderr (a test that reads a command's whole output settles them first)
providers_current() { "$VSM" account ls >/dev/null 2>&1 || true; }

# What a command that wrote into the source says of committing it: core's (lib/anfs/commit.sh:
# where, and that --commit does it), or, on a core before it, vsm's git line for <paths...>
commit_said() {
  if [[ -f "$ANFS_LIB_REAL/commit.sh" ]]; then
    [[ "$output" == *"next: commit it in ~/.local/share/anfs/sources/me/anfs (--commit does it)"* ]]
  else
    [[ "$output" == *"Commit it: git -C ~/.local/share/anfs/sources/me/anfs add $*"* ]]
  fi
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

# The field <n> (1-based) of a validate row (THING RULE STATUS DETAIL) whose thing is <thing> and
# rule <rule>, from $output
vfield() {
  local line
  while IFS= read -r line; do
    [[ "${line%%$'\t'*}" == "$1" && "$(cut -f2 <<< "$line")" == "$2" ]] || continue
    cut -f"$3" <<< "$line"
    return 0
  done <<< "$output"
  return 1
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
