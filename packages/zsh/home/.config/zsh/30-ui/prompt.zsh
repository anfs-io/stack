# prompt.zsh — a plain, fast prompt (stack/zsh): user@host when remote, the directory, the git
# branch (vcs_info), the last status when it failed.
#
# Only when nothing else brings one: a package with its own prompt (a framework's theme) sets
# ZSH_PROMPT_OWNER to its name before 30-ui, and this file does nothing. stack/oh-my-zsh does
# when it loads a theme.

[[ -n ${ZSH_PROMPT_OWNER-} ]] && return 0

autoload -Uz vcs_info add-zsh-hook
zstyle ':vcs_info:*' enable git
zstyle ':vcs_info:git:*' formats '%b'
zstyle ':vcs_info:git:*' actionformats '%b|%a'

# The prompt is rebuilt before each one rather than using prompt_subst, so a branch name is
# never evaluated: its % are doubled and nothing else in it is expanded. vcs_info runs git, once
# per prompt, only from here.
_zsh_prompt() {
  local vcs=${1//\%/%%}
  [[ -z $vcs ]] || vcs=" %F{magenta}$vcs%f"
  PROMPT="${SSH_CONNECTION:+%n@%m }%F{blue}%~%f$vcs %(?..%F{red}%?%f )%# "
}
_zsh_prompt_precmd() {
  vcs_info
  _zsh_prompt "$vcs_info_msg_0_"
}
add-zsh-hook precmd _zsh_prompt_precmd
ZSH_PROMPT_OWNER=zsh
_zsh_prompt
