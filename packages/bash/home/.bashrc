# ~/.bashrc — bash config assembled from package-contributed snippets (stack/bash)
#
# Two tiers, sourced in this order:
#   ~/.config/sh/*.sh        ~/.config/sh/*/*.sh        portable, shared with zsh
#   ~/.config/bash/*.bash    ~/.config/bash/*/*.bash    bash-specific
# Within a tier, the band directories (ADR anfs-001) 00-env/ and 10-lib/, then the files at the
# tier's top (not yet in a band, so they load as 20-tools/ files would), then the other
# directories one level down (20-tools/, 30-ui/, 80-user/, 90-local/), the order stack/zsh's
# .zshrc loads in. A portable file must not rely on a helper defined in a bash-specific one at source
# time; calling one at runtime is fine (that is how ppm's _ppm_shell_reload hook works).

case $- in *i*) ;; *) return ;; esac   # interactive shells only

# XDG and ppm directories, matching stack/zsh's .zshrc
export XDG_CACHE_HOME=$HOME/.cache
export XDG_CONFIG_HOME=$HOME/.config
export XDG_DATA_HOME=$HOME/.local/share
export XDG_STATE_HOME=$HOME/.local/state
export BIN_DIR=$HOME/.local/bin
export LIB_DIR=$HOME/.local/lib

# Put $target first on PATH, removing any existing occurrence so repeated sourcing can't
# duplicate it. stack/zsh's .zshrc defines the same helper, so a portable ~/.config/sh/*.sh
# snippet can call it in either shell (stack/ruby-tools and stack/solana already do from .zsh).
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
# stays first. The base env lives here rather than in a ~/.config/bash/*.bash snippet because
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
  echo "~/.bashrc: bash $BASH_VERSION is older than 5.2, so no snippets are loaded" >&2
  return 0
fi

# bash-completion, before the snippet loop: generated completion scripts (cobra-style, e.g.
# varlock's) call its _get_comp_words_by_ref, so a snippet that registers one checks for it.
# A distro's own ~/.bashrc loads it, and stack/bash moves that file aside. Both profile.d
# scripts return early when already loaded (BASH_COMPLETION_VERSINFO), which keeps a reload cheap.
# brew's copy also loads $HOMEBREW_PREFIX/etc/bash_completion.d, where formulas put theirs.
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

# Each tier's 00-env/ and 10-lib/, its top-level files, then its other directories (see the top
# of this file). Listed first and sourced here at top level, not inside a function, so a
# snippet's declare is global.
_ppm_nullglob=$(shopt -p nullglob)
shopt -s nullglob
_ppm_files=()
for _ppm_tier in sh bash; do
  _ppm_dir=$HOME/.config/$_ppm_tier
  _ppm_files+=("$_ppm_dir"/[01][0-9]-*/*."$_ppm_tier" "$_ppm_dir"/*."$_ppm_tier")
  for _ppm_file in "$_ppm_dir"/*/*."$_ppm_tier"; do
    case ${_ppm_file#"$_ppm_dir"/} in
      [01][0-9]-*) ;;
      *) _ppm_files+=("$_ppm_file") ;;
    esac
  done
done
for _ppm_file in "${_ppm_files[@]}"; do
  . "$_ppm_file"
done
eval "$_ppm_nullglob"
unset _ppm_nullglob _ppm_files _ppm_tier _ppm_dir _ppm_file
