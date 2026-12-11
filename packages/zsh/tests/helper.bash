# helper.bash — a temp HOME with packages' home/ trees linked in, and zsh -i run in it.
# Every XDG_* is inside the temp tree and the environment is cleared (env -i): this shell exports
# the real XDG_* and Homebrew's variables. HOMEBREW_PREFIX points at nothing, so .zshrc does not
# run brew shellenv and Homebrew's tools stay off PATH: a snippet whose tool is absent returns.

STACK="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
ZSH_BIN="$(command -v zsh)"
# core's checkout (read only): its anfs-events.sh is what stack's snippets call anfs_on from
CORE="${ANFS_TEST_CORE:-$HOME/.local/share/anfs/sources/core}"

zsh_home() {
  T="$BATS_TEST_TMPDIR"
  export HOME="$T/home"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  export ZDOTDIR="$HOME/.config/zsh"
  STUB="$T/bin"
  COMPINIT_LOG="$T/compinit.log"
  mkdir -p "$HOME" "$STUB"
  : > "$COMPINIT_LOG"
}

# Link every file of a package's home/ into $HOME, as ppm would (directories made here, in the
# temp tree). A path another linked package already has is left as it is and named on fd 3.
link_pkg() {
  local pkg="$1" rel
  [[ -d "$pkg/home" ]] || return 0
  while IFS= read -r rel; do
    mkdir -p "$HOME/$(dirname "$rel")"
    if [[ -e "$HOME/$rel" || -L "$HOME/$rel" ]]; then
      echo "conflict: $rel ($pkg)" >&3
      continue
    fi
    ln -s "$pkg/home/$rel" "$HOME/$rel"
  done < <(cd "$pkg/home" && find . \( -type f -o -type l \) | sed 's|^\./||')
}

# Link every package of a source that installs on this machine (package.yml's platforms:),
# but the ones named after the source
link_source() {
  local src="$1" pkg plats
  shift
  for pkg in "$src"/packages/*/; do
    pkg=${pkg%/}
    [[ " $* " != *" ${pkg##*/} "* ]] || continue
    plats=$(yq -r '.platforms // [] | join(" ")' "$pkg/package.yml")
    if [ -n "$plats" ]; then
      case "$(uname -s)" in
        Darwin) [[ " $plats " == *" macos "* ]] || continue ;;
        *) [[ " $plats " == *" linux "* || " $plats " == *" debian "* || " $plats " == *" fedora "* ]] || continue ;;
      esac
    fi
    link_pkg "$pkg"
  done
}

# A test file of the test's own in a band (made here, not linked)
snippet() {
  mkdir -p "$ZDOTDIR/$1"
  cat > "$ZDOTDIR/$1/$2"
}

# Count compinit runs: a 00-env file that wraps the real compinit, logging each call
count_compinit() {
  snippet 00-env 000-count-compinit.zsh <<'Z'
autoload -Uz +X compinit
functions[_test_real_compinit]=$functions[compinit]
compinit() { print -r -- "compinit $*" >> $COMPINIT_LOG; _test_real_compinit "$@"; }
Z
}

# zsh -i -c <script>, in the temp HOME, stdin from /dev/null. Not bats' run, which mixes stderr
# into $output: $output and $lines are stdout, $stderr is stderr, $status the exit status.
zrun() {
  local outf="$BATS_TEST_TMPDIR/stdout" errf="$BATS_TEST_TMPDIR/stderr" l
  status=0
  env -i HOME="$HOME" USER="${USER:-test}" LOGNAME="${USER:-test}" TERM=dumb LANG=C.UTF-8 \
    PATH="$STUB:/usr/bin:/bin:/usr/sbin:/sbin" HOMEBREW_PREFIX="$T/no-homebrew" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_DATA_HOME="$XDG_DATA_HOME" \
    XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CACHE_HOME="$XDG_CACHE_HOME" ZDOTDIR="$ZDOTDIR" \
    COMPINIT_LOG="$COMPINIT_LOG" \
    timeout 30 "$ZSH_BIN" -i -c "$1" </dev/null >"$outf" 2>"$errf" || status=$?
  output="$(cat "$outf")"
  stderr="$(cat "$errf")"
  lines=()
  while IFS= read -r l; do lines+=("$l"); done < "$outf"
}

compinit_runs() { grep -c '^compinit' "$COMPINIT_LOG" || true; }
