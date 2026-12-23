# tmux

tmux, with its config (`~/.config/tmux/tmux.conf`, catppuccin), tpm and its plugins (installed by
`post_install`), and nvim's pane navigation (vim-tmux-navigator).

## agm's session host

agm (the kernel's agent manager) runs a space's long-running agents interactively, each in a
terminal you can join, on a session host (`agm help hosts`). tmux is the fallback: priority 10,
below herdr-core's 20 (anfs/herdr), so agm uses it when herdr-core is not installed or
`AGM_SESSION_HOST=tmux` says so. Its adapter, `~/.local/lib/agm.d/tmux/session-host`, keeps agm's
sessions on a tmux server of their own, `tmux -L agm` (`AGM_TMUX_SOCKET`), apart from yours:
`agm attach anfs/marketing` joins one by its friendly name (`agm session ls`), or `tmux -L agm
attach -t <name>`. Names are agm's (the space's id and a random suffix); the labels (org, space,
harness, agent, role, model) are session options, `@agm_<key>`.

| agm | tmux |
|---|---|
| start | `new-session -d` named as agm says, each `--label K=V` the session option `@agm_K`, `remain-on-exit on`; `--keep` means nothing here. Without a file, the server's environment; with one, its variables with `-e`, and a fixed `sh` wrapper unsets every other one (the server's) but the terminal's own (`TERM`, `TERM_PROGRAM*`, `COLORTERM`, `TMUX`, `TMUX_PANE`) |
| list, status | `list-sessions` of those with `@agm_org` (and every `--label` given). tmux cannot tell what the program is doing: a live session is `unknown`; a dead pane or no session is `exited` |
| deliver | blind: pasted (`paste-buffer -p`, bracketed when the program asked) and Enter. It cannot say the program was busy or waiting on you (0; 1 when the session is gone) |
| attach, logs | `attach-session`; `capture-pane` (`--follow`: `attach-session -r` at a terminal, else read again every 2 s) |
| stop | `kill-session` |
| events, wait, watch | none (69): agm polls status; `agm session watch` and `wait` need herdr-core |

A tmux server that ends takes its sessions with it: agm starts them again, and the harness's
adapter resumes the conversation.

## tmux-resurrect

`@resurrect-processes` includes `~hc`, so a pane attached to a herdr-core terminal (`hc attach`)
comes back attached after a restore.

## Tests

`timeout 300 bats packages/tmux/tests/session-host.bats </dev/null`: the adapter on a real tmux, a
private server (`tmux -L`, its socket in the run's temp directory, a temp HOME) killed at the end,
and a stub agent. Skipped without tmux.
