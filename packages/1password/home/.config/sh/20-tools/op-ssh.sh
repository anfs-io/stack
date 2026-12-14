# op-ssh.sh — forward the 1Password service account token to the remote host (stack/1password).
# Portable: bash 5.2 and zsh.
#
# A handler for stack/ssh's ssh.connecting event, so plain `ssh` carries the token: there is no
# separate command to remember, and anything run through that wrapper gets it too. Without
# stack/ssh the event never fires and this does nothing.
#
# It fires only when a fnox config applying to the current directory declares
# OP_SERVICE_ACCOUNT_TOKEN. That is deliberately a per-directory declaration and not a global
# one: a global one would resolve from anywhere and every `ssh`, github.com's included, would
# offer your token.
#
# The token is declared `env = false`, so it is not in this shell's environment and nothing
# started from this directory (editor, language server, coding agent) can read it. It is
# materialised here, exported into the ssh process alone (ssh_env), and handed to the server by
# the SSH protocol (ssh_opts: -o SendEnv). It never appears in argv, so `ps` never shows it.
#
# The remote sshd needs `AcceptEnv OP_SERVICE_ACCOUNT_TOKEN`, written by this package's
# install.sh. Without it sshd drops the variable and says nothing.

_op_ssh_hook() {
  command -v fnox >/dev/null 2>&1 || return 0

  local token
  if token=$(fnox get OP_SERVICE_ACCOUNT_TOKEN 2>/dev/null) && [ -n "$token" ]; then
    ssh_env+=("OP_SERVICE_ACCOUNT_TOKEN=$token")
    ssh_opts+=(-o SendEnv=OP_SERVICE_ACCOUNT_TOKEN)
    return 0
  fi

  # Not resolved. If no config declares the key this is an unprovisioned directory and silence
  # is right; if one does, something is wrong (1Password locked, signed out) and you should hear
  # about it before you land on a host with no credentials. Either way ssh connects.
  if fnox list 2>/dev/null | awk '{print $1}' | grep -qx OP_SERVICE_ACCOUNT_TOKEN; then
    printf '%s\n' "ssh: op: could not resolve OP_SERVICE_ACCOUNT_TOKEN; connecting without it" \
      "         check: op whoami" >&2
  fi
  return 0
}

anfs_on ssh.connecting _op_ssh_hook
