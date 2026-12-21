# ssh

Ships the `Include config.d/*.conf` line that lets packages drop
ssh config fragments into `~/.ssh/config.d/`, and wraps `ssh` so packages extend it through
**ssh events**.

The `Include` is put first in your own `~/.ssh/config` (once, and first so ssh reads it for every host, not only the last `Host` block's; ssh dictates the file): the one
edit of a person's config file an install makes, accepted in core's AGENTS.md ("Where files
go"). Removing the package takes back only what the install added: the line (when it was not there
already), and the file when the install made it and nothing else is in it now (what it found is
recorded in `~/.local/state/ssh/include`; an install from before that record leaves the line).
No other file in `~/.ssh` is touched. Fragments are linked files (stack/1password's `99-op.conf`,
core/pmm's `05-pmm.conf`, which only includes pmm's state file of running machines); nothing writes into `config.d/` as it runs.

## ssh events

Several packages extend `ssh`. Competing `ssh` functions silently clobber each other depending
on load order, and a differently named command (the old `sshg`) works only when you remember to
type it. So `ssh` is wrapped exactly once, in `~/.config/sh/20-tools/ssh.sh` (bash 5.2 and zsh),
and it fires two of core/anfs's in-shell events (`anfs_on`, ADR anfs-001). A package registers
from its own `20-tools/` snippet; load order does not matter, and without this package the
events never fire, so the registration needs no guard:

```sh
# ~/.config/sh/20-tools/example-ssh.sh
_example_ssh_hook() {
  ssh_opts+=(-o SendEnv=EXAMPLE)
  ssh_env+=("EXAMPLE=$(compute-it)")
}
_example_ssh_restore() { :; }
anfs_on ssh.connecting _example_ssh_hook
anfs_on ssh.disconnected _example_ssh_restore
```

### The contract

| Event | When | Handlers |
|---|---|---|
| `ssh.connecting` | before ssh runs, with ssh's arguments (`--no-op` removed) | may append to the wrapper's locals below; a non-zero return stops the remaining handlers and the connection, and becomes ssh's status |
| `ssh.disconnected` | after ssh returns, or after a connecting handler stopped it; `$1` is ssh's status | all run, in registration order; each undoes only what its own connecting handler did |

| Local of the wrapper | |
|---|---|
| `ssh_opts` | extra ssh options, put before ssh's own arguments |
| `ssh_env` | `VAR=value` pairs exported for the ssh process only |

Handlers run in the wrapper's scope (dynamic scope, which bash and zsh share), so these
appends reach it. Two helpers, called with the handler's arguments:

| | |
|---|---|
| `ssh_host_arg "$@"` | prints the host **as typed**, skipping options and their values |
| `ssh_target "$@" && host=$REPLY` | the resolved hostname in `REPLY`: one `ssh -G` per connection, shared by its handlers (call it directly, not in `$(...)`) |

Use `ssh_host_arg` to match on host aliases and `ssh_target` when you need the
real address.

A handler with nothing to contribute returns 0 and appends nothing. Handlers should not stop
the connection for "there is nothing to do here": one that cannot do its job warns and returns
0, so a broken handler never makes `ssh` unusable.

Neither event fires for `ssh` with no arguments, or for `ssh --no-op <host>`, which runs ssh
unmodified for one invocation.

### Chaining

The wrapper runs ssh through `_ssh_next`: a copy of the `ssh` function there was before it,
else `command ssh`. This matters: Ghostty's shell integration defines its own `ssh()` when
`shell-integration-features` includes `ssh-*` (stack/ghostty's config does), and it installs
`xterm-ghostty` terminfo on the remote. Bypassing it with `command ssh` reintroduces broken
displays on every remote host.

Ghostty defines that function after the rc: in zsh at the first prompt, in bash after
`.bashrc`. So the wrapper also adopts, at the first prompt (zsh's `precmd_functions`, bash's
`PROMPT_COMMAND`), an `ssh` function defined after it. Sourcing `ssh.sh` again (`zsrc`) keeps
the chain: the wrapper is never its own `_ssh_next`.

### Known handlers

| Package | `ssh.connecting` | `ssh.disconnected` |
|---|---|---|
| stack/1password | forwards `OP_SERVICE_ACCOUNT_TOKEN` to the remote | |
| stack/ghostty | per-host background colour and tab title | puts them back |

`anfs_on --list ssh.connecting` shows what is registered in this shell.

## Commands

- `ssh-key list` — `KEY STATUS FILE`: each key this machine can use (`local`: in ~/.ssh with
  its private key; `agent`: ssh-agent's).
- `ssh-key add [--type ed25519]` — make `~/.ssh/id_ed25519`, unless there is a key already.
- `ssh-key public [key]` — print a public key: the only one, or the one named by fingerprint.

## Other contents

- `ssh-key`'s completion, in zsh and bash: `anfs_complete ssh-key` in `ssh.sh`.
- `install.sh` — optionally fetches `$HOME/.ssh/authorized_keys`:
  `PPM_SSH_AUTHORIZED_KEYS_URL=https://github.com/USER.keys ppm install ssh`
- `tests/` — `wrapper.bats` (the wrapper and its events, under bash 5.2+ and zsh),
  `ssh-key.bats`.
