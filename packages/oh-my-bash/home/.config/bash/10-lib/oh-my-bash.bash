# 10-lib/oh-my-bash.bash — oh-my-bash, its theme, plugins, aliases and completions (anfs/oh-my-bash)
#
# On top of anfs/bash's plain shell, which works with or without this file. In 10-lib, so it loads
# after sh/10-lib (core's anfs_complete) and before sh/20-tools: the rc loads band-major, so every
# package's own aliases (sh/20-tools, sh/30-ui) come after oh-my-bash's and win a name both define.
# A bash/ file, not sh/: oh-my-bash is bash's.

export OSH=$XDG_DATA_HOME/omb
# Not cloned (install.sh), or removed: the plain shell, as if this file were not here
[[ -r $OSH/oh-my-bash.sh ]] || return 0
# Once per shell: a reload (anfs/ppm's _ppm_shell_reload, `. ~/.bashrc`) sources every snippet
# again, and oh-my-bash is not made to load twice
[[ -n ${_anfs_omb_loaded-} ]] && return 0
_anfs_omb_loaded=1

# The package updates it (its pins), not oh-my-bash's own updater (which writes ~/.osh-update)
DISABLE_AUTO_UPDATE=true
# Its cache in XDG cache, not in the checkout
OSH_CACHE_DIR=$XDG_CACHE_HOME/oh-my-bash
[[ -d $OSH_CACHE_DIR ]] || mkdir -p "$OSH_CACHE_DIR"
# The package's own overrides (lib/bourne-shell.sh: no second bash-completion), and the person's
# custom plugins, aliases and themes, beside them
OSH_CUSTOM=$XDG_CONFIG_HOME/oh-my-bash

# The theme, the plugins and the aliases: oh-my-bash's own defaults (its bashrc template's), unless
# a content package (or you) set them earlier, in the 00-env band (anfs-k0ski):
# ~/.config/bash/00-env/*.bash with OSH_THEME=<name>, plugins=(...) and aliases=(...)
OSH_THEME=${OSH_THEME:-font}
[[ ${plugins+set} ]] || plugins=(git bashmarks)
[[ ${aliases+set} ]] || aliases=(general)
# Only where nothing completes the command: not when it has a completion already (`complete -p`:
# brew's etc/bash_completion.d is loaded eagerly), nor when bash-completion would load one on first
# use. Its directories, as its loader looks them up (2.11 and 2.12+): the user's, its own
# (completions, -core, -fallback), <prefix>/share/bash-completion/completions for each bin on PATH,
# and XDG_DATA_DIRS'. bash-completion's are the system's and newer than oh-my-bash's copies.
_anfs_omb_completed() {
  complete -p "$1" &>/dev/null && return 0
  [[ -n ${BASH_COMPLETION_VERSINFO-} ]] || return 1
  local d f IFS=: dirs=("${BASH_COMPLETION_USER_DIR:-$XDG_DATA_HOME/bash-completion}/completions")
  [[ -n ${_comp__base_directory-} ]] &&
    dirs+=("$_comp__base_directory"/completions{,-core,-fallback})
  for d in $PATH; do
    [[ $d == ?*/bin || $d == ?*/sbin ]] && dirs+=("${d%/*}/share/bash-completion/completions")
  done
  for d in ${XDG_DATA_DIRS:-/usr/local/share:/usr/share}; do dirs+=("$d/bash-completion/completions"); done
  for d in "${dirs[@]}"; do
    for f in "$d/$1" "$d/$1.bash" "$d/_$1"; do
      [[ -r $f ]] && return 0
    done
  done
  return 1
}
completions=()
for _anfs_omb_c in git ssh; do
  _anfs_omb_completed "$_anfs_omb_c" || completions+=("$_anfs_omb_c")
done
unset -v _anfs_omb_c
unset -f _anfs_omb_completed

# oh-my-bash chains its prompt hook onto PROMPT_COMMAND (it appends). A theme or plugin that assigns
# instead would drop what packages added before it (mise's hook, in 00-env): put any such entry back.
_anfs_omb_pc=("${PROMPT_COMMAND[@]}")

source "$OSH/oh-my-bash.sh"

for _anfs_omb_c in "${_anfs_omb_pc[@]}"; do
  [[ -z $_anfs_omb_c || " ${PROMPT_COMMAND[*]} " == *"$_anfs_omb_c"* ]] || PROMPT_COMMAND+=("$_anfs_omb_c")
done
unset -v _anfs_omb_pc _anfs_omb_c

# Its `cd` alias (_omb_directories_cd, a directory stack) runs `builtin cd`, past any cd function:
# mise's (00-env), which runs mise's hooks on cd, and any a later snippet defines (whose
# `cd() {` the alias would rewrite). It goes, with 2..9 (`cd -2` ...), which only its cd knows.
unalias cd 2 3 4 5 6 7 8 9 2>/dev/null

# Its shopt lib turns on noclobber (`>` refuses to replace a file). zsh doesn't, and our snippets and
# tools write with a plain `>`: both shells behave the same with it off (decided 2026-12-12).
set +o noclobber
