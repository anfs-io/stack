#! bash oh-my-bash.module
# lib/bourne-shell.sh — stack/oh-my-bash's in place of oh-my-bash's own (OSH_CUSTOM's lib/ wins a
# name in $OSH/lib/). Upstream's is a copy of Debian's ~/.bashrc: it loads bash-completion a second
# time (stack/bash's .bashrc has loaded it, and the main script has no guard), sources
# ~/.bash_aliases and ~/.bashrc.local, and sets a PS1 the theme replaces. Kept: lesspipe,
# dircolors and the coloured ls.

if [[ ! ${LESSOPEN-} ]]; then
  if [[ -x /usr/bin/lesspipe ]]; then
    eval "$(SHELL=/bin/sh /usr/bin/lesspipe)"
  elif [[ -x /usr/bin/lesspipe.sh ]]; then
    eval "$(SHELL=/bin/sh /usr/bin/lesspipe.sh)"
  fi
fi

if [[ -x /usr/bin/dircolors ]]; then
  if [[ -r ~/.dircolors ]]; then
    eval "$(dircolors -b ~/.dircolors)"
  else
    eval "$(dircolors -b)"
  fi
fi

function _omb_util_alias_select_ls {
  if command ls --color=auto ~ &>/dev/null; then
    _omb_command='ls --color=auto'
  elif command ls -G ~ &>/dev/null; then
    _omb_command='ls -G'
  fi
}
_omb_util_alias_delayed ls
