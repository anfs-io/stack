
# AI - anfs packages for AI agents, generic agent skills for all agent harnesses and local model runners

The `ai` category of [stack](../README.md), an anfs default source, so a fresh install already
has it: the packages that declare `categories: [ai]`. Their skills live in stack's `skills/` (psm).
psm itself is part of anfs.

## Usage

```bash
ppm list --categories=ai
ppm install [PACKAGE]
```

## Common Packages

```bash
ppm install claude omlx pi
```

### Shortcut to install all packages

```bash
ppm install @ai
```


### Claude Code

Installs the latest claude code via mise. claude code depends on Node

### oMLX

Installs the latest oMLX via brew so you can run AI models locally!

### Pi Coding Agent

Installs the latest Pi coding agent via mise

### herdr

`herdr` is herdr-core (`hc`): terminals for coding agents that stay alive, from herdr's vendor
installer, with at least a pinned version. `hca <agent>` starts an agent through your shell so its
keys apply. `herdr-app` points to the Herdr desktop app (macOS), which runs on that core.
`herdr-tui` is herdr's older TUI (brew), kept to try; anfs/firstmate runs on it.

herdr-core is agm's default session host, where a space's long-running agents run in terminals
you can join (`agm attach`); tmux is the fallback (both READMEs, "agm's session host").
