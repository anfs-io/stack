# ~/.bashrc — bash config assembled from package-contributed snippets (stack/bash)
#
# Two tiers:
#   ~/.config/sh/<band>/*.sh        portable, shared with zsh (most files)
#   ~/.config/bash/<band>/*.bash    only what won't parse in zsh
# loaded band-major by core's shell loader (lib/anfs/shell.sh, through anfs's line at the end of
# this file: ADR anfs-001, its 2026-12-12 addendum): for each band in order, its sh/ files and
# then its bash/ files, the order stack/zsh's .zshrc loads in. Nothing else in a tier is loaded.
# Within a band, order must not matter: a file never calls, as it loads, a function another file
# of its band defines.

# The environment first, for every shell that reads this file: a login shell, interactive or not
# (.bash_profile sources this file; `su -l u -c cmd`, `bash -l -c`, pmm exec and cron's need the
# tools on PATH: anfs-l64j), and ssh's remote command. Then, for an interactive shell only, the
# rest. Nothing in the environment half prints on stdout (scp and rsync read it).

# XDG and ppm directories, matching stack/zsh's .zshrc
export XDG_CACHE_HOME=$HOME/.cache
export XDG_CONFIG_HOME=$HOME/.config
export XDG_DATA_HOME=$HOME/.local/share
export XDG_STATE_HOME=$HOME/.local/state
export BIN_DIR=$HOME/.local/bin
export LIB_DIR=$HOME/.local/lib

# Which shell is loading the snippets: a ~/.config/sh/ file's one-word difference
# (`mise activate $ANFS_SHELL`, core's anfs_complete). A shell variable, not exported: a child
# shell of the other kind sets its own, and scripts never see a stale one.
ANFS_SHELL=bash
export -n ANFS_SHELL

# Put $target first on PATH, removing any existing occurrence so repeated sourcing can't
# duplicate it. stack/zsh's .zshrc defines the same helper, so a portable ~/.config/sh/
# snippet can call it in either shell (stack/ruby, stack/go and stack/solana do).
ensure_path() {
  local target="$1"
  # Strip target from start, middle, and end of PATH
  local clean_path=":$PATH:"
  clean_path="${clean_path//:$target:/:}"
  clean_path="${clean_path#:}"
  clean_path="${clean_path%:}"

  export PATH="$target${clean_path:+:$clean_path}"
}

# Homebrew on PATH, wherever it is installed, before $BIN_DIR is prepended so ~/.local/bin
# stays first. The base env lives here rather than in a ~/.config/bash/ snippet because
# the snippet loop below needs ppm and mise to already be findable, and because shipping
# ~/.bash_profile stops bash login shells from reading the distro's ~/.profile (which is what
# puts ~/.local/bin on PATH on Debian).
#
# `brew shellenv` forks, and everything it exports but PATH survives being inherited
# ($HOMEBREW_*, INFOPATH), so it stays behind this guard and runs once per session.
if [ -z "${HOMEBREW_PREFIX:-}" ]; then
  for _brew_prefix in /opt/homebrew /home/linuxbrew/.linuxbrew; do
    if [ -x "$_brew_prefix/bin/brew" ]; then
      eval "$("$_brew_prefix/bin/brew" shellenv bash)"
      break
    fi
  done
  unset _brew_prefix
fi

# PATH is the one thing shellenv sets that does NOT survive, so re-assert it on every run, guard
# or no guard: macOS runs /usr/libexec/path_helper from /etc/profile in EVERY login shell,
# including nested ones (tmux starts one by default, as do `bash -l`, ssh to self, and an
# editor's or agent's shell), and it rebuilds PATH with the /etc/paths entries in front. A nested
# login shell inherits $HOMEBREW_PREFIX, so the guard above skips shellenv and path_helper's
# demotion would stand, leaving /bin/bash (3.2.57) ahead of the brew bash 5 this rc exists to
# bootstrap into. sbin is prepended first so bin lands ahead of it, the order shellenv produces.
if [ -n "${HOMEBREW_PREFIX:-}" ]; then
  [ -d "$HOMEBREW_PREFIX/sbin" ] && ensure_path "$HOMEBREW_PREFIX/sbin"
  [ -d "$HOMEBREW_PREFIX/bin" ] && ensure_path "$HOMEBREW_PREFIX/bin"
