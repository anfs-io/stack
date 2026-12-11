# 10-lib/history.zsh — history in XDG state, shared between shells (stack/zsh)

# Assigned, not defaulted: macOS's /etc/zshrc sets HISTFILE=${ZDOTDIR:-$HOME}/.zsh_history
# before this runs. zsh reads the file after the rc files, so this is the one it reads.
_zsh_histfile_was=$HISTFILE
HISTFILE=$XDG_STATE_HOME/zsh/history
if [[ ! -e $HISTFILE ]]; then
  [[ -d ${HISTFILE:h} ]] || mkdir -p ${HISTFILE:h}
  # The first time: copy the file zsh wrote to before (macOS's default, $ZDOTDIR/.zsh_history;
  # oh-my-zsh's, ~/.zsh_history), never move it. The old file stays where it was.
  for _zsh_f in $_zsh_histfile_was ${ZDOTDIR:-$HOME}/.zsh_history $HOME/.zsh_history; do
    if [[ $_zsh_f != $HISTFILE && -s $_zsh_f ]]; then
      cp -p $_zsh_f $HISTFILE
      break
    fi
  done
  unset _zsh_f
fi
unset _zsh_histfile_was

HISTSIZE=50000
SAVEHIST=10000

setopt extended_history       # a timestamp and duration on each entry
setopt hist_expire_dups_first # trim duplicates first when the file is full
setopt hist_ignore_dups       # not the same command twice in a row
setopt hist_ignore_space      # a command typed with a leading space is not kept
setopt hist_verify            # !! and friends are expanded onto the line, not run
setopt share_history          # every shell appends as it goes and reads the others'
