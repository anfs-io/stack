# fnox — the owner of this host's secrets

fnox resolves secrets (1Password through `op`, and other stores) and hands them to the one
command that needs them. Nothing here exports a secret into an interactive shell. ADR anfs-001
(§4 "fnox", anfs-io/docs) is the design; this file is how it is built.

## Layout

```
package.yml
home/.config/fnox/config.toml        settings for every host: [daemon]; no secrets
home/.config/sh/20-tools/fnox.sh     the generated config (with imports.d/), fnox_wrap, fnox.loaded; fnox activate
                                     $ANFS_SHELL, its completion, fconf (bash and zsh)
home/.config/mise/conf.d/fnox.toml   fnox from mise (latest)
tests/wrap.bats                      fnox.sh under bash 5.2+ and zsh, with a stub fnox
```

The shell file is in `20-tools/` because fnox comes from mise, activated in `00-env/` (core/ppm's
`sh/00-env/mise.sh`), and the rcs load band-major: every `00-env/` file before any `20-tools/` one.
The secrets model's guard is still this package's `config.toml`, not `command -v fnox`
(`fnox_wrap` asks for fnox at call time); only the activation and the completion, at the end of the
file, need fnox on PATH.

## The secrets model

**Layers.** Where a secret is declared decides where it applies:

| Layer | File | Shipped by | Applies |
|---|---|---|---|
| package | `~/.config/fnox/<package>.toml` (`git.toml`, `nvim.toml`) | the user's layer of that package (`<user repo>/packages/git/home/.config/fnox/git.toml`) | everywhere on the host, to the command the package wraps |
| project | `fnox.toml` in a directory or a parent (`opm link` writes one) | the project or space | that tree; wins over a package file on the same key |
| global settings | `~/.config/fnox/config.toml` | this package | `[daemon]` and comments only |
| generated | `$XDG_STATE_HOME/fnox/imports.d/<tool>.toml` (`vsm.toml`: a provider per account) | a tool, never the person | everywhere, imported after the package files |

Ordinary ppm layering picks each package file: the highest-priority source that ships
`<package>.toml` wins, whole. A package file is self-contained: its own `[providers.onepass]`
block, and `provider = "onepass"` and `env = "exec"` on every secret. Self-contained because
`fnox --config <file>` (onboarding, before any shell ran `fnox.sh`) must resolve it alone, and a
file never depends on another package being installed; identical provider blocks in several
imported files merge without complaint. `provider` is named because a project `fnox.toml` may
configure a second provider, and a bare value then resolves through neither (fnox warns "not
found" and exits 0). `env = "exec"` keeps fnox's prompt hook (`fnox activate`) from exporting it.

**The generated config.** fnox reads one global config, `$FNOX_CONFIG_DIR/config.toml`, and its
`import` takes explicit paths (no globs; a missing file is an error). So `fnox.sh` writes
`$XDG_STATE_HOME/fnox/config.toml`, an `import` of the shipped `config.toml`, every other
`~/.config/fnox/*.toml`, then every `$XDG_STATE_HOME/fnox/imports.d/*.toml` (dangling links
skipped), and exports
`FNOX_CONFIG_DIR=$XDG_STATE_HOME/fnox`. It compares before writing, so a shell start with nothing
changed is a glob and a file read. A new package file reaches the next shell (or `zsrc`).
`imports.d/` is this package's drop-in directory for config a tool generates: STATE, so the
person's files stay in `~/.config/fnox/`. stack/vsm writes `vsm.toml` there, one
`[providers.<account>]` per account in its `accounts.yml`; two providers of different names from
two files both load (fnox 1.52, checked), so it sits beside the values files' own `onepass`.
Imported files carry everything: `[daemon]`, providers, secrets (fnox 1.52, checked).

**The daemon** caches resolved values (`[daemon] enabled`, `idle_timeout` in `config.toml`). A
daemon resolves with the global config of the environment that started it, not the caller's: one
started without `FNOX_CONFIG_DIR` answers a name it does not know with nothing, and exit 0. So
`fnox.sh` also exports `FNOX_DAEMON_SOCKET_DIR=$XDG_STATE_HOME/fnox/daemon`: daemons started from
these shells listen there, and ones started elsewhere (no `FNOX_CONFIG_DIR`) keep fnox's default
socket. A changed package file is picked up by a running daemon; `fnox daemon stop` discards the
cache.

**fnox_wrap and fnox.loaded.** `fnox.sh` defines `fnox_wrap <command> <VAR>...` and ends with
`anfs_emit --once fnox.loaded`. A package registers what its tool reads, unguarded:

```sh
_git_secrets() { fnox_wrap gh GH_TOKEN; }
anfs_on fnox.loaded _git_secrets
```

`--once` calls a handler registered after the emit at once, so load order does not matter;
without this package the event never fires and the command stays as it was. The wrapper, per
call: `fnox --if-missing error get VAR` for each VAR, then `( export VAR=...; <next> "$@" )`, a
subshell so the values never reach the interactive shell. `<next>` is the function the command
was before (`_fnox_next_<command>`), else `command <command>`. It is not `fnox exec -- <next>`:
exec runs a program, not a shell function, and its status cannot tell fnox failing from the
command failing. A VAR no config declares is skipped quietly; a declared one that fails warns
once per shell (`fnox check` says why) and the command runs without it; without fnox on PATH the
command runs as it is.

Wrapped commands exist only in interactive shells. Scripts, GUI apps and `$EDITOR` launched by
another program get no secret; a script that needs one calls `fnox get` or `fnox exec` itself
(stack/git's `install.sh` reads `fnox --config ~/.config/fnox/git.toml get GH_TOKEN`).

**Remote hosts** (ADR op-001, stack/op). The same package files are installed there and resolve
through `op` authenticated by the service account token stack/op's ssh hook forwards from a
linked directory. A service account cannot read a Private vault, so a secret in Private (say,
avante's key) resolves on the workstation only; the wrapper warns once and runs the command
without it.

## Invariants

1. No secret is exported into an interactive shell: package secrets are `env = "exec"` and reach
   a command through `fnox_wrap` only.
2. Never declare `OP_SERVICE_ACCOUNT_TOKEN` outside a directory `fnox.toml` (stack/op's AGENTS.md).
3. Never print a value while checking one: `fnox check`, `fnox list`, or a length,
   `fnox exec --only GH_TOKEN -- sh -c 'echo ${#GH_TOKEN}'`.
4. `fnox.sh` runs no fnox at load time.
5. `fnox set --global` writes to the generated file, which the next change of the list
   overwrites: change the package files instead.

## Checking

```sh
bats packages/fnox/tests/wrap.bats
fnox config-files                         # the generated config, then what it imports
printenv GH_TOKEN                         # empty in an interactive shell
type gh; anfs_on --list fnox.loaded       # the wrapper; who registered
fnox exec --only GH_TOKEN -- sh -c 'echo ${#GH_TOKEN}'
```

fnox comes from mise at `latest`; `fnox exec --only`, `import` and the daemon's socket rules are
fnox 1.52 behaviour, and the tests stub fnox, so check these by hand after a fnox upgrade.