fi

ensure_path "$BIN_DIR"

# Everything below is for bash 5.2 or newer, the anfs floor: bash as a login shell is brew's bash 5
# on macOS (stack/bash's install.sh makes it so when PPM_LOGIN_SHELL is bash) and the distro's 5.2+
# on Linux. An older bash, such as macOS's /bin/bash 3.2 run by hand, keeps the environment above
# and loads no snippets.
if [ "${BASH_VERSINFO[0]}" -lt 5 ] ||
   { [ "${BASH_VERSINFO[0]}" -eq 5 ] && [ "${BASH_VERSINFO[1]}" -lt 2 ]; }; then
  case $- in *i*) echo "~/.bashrc: bash $BASH_VERSION is older than 5.2, so no snippets are loaded" >&2 ;; esac
  return 0
fi

# bash-completion, interactive shells only, before the snippets: generated completion scripts
# (cobra-style, e.g. varlock's) call its _get_comp_words_by_ref, so a snippet that registers one
# checks for it. A distro's own ~/.bashrc loads it, and stack/bash moves that file aside. Both
# profile.d scripts return early when already loaded (BASH_COMPLETION_VERSINFO), which keeps a
# reload cheap. brew's copy also loads $HOMEBREW_PREFIX/etc/bash_completion.d, where formulas put
# theirs.
case $- in
  *i*)
    for _bc in "${HOMEBREW_PREFIX:-/nonexistent}/etc/profile.d/bash_completion.sh" \
               /etc/profile.d/bash_completion.sh; do
      [ -r "$_bc" ] && { . "$_bc"; break; }
    done
    unset _bc

    # The distro's bash-completion only knows /etc/bash_completion.d, so on Linux load the
    # completions Homebrew formulas install. Once per shell: a reload must not re-source them.
    if [ -z "${_PPM_BREW_COMPLETIONS:-}" ] && [ -n "${HOMEBREW_PREFIX:-}" ] &&
       [ -n "${BASH_COMPLETION_VERSINFO:-}" ] &&
       [ ! -r "$HOMEBREW_PREFIX/etc/profile.d/bash_completion.sh" ]; then
      _PPM_BREW_COMPLETIONS=1
      for _bc in "$HOMEBREW_PREFIX"/etc/bash_completion.d/*; do
        [ -r "$_bc" ] && . "$_bc"
      done
      unset _bc
    fi
    ;;
esac

# The snippets: anfs's line, which core's anfs setup prints and this package carries
# (anfs writes into no rc). It runs core's shell loader (lib/anfs/shell.sh, anfs_shell_load: the
# one place the band order is written, the order stack/zsh's .zshrc loads in too): the 00-env band
# (sh/ then bash/: mise's activation, the tools' exports) in every shell, it is the environment
# too; the bands after it in an interactive shell only. When anfs cannot run (not on PATH yet, or
# failing), the loader is sourced from the library itself, where every tool finds it (ANFS_LIB,
# else the installed anfs's, <prefix>/lib/anfs beside its bin/anfs), so the shell keeps its snippets. Nothing in the 00-env band prints on
# stdout (scp and rsync read it).
if command -v anfs >/dev/null 2>&1 && _anfs_init=$(anfs shell init bash) && [ -n "$_anfs_init" ]; then
  eval "$_anfs_init"
elif _anfs_init=${ANFS_LIB:-} && { [ -n "$_anfs_init" ] || { _anfs_init=$(command -v anfs) &&
     _anfs_init=$(readlink -f "$_anfs_init" 2>/dev/null) && _anfs_init=${_anfs_init%/*/*}/lib/anfs; }; } &&
     [ -r "$_anfs_init/shell.sh" ]; then
  . "$_anfs_init/shell.sh" && anfs_shell_load "$XDG_CONFIG_HOME" bash
else
  case $- in *i*) echo "~/.bashrc: no shell loader (anfs's lib/anfs/shell.sh): no snippets loaded; install anfs (brew install anfs-io/tap/anfs)" >&2 ;; esac
fi
unset _anfs_init
