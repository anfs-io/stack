# Shared setup for chorus's tests.
#
# Every test runs the package's scripts linked into a HOME in the per-test temp directory, as ppm
# links them (~/.local/bin/chorus, ~/.local/lib/chorus), with every XDG_* directory inside it, so
# nothing reaches the real ~/.config/chorus, ~/.claude, ~/.config/opencode, ~/.pi or the skips
# (PI_CODING_AGENT_DIR and OPENCODE_* unset). anfs's libraries are
# ANFS_TEST_LIB's (stack's convention: a core checkout's lib/anfs), else the installed ones, linked
# in. PATH is the stubs', bash's, git's, yq's and jq's directories and the system's. Git
# repositories are made in the test (repo, worktree); none has a remote but the one a test adds.

# not <command> [args...]: succeeds when the command fails. A bare `! command` fails a test only as
# its last line (bash's errexit ignores a negated command); a call to not fails it anywhere.
not() { ! "$@"; }

_CHORUS_REAL_HOME="${_CHORUS_REAL_HOME:-$HOME}"

# Node, for the OpenCode and Pi adapters' tests (adapter.mjs): CHORUS_TEST_NODE, else mise's
# install of the person running the tests, else the one on PATH (a mise shim does not run in the
# test HOME, so the install's binary is preferred), found before HOME changes
if [[ -z "${CHORUS_NODE:-}" ]]; then
  for CHORUS_NODE in "${CHORUS_TEST_NODE:-}" "$_CHORUS_REAL_HOME/.local/share/mise/installs/node/latest/bin/node" "$(command -v node 2>/dev/null)"; do
    [[ -n "$CHORUS_NODE" && -x "$CHORUS_NODE" ]] && break
    CHORUS_NODE=""
  done
  export CHORUS_NODE
fi

# Skips the test without a Node that strips TypeScript's types (22.6 or later)
need_node() {
  [[ -n "$CHORUS_NODE" ]] || skip "no node (CHORUS_TEST_NODE)"
  "$CHORUS_NODE" -e 'const [a,b]=process.versions.node.split(".").map(Number); process.exit(a>22||(a===22&&b>=6)?0:1)' ||
    skip "node $("$CHORUS_NODE" --version) does not strip types (22.6 or later)"
}

# adapter <harness> <args...>: the harness's adapter through adapter.mjs (its usage there)
adapter() { "$CHORUS_NODE" --experimental-strip-types --no-warnings "$BATS_TEST_DIRNAME/adapter.mjs" "$@"; }

chorus_setup() {
  PKG=$(cd -P "$BATS_TEST_DIRNAME/.." && pwd -P)
  local lib="${ANFS_TEST_LIB:-$HOME/.local/lib/anfs}"
  [[ -f "$lib/bash.sh" && -f "$lib/table.sh" ]] || skip "anfs's libraries are not installed at $lib"
  lib=$(cd -P "$lib" && pwd -P)
  mkdir -p "$BATS_TEST_TMPDIR/home" "$BATS_TEST_TMPDIR/bin"
  # BATS_TEST_TMPDIR sits under /var on macOS, a symlink to /private/var: HOME canonical, so the
  # paths chorus prints and stores compare equal
  HOME=$(cd "$BATS_TEST_TMPDIR/home" && pwd -P)
  [[ "$HOME" != "$_CHORUS_REAL_HOME" && "$HOME" != "$_CHORUS_REAL_HOME"/* ]] || { echo "HOME is not a temp dir" >&2; return 1; }
  XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  unset ANFS_CONFIG_HOME ANFS_DATA_HOME ANFS_CACHE_HOME ANFS_STATE_HOME ANFS_DEBUG ANFS_TABLE ANFS_JSON
  unset CHORUS_CONFIG_HOME CHORUS_DATA_HOME CHORUS_STATE_HOME CHORUS_CACHE_HOME CHORUS_AGENT CHORUS_NOW
  unset PPM_STATE_HOME CLAUDE_ENV_FILE "${!CLAUDE@}" PI_CODING_AGENT_DIR "${!OPENCODE@}"
  unset ANFS_WORK ANFS_WORK_SAID  # a person's ANFS_WORK never reaches a test (lib/anfs/work.sh)
  unset COLUMNS NO_COLOR GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
  export HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
  export ANFS_LOG=off ANFS_EVENTS=off
  export USER=tester
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
  export GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$HOME/.local/lib" "$HOME/.local/bin"
  ln -s "$lib" "$HOME/.local/lib/anfs"
  ln -s "$PKG/home/.local/lib/chorus" "$HOME/.local/lib/chorus"
  ln -s "$PKG/home/.local/bin/chorus" "$HOME/.local/bin/chorus"
  CHORUS="$HOME/.local/bin/chorus"
  HOOK="$HOME/.local/lib/chorus/claude/hook"
  SET="$PKG/home/.local/lib/chorus/claude/settings"
  export HOOK
  PATH="$BATS_TEST_TMPDIR/bin:$(dirname "$(command -v bash)"):$(dirname "$(command -v git)"):$(dirname "$(command -v yq)"):$(dirname "$(command -v jq)"):/usr/bin:/bin:/usr/sbin:/sbin"
  export PATH
  cd "$HOME" || return 1
}

chorus() { "$CHORUS" "$@"; }

# A file in the test HOME: <path relative to ~> <content, \n-escaped>
file() {
  mkdir -p "$(dirname "$HOME/$1")"
  printf '%b' "$2" > "$HOME/$1"
}

# A git repository at ~/<path>, on <branch> (default main), with one commit
repo() {
  git init -q -b "${2:-main}" "$HOME/$1"
  git -C "$HOME/$1" commit -q --allow-empty -m init
}

# A project file: <name> <yaml, \n-escaped>
project() {
  file ".config/chorus/projects/$1.yml" "$2"
}

# The usual fixture: ~/repo governed by project anfs (level <level>, default block), its source
# ~/docs (a git repository, not governed)
governed() {
  repo repo
  repo docs
  project anfs "source: {type: chorus, path: ~/docs}\nrepos:\n  - ~/repo\nlevel: ${1:-block}\n"
}

# stack/<pkg> installed, as ppm records it: a tracker, and the source's package.yml declaring
# meta.agent <agent>
installed() {
  mkdir -p "$HOME/.local/state/ppm/installed/stack" "$HOME/.local/share/anfs/sources/stack/packages/$1"
  printf 'version: 0.1.0\n' > "$HOME/.local/state/ppm/installed/stack/$1.yml"
  printf 'version: 0.1.0\nmeta:\n  agent: %s\n' "$2" > "$HOME/.local/share/anfs/sources/stack/packages/$1/package.yml"
}

# A JSON field of <json>: <json> <jq filter>
jf() { jq -r "$2" <<< "$1"; }
