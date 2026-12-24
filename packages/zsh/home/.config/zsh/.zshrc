# ~/.config/zsh/.zshrc — zsh assembled from package snippets (anfs/zsh)
#
# Plain zsh, complete with no framework: completion, history, options, keys, a prompt and the
# aliases our files call are anfs/zsh's own band snippets (10-lib/, 30-ui/). A framework
# (anfs/oh-my-zsh) is a package that adds a snippet of its own; removing it leaves this shell.
# This file holds only the base: an early hook, XDG, PATH, ensure_path, Homebrew, anfs's line
# (the bands, through core's loader) and compinit.

# The early hook: a file a package ships to run first thing in an interactive shell, before any
# snippet can print or read (a content package's powerlevel10k instant prompt, anfs-k0ski). The
# bands are too late for that: any snippet from sh/00-env/ on may print or read. A dotfile, as
# .zshrc: no band. Names no framework.
[[ -r ${ZDOTDIR:-$HOME/.config/zsh}/.early.zsh ]] && source ${ZDOTDIR:-$HOME/.config/zsh}/.early.zsh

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
# shell of the other kind sets its own, and scripts never see a stale one. anfs's line below sets
# it too (for a shell with no package of its own)
ANFS_SHELL=zsh
typeset +x ANFS_SHELL

# The base environment lives here, not in a snippet, because the snippets guard on
# `command -v <tool>`: PATH must already be complete when the first one loads. anfs/bash's
# .bashrc does the same.

# Put $target first on PATH, removing any existing occurrence so repeats can't duplicate it.
# Packages call this from their snippets (anfs/ruby, anfs/go, anfs/solana), and anfs/bash's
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

# The snippets: anfs's line, which core's anfs setup prints and this package carries
# (anfs writes into no rc). It runs core's shell loader (lib/anfs/shell.sh, anfs_shell_load: the
# one place the band order is written, ADR anfs-001 and its 2026-12-12 addendum): band by band,
# each band's portable files and then its zsh-only ones, sh/00-env, zsh/00-env, sh/10-lib,
# zsh/10-lib, sh/20-tools, ... The band says when a file loads, whichever tier it is in, so an
# alias in sh/20-tools/ still comes after a framework in zsh/10-lib/, and mise, activated in
# 00-env/, is on PATH for every 20-tools/ guard. zsrc reloads through the same loader. After PATH
# is complete: the snippets guard on `command -v <tool>`. When anfs cannot run (not on PATH yet,
# or failing), the loader is sourced from the library itself, where every tool finds it
# (ANFS_LIB, else the installed anfs's, <prefix>/lib/anfs beside its bin/anfs), so the shell keeps
# its snippets. No anfs at all: no snippets, said.
setopt extended_glob   # for the snippets' patterns (zsh's #, ~ and ^)
if (( $+commands[anfs] )) && _anfs_init=$(anfs shell init zsh) && [[ -n $_anfs_init ]]; then
  eval "$_anfs_init"
elif _anfs_init=${ANFS_LIB:-${${commands[anfs]:-}:+${commands[anfs]:A:h:h}/lib/anfs}} && [[ -r $_anfs_init/shell.sh ]]; then
  source "$_anfs_init/shell.sh" && anfs_shell_load "$XDG_CONFIG_HOME" zsh
else
  print -u2 "~/.config/zsh/.zshrc: no shell loader (anfs's lib/anfs/shell.sh): no snippets loaded; install anfs (brew install anfs-io/tap/anfs-agents)"
fi
unset _anfs_init

# compinit, once, after every snippet: the 20-tools/ files' anfs_complete calls have written their
# completions into $PPM_FPATH by now, so a tool installed since the last shell completes in this
# one. A compdef called before this was queued (10-lib/completion.zsh); a framework that ran
# compinit itself is not run again.
(( $+functions[_zsh_compinit] )) && _zsh_compinit
