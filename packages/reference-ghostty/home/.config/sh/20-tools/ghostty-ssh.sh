# ghostty-ssh.sh — per-host background colour and tab title over ssh (anfs/reference-ghostty, with
# anfs/ghostty's set_bg, tab_title and reset_colors). Portable: bash 5.2 and zsh.
#
# Handlers for anfs/ssh's hooks, so plain `ssh` is themed: ssh.connecting sets the colour and
# title, ssh.disconnected puts them back. Without anfs/ssh the hooks never run.
#
# Host -> colour/title rules live in a profiles file, so they change without touching this code:
# see sshg-profiles.conf; $GHOSTTY_SSHG_PROFILES overrides its path.

# Set when the connecting handler themed the terminal, so the disconnected one restores only then
_ghostty_ssh_themed=''

_ghostty_ssh_hook() {
  # The host as typed, so profile globs match aliases rather than the resolved address
  local host
  host=$(ssh_host_arg "$@")
  [ -n "$host" ] || return 0

  local profiles="${GHOSTTY_SSHG_PROFILES:-${XDG_CONFIG_HOME:-$HOME/.config}/ghostty/sshg-profiles.conf}"
  # Defaults when no profile matches: the "other servers" look
  local bg='#001a33' title='🖥 %h' hl pattern color label
  hl=$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]')

  if [ -r "$profiles" ]; then
    # zsh matches a pattern held in a variable only with glob_subst (bash always does)
    [ -z "${ZSH_VERSION-}" ] || setopt local_options glob_subst
    while IFS='|' read -r pattern color label; do
      _ghostty_trim pattern color label
      case $pattern in '' | '#'*) continue ;; esac
      case $hl in
        $pattern)
          [ -z "$color" ] || bg=$color
          [ -z "$label" ] || title=$label
          break
          ;;
      esac
    done < "$profiles"
  fi

  set_bg "$bg"
  tab_title "${title//\%h/"$host"}"
  _ghostty_ssh_themed=1
}

_ghostty_ssh_restore() {
  [ -n "$_ghostty_ssh_themed" ] || return 0
  _ghostty_ssh_themed=''
  reset_colors
  tab_title "${PWD##*/}"
}

# Strip leading and trailing blanks from the variables named (the caller's locals)
_ghostty_trim() {
  local _gt_var _gt_val
  for _gt_var in "$@"; do
    eval "_gt_val=\${$_gt_var}"
    _gt_val=${_gt_val#"${_gt_val%%[![:space:]]*}"}
    _gt_val=${_gt_val%"${_gt_val##*[![:space:]]}"}
    eval "$_gt_var=\$_gt_val"
  done
}

anfs_hook_add ssh.connecting _ghostty_ssh_hook
anfs_hook_add ssh.disconnected _ghostty_ssh_restore
