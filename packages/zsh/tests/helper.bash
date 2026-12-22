# helper.bash — a temp HOME with packages' home/ trees linked in, and zsh -i or bash -i run in it.
# Every XDG_* is inside the temp tree and the environment is cleared (env -i): this shell exports
# the real XDG_* and Homebrew's variables. HOMEBREW_PREFIX points at nothing, so .zshrc does not
# run brew shellenv and Homebrew's tools stay off PATH: a snippet whose tool is absent returns.

STACK="$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)"
ZSH_BIN="$(command -v zsh)"
# The other sources (read only), the checkouts beside this one (a job's worktrees, or the live
# sources), else the installed ones (<org>/<name> at sources/<org>/<name>, an organisation's
# default source at sources/<org>/anfs): core's anfs-hooks.sh and anfs-shell.sh are what stack's
# snippets call anfs_hook_add and anfs_complete from. ANFS_TEST_CORE overrides core's, else
# ANFS_TEST_LIB's checkout (stack's convention: its distro/lib/anfs).
_test_source() {
  local name="${1##*/}" sub="$1"
  [[ "$sub" == */* ]] || sub="$sub/anfs"
  if [ -d "$STACK/../$name/packages" ]; then (cd "$STACK/../$name" && pwd)
  else echo "${XDG_DATA_HOME:-$HOME/.local/share}/anfs/sources/$sub"; fi
}
if [ -z "${ANFS_TEST_CORE:-}" ] && [ -n "${ANFS_TEST_LIB:-}" ]; then ANFS_TEST_CORE="$(cd "$ANFS_TEST_LIB/../../.." && pwd)"; fi
CORE="${ANFS_TEST_CORE:-$(_test_source anfs/kernel)}"
# The rcs load the snippets through core's shell loader (lib/anfs/shell.sh): from core's library,
# named the way every tool finds it (ANFS_LIB), since anfs itself is not on a test's PATH
TEST_ANFS_LIB="$CORE/distro/lib/anfs"
CNFS="$(_test_source cnfs)"
RJAYROACH="$(_test_source rjayroach)"
# bash 5.2+, the floor: Homebrew's (macOS's /bin/bash is 3.2), else the one on PATH
BASH_BIN="$(command -v bash)"
for _b in /opt/homebrew/bin/bash /home/linuxbrew/.linuxbrew/bin/bash; do
  [ -x "$_b" ] && { BASH_BIN="$_b"; break; }
done
unset _b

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

# The same in any tier: tier_snippet <sh|zsh|bash> <band> <file>
tier_snippet() {
  mkdir -p "$XDG_CONFIG_HOME/$1/$2"
  cat > "$XDG_CONFIG_HOME/$1/$2/$3"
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
    COMPINIT_LOG="$COMPINIT_LOG" ANFS_LIB="$TEST_ANFS_LIB" \
    timeout 30 "$ZSH_BIN" -i -c "$1" </dev/null >"$outf" 2>"$errf" || status=$?
  output="$(cat "$outf")"
  stderr="$(cat "$errf")"
  lines=()
  while IFS= read -r l; do lines+=("$l"); done < "$outf"
}

# bash -i -c <script>, in the temp HOME with its .bashrc (anfs/bash linked), as zrun. bash -i with
# no terminal says it cannot set the terminal's process group and has no job control: those two
# lines of bash's own are taken out of $stderr, nothing else is.
brun() {
  local outf="$BATS_TEST_TMPDIR/stdout" errf="$BATS_TEST_TMPDIR/stderr" l
  status=0
  env -i HOME="$HOME" USER="${USER:-test}" LOGNAME="${USER:-test}" TERM=dumb LANG=C.UTF-8 \
    PATH="$STUB:/usr/bin:/bin:/usr/sbin:/sbin" HOMEBREW_PREFIX="$T/no-homebrew" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_DATA_HOME="$XDG_DATA_HOME" \
    XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CACHE_HOME="$XDG_CACHE_HOME" ANFS_LIB="$TEST_ANFS_LIB" \
    timeout 30 "$BASH_BIN" --rcfile "$HOME/.bashrc" -i -c "$1" </dev/null >"$outf" 2>"$errf" || status=$?
  output="$(cat "$outf")"
  stderr="$(grep -v -e 'cannot set terminal process group' -e 'no job control in this shell' "$errf" || true)"
  lines=()
  while IFS= read -r l; do lines+=("$l"); done < "$outf"
}

# Stubs on PATH for the tools whose output the snippets eval or cache: each prints a valid, empty
# activation or completion for the shell it is asked for (its last argument), and podman says its
# machine is running
stub_tools() {
  local t
  for t in mise fzf podman ppm; do
    cat > "$STUB/$t" <<STUB
#!/bin/sh
case "\$*" in
  "machine inspect"*) echo running ;;
  "completion zsh") printf '#compdef $t\n' ;;
  "completion bash") printf 'complete -W "" $t\n' ;;
  *) echo "# $t \$*" ;;
esac
STUB
    chmod +x "$STUB/$t"
  done
}

# Every package of the four sources, as a person with all of them installed: rjayroach's (the
# user's layer) first, so its file wins a path two packages ship
link_all_sources() {
  local s
  for s in "$RJAYROACH" "$CNFS" "$STACK" "$CORE"; do
    [ -d "$s/packages" ] || skip "no checkout at $s"
    link_source "$s" 3>>"$T/conflicts"
  done
}

compinit_runs() { grep -c '^compinit' "$COMPINIT_LOG" || true; }
