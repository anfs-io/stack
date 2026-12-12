# ~/.config/zsh/.zshrc — zsh assembled from package snippets (stack/zsh)
#
# Plain zsh, complete with no framework: completion, history, options, keys, a prompt and the
# aliases our files call are stack/zsh's own band snippets (10-lib/, 30-ui/). A framework
# (stack/oh-my-zsh) is a package that adds a snippet of its own; removing it leaves this shell.
# This file holds only the base: an early hook, XDG, PATH, ensure_path, Homebrew, the band loop
# and compinit.

# The early hook: a file a package ships to run first thing in an interactive shell, before any
# snippet can print or read (stack/oh-my-zsh's is powerlevel10k's instant prompt). The bands are
# too late for that: any snippet from sh/00-env/ on may print or read. Names no framework.
[[ -r ${ZDOTDIR:-$HOME/.config/zsh}/instant-prompt.zsh ]] && source ${ZDOTDIR:-$HOME/.config/zsh}/instant-prompt.zsh

export ZSH_CONFIG="$HOME/.config/zsh"
# Portable snippets shared with bash (see the shell-integration tiers in ppm's AGENTS.md)
export SH_CONFIG="$HOME/.config/sh"

# XDG directories
export XDG_CACHE_HOME=$HOME/.cache
export XDG_CONFIG_HOME=$HOME/.config
export XDG_DATA_HOME=$HOME/.local/share
export XDG_STATE_HOME=$HOME/.local/state

# non XDG directories
export BIN_DIR=$HOME/.local/bin
export LIB_DIR=$HOME/.local/lib

# Which shell is loading the snippets: a ~/.config/sh/ file's one-word difference
# (`mise activate $ANFS_SHELL`, core's anfs_complete). A shell variable, not exported: a child
# shell of the other kind sets its own, and scripts never see a stale one.
ANFS_SHELL=zsh
typeset +x ANFS_SHELL

# The base environment lives here, not in a snippet, because the snippets guard on
# `command -v <tool>`: PATH must already be complete when the first one loads. stack/bash's
# .bashrc does the same.

# Put $target first on PATH, removing any existing occurrence so repeats can't duplicate it.
# Packages call this from their snippets (stack/ruby, stack/go, stack/solana), and stack/bash's
# .bashrc defines the same helper, so a portable ~/.config/sh/ snippet can call it in either
# shell. Defined before the Homebrew block because that block calls it too.
ensure_path() {
  local target="$1"
  # Strip target from start, middle, and end of PATH
  local clean_path=":$PATH:"
  clean_path="${clean_path//:$target:/:}"
  clean_path="${clean_path#:}"
  clean_path="${clean_path%:}"

  export PATH="$target${clean_path:+:$clean_path}"
}

# Find Homebrew, wherever it is installed. `brew shellenv` forks, and everything it exports but
# PATH survives being inherited ($HOMEBREW_*, FPATH, INFOPATH), so it stays behind this guard
# and runs once per session rather than once per nested shell.
if [[ -z $HOMEBREW_PREFIX ]]; then
  for _brew_prefix in /opt/homebrew /home/linuxbrew/.linuxbrew; do
    if [[ -x $_brew_prefix/bin/brew ]]; then
      eval "$($_brew_prefix/bin/brew shellenv zsh)"
      break
    fi
  done
  unset _brew_prefix
fi

# PATH is the one thing shellenv sets that does NOT survive, so re-assert it on every run, guard
# or no guard: macOS runs /usr/libexec/path_helper from /etc/zprofile in EVERY login shell,
# including nested ones (tmux starts one by default, as do `zsh -l`, ssh to self, and an editor's
# or agent's shell), and it rebuilds PATH with the /etc/paths entries in front. A nested login
# shell inherits $HOMEBREW_PREFIX, so the guard above skips shellenv and path_helper's demotion
# would stand: /opt/homebrew/bin below /bin, i.e. `bash` resolving to Apple's 3.2.57 instead of
# brew's 5.x. sbin is prepended first so bin lands ahead of it, the order `brew shellenv`
# produces, and $BIN_DIR goes on last so ~/.local/bin stays first overall.
if [[ -n $HOMEBREW_PREFIX ]]; then
  [[ -d $HOMEBREW_PREFIX/sbin ]] && ensure_path "$HOMEBREW_PREFIX/sbin"
  [[ -d $HOMEBREW_PREFIX/bin ]] && ensure_path "$HOMEBREW_PREFIX/bin"
fi

ensure_path "$BIN_DIR"

# The snippets, in load order, into $reply: band-major (ADR anfs-001, its 2026-12-12 addendum).
# For each band of ADR anfs-001 in order, the portable tier's files and then the zsh-only tier's:
# sh/00-env, zsh/00-env, sh/10-lib, zsh/10-lib, sh/20-tools, ... The band says when a file loads,
# whichever tier it is in, so an alias in sh/20-tools/ still comes after a framework in
# zsh/10-lib/, and mise, activated in 00-env/, is on PATH for every 20-tools/ guard. Each file one
# level down; nothing else in a tier is loaded. zsrc reloads from the same list. Sourced here at
# top level, not inside a function, so a snippet's typeset and setopt are global.
_zsh_snippets() {
  local band
  reply=()
  for band in 00-env 10-lib 20-tools 30-ui 80-user 90-local; do
    reply+=( $SH_CONFIG/$band/*.sh(N) $ZSH_CONFIG/$band/*.zsh(N) )
  done
}
setopt extended_glob
_zsh_snippets
for file in $reply; do
  source "$file"
done
unset file

# compinit, once, after every snippet: the 20-tools/ files' anfs_complete calls have written their
# completions into $PPM_FPATH by now, so a tool installed since the last shell completes in this
# one. A compdef called before this was queued (10-lib/completion.zsh); a framework that ran
# compinit itself is not run again.
(( $+functions[_zsh_compinit] )) && _zsh_compinit
