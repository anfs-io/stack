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
tests/scope.bats                     fnox_wrap's prefix against a project's value, with the real fnox
tests/precedence.bats                fnox's precedence and its prompt hook, with the real fnox
tests/profiles.bats                  fnox's profiles (why the prefix and not a profile per command)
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
`<package>.toml` wins, whole. A package file carries `provider = "<name>"` and `env = "exec"` on
every secret, and today its own `[providers.onepass]` block; identical provider blocks in several
imported files merge without complaint.

**Precedence** (fnox 1.52, each rule a case in `tests/precedence.bats`):

1. **Every secret names its provider.** A secret with no `provider` resolves through the only
   provider when exactly one is configured. With two anywhere in what applies (a project's
   `fnox.toml`, or vsm's providers in `imports.d/`), it resolves through neither: `fnox get` warns
   "not found" and exits 0, `--if-missing error` exits 1, `fnox exec` leaves it out.
   `default_provider` in any imported file would pick one; we name the provider instead.
2. **The same name in two places:** a project's `fnox.toml` (or a nearer directory's) beats the
   person's files; between the generated config's imports, **the first import wins** (the glob's
   order: `config.toml`, the other `~/.config/fnox/*.toml` by name, then `imports.d/`), for
   top-level and profile secrets alike.
3. **A project's `[providers.<name>]` replaces the global provider of that name for every secret
   in its tree**, the person's included, even with another type. Recorded for vsm's spaces: a
   project must not name a provider after an account unless it means to redirect it.
4. **The prompt hook** (`fnox activate`, a precmd hook in zsh, `PROMPT_COMMAND` in bash) resolves,
   on entering a directory, every secret there with the default `env` (true): one provider fetch
   each time the directory's config changes or the tree is entered again. It never resolves
   `env = "exec"` or `env = false` secrets. So `env = "exec"` on every person's secret is what
   keeps a `cd` from asking 1Password; a top-level `env = "exec"` in any imported file would make
   it the default for every file, projects' included (tested, not applied).
5. **fnox reads any `fnox.toml` where it runs.** In `~/.config/mise/conf.d/`, mise's `fnox.toml`
   (this package's, which installs fnox) is read as a project config: every fnox command there
   fails ("unknown field `tools`"), the prompt hook warns at each prompt, and a wrapped command runs
   without its secrets.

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
without this package the event never fires and the command stays as it was. Wrapping a command
again adds the VARs it does not have yet (a VAR it has adds nothing), so two packages can each
give one command a variable; the wrapper and `_fnox_next_<command>` are made once.

**A per-command value, by prefix.** For command `pi` and `ANTHROPIC_API_KEY`, the wrapper uses
`PI__ANTHROPIC_API_KEY` when a file declares it, else `ANTHROPIC_API_KEY`, and exports the value as
`ANTHROPIC_API_KEY` either way. The prefix is the command upper-cased with every other character
`_` (`claude-code`: `CLAUDE_CODE__`); the double underscore marks the name as ours, so it is never
a variable a tool reads itself (avante's `AVANTE_ANTHROPIC_API_KEY`). The most specific scope
wins first, then the prefix within a scope: inside a project whose `fnox.toml` declares
`ANTHROPIC_API_KEY`, pi gets the project's even when the person declares `PI__ANTHROPIC_API_KEY`;
a project's own `PI__…` beats its plain one. A prefixed name that is declared but does not
resolve warns and the command runs without the variable: the shared value is never used in its
place. fnox's profiles were tried for this and do not fit (`tests/profiles.bats`; anfs-dev
`units/secrets/01-contract/log.md`): a person's profile value beats a project's `fnox.toml`, and
a profile no file names is an error.

The wrapper, per call:

1. `fnox list --sources` (no provider is called): which names are declared, and the file each
   comes from. A file is the global scope when it is the generated config or one it imports
   (read from the generated config, no fnox), else a project's, ranked by its directory (nearer
   is longer; `.config/fnox.toml` counts as its parent). `tests/scope.bats` pins the format it
   reads: the `Source File` column of the header, and a path ending in `.toml`.
2. For each VAR, the name to use (above), or none when neither is declared: skipped quietly,
   with no `get`.
3. `fnox --if-missing error get <name>` for each chosen name, then
   `( export VAR=...; <next> "$@" )`, a subshell so the values never reach the interactive shell.
   `<next>` is the function the command was before (`_fnox_next_<command>`), else
   `command <command>`. It is not `fnox exec -- <next>`: exec runs a program, not a shell
   function, and its status cannot tell fnox failing from the command failing. A declared name
   that fails warns once per shell (`fnox check` says why) and the command runs without it;
   without fnox on PATH the command runs as it is.

Cost (fnox 1.52, plain values, 10 runs × 2): a command wrapped with two VARs starts in about
50 ms, about 15 ms each for the `list` and the two `get`s; a prefixed name costs nothing more,
since the listing already says what is declared. The listing is not cached: a cache would have to
follow every config file fnox finds from the current directory up, and 15 ms does not pay for
that risk.

Wrapped commands exist only in interactive shells. Scripts, GUI apps and `$EDITOR` launched by
another program get no secret; a script that needs one calls `fnox get` or `fnox exec` itself,
with the generated config: a values file read alone (`fnox --config <file>`) has no provider once
the providers come from vsm's `imports.d/vsm.toml` ("No providers configured"). A script that may
run before any shell (onboarding) sources `fnox.sh` in a child bash first, which writes the
generated config and points fnox at it, and activates nothing without `ANFS_SHELL`:

```bash
ANFS_SHELL='' "$BASH" --norc --noprofile -c \
  '. "$1" && exec fnox --if-missing error get GH_TOKEN' _ "$XDG_CONFIG_HOME/sh/20-tools/fnox.sh"
```

(stack/git's `install.sh` and `git-account`.)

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
bats packages/fnox/tests                  # wrap.bats stubs fnox; the others run mise's fnox
fnox config-files                         # the generated config, then what it imports
printenv GH_TOKEN                         # empty in an interactive shell
type gh; anfs_on --list fnox.loaded       # the wrapper; who registered
fnox exec --only GH_TOKEN -- sh -c 'echo ${#GH_TOKEN}'
```

fnox comes from mise at `latest`. `precedence.bats`, `scope.bats` and `profiles.bats` run the real
fnox (plain values and stub providers, no 1Password), so a fnox upgrade that changes a rule
fails them. `fnox exec --only` and the daemon's socket rules are still checked by hand.
